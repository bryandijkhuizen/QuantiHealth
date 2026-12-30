// Phase D of the Quantivita/Progressa hard link (docs/progressa-integration.md §10.9): the
// Postgres implementation of the per-account stores that live in JSON files today. Every
// function takes and returns exactly the shapes the JSON files hold, so server.js code above
// the store stays unchanged. Keyed on the shared Supabase user id (schema 20261220).
//
// Writes are diffs against the last state this process read or wrote (the server is the only
// writer of these rows), so a sync that changes one workout writes one workout, not the
// whole history. The assembled documents are cached per user and handed out as clones.
// This assumes one server instance, which is how the home server runs today.
import crypto from 'node:crypto';
import { ID_CHUNK, withTimeout, wrapError, buildHealthMetadataRow } from './shared-db.js';

const PAGE_SIZE = 1000; // PostgREST/Supabase max rows per response by default
const WRITE_CHUNK = 100;
// Large per-sample arrays, kept out of the payload column (quantivita_workout_details.telemetry).
export const TELEMETRY_KEYS = ['heartRateSamples', 'speedSamples', 'powerSamples', 'cadenceSamples', 'runningPowerSamples', 'swimLaps', 'telemetry', 'routeSegments', 'routePoints'];
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const NUMERIC_ID_RE = /^\d+$/;

// Postgres hands timestamptz back as "...+00:00" with trailing zeros trimmed; the JSON files
// hold the server's own toISOString() values, so normalize to that on the way out.
export function isoTimestamp(value) {
  if (value == null) return value;
  const ms = Date.parse(value);
  return Number.isFinite(ms) ? new Date(ms).toISOString() : value;
}

export function stableStringify(value) {
  if (Array.isArray(value)) return `[${value.map(stableStringify).join(',')}]`;
  if (value && typeof value === 'object') {
    return `{${Object.keys(value).filter((key) => value[key] !== undefined).sort()
      .map((key) => `${JSON.stringify(key)}:${stableStringify(value[key])}`).join(',')}}`;
  }
  return JSON.stringify(value ?? null);
}

export function splitWorkout(workout) {
  const payload = {};
  const telemetry = {};
  for (const [key, value] of Object.entries(workout)) {
    if (TELEMETRY_KEYS.includes(key)) telemetry[key] = value;
    else payload[key] = value;
  }
  return { payload, telemetry: Object.keys(telemetry).length ? telemetry : null };
}

export function joinWorkout(payload, telemetry) {
  return { ...(payload || {}), ...(telemetry || {}) };
}

// Progressa's one-active-workout index treats start_time set + end_time null as "in
// progress", so a finished Health workout always gets an end time.
// Older app builds stored times as Unix seconds (numbers); read them like the server's
// numericTime() does: below 1e12 seconds, otherwise milliseconds.
export function timeMs(value) {
  if (typeof value === 'number') return Number.isFinite(value) ? (value < 1e12 ? value * 1000 : value) : NaN;
  return Date.parse(value || '');
}

export function workoutTimes(workout) {
  const startMs = timeMs(workout.startTime);
  if (!Number.isFinite(startMs)) return { start_time: null, end_time: null };
  const explicitEnd = timeMs(workout.endTime || workout.workoutEndTime);
  const minutes = Number(workout.durationMinutes);
  let endMs = Number.isFinite(explicitEnd) ? explicitEnd
    : Number.isFinite(minutes) && minutes > 0 ? startMs + minutes * 60_000 : startMs;
  if (endMs < startMs) endMs = startMs;
  return { start_time: new Date(startMs).toISOString(), end_time: new Date(endMs).toISOString() };
}

// The app also uploads its copies of Progressa workouts (id "progressa:<workouts.id>"). Those
// already are rows in `workouts`, so their Quantivita payload is attached to that existing row
// (details.workout_id = the Progressa id) and the row itself is never written or deleted here.
export function progressaRowId(workout) {
  if (workout?.source !== 'progressa') return null;
  const id = String(workout.externalWorkoutId || String(workout.id || '').replace(/^progressa:/, ''));
  return UUID_RE.test(id) ? id.toLowerCase() : null;
}

export function isStoredWorkout(workout) {
  if (!workout?.id) return false;
  return workout.source !== 'progressa' || Boolean(progressaRowId(workout));
}

export function buildWorkoutRow(userId, workoutId, workout, { stravaIdIsUnique = true } = {}) {
  const id = String(workout.id);
  const externalId = String(workout.externalWorkoutId || '');
  return {
    id: workoutId,
    user_id: userId,
    quantivita_workout_id: id,
    title: workout.title || 'Workout',
    source: 'quantivita',
    ...workoutTimes(workout),
    apple_health_workout_id: UUID_RE.test(id) ? id.toLowerCase() : null,
    strava_activity_id: stravaIdIsUnique && NUMERIC_ID_RE.test(externalId) ? externalId : null,
  };
}

function sortWorkouts(workouts) {
  return workouts.sort((a, b) => String(b.startTime).localeCompare(String(a.startTime)));
}

function emptyEnrichment() {
  return { links: {}, activities: {}, athlete: null };
}

function linkFromRow(row) {
  const link = { status: row.status };
  if (row.strava_activity_id != null) link.stravaActivityId = row.strava_activity_id;
  if (row.last_attempt_at != null) link.lastAttemptAt = isoTimestamp(row.last_attempt_at);
  if (row.matched_by != null) link.matchedBy = row.matched_by;
  if (row.attempts) link.attempts = row.attempts;
  return link;
}

function linkRow(userId, workoutId, link) {
  return {
    user_id: userId,
    quantivita_workout_id: workoutId,
    status: link?.status === 'matched' ? 'matched' : 'unmatched',
    strava_activity_id: link?.stravaActivityId != null ? String(link.stravaActivityId) : null,
    matched_by: link?.matchedBy || null,
    attempts: Number.isFinite(Number(link?.attempts)) ? Number(link.attempts) : 0,
    last_attempt_at: link?.lastAttemptAt || null,
  };
}

function chunks(values, size = WRITE_CHUNK) {
  const out = [];
  for (let index = 0; index < values.length; index += size) out.push(values.slice(index, index + size));
  return out;
}

function diffKeys(previous, next) {
  const changed = [...next.keys()].filter((key) => previous.get(key) !== next.get(key));
  const removed = [...previous.keys()].filter((key) => !next.has(key));
  return { changed, removed };
}

export function createPostgresStore(client, { timeoutMs = 15000, now = () => new Date() } = {}) {
  const userDocs = new Map(); // userId -> { doc, daily, workouts, workoutIds, deleted }
  const enrichments = new Map(); // userId -> { cache, links, activities, athlete }

  async function run(query, label) {
    const { data, error } = await withTimeout(query, timeoutMs, `Supabase ${label} timed out`);
    if (error) throw wrapError(error);
    return data;
  }

  async function selectAll(table, columns, userId, orderColumn) {
    const rows = [];
    for (let from = 0; ; from += PAGE_SIZE) {
      const page = await run(
        client.from(table).select(columns).eq('user_id', userId).order(orderColumn).range(from, from + PAGE_SIZE - 1),
        `${table} read`,
      );
      rows.push(...(page || []));
      if (!page || page.length < PAGE_SIZE) return rows;
    }
  }

  async function upsertRows(table, rows, onConflict) {
    for (const chunk of chunks(rows)) {
      if (chunk.length) await run(client.from(table).upsert(chunk, { onConflict }), `${table} write`);
    }
  }

  async function deleteWhereIn(table, userId, column, values) {
    for (const chunk of chunks(values)) {
      if (chunk.length) await run(client.from(table).delete().eq('user_id', userId).in(column, chunk), `${table} delete`);
    }
  }

  async function profileRow(userId) {
    return run(client.from('quantivita_profiles').select('*').eq('user_id', userId).maybeSingle(), 'profile read');
  }

  // --- <account>.json: profile, daily, workouts, tombstones ---

  async function loadUserDoc(userId, accountId) {
    const [profile, dailyRows, detailRows, deletedRows] = await Promise.all([
      profileRow(userId),
      selectAll('health_daily_entries', 'date,data', userId, 'date'),
      // seq = arrival order: sortWorkouts is stable, so equal start times keep it.
      selectAll('quantivita_workout_details', 'workout_id,payload,telemetry', userId, 'seq'),
      selectAll('quantivita_deleted_workouts', 'quantivita_workout_id,deleted_at', userId, 'quantivita_workout_id'),
    ]);
    const daily = dailyRows.map((row) => ({ ...(row.data || {}), date: String(row.date).slice(0, 10) }))
      .sort((a, b) => a.date.localeCompare(b.date));
    const workoutIds = new Map();
    const copies = new Set();
    const workouts = detailRows.map((row) => {
      const workout = joinWorkout(row.payload, row.telemetry);
      workoutIds.set(String(workout.id), row.workout_id);
      if (progressaRowId(workout)) copies.add(String(workout.id));
      return workout;
    });
    const doc = {
      accountId,
      ...(profile?.updated_at ? { updatedAt: isoTimestamp(profile.updated_at) } : {}),
      ...(profile?.last_health_sync_at ? { lastHealthSyncAt: isoTimestamp(profile.last_health_sync_at) } : {}),
      profile: profile?.profile || {},
      daily,
      workouts: sortWorkouts(workouts),
      integrations: profile?.app_integrations || {},
      ...(deletedRows.length ? {
        deletedWorkoutIds: deletedRows.map((row) => ({ id: row.quantivita_workout_id, deletedAt: isoTimestamp(row.deleted_at) })),
      } : {}),
    };
    return remember(userId, doc, workoutIds, copies);
  }

  function remember(userId, doc, workoutIds, copies = new Set()) {
    const state = {
      copies,
      doc: structuredClone({ ...doc, workouts: (doc.workouts || []).filter(isStoredWorkout) }),
      profile: stableStringify([doc.profile || {}, doc.integrations || {}, doc.lastHealthSyncAt || null, doc.updatedAt || null]),
      daily: new Map((doc.daily || []).filter((day) => day?.date).map((day) => [day.date, stableStringify(day)])),
      workouts: new Map((doc.workouts || []).filter(isStoredWorkout).map((workout) => [String(workout.id), stableStringify(workout)])),
      workoutIds,
      deleted: new Map((doc.deletedWorkoutIds || []).filter((entry) => entry?.id)
        .map((entry) => [String(entry.id), entry.deletedAt || null])),
    };
    userDocs.set(userId, state);
    return state;
  }

  async function readUserData(userId, accountId) {
    const state = userDocs.get(userId) || await loadUserDoc(userId, accountId);
    return { ...structuredClone(state.doc), accountId };
  }

  async function writeUserData(userId, accountId, data) {
    const previous = userDocs.get(userId) || await loadUserDoc(userId, accountId);
    const next = remember(userId, data, new Map(previous.workoutIds), new Set(previous.copies));
    try {
      await persistUserData(userId, data, previous, next);
    } catch (error) {
      userDocs.delete(userId); // reload from the database next time instead of trusting a half write
      throw error;
    }
  }

  async function persistUserData(userId, data, previous, next) {
    const timestamp = now().toISOString();

    if (next.profile !== previous.profile || !previous.doc.updatedAt) {
      await run(client.from('quantivita_profiles').upsert({
        user_id: userId,
        profile: data.profile || {},
        app_integrations: data.integrations || {},
        last_health_sync_at: data.lastHealthSyncAt || null,
        updated_at: data.updatedAt || timestamp,
      }, { onConflict: 'user_id' }), 'profile write');
    }

    const dailyDiff = diffKeys(previous.daily, next.daily);
    const dayByDate = new Map((data.daily || []).filter((day) => day?.date).map((day) => [day.date, day]));
    await upsertRows('health_daily_entries', dailyDiff.changed.map((date) => ({
      user_id: userId, date, data: dayByDate.get(date), updated_at: timestamp,
    })), 'user_id,date');
    await deleteWhereIn('health_daily_entries', userId, 'date', dailyDiff.removed);

    const workoutDiff = diffKeys(previous.workouts, next.workouts);
    const stored = (data.workouts || []).filter(isStoredWorkout);
    const workoutById = new Map(stored.map((workout) => [String(workout.id), workout]));
    const stravaIdCounts = new Map();
    for (const workout of stored) {
      const externalId = String(workout.externalWorkoutId || '');
      if (NUMERIC_ID_RE.test(externalId)) stravaIdCounts.set(externalId, (stravaIdCounts.get(externalId) || 0) + 1);
    }
    const workoutRows = [];
    const metadataRows = [];
    const detailRows = [];
    const copyTargets = [...new Set(workoutDiff.changed.map((id) => progressaRowId(workoutById.get(id))).filter(Boolean))];
    const existingProgressaRows = new Set();
    for (const chunk of chunks(copyTargets, ID_CHUNK)) {
      const rows = await run(client.from('workouts').select('id').eq('user_id', userId).in('id', chunk), 'workouts read');
      for (const row of rows || []) existingProgressaRows.add(String(row.id).toLowerCase());
    }
    for (const id of workoutDiff.changed) {
      const workout = workoutById.get(id);
      const copyOf = progressaRowId(workout);
      if (copyOf) {
        if (!existingProgressaRows.has(copyOf)) {
          // Gone from Progressa (or never this user's): nothing to attach it to.
          next.workouts.delete(id);
          next.doc.workouts = next.doc.workouts.filter((candidate) => String(candidate.id) !== id);
          continue;
        }
        next.workoutIds.set(id, copyOf);
        next.copies.add(id);
        const { payload, telemetry } = splitWorkout(workout);
        detailRows.push({
          workout_id: copyOf, user_id: userId, payload, telemetry,
          health_received_at: workout.healthReceivedAt || null, updated_at: timestamp,
        });
        continue;
      }
      const workoutId = next.workoutIds.get(id) || crypto.randomUUID();
      next.workoutIds.set(id, workoutId);
      const stravaIdIsUnique = stravaIdCounts.get(String(workout.externalWorkoutId || '')) === 1;
      workoutRows.push(buildWorkoutRow(userId, workoutId, workout, { stravaIdIsUnique }));
      const times = workoutTimes(workout);
      if (times.start_time) {
        metadataRows.push(buildHealthMetadataRow(workoutId, { ...workout, startTime: times.start_time, endTime: times.end_time }));
      }
      const { payload, telemetry } = splitWorkout(workout);
      detailRows.push({
        workout_id: workoutId, user_id: userId, payload, telemetry,
        health_received_at: workout.healthReceivedAt || null, updated_at: timestamp,
      });
    }
    await upsertRows('workouts', workoutRows, 'id');
    await upsertRows('workout_health_metadata', metadataRows, 'workout_id');
    await upsertRows('quantivita_workout_details', detailRows, 'workout_id');
    const removedCopies = workoutDiff.removed.filter((id) => previous.copies.has(id)).map((id) => next.workoutIds.get(id)).filter(Boolean);
    for (const chunk of chunks(removedCopies)) {
      await run(client.from('quantivita_workout_details').delete().eq('user_id', userId).in('workout_id', chunk), 'quantivita_workout_details delete');
    }
    const removedWorkoutIds = workoutDiff.removed.filter((id) => !previous.copies.has(id))
      .map((id) => next.workoutIds.get(id)).filter(Boolean);
    for (const chunk of chunks(removedWorkoutIds)) {
      await run(client.from('workout_health_metadata').delete().in('workout_id', chunk), 'workout_health_metadata delete');
    }
    await deleteWhereIn('workouts', userId, 'id', removedWorkoutIds);
    for (const id of workoutDiff.removed) { next.workoutIds.delete(id); next.copies.delete(id); }

    const tombstoneDiff = diffKeys(previous.deleted, next.deleted);
    await upsertRows('quantivita_deleted_workouts', tombstoneDiff.changed.map((id) => ({
      user_id: userId, quantivita_workout_id: id, deleted_at: next.deleted.get(id) || timestamp,
    })), 'user_id,quantivita_workout_id');
    await deleteWhereIn('quantivita_deleted_workouts', userId, 'quantivita_workout_id', tombstoneDiff.removed);

    if (!next.doc.updatedAt) next.doc.updatedAt = timestamp;
  }

  // --- <account>.merges.json ---

  async function readMerges(userId, accountId) {
    const rows = await selectAll('quantivita_workout_merges', 'id,source_workout_ids,strategy,created_at,undone_at', userId, 'created_at');
    return rows.map((row) => ({
      id: row.id,
      sourceWorkoutIds: row.source_workout_ids,
      strategy: row.strategy,
      createdAt: isoTimestamp(row.created_at),
      createdBy: accountId,
      ...(row.undone_at ? { undoneAt: isoTimestamp(row.undone_at) } : {}),
    }));
  }

  async function writeMerges(userId, merges) {
    const existing = await selectAll('quantivita_workout_merges', 'id', userId, 'id');
    const keep = new Set(merges.map((merge) => merge.id));
    await upsertRows('quantivita_workout_merges', merges.map((merge) => ({
      id: merge.id,
      user_id: userId,
      source_workout_ids: merge.sourceWorkoutIds,
      strategy: merge.strategy,
      created_at: merge.createdAt,
      undone_at: merge.undoneAt || null,
    })), 'id');
    await deleteWhereIn('quantivita_workout_merges', userId, 'id', existing.map((row) => row.id).filter((id) => !keep.has(id)));
  }

  // --- <account>.settings.json ---

  async function readUserSettings(userId) {
    return (await profileRow(userId))?.settings || {};
  }

  async function writeUserSettings(userId, settings) {
    await run(client.from('quantivita_profiles').upsert(
      { user_id: userId, settings: settings || {}, updated_at: now().toISOString() },
      { onConflict: 'user_id' },
    ), 'settings write');
  }

  // --- <account>.plans.json (null when the user has none yet) ---

  async function readPlanLibrary(userId) {
    const row = await run(client.from('quantivita_plan_libraries').select('library').eq('user_id', userId).maybeSingle(), 'plan library read');
    return row?.library || null;
  }

  async function writePlanLibrary(userId, library) {
    await run(client.from('quantivita_plan_libraries').upsert({
      user_id: userId,
      revision: Number.isFinite(Number(library?.revision)) ? Number(library.revision) : 0,
      library,
      updated_at: now().toISOString(),
    }, { onConflict: 'user_id' }), 'plan library write');
  }

  // --- <account>.nutrition.json: Vitaplate plan state and logged food, a row per day ---

  async function readNutritionDoc(userId) {
    const row = await run(client.from('quantivita_vitaplate_nutrition').select('document').eq('user_id', userId).maybeSingle(), 'nutrition read');
    return row?.document || null;
  }

  async function writeNutritionDoc(userId, document) {
    await run(client.from('quantivita_vitaplate_nutrition').upsert({
      user_id: userId,
      revision: Number.isFinite(Number(document?.revision)) ? Number(document.revision) : 0,
      document,
      updated_at: now().toISOString(),
    }, { onConflict: 'user_id' }), 'nutrition write');
  }

  async function readFoodDays(userId, { from, to } = {}) {
    let query = client.from('quantivita_vitaplate_food_days').select('date,entries').eq('user_id', userId);
    if (from) query = query.gte('date', from);
    if (to) query = query.lte('date', to);
    const rows = await run(query.order('date'), 'food days read');
    return (rows || []).map((row) => ({ date: String(row.date).slice(0, 10), entries: row.entries || [] }));
  }

  /** Each day replaces that date; a day without entries removes its row. */
  async function writeFoodDays(userId, days) {
    const updatedAt = now().toISOString();
    await upsertRows('quantivita_vitaplate_food_days', days.filter((day) => day.entries.length).map((day) => ({
      user_id: userId,
      date: day.date,
      entries: day.entries,
      kcal: day.totals.kcal,
      protein_g: day.totals.protein,
      carbs_g: day.totals.carbs,
      fat_g: day.totals.fat,
      updated_at: updatedAt,
    })), 'user_id,date');
    await deleteWhereIn('quantivita_vitaplate_food_days', userId, 'date', days.filter((day) => !day.entries.length).map((day) => day.date));
  }

  async function deleteNutrition(userId) {
    for (const table of ['quantivita_vitaplate_food_days', 'quantivita_vitaplate_nutrition']) {
      await run(client.from(table).delete().eq('user_id', userId), `${table} delete`);
    }
  }

  // --- <account>.strava-enrichment.json ---

  async function loadEnrichment(userId) {
    const [linkRows, activityRows, integration] = await Promise.all([
      selectAll('quantivita_strava_links', '*', userId, 'quantivita_workout_id'),
      selectAll('quantivita_strava_activities', 'strava_activity_id,detail,streams,computed,fetched_at', userId, 'strava_activity_id'),
      run(client.from('quantivita_integrations').select('cache').eq('user_id', userId).eq('provider', 'strava').maybeSingle(), 'strava cache read'),
    ]);
    const cache = emptyEnrichment();
    for (const row of linkRows) cache.links[row.quantivita_workout_id] = linkFromRow(row);
    for (const row of activityRows) {
      cache.activities[row.strava_activity_id] = { detail: row.detail, streams: row.streams, computed: row.computed, fetchedAt: isoTimestamp(row.fetched_at) };
    }
    cache.athlete = integration?.cache?.athlete ?? null;
    return rememberEnrichment(userId, cache);
  }

  function rememberEnrichment(userId, cache) {
    const state = {
      cache: structuredClone(cache),
      links: new Map(Object.entries(cache.links || {}).map(([id, link]) => [id, stableStringify(link)])),
      activities: new Map(Object.entries(cache.activities || {}).map(([id, activity]) => [id, stableStringify(activity)])),
      athlete: stableStringify(cache.athlete ?? null),
    };
    enrichments.set(userId, state);
    return state;
  }

  async function readEnrichmentCache(userId) {
    const state = enrichments.get(userId) || await loadEnrichment(userId);
    return structuredClone(state.cache);
  }

  async function writeEnrichmentCache(userId, cache) {
    const previous = enrichments.get(userId) || await loadEnrichment(userId);
    const normalized = { links: cache?.links || {}, activities: cache?.activities || {}, athlete: cache?.athlete ?? null };
    const next = rememberEnrichment(userId, normalized);
    try {
      await persistEnrichment(userId, normalized, previous, next);
    } catch (error) {
      enrichments.delete(userId);
      throw error;
    }
  }

  async function persistEnrichment(userId, normalized, previous, next) {

    const links = diffKeys(previous.links, next.links);
    await upsertRows('quantivita_strava_links', links.changed.map((id) => linkRow(userId, id, normalized.links[id])), 'user_id,quantivita_workout_id');
    await deleteWhereIn('quantivita_strava_links', userId, 'quantivita_workout_id', links.removed);

    const activities = diffKeys(previous.activities, next.activities);
    await upsertRows('quantivita_strava_activities', activities.changed.map((id) => {
      const activity = normalized.activities[id] || {};
      return {
        user_id: userId, strava_activity_id: String(id), detail: activity.detail ?? null,
        streams: activity.streams ?? null, computed: activity.computed ?? null,
        fetched_at: activity.fetchedAt || now().toISOString(),
      };
    }), 'user_id,strava_activity_id');
    await deleteWhereIn('quantivita_strava_activities', userId, 'strava_activity_id', activities.removed);

    if (next.athlete !== previous.athlete) {
      await run(client.from('quantivita_integrations').upsert(
        { user_id: userId, provider: 'strava', cache: { athlete: normalized.athlete }, updated_at: now().toISOString() },
        { onConflict: 'user_id,provider' },
      ), 'strava cache write');
    }
  }

  // --- account deletion: Quantivita's own data only, never the shared user or Progressa rows ---

  async function deleteQuantivitaData(userId) {
    const ownWorkouts = await run(
      client.from('workouts').select('id').eq('user_id', userId).not('quantivita_workout_id', 'is', null),
      'workouts read',
    );
    const ids = (ownWorkouts || []).map((row) => row.id);
    for (const chunk of chunks(ids)) {
      await run(client.from('workout_health_metadata').delete().in('workout_id', chunk), 'workout_health_metadata delete');
    }
    await deleteWhereIn('workouts', userId, 'id', ids);
    await run(client.from('quantivita_workout_details').delete().eq('user_id', userId), 'quantivita_workout_details delete');
    for (const table of [
      'health_daily_entries', 'quantivita_deleted_workouts', 'quantivita_workout_merges', 'quantivita_plan_libraries',
      'quantivita_strava_links', 'quantivita_strava_activities', 'quantivita_integrations', 'quantivita_profiles',
      'quantivita_vitaplate_food_days', 'quantivita_vitaplate_nutrition',
      'quantivita_oauth_codes', 'quantivita_accounts',
    ]) {
      await run(client.from(table).delete().eq('user_id', userId), `${table} delete`);
    }
    userDocs.delete(userId);
    enrichments.delete(userId);
  }

  async function markMigrated(accountId, userId) {
    await run(client.from('quantivita_accounts').update({ migrated_at: now().toISOString() })
      .eq('id', accountId).eq('user_id', userId), 'account migrated mark');
  }

  return {
    readUserData, writeUserData, readMerges, writeMerges, readUserSettings, writeUserSettings,
    readPlanLibrary, writePlanLibrary, readEnrichmentCache, writeEnrichmentCache,
    readNutritionDoc, writeNutritionDoc, readFoodDays, writeFoodDays, deleteNutrition,
    deleteQuantivitaData, markMigrated,
    forget(userId) { userDocs.delete(userId); enrichments.delete(userId); },
  };
}

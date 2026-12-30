// Phase 5 of the Quantivita/Progressa shared-DB merge (see docs/progressa-integration.md
// §2.8). Sits ALONGSIDE the existing readUserData/writeUserData JSON-file functions, never
// replacing them: every function here returns null (reads) or no-ops (writes) when the
// account isn't linked to Progressa, or when the shared database isn't configured, so
// callers fall back to the JSON path exactly as today. Reuses the service-role client
// pattern and error-handling helpers from Progressa/progressa-quantivita-api/src/server.js
// rather than introducing a second convention.
//
// Not yet wired to run against the live Progressa Supabase project: SUPABASE_URL /
// SUPABASE_SERVICE_ROLE_KEY are not configured for this service in release/services.json
// today, and Phase 3's migration has not been applied there either. isSharedDbConfigured()
// is false until both are deliberately set up — until then every exported function here is
// a safe no-op in production.
import { createClient } from '@supabase/supabase-js';
import { normalizeProgressaWorkouts } from './progressa-normalize.js';

const supabaseUrl = process.env.NEXT_PUBLIC_SUPABASE_URL || process.env.SUPABASE_URL || '';
const serviceRoleKey = process.env.SUPABASE_SERVICE_ROLE_KEY || '';
const queryTimeoutMs = Number(process.env.QUANTIVITA_SHARED_DB_TIMEOUT_MS || 15000);

let cachedClient = null;

export function isSharedDbConfigured() {
  return Boolean(supabaseUrl && serviceRoleKey);
}

export function getSharedDbClient() {
  return getClient();
}

function getClient() {
  if (!isSharedDbConfigured()) return null;
  if (!cachedClient) {
    cachedClient = createClient(supabaseUrl, serviceRoleKey, { auth: { persistSession: false } });
  }
  return cachedClient;
}

// The single gate every read/write function below checks first (§2.3): an account must
// have linked Progressa (have a progressaUserId) before the shared-DB path applies to it.
export function isProgressaLinked(progressaUserId) {
  return Boolean(progressaUserId);
}

export function clampNumber(value, min, max) {
  if (!Number.isFinite(value)) return min;
  return Math.max(min, Math.min(max, Math.round(value)));
}

export function withTimeout(promise, timeoutMs, message) {
  let timeout;
  const timer = new Promise((_, reject) => {
    timeout = setTimeout(() => reject(new Error(message)), timeoutMs);
  });
  return Promise.race([promise, timer]).finally(() => clearTimeout(timeout));
}

// The RAW Postgres/Supabase error text — never sent to the client (dec11 handoff problem 3:
// "nergens in de app ruwe database- of serverteksten tonen"). Used only for the keyword
// classification below and for server-side logging, where the real detail does still need to
// go (per the spec: "de technische details gaan naar de log").
function rawErrorDetail(error) {
  const message =
    error instanceof Error
      ? error.message
      : error && typeof error === 'object'
        ? [error.message, error.details, error.hint, error.code].filter(Boolean).join(' ')
        : String(error || '');
  if (!message) return 'Shared database request failed';
  return message.replace(/Bearer\s+[A-Za-z0-9._~+/-]+=*/gi, 'Bearer [redacted]');
}

export function isAuthUpstreamError(error) {
  const message = rawErrorDetail(error).toLowerCase();
  const status = Number(error?.status || error?.statusCode || 0);
  const code = String(error?.code || '').toLowerCase();
  return (
    status === 401 ||
    code === 'pgrst301' ||
    message.includes('jwt') ||
    message.includes('token') ||
    message.includes('unauthorized')
  );
}

// The client-facing message for ANY unmapped Supabase/Postgres failure. Previously this
// returned rawErrorDetail(error) directly — fine for the one case with its own clean message
// built elsewhere (active_workout_exists, a 409 from createProgressaWorkoutWithClient), but
// every other failure (a different constraint, a missing column, a permissions error, a
// network blip) surfaced raw Postgres text straight to the UI. Always generic now; the raw
// detail still reaches the server log via wrapError below, never the response body.
export function safeError(error) {
  return isAuthUpstreamError(error)
    ? 'Your Progressa connection needs to be reconnected.'
    : 'Something went wrong talking to Progressa. Try again in a moment.';
}

export function wrapError(error) {
  // eslint-disable-next-line no-console -- the one place this detail is allowed to surface.
  console.error('[shared-db] request failed:', rawErrorDetail(error));
  const wrapped = new Error(safeError(error));
  wrapped.status = isAuthUpstreamError(error) ? 401 : 500;
  wrapped.cause = error;
  return wrapped;
}

// --- Pure helpers (no client/network involved — unit-tested directly) ---

export function selectLinkedWorkouts(workouts, healthLinksByWorkoutId, linkedOnly) {
  return linkedOnly ? workouts.filter((w) => healthLinksByWorkoutId.has(String(w.id))) : workouts;
}

// Mirrors Progressa/progressa-quantivita-api/src/server.js's GET /api/users/:userId/workouts
// response assembly exactly, so normalizeProgressaWorkouts(...) sees the same row shapes
// whether they came over HTTP (existing path) or straight from Postgres (this path).
export function buildNormalizeInputRows(setRows, selectedWorkouts, healthLinksByWorkoutId) {
  // The workout embedded in a set row lacks start_time/end_time, which left every log with
  // sets without a duration; the workout row itself has them.
  const workoutsById = new Map(selectedWorkouts.map((workout) => [String(workout.id), workout]));
  const rows = (setRows || []).map((row) => ({
    ...row,
    workouts: workoutsById.get(String(row.workout_id)) || row.workouts,
    total_weight_kg: row.weight_kg,
    health_activity: healthLinksByWorkoutId.get(String(row.workout_id)) || null,
  }));
  const workoutsWithoutSets = selectedWorkouts
    .filter((workout) => !rows.some((row) => String(row.workout_id) === String(workout.id)))
    .map((workout) => ({
      workouts: workout,
      workout_id: workout.id,
      health_activity: healthLinksByWorkoutId.get(String(workout.id)) || null,
    }));
  return [...rows, ...workoutsWithoutSets];
}

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const NUMERIC_ID_RE = /^\d+$/;

// apple_health_workout_id / strava_activity_id (§2.7/§5) let a Progressa-side workout be
// reconciled back against this same workout by identifier, not just by
// (quantivita_account_id, quantivita_workout_id) — see progressa-reconcile.js (Phase 8).
// Quantivita's own HealthKit-sourced workouts use the HKWorkout UUID as their `id`
// (HealthKitService.swift), so a UUID-shaped id is treated as that identifier; a purely
// numeric externalWorkoutId is treated as a Strava activity id.
export function buildWorkoutUpsertRow(progressaUserId, accountId, workout) {
  const id = String(workout.id || '');
  const externalId = String(workout.externalWorkoutId || '');
  return {
    user_id: progressaUserId,
    quantivita_workout_id: id,
    title: workout.title || 'Workout',
    start_time: workout.startTime || null,
    end_time: workout.endTime || null,
    source: 'quantivita',
    apple_health_workout_id: UUID_RE.test(id) ? id : null,
    strava_activity_id: NUMERIC_ID_RE.test(externalId) ? externalId : null,
  };
}

// workout_health_metadata requires NOT NULL activity_type/health_start/health_end, so this
// is only built (and only written) when the workout has a start time.
export function buildHealthMetadataRow(workoutId, workout) {
  const healthEnd =
    workout.endTime ||
    (workout.startTime && workout.durationMinutes != null
      ? new Date(Date.parse(workout.startTime) + Number(workout.durationMinutes) * 60_000).toISOString()
      : workout.startTime);
  return {
    workout_id: workoutId,
    activity_type: workout.typeCode != null ? String(workout.typeCode) : 'unknown',
    health_start: workout.startTime,
    health_end: healthEnd,
    duration_secs: workout.durationMinutes != null ? Math.round(Number(workout.durationMinutes) * 60) : null,
    calories: workout.energyKcal ?? null,
    avg_heart_rate: workout.averageHeartRate ?? null,
    max_heart_rate: workout.maxHeartRate ?? null,
    distance_m: workout.distanceMeters ?? null,
  };
}

// A workout is skipped from the shared-DB write path for the same reasons the Phase 4
// dry-run script skips it (see scripts/dry-run-shared-db-migration.js): already native in
// Postgres, or ambiguous/flagged for the existing Merge Lab rather than auto-migrated.
export function shouldSkipWorkout(workout) {
  if (!workout?.id) return true;
  if (workout.source === 'progressa') return true;
  if (workout.merge || (workout.duplicateSources?.length || 0) > 1) return true;
  return false;
}

// PostgREST repeats the whole query in a response header, and the proxy in front of it answers
// 502 once the headers pass 4 KB: about 90 ids. So a list of ids is read in small groups.
export const ID_CHUNK = 50;

/** `query(ids)` for every group of ids, as one list in the order of the ids. */
async function readByIds(ids, query, timeoutMessage) {
  const groups = [];
  for (let index = 0; index < ids.length; index += ID_CHUNK) groups.push(ids.slice(index, index + ID_CHUNK));
  const results = await Promise.all(groups.map((group) => withTimeout(query(group), queryTimeoutMs, timeoutMessage)));
  const failed = results.find((result) => result.error);
  if (failed) throw wrapError(failed.error);
  return results.flatMap((result) => result.data || []);
}

// --- Client-calling functions ---

export async function readSharedWorkouts(progressaUserId, options = {}) {
  if (!isProgressaLinked(progressaUserId)) return null;
  const client = getClient();
  if (!client) {
    throw new Error('Shared database is not configured (SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY missing)');
  }
  return readSharedWorkoutsWithClient(client, progressaUserId, options);
}

export async function readSharedWorkoutsWithClient(
  client,
  progressaUserId,
  { from, to, limit, workoutId, linkedOnly = true } = {},
) {
  const clampedLimit = clampNumber(Number(limit) || 50, 1, 200);
  let workoutQuery = client
    .from('workouts')
    .select('id, user_id, title, created_at, start_time, end_time, source, location, apple_health_workout_id, strava_activity_id')
    .eq('user_id', progressaUserId)
    // Quantivita's own Health/Strava workouts share this table since the hard link
    // (quantivita_workout_id set); only Progressa's workouts belong in this list.
    .is('quantivita_workout_id', null)
    .order('created_at', { ascending: false })
    .limit(clampedLimit);
  if (workoutId) workoutQuery = workoutQuery.eq('id', workoutId);
  if (from) workoutQuery = workoutQuery.gte('created_at', from);
  if (to) workoutQuery = workoutQuery.lte('created_at', to);

  const { data: workouts, error: workoutError } = await withTimeout(
    workoutQuery,
    queryTimeoutMs,
    'Supabase workout query timed out',
  );
  if (workoutError) throw wrapError(workoutError);
  if (!workouts?.length) return [];

  const workoutIds = workouts.map((w) => String(w.id));
  const metadataRows = await readByIds(
    workoutIds,
    (ids) => client
      .from('workout_health_metadata')
      .select(
        'workout_id, activity_type, health_start, health_end, duration_secs, calories, distance_m, avg_heart_rate, max_heart_rate',
      )
      .in('workout_id', ids),
    'Supabase workout health-link query timed out',
  );

  const healthLinks = new Map(metadataRows.map((row) => [String(row.workout_id), row]));
  const selectedWorkouts = selectLinkedWorkouts(workouts, healthLinks, linkedOnly);
  if (!selectedWorkouts.length) return [];
  const selectedWorkoutIds = selectedWorkouts.map((w) => String(w.id));

  // Each workout is in one group, so its sets stay in the order they were logged.
  const setRows = await readByIds(
    selectedWorkoutIds,
    (ids) => client
      .from('sets')
      .select(
        `id, user_id, workout_id, exercise_id, weight_kg, base_weight_kg, added_weight_kg, reps, rir, side, is_warmup, created_at, exercises:exercise_id ( id, name, weight_type, default_muscles ), workouts:workout_id ( id, title, created_at, apple_health_workout_id, strava_activity_id )`,
      )
      .eq('user_id', progressaUserId)
      .in('workout_id', ids)
      .order('created_at', { ascending: true }),
    'Supabase set query timed out',
  );

  return normalizeProgressaWorkouts(buildNormalizeInputRows(setRows, selectedWorkouts, healthLinks));
}

// Same answer as progressa-quantivita-api's `?metric=progress-index`: Progressa's own
// `progress_index` function, which only the service role may execute.
export async function readSharedProgressIndex(progressaUserId, options = {}) {
  if (!isProgressaLinked(progressaUserId)) return null;
  const client = getClient();
  if (!client) {
    throw new Error('Shared database is not configured (SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY missing)');
  }
  return readSharedProgressIndexWithClient(client, progressaUserId, options);
}

export async function readSharedProgressIndexWithClient(client, progressaUserId, { from, to } = {}) {
  const day = (value) => (value == null || value === '' ? null : String(value));
  const [fromDay, toDay] = [day(from), day(to)];
  if ([fromDay, toDay].some((value) => value != null && !/^\d{4}-\d{2}-\d{2}$/.test(value)) || (fromDay && toDay && fromDay > toDay)) {
    throw Object.assign(new Error('Invalid date range'), { status: 400 });
  }
  const { data, error } = await withTimeout(
    client.rpc('progress_index', { p_user_id: progressaUserId, p_from: fromDay, p_to: toDay }),
    queryTimeoutMs,
    'Supabase Progress Index query timed out',
  );
  if (error) throw wrapError(error);
  if (!Array.isArray(data?.loggedDates) || !Array.isArray(data?.exercises)) {
    throw new Error('Progress Index has an unexpected shape');
  }
  return data;
}

// Body measurements the user logged in Progressa (weight, body fat, circumferences).
export async function readSharedMeasurements(progressaUserId) {
  if (!isProgressaLinked(progressaUserId)) return null;
  const client = getClient();
  if (!client) return null;
  return readSharedMeasurementsWithClient(client, progressaUserId);
}

export async function readSharedMeasurementsWithClient(client, progressaUserId) {
  const { data, error } = await withTimeout(
    client.from('measurements').select('id, measured_at, type, value, note')
      .eq('user_id', progressaUserId).order('measured_at', { ascending: true }).limit(5000),
    queryTimeoutMs,
    'Supabase measurements query timed out',
  );
  if (error) throw wrapError(error);
  return data || [];
}

export async function writeHealthOriginatedWorkout(accountId, progressaUserId, workout) {
  if (!isProgressaLinked(progressaUserId)) return null;
  const client = getClient();
  if (!client) {
    throw new Error('Shared database is not configured (SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY missing)');
  }
  return writeHealthOriginatedWorkoutWithClient(client, accountId, progressaUserId, workout);
}

// Idempotent on (user_id, quantivita_workout_id) since the hard-link schema (20261220), looked up explicitly rather
// than via upsert(onConflict: ...): that pair is a PARTIAL unique index (nullable
// quantivita_workout_id), and plain ON CONFLICT targets need a non-partial index unless the
// conflict clause repeats the partial predicate, which the supabase-js upsert() builder
// doesn't expose. An explicit select-then-insert-or-update avoids relying on that.
export async function writeHealthOriginatedWorkoutWithClient(client, accountId, progressaUserId, workout) {
  const workoutRow = buildWorkoutUpsertRow(progressaUserId, accountId, workout);

  const { data: existing, error: lookupError } = await withTimeout(
    client
      .from('workouts')
      .select('id')
      .eq('user_id', progressaUserId)
      .eq('quantivita_workout_id', workoutRow.quantivita_workout_id)
      .maybeSingle(),
    queryTimeoutMs,
    'Supabase workout lookup timed out',
  );
  if (lookupError) throw wrapError(lookupError);

  let workoutId = existing?.id;
  if (workoutId) {
    const { error: updateError } = await withTimeout(
      client.from('workouts').update(workoutRow).eq('id', workoutId),
      queryTimeoutMs,
      'Supabase workout update timed out',
    );
    if (updateError) throw wrapError(updateError);
  } else {
    const { data: inserted, error: insertError } = await withTimeout(
      client.from('workouts').insert(workoutRow).select('id').single(),
      queryTimeoutMs,
      'Supabase workout insert timed out',
    );
    if (insertError) throw wrapError(insertError);
    workoutId = inserted.id;
  }

  if (workout.startTime) {
    const metadataRow = buildHealthMetadataRow(workoutId, workout);
    const { error: metadataError } = await withTimeout(
      client.from('workout_health_metadata').upsert(metadataRow, { onConflict: 'workout_id' }),
      queryTimeoutMs,
      'Supabase workout health-metadata upsert timed out',
    );
    if (metadataError) throw wrapError(metadataError);
  }

  return { workoutId };
}

// Called from the existing POST .../integrations/progressa/connect and .../exchange
// handlers (via saveProgressaConnection in server.js) the moment an account links. Walks
// that account's already-loaded JSON workouts for non-Progressa-sourced entries and writes
// them to the shared tables, idempotently, WITHOUT deleting them from the JSON file — same
// "don't delete until separately approved" posture as the Phase 4 migration script.
export async function backfillOnLink(accountId, progressaUserId, jsonWorkouts) {
  if (!isProgressaLinked(progressaUserId)) return { migrated: 0, skipped: 0 };
  const client = getClient();
  if (!client) {
    throw new Error('Shared database is not configured (SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY missing)');
  }

  let migrated = 0;
  let skipped = 0;
  for (const workout of jsonWorkouts || []) {
    if (shouldSkipWorkout(workout)) {
      skipped += 1;
      continue;
    }
    await writeHealthOriginatedWorkoutWithClient(client, accountId, progressaUserId, workout);
    migrated += 1;
  }
  return { migrated, skipped };
}

// --- Phase 9: provider integration tokens (§2.7's quantivita_integrations table) ---
// Mirrors the per-account strava/progressa JSON token blocks server.js already writes
// (encrypted at the application layer with encryptSecret() before reaching this module —
// never pass a plaintext token here, same posture §2.7 calls for). One row per
// (quantivita_account_id, provider), a real composite primary key (not partial, unlike
// workouts' idempotency index in Phase 5), so upsert(onConflict) works directly here.

// Keyed on the shared user since the hard-link schema (20261220).
export function buildIntegrationUpsertRow(userId, provider, tokens = {}) {
  const expiresAtSeconds = Number(tokens.expiresAt);
  return {
    user_id: userId,
    provider,
    access_token_encrypted: tokens.accessToken || null,
    refresh_token_encrypted: tokens.refreshToken || null,
    expires_at: Number.isFinite(expiresAtSeconds) && expiresAtSeconds > 0 ? new Date(expiresAtSeconds * 1000).toISOString() : null,
    metadata: tokens.metadata || {},
  };
}

export async function writeIntegrationTokens(accountId, progressaUserId, provider, tokens) {
  if (!isProgressaLinked(progressaUserId)) return null;
  const client = getClient();
  if (!client) {
    throw new Error('Shared database is not configured (SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY missing)');
  }
  return writeIntegrationTokensWithClient(client, progressaUserId, provider, tokens);
}

export async function writeIntegrationTokensWithClient(client, userId, provider, tokens) {
  const row = buildIntegrationUpsertRow(userId, provider, tokens);
  const { error } = await withTimeout(
    client.from('quantivita_integrations').upsert(row, { onConflict: 'user_id,provider' }),
    queryTimeoutMs,
    'Supabase integration upsert timed out',
  );
  if (error) throw wrapError(error);
  return { userId, provider };
}

export async function deleteIntegrationTokens(accountId, progressaUserId, provider) {
  if (!isProgressaLinked(progressaUserId)) return null;
  const client = getClient();
  if (!client) {
    throw new Error('Shared database is not configured (SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY missing)');
  }
  return deleteIntegrationTokensWithClient(client, progressaUserId, provider);
}

export async function deleteIntegrationTokensWithClient(client, userId, provider) {
  const { error } = await withTimeout(
    client.from('quantivita_integrations').delete().eq('user_id', userId).eq('provider', provider),
    queryTimeoutMs,
    'Supabase integration delete timed out',
  );
  if (error) throw wrapError(error);
  return { userId, provider };
}

// --- Training-tab write parity (§2.10) ---
// Unlike everything above, these write directly to Progressa's PRE-EXISTING, live
// workouts/exercises/sets tables as genuine Progressa data (user_id = progressaUserId) —
// not a Quantivita-originated mirror. They replicate ProgressaNative's own Supabase REST
// calls in ProgressaNative/Services/ProgressaClient.swift column-for-column (createWorkout,
// fetchExercises, createCustomExercise, addExercise, addSet, updateSet, deleteSet,
// deleteWorkout around lines 266-480) so a workout logged from Quantivita's Training tab is
// indistinguishable from one logged natively in Progressa, on the same rows.
//
// These tables predate Phase 5 and have no quantivita_account_id/quantivita_workout_id
// columns, so there is no "linked row" to look up first — every write is scoped directly by
// user_id = progressaUserId. workout_exercise_blocks and sets carry no RLS here (service-role
// key bypasses it per this file's header comment), so ownership of the parent workout is
// checked explicitly before any block/set write, mirroring what Postgres RLS would enforce
// for a native Progressa client.

async function assertProgressaWorkoutOwnership(client, workoutId, progressaUserId) {
  const { data, error } = await withTimeout(
    client.from('workouts').select('id').eq('id', workoutId).eq('user_id', progressaUserId).maybeSingle(),
    queryTimeoutMs,
    'Supabase workout ownership check timed out',
  );
  if (error) throw wrapError(error);
  if (!data) {
    const notFound = new Error('Workout not found for this Progressa account');
    notFound.status = 404;
    throw notFound;
  }
}

export function buildProgressaWorkoutRow(progressaUserId, { title, startTime } = {}) {
  const createdAt = startTime || new Date().toISOString();
  return {
    user_id: progressaUserId,
    start_time: createdAt,
    created_at: createdAt,
    title: (title || '').trim() || 'Workout',
  };
}

export async function createProgressaWorkout(progressaUserId, input) {
  if (!isProgressaLinked(progressaUserId)) return null;
  return createProgressaWorkoutWithClient(requireClient(), progressaUserId, input);
}

export async function createProgressaWorkoutWithClient(client, progressaUserId, input) {
  const row = buildProgressaWorkoutRow(progressaUserId, input);
  const { data, error } = await withTimeout(
    client.from('workouts').insert(row).select('id, user_id, title, start_time, created_at').single(),
    queryTimeoutMs,
    'Supabase workout insert timed out',
  );
  if (error) {
    // workouts_one_active_per_user (a unique index on user_id where start_time is set and
    // end_time is null) rejects a second active row for the same user. Finishing a workout
    // was never wired to set end_time anywhere until finishProgressaWorkout below, so this
    // was hit by anyone's very next workout, not just stale test data — surface which
    // workout is still open instead of a bare 500, so the client can show something
    // actionable (or let the user delete/finish it) rather than a raw constraint message.
    if (error.code === '23505' && /workouts_one_active_per_user/.test(error.message || '')) {
      throw await buildActiveWorkoutConflictError(client, progressaUserId);
    }
    throw wrapError(error);
  }
  return data;
}

async function buildActiveWorkoutConflictError(client, progressaUserId) {
  const { data } = await withTimeout(
    client
      .from('workouts')
      .select('id, title, start_time')
      .eq('user_id', progressaUserId)
      .not('start_time', 'is', null)
      .is('end_time', null)
      .limit(1)
      .maybeSingle(),
    queryTimeoutMs,
    'Supabase active workout lookup timed out',
  );
  const conflict = new Error(
    data?.title
      ? `You already have an active workout ("${data.title}") — finish or delete it before starting a new one.`
      : 'You already have an active workout — finish or delete it before starting a new one.',
  );
  conflict.status = 409;
  conflict.code = 'active_workout_exists';
  if (data) conflict.activeWorkout = data;
  return conflict;
}

// Sets end_time so workouts_one_active_per_user stops blocking the next Start — nothing
// else in this file ever did. Call this whenever a workout actually finishes (not when it's
// merely abandoned; deleteProgressaWorkout is the right call for that instead).
export async function finishProgressaWorkout(progressaUserId, workoutId, options) {
  if (!isProgressaLinked(progressaUserId)) return null;
  return finishProgressaWorkoutWithClient(requireClient(), progressaUserId, workoutId, options);
}

export async function finishProgressaWorkoutWithClient(client, progressaUserId, workoutId, { endTime } = {}) {
  await assertProgressaWorkoutOwnership(client, workoutId, progressaUserId);
  const { data, error } = await withTimeout(
    client
      .from('workouts')
      .update({ end_time: endTime || new Date().toISOString() })
      .eq('id', workoutId)
      .eq('user_id', progressaUserId)
      .select('id, user_id, title, start_time, end_time, created_at')
      .single(),
    queryTimeoutMs,
    'Supabase workout finish timed out',
  );
  if (error) throw wrapError(error);
  return data;
}

// Manual link between a training workout logged here and a Health workout the user recorded
// themselves (e.g. the Workout app on their watch, with "Record with Apple Watch" off). Writes
// the same workout_health_metadata row Progressa writes for its own linked workouts, using the
// Health workout's exact start/end so ProgressaWorkoutLinker can attach it in the app.
export function buildManualHealthLinkRow(workoutId, health = {}) {
  const start = Date.parse(health.startTime);
  const end = Date.parse(health.endTime);
  if (!Number.isFinite(start) || !Number.isFinite(end) || end < start) {
    const invalid = new Error('A Health workout start and end time are required');
    invalid.status = 400;
    throw invalid;
  }
  const number = (value) => (value == null || value === '' || !Number.isFinite(Number(value)) ? null : Number(value));
  return buildHealthMetadataRow(workoutId, {
    typeCode: health.typeCode,
    startTime: new Date(start).toISOString(),
    endTime: new Date(end).toISOString(),
    durationMinutes: number(health.durationMinutes) ?? (end - start) / 60_000,
    energyKcal: number(health.energyKcal),
    distanceMeters: number(health.distanceMeters),
    averageHeartRate: number(health.averageHeartRate),
    maxHeartRate: number(health.maxHeartRate),
  });
}

export async function linkProgressaWorkoutHealth(progressaUserId, workoutId, health) {
  if (!isProgressaLinked(progressaUserId)) return null;
  return linkProgressaWorkoutHealthWithClient(requireClient(), progressaUserId, workoutId, health);
}

export async function linkProgressaWorkoutHealthWithClient(client, progressaUserId, workoutId, health) {
  const row = buildManualHealthLinkRow(workoutId, health);
  await assertProgressaWorkoutOwnership(client, workoutId, progressaUserId);
  const { error } = await withTimeout(
    client.from('workout_health_metadata').upsert(row, { onConflict: 'workout_id' }),
    queryTimeoutMs,
    'Supabase workout health-link upsert timed out',
  );
  if (error) throw wrapError(error);
  return row;
}

export async function unlinkProgressaWorkoutHealth(progressaUserId, workoutId) {
  if (!isProgressaLinked(progressaUserId)) return null;
  return unlinkProgressaWorkoutHealthWithClient(requireClient(), progressaUserId, workoutId);
}

export async function unlinkProgressaWorkoutHealthWithClient(client, progressaUserId, workoutId) {
  await assertProgressaWorkoutOwnership(client, workoutId, progressaUserId);
  const { error } = await withTimeout(
    client.from('workout_health_metadata').delete().eq('workout_id', workoutId),
    queryTimeoutMs,
    'Supabase workout health-link delete timed out',
  );
  if (error) throw wrapError(error);
  return { ok: true };
}

export async function deleteProgressaWorkout(progressaUserId, workoutId) {
  if (!isProgressaLinked(progressaUserId)) return null;
  return deleteProgressaWorkoutWithClient(requireClient(), progressaUserId, workoutId);
}

export async function deleteProgressaWorkoutWithClient(client, progressaUserId, workoutId) {
  const { error } = await withTimeout(
    client.from('workouts').delete().eq('id', workoutId).eq('user_id', progressaUserId),
    queryTimeoutMs,
    'Supabase workout delete timed out',
  );
  if (error) throw wrapError(error);
  return { workoutId };
}

// Mirrors ProgressaClient.fetchExercises's filters exactly (built-in exercises plus this
// user's own custom ones, via the exercises_visible_for_me view).
export async function searchProgressaExercises(progressaUserId, query) {
  if (!isProgressaLinked(progressaUserId)) return null;
  return searchProgressaExercisesWithClient(requireClient(), progressaUserId, query);
}

export async function searchProgressaExercisesWithClient(client, progressaUserId, query) {
  let builder = client
    .from('exercises_visible_for_me')
    .select('id,name,is_builtin,primary_muscle_name,weight_type')
    .eq('is_active', true)
    .or(`user_id.is.null,user_id.eq.${progressaUserId}`)
    .order('is_builtin', { ascending: false })
    .order('name', { ascending: true })
    .limit(240);
  const trimmed = (query || '').trim();
  if (trimmed) builder = builder.ilike('name', `%${trimmed}%`);
  const { data, error } = await withTimeout(builder, queryTimeoutMs, 'Supabase exercise search timed out');
  if (error) throw wrapError(error);
  return data || [];
}

export function buildProgressaCustomExerciseRow(progressaUserId, { name, weightType }) {
  return {
    name: (name || '').trim(),
    user_id: progressaUserId,
    is_builtin: false,
    is_active: true,
    weight_type: weightType || 'standard',
  };
}

export async function createProgressaCustomExercise(progressaUserId, input) {
  if (!isProgressaLinked(progressaUserId)) return null;
  return createProgressaCustomExerciseWithClient(requireClient(), progressaUserId, input);
}

export async function createProgressaCustomExerciseWithClient(client, progressaUserId, input) {
  const row = buildProgressaCustomExerciseRow(progressaUserId, input);
  if (!row.name) {
    const invalid = new Error('Exercise name is required');
    invalid.status = 400;
    throw invalid;
  }
  const { data, error } = await withTimeout(
    client.from('exercises').insert(row).select('id,name,is_builtin,weight_type').single(),
    queryTimeoutMs,
    'Supabase custom exercise insert timed out',
  );
  if (error) throw wrapError(error);
  return data;
}

export function buildProgressaSetRow(progressaUserId, { workoutId, exerciseId, exerciseBlockId, set }) {
  return {
    user_id: progressaUserId,
    workout_id: workoutId,
    exercise_id: exerciseId,
    exercise_block_id: exerciseBlockId,
    base_weight_kg: null,
    weight_kg: set?.weightKg ?? null,
    reps: set?.reps ?? null,
    rir: set?.rir ?? null,
    side: set?.side || null,
    is_warmup: Boolean(set?.isWarmup),
  };
}

// Adds one exercise (a new workout_exercise_blocks row) to an existing workout, then its
// initial sets — mirrors ProgressaClient.addExercise's block-then-sets sequence, including
// rolling the block back if any set write fails partway through.
export async function addProgressaExercise(progressaUserId, input) {
  if (!isProgressaLinked(progressaUserId)) return null;
  return addProgressaExerciseWithClient(requireClient(), progressaUserId, input);
}

export async function addProgressaExerciseWithClient(client, progressaUserId, { workoutId, exerciseId, sortOrder, sets }) {
  await assertProgressaWorkoutOwnership(client, workoutId, progressaUserId);
  // The app counts the exercises it knows about, and after resuming a workout on another
  // device that is none: never hand out a position an existing exercise already has.
  const { data: last, error: lastError } = await withTimeout(
    client
      .from('workout_exercise_blocks')
      .select('sort_order')
      .eq('workout_id', workoutId)
      .order('sort_order', { ascending: false })
      .limit(1)
      .maybeSingle(),
    queryTimeoutMs,
    'Supabase exercise block lookup timed out',
  );
  if (lastError) throw wrapError(lastError);
  sortOrder = Math.max(Number(sortOrder) || 0, last ? Number(last.sort_order) + 1 : 0);
  const { data: block, error: blockError } = await withTimeout(
    client
      .from('workout_exercise_blocks')
      .insert({ workout_id: workoutId, exercise_id: exerciseId, sort_order: sortOrder })
      .select('id, workout_id, exercise_id, sort_order')
      .single(),
    queryTimeoutMs,
    'Supabase exercise block insert timed out',
  );
  if (blockError) throw wrapError(blockError);

  try {
    const { error: orderError } = await withTimeout(
      client
        .from('workout_exercise_block_order')
        .upsert(
          { workout_id: workoutId, exercise_block_id: block.id, sort_order: sortOrder },
          { onConflict: 'workout_id,exercise_block_id' },
        ),
      queryTimeoutMs,
      'Supabase exercise block order upsert timed out',
    );
    if (orderError) throw wrapError(orderError);

    const savedSets = [];
    for (const set of sets || []) {
      savedSets.push(
        await addProgressaSetWithClient(client, progressaUserId, {
          workoutId,
          exerciseId,
          exerciseBlockId: block.id,
          set,
        }),
      );
    }
    return { block, sets: savedSets };
  } catch (error) {
    await client.from('workout_exercise_blocks').delete().eq('id', block.id);
    throw error;
  }
}

export async function addProgressaSet(progressaUserId, input) {
  if (!isProgressaLinked(progressaUserId)) return null;
  return addProgressaSetWithClient(requireClient(), progressaUserId, input);
}

export async function addProgressaSetWithClient(client, progressaUserId, input) {
  const row = buildProgressaSetRow(progressaUserId, input);
  const { data, error } = await withTimeout(
    client
      .from('sets')
      .insert(row)
      .select('id,base_weight_kg,weight_kg,reps,rir,side,is_warmup,created_at')
      .single(),
    queryTimeoutMs,
    'Supabase set insert timed out',
  );
  if (error) throw wrapError(error);
  return data;
}

export async function updateProgressaSet(progressaUserId, setId, set) {
  if (!isProgressaLinked(progressaUserId)) return null;
  return updateProgressaSetWithClient(requireClient(), progressaUserId, setId, set);
}

export async function updateProgressaSetWithClient(client, progressaUserId, setId, set) {
  const { data, error } = await withTimeout(
    client
      .from('sets')
      .update({
        weight_kg: set?.weightKg ?? null,
        reps: set?.reps ?? null,
        rir: set?.rir ?? null,
        side: set?.side || null,
        is_warmup: Boolean(set?.isWarmup),
      })
      .eq('id', setId)
      .eq('user_id', progressaUserId)
      .select('id,base_weight_kg,weight_kg,reps,rir,side,is_warmup,created_at')
      .single(),
    queryTimeoutMs,
    'Supabase set update timed out',
  );
  if (error) throw wrapError(error);
  return data;
}

export async function deleteProgressaSet(progressaUserId, setId) {
  if (!isProgressaLinked(progressaUserId)) return null;
  return deleteProgressaSetWithClient(requireClient(), progressaUserId, setId);
}

export async function deleteProgressaSetWithClient(client, progressaUserId, setId) {
  const { error } = await withTimeout(
    client.from('sets').delete().eq('id', setId).eq('user_id', progressaUserId),
    queryTimeoutMs,
    'Supabase set delete timed out',
  );
  if (error) throw wrapError(error);
  return { setId };
}

// dec11 handoff part 2 ("workout bewerken"): editing an already-saved workout needs to
// rename it, move its start/end time, drop or reorder an exercise, or swap one exercise for
// another — none of which existed before (only create/finish/add-exercise/add-or-edit-set
// did).
// The aggregated read above (readSharedWorkoutsWithClient) groups sets by exercise_id only
// and never selects a set's own id or its exercise_block_id — fine for showing stats, but
// editing needs the real row ids (which set, which exercise block) that aggregation throws
// away. This is a separate, purpose-built read for the edit screen only; it doesn't touch
// the existing aggregated path other screens rely on.
export async function readProgressaWorkoutDetail(progressaUserId, workoutId) {
  if (!isProgressaLinked(progressaUserId)) return null;
  return readProgressaWorkoutDetailWithClient(requireClient(), progressaUserId, workoutId);
}

export async function readProgressaWorkoutDetailWithClient(client, progressaUserId, workoutId) {
  const { data: workout, error: workoutError } = await withTimeout(
    client.from('workouts').select('id, title, start_time, end_time').eq('id', workoutId).eq('user_id', progressaUserId).maybeSingle(),
    queryTimeoutMs,
    'Supabase workout detail query timed out',
  );
  if (workoutError) throw wrapError(workoutError);
  if (!workout) {
    const notFound = new Error('Workout not found for this Progressa account');
    notFound.status = 404;
    throw notFound;
  }

  const { data: blocks, error: blocksError } = await withTimeout(
    client
      .from('workout_exercise_blocks')
      .select('id, exercise_id, sort_order, exercises:exercise_id ( id, name, weight_type )')
      .eq('workout_id', workoutId)
      .order('sort_order', { ascending: true }),
    queryTimeoutMs,
    'Supabase exercise-block detail query timed out',
  );
  if (blocksError) throw wrapError(blocksError);

  const { data: sets, error: setsError } = await withTimeout(
    client
      .from('sets')
      .select('id, exercise_block_id, weight_kg, base_weight_kg, reps, rir, side, is_warmup, created_at')
      .eq('workout_id', workoutId)
      .eq('user_id', progressaUserId)
      .order('created_at', { ascending: true }),
    queryTimeoutMs,
    'Supabase set detail query timed out',
  );
  if (setsError) throw wrapError(setsError);

  const setsByBlock = new Map();
  for (const set of sets || []) {
    const list = setsByBlock.get(set.exercise_block_id) || [];
    list.push(set);
    setsByBlock.set(set.exercise_block_id, list);
  }
  const exercises = (blocks || []).map((block) => ({
    blockId: block.id,
    exerciseId: block.exercise_id,
    exerciseName: block.exercises?.name || 'Exercise',
    sortOrder: block.sort_order,
    sets: (setsByBlock.get(block.id) || []).map((set) => ({
      id: set.id,
      weightKg: set.weight_kg,
      baseWeightKg: set.base_weight_kg,
      reps: set.reps,
      rir: set.rir,
      side: set.side,
      isWarmup: Boolean(set.is_warmup),
    })),
  }));
  return {
    workout: { id: workout.id, title: workout.title, startTime: workout.start_time, endTime: workout.end_time },
    exercises,
  };
}

export async function updateProgressaWorkout(progressaUserId, workoutId, fields) {
  if (!isProgressaLinked(progressaUserId)) return null;
  return updateProgressaWorkoutWithClient(requireClient(), progressaUserId, workoutId, fields);
}

export async function updateProgressaWorkoutWithClient(client, progressaUserId, workoutId, { title, startTime, endTime } = {}) {
  await assertProgressaWorkoutOwnership(client, workoutId, progressaUserId);
  const update = {};
  if (title !== undefined) update.title = (title || '').trim() || 'Workout';
  if (startTime !== undefined) update.start_time = startTime;
  if (endTime !== undefined) update.end_time = endTime;
  const { data, error } = await withTimeout(
    client
      .from('workouts')
      .update(update)
      .eq('id', workoutId)
      .eq('user_id', progressaUserId)
      .select('id, user_id, title, start_time, end_time, created_at')
      .single(),
    queryTimeoutMs,
    'Supabase workout update timed out',
  );
  if (error) throw wrapError(error);
  return data;
}

export async function deleteProgressaExerciseBlock(progressaUserId, workoutId, blockId) {
  if (!isProgressaLinked(progressaUserId)) return null;
  return deleteProgressaExerciseBlockWithClient(requireClient(), progressaUserId, workoutId, blockId);
}

// Deletes the block's own sets first rather than relying on an ON DELETE CASCADE that may
// or may not be configured on this table — explicit cleanup is correct either way.
export async function deleteProgressaExerciseBlockWithClient(client, progressaUserId, workoutId, blockId) {
  await assertProgressaWorkoutOwnership(client, workoutId, progressaUserId);
  const { error: setsError } = await withTimeout(
    client.from('sets').delete().eq('exercise_block_id', blockId).eq('workout_id', workoutId).eq('user_id', progressaUserId),
    queryTimeoutMs,
    'Supabase exercise-block sets delete timed out',
  );
  if (setsError) throw wrapError(setsError);
  const { error: orderError } = await withTimeout(
    client.from('workout_exercise_block_order').delete().eq('workout_id', workoutId).eq('exercise_block_id', blockId),
    queryTimeoutMs,
    'Supabase exercise-block order delete timed out',
  );
  if (orderError) throw wrapError(orderError);
  const { error: blockError } = await withTimeout(
    client.from('workout_exercise_blocks').delete().eq('id', blockId).eq('workout_id', workoutId),
    queryTimeoutMs,
    'Supabase exercise-block delete timed out',
  );
  if (blockError) throw wrapError(blockError);
  return { blockId };
}

export async function reorderProgressaExerciseBlocks(progressaUserId, workoutId, blockIds) {
  if (!isProgressaLinked(progressaUserId)) return null;
  return reorderProgressaExerciseBlocksWithClient(requireClient(), progressaUserId, workoutId, blockIds);
}

// Mirrors addProgressaExerciseWithClient's dual write (the block's own sort_order plus the
// separate workout_exercise_block_order table) so both stay consistent after a drag-reorder.
export async function reorderProgressaExerciseBlocksWithClient(client, progressaUserId, workoutId, blockIds) {
  await assertProgressaWorkoutOwnership(client, workoutId, progressaUserId);
  for (const [index, blockId] of (blockIds || []).entries()) {
    const { error: blockError } = await withTimeout(
      client.from('workout_exercise_blocks').update({ sort_order: index }).eq('id', blockId).eq('workout_id', workoutId),
      queryTimeoutMs,
      'Supabase exercise-block reorder timed out',
    );
    if (blockError) throw wrapError(blockError);
    const { error: orderError } = await withTimeout(
      client
        .from('workout_exercise_block_order')
        .upsert({ workout_id: workoutId, exercise_block_id: blockId, sort_order: index }, { onConflict: 'workout_id,exercise_block_id' }),
      queryTimeoutMs,
      'Supabase exercise-block order upsert timed out',
    );
    if (orderError) throw wrapError(orderError);
  }
  return { workoutId, blockIds: blockIds || [] };
}

export async function replaceProgressaExercise(progressaUserId, workoutId, blockId, exerciseId) {
  if (!isProgressaLinked(progressaUserId)) return null;
  return replaceProgressaExerciseWithClient(requireClient(), progressaUserId, workoutId, blockId, exerciseId);
}

export async function replaceProgressaExerciseWithClient(client, progressaUserId, workoutId, blockId, exerciseId) {
  await assertProgressaWorkoutOwnership(client, workoutId, progressaUserId);
  const { data: block, error: blockError } = await withTimeout(
    client
      .from('workout_exercise_blocks')
      .update({ exercise_id: exerciseId })
      .eq('id', blockId)
      .eq('workout_id', workoutId)
      .select('id, workout_id, exercise_id, sort_order')
      .single(),
    queryTimeoutMs,
    'Supabase exercise-block replace timed out',
  );
  if (blockError) throw wrapError(blockError);
  // sets.exercise_id is stored redundantly alongside exercise_block_id (see
  // buildProgressaSetRow) — keep both in sync so anything that reads sets.exercise_id
  // directly doesn't still show the exercise that was replaced.
  const { error: setsError } = await withTimeout(
    client.from('sets').update({ exercise_id: exerciseId }).eq('exercise_block_id', blockId).eq('workout_id', workoutId),
    queryTimeoutMs,
    'Supabase exercise-block sets exercise update timed out',
  );
  if (setsError) throw wrapError(setsError);
  return block;
}

function requireClient() {
  const client = getClient();
  if (!client) {
    throw new Error('Shared database is not configured (SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY missing)');
  }
  return client;
}

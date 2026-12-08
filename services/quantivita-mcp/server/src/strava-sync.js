import crypto from 'node:crypto';
import { readFileSync } from 'node:fs';
import { mkdir, readFile, writeFile, rename } from 'node:fs/promises';
import path from 'node:path';

// Published identifiers: https://developers.strava.com/docs/uploads/ (2026-12-05).
const exercises = new Set(JSON.parse(readFileSync(new URL('./strava-exercises.json', import.meta.url))));
const aliases = {
  BENCH_PRESS: 'BENCH_PRESS_GENERIC', SQUAT: 'SQUAT_GENERIC', DEADLIFT: 'DEADLIFT_GENERIC',
  BICEP_CURL: 'CURL_GENERIC', BICEPS_CURL: 'CURL_GENERIC', HAMMER_CURL: 'DUMBBELL_HAMMER_CURL',
  PULL_UP: 'PULL_UP_GENERIC', PULL_UPS: 'PULL_UP_GENERIC', PUSH_UP: 'PUSH_UP_GENERIC', PUSH_UPS: 'PUSH_UP_GENERIC',
  PLANK: 'PLANK_GENERIC', SIT_UP: 'SIT_UP_GENERIC', LATERAL_RAISE: 'LATERAL_RAISE_GENERIC',
  SHOULDER_PRESS: 'SHOULDER_PRESS_GENERIC', CALF_RAISE: 'CALF_RAISE_GENERIC', LEG_CURL: 'LEG_CURL_GENERIC',
  LEG_EXTENSION: 'MACHINE_LEG_EXTENSION', SEATED_LEG_CURL: 'MACHINE_LEG_CURL_SEATED',
  TRICEP_PUSHDOWN: 'TRICEPS_PRESSDOWN', TRICEPS_PUSHDOWN: 'TRICEPS_PRESSDOWN',
  LAT_PULL_DOWN: 'LAT_PULLDOWN', ROMANIAN_DEADLIFT: 'ROMANIAN_DEADLIFTS',
};
export function normalizeExerciseKey(name) {
  return String(name || '').normalize('NFKD').replace(/[\u0300-\u036f]/g, '').toUpperCase().replace(/[^A-Z0-9]+/g, '_').replace(/^_|_$/g, '');
}
export function exerciseType(name, overrides = {}) {
  const key = normalizeExerciseKey(name);
  if (overrides[key]) return overrides[key];
  return exercises.has(key) ? key : aliases[key] || null;
}
export function stravaExerciseTypes() { return [...exercises].sort(); }
export class UnmappedExerciseError extends Error {
  constructor(names) {
    super(`Strava has no exercise mapping for ${names.map(n => `\u201c${n}\u201d`).join(', ')}. Choose a matching Strava exercise for each, then retry; no sets were uploaded.`);
    this.unmapped = names;
  }
}
const finite = value => value != null && Number.isFinite(Number(value)) ? Number(value) : null;
export function workoutBounds(w) {
  const start = Date.parse(w.startTime);
  const explicitEnd = Date.parse(w.telemetry?.workoutEndTime || w.workoutEndTime || w.endTime);
  const end = Number.isFinite(explicitEnd) ? explicitEnd : start + Number(w.elapsedDurationMinutes || w.durationMinutes) * 60000;
  return { start, end };
}
export function completedWorkout(w, now = Date.now()) {
  const {start, end} = workoutBounds(w);
  return Boolean(w.id) && Number.isFinite(start) && end > start && end <= now &&
    w.isInProgress !== true && (w.source !== 'progressa' || Boolean(w.endTime));
}
export function strengthJSON(w, utcOffset, overrides = {}, options = {}) {
  if (!Number.isInteger(utcOffset) || Math.abs(utcOffset) > 50400) throw new Error('A valid local UTC offset is required.');
  const {start, end} = workoutBounds(w);
  if (!completedWorkout(w)) throw new Error('Only completed workouts can be uploaded.');
  const includeSets = options.includeExerciseSets !== false;
  const includeHeartRateAndCalories = options.includeHeartRateAndCalories !== false;
  const sets = [];
  const unmapped = [];
  if (includeSets) {
    for (const exercise of w.progressaDetails?.exercises || []) {
      if (!exercise.sets?.length) continue;
      const type = exerciseType(exercise.name, overrides);
      if (!type) { if (!unmapped.includes(exercise.name)) unmapped.push(exercise.name); continue; }
      for (const set of exercise.sets) {
        const reps = finite(set.reps);
        const weight = finite(set.totalWeightKg ?? set.weightKg ?? set.total_weight_kg ?? set.weight_kg);
        if (reps != null && (!Number.isInteger(reps) || reps < 0)) throw new Error(`Invalid repetitions for ${exercise.name}.`);
        if (weight != null && weight < 0) throw new Error(`Invalid weight for ${exercise.name}.`);
        // Progressa's legacy weightKg is already total load, including the base weight.
        // createdAt is a logging time, not the start of a set. Never invent set timing.
        sets.push({exercise_type: type, ...(reps != null ? {repetitions: reps} : {}), ...(weight != null ? {weight} : {})});
      }
    }
    if (unmapped.length) throw new UnmappedExerciseError(unmapped);
    if (!sets.length) throw new Error('No recorded exercise sets are available.');
  }
  const result = {version: '1.0', start_time: new Date(start).toISOString(), utc_offset: utcOffset,
    elapsed_time: Math.round((end - start) / 1000), creator: {name: 'Quantivita'}, sets};
  if (w.durationMinutes > 0) result.active_time = Math.min(result.elapsed_time, Math.round(w.durationMinutes * 60));
  if (includeHeartRateAndCalories) {
    const calories = finite(w.totalEnergyKcal) > 0 ? finite(w.totalEnergyKcal) : finite(w.energyKcal);
    if (w.energyAvailable !== false && calories > 0) result.total_calories = Math.round(calories);
    const samples = new Map();
    for (const sample of w.telemetry?.heartRateSamples || w.heartRateSamples || []) {
      const time = Math.round((Date.parse(sample.time) - start) / 1000);
      if (time >= 0 && time <= result.elapsed_time && finite(sample.bpm) > 0) samples.set(time, Math.round(sample.bpm));
    }
    if (samples.size) {
      const rows = [...samples].sort((a,b) => a[0] - b[0]);
      result.streams = {time: rows.map(r => r[0]), heartrate: rows.map(r => r[1])};
    }
  }
  return result;
}

const STRAVA_VISIBILITIES = new Set(['everyone', 'followers_only', 'only_me']);

/// Volume/top-set summary matching the redesign's Upload screen preview, or the fixed
/// fallback when the user turns "Summary in description" off.
export function uploadDescription(w, options = {}) {
  if (options.includeDescriptionSummary === false) return 'Uploaded by Quantivita.';
  const details = w.progressaDetails;
  const parts = [];
  const duration = w.durationMinutes > 0 ? `${Math.round(w.durationMinutes)} min` : null;
  const setsCount = details?.totalSets > 0 ? `${details.totalSets} sets` : null;
  const volume = details?.totalVolumeKg > 0 ? `${Math.round(details.totalVolumeKg)} kg volume` : null;
  const headline = [duration, setsCount, volume].filter(Boolean).join(' · ');
  if (headline) parts.push(headline);
  let top = null, topExercise = null;
  for (const exercise of details?.exercises || []) {
    for (const set of exercise.sets || []) {
      const weight = finite(set.totalWeightKg ?? set.weightKg) || 0;
      const reps = finite(set.reps) || 0;
      if (weight > 0 && (!top || weight > top.weight)) { top = {weight, reps}; topExercise = exercise.name; }
    }
  }
  if (top && topExercise) parts.push(`Top set: ${topExercise} ${Math.round(top.weight)} kg × ${top.reps}`);
  parts.push('Logged with Quantivita');
  return parts.join('\n');
}

async function applyVisibility(record, visibility, token, fetchWithTimeout, stravaApiBaseUrl) {
  if (!record.activityId || !visibility || record.visibilityApplied) return;
  try {
    await fetchWithTimeout(new URL(`/api/v3/activities/${encodeURIComponent(record.activityId)}`, stravaApiBaseUrl), {
      method: 'PUT',
      headers: {authorization: `Bearer ${token}`, 'content-type': 'application/x-www-form-urlencoded'},
      body: new URLSearchParams({visibility}),
    });
    record.visibilityApplied = true;
  } catch { /* Best-effort; the activity keeps Strava's default visibility. */ }
}

export function stravaSport(w) {
  return ({1:'Run',2:'Walk',3:'Ride',4:'Swim',5:'WeightTraining',6:'HighIntensityIntervalTraining',7:'Yoga',8:'Hike',9:'Elliptical',10:'Rowing',11:'RockClimbing',12:'Pilates',13:'Dance',14:'StairStepper',15:'Tennis',16:'Soccer',17:'Basketball',18:'Workout',19:'Kayaking'})[w.typeCode] || 'Workout';
}
function sourceRows(w) { return [w, ...(w.merge?.sources || []), ...(w.duplicateSources || [])]; }
function fromStrava(w) { return sourceRows(w).some(s => /strava/i.test([s.provider,s.sourceName,s.sourceBundleIdentifier,s.importedVia,s.source].join(' '))); }
function identities(w) {
  return [...new Set([w.id, ...(w.merge?.sourceWorkoutIds || []), ...sourceRows(w).map(s => s.id),
    ...(w.progressaDetails && w.externalWorkoutId ? [`progressa:${w.externalWorkoutId}`] : [])].filter(Boolean))].sort();
}
function externalId(w) { return `quantivita-${crypto.createHash('sha256').update(identities(w).join('\n')).digest('hex')}`; }
function plainError(error) { return String(error || 'Strava upload failed.').replace(/<[^>]*>/g, '').slice(0, 500); }

// Routes use the existing account authentication, token refresh and canonical workout matching.
export function registerStravaSync(app, deps) {
  const { dataDir, safeAccountId, readAccounts, readUserData, validStravaAccessToken, fetchWithTimeout, stravaApiBaseUrl, withMergeLock } = deps;
  const lock = (key, operation) => withMergeLock(`strava:${key}`, operation);
  const ledgerPath = key => path.join(dataDir, `${safeAccountId(key)}.strava-uploads.json`);
  async function readLedger(key) {
    try { return JSON.parse(await readFile(ledgerPath(key), 'utf8')); }
    catch (error) { if (error.code === 'ENOENT') return {}; throw error; }
  }
  async function saveLedger(key, ledger) {
    await mkdir(dataDir, {recursive:true});
    await writeFile(`${ledgerPath(key)}.tmp`, JSON.stringify(ledger));
    await rename(`${ledgerPath(key)}.tmp`, ledgerPath(key));
  }
  async function context(key) {
    const strava = (await readAccounts())[key]?.strava;
    const scopes = String(Array.isArray(strava?.scopes) ? strava.scopes.join(',') : strava?.scopes || '').split(',');
    if (!scopes.includes('activity:write') || !scopes.includes('activity:read_all')) throw Object.assign(new Error('Reconnect Strava and allow reading all activities and uploading, so existing activities can be checked.'), {status:403});
    const token = await validStravaAccessToken(key);
    if (!token || !strava.athleteId) throw Object.assign(new Error('Connect Strava before uploading.'), {status:409});
    const ledger = await readLedger(key);
    const records = ledger[String(strava.athleteId)] ||= {};
    return {token, ledger, records};
  }
  async function remoteJSON(url, token) {
    const response = await fetchWithTimeout(new URL(url, stravaApiBaseUrl), {headers:{authorization:`Bearer ${token}`}});
    const body = await response.json().catch(() => ({}));
    if (!response.ok) throw new Error(response.status === 429 ? 'Strava rate limit reached. Try again later.' : `Strava check failed (${response.status}). Try again later.`);
    return body;
  }
  async function activities(workouts, token) {
    if (!workouts.length) return [];
    const starts = workouts.map(w => workoutBounds(w).start);
    const ends = workouts.map(w => workoutBounds(w).end);
    const after = Math.floor(Math.min(...starts) / 1000) - 86400;
    const before = Math.ceil(Math.max(...ends) / 1000) + 60;
    const result = [];
    for (let page = 1; page <= 100; page++) {
      const rows = await remoteJSON(`/api/v3/athlete/activities?after=${after}&before=${before}&per_page=200&page=${page}`, token);
      if (!Array.isArray(rows)) throw new Error('Strava returned an invalid activity list.');
      result.push(...rows);
      if (rows.length < 200) return result;
    }
    throw new Error('Too many Strava activities to verify safely. No upload was started.');
  }
  async function poll(record, token) {
    if (!record.uploadId || record.state !== 'processing') return;
    const response = await fetchWithTimeout(new URL(`/api/v3/uploads/${encodeURIComponent(record.uploadId)}`, stravaApiBaseUrl), {headers:{authorization:`Bearer ${token}`}});
    if (response.status === 404) return; // Strava can briefly return 404 immediately after acceptance.
    if (!response.ok) throw new Error(`Strava upload status unavailable (${response.status}). Retry the check.`);
    const body = await response.json();
    record.state = body.error ? (/duplicate/i.test(body.error) ? 'blocked' : 'failed') : body.activity_id ? 'ready' : 'processing';
    record.activityId = body.activity_id == null ? null : String(body.activity_id);
    record.error = body.error ? plainError(body.error) : null;
    if (record.state === 'ready') await applyVisibility(record, record.pendingVisibility, token, fetchWithTimeout, stravaApiBaseUrl);
  }
  function reconcile(w, records, remote) {
    const id = externalId(w);
    let record = records[id];
    const ownActivity = remote.find(a => String(a.external_id || '').replace(/\.(json|tcx)$/i, '') === id);
    if (ownActivity) record = records[id] = {...record, state:'ready', activityId:String(ownActivity.id), error:null};
    if (record && ['ready','processing','uncertain'].includes(record.state)) return record;
    if (fromStrava(w)) return {state:'existing'};
    const linked = Object.values(records).find(r => ['ready','processing','uncertain'].includes(r.state) && r.sourceIds?.some(id => identities(w).includes(id)));
    if (linked) return {state: linked.state === 'ready' ? 'existing' : 'blocked', error: 'A source activity already has an upload. Check that upload first.'};
    const {start,end} = workoutBounds(w);
    const overlap = remote.find(a => {
      const otherStart = Date.parse(a.start_date), otherEnd = otherStart + Number(a.elapsed_time || 0) * 1000;
      return Math.abs(otherStart - start) <= 90000 || Math.min(end, otherEnd) - Math.max(start, otherStart) > 60000;
    });
    if (overlap) return {state:'blocked', activityId:String(overlap.id), error:'An overlapping activity is already on Strava. Existing activities cannot receive exercise sets through the public API; nothing was replaced.'};
    return record || {state:'pending'};
  }
  function row(w, record) { return {id:w.id, title:w.progressaWorkoutTitle || w.title || 'Workout', startTime:w.startTime, ...record}; }
  const base = '/api/users/:accountId/integrations/strava';
  app.get(`${base}/queue/:workoutId/workout`, async (req,res) => {
    try {
      const w = (await readUserData(req.params.accountId)).workouts.find(w => w.id === req.params.workoutId);
      if (!w) return res.status(404).json({error:'Workout unavailable.'});
      res.json({...w, telemetry:{heartRateSamples:[],speedSamples:[],workoutEvents:[],kilometerSplits:[], ...(w.telemetry || w)}});
    } catch (error) { res.status(500).json({error:plainError(error.message)}); }
  });
  app.get(`${base}/queue/:workoutId`, async (req,res) => {
    try {
      const key = safeAccountId(req.params.accountId);
      const result = await lock(key, async () => {
        const ctx = await context(key);
        const w = (await readUserData(key)).workouts.find(w => w.id === req.params.workoutId);
        if (!w) throw Object.assign(new Error('Workout unavailable. Refresh the queue.'), {status:404});
        const record = ctx.records[externalId(w)];
        if (record) await poll(record, ctx.token);
        const state = record?.state === 'uncertain'
          ? reconcile(w, ctx.records, await activities([w], ctx.token)) : record || {state:'pending'};
        await saveLedger(key, ctx.ledger);
        return row(w, state);
      });
      res.json(result);
    } catch (error) { res.status(error.status || 502).json({error:plainError(error.message)}); }
  });
  app.get(`${base}/queue`, async (req,res) => {
    try {
      const key = safeAccountId(req.params.accountId);
      const result = await lock(key, async () => {
        const ctx = await context(key);
        const workouts = (await readUserData(key)).workouts.filter(w => completedWorkout(w));
        for (const record of Object.values(ctx.records)) await poll(record, ctx.token);
        const remote = await activities(workouts.filter(w => !fromStrava(w) && ctx.records[externalId(w)]?.state !== 'ready'), ctx.token);
        const items = workouts.map(w => row(w, reconcile(w, ctx.records, remote))).filter(r => !['existing','ready'].includes(r.state));
        await saveLedger(key, ctx.ledger);
        return {items};
      });
      res.json(result);
    } catch (error) { res.status(error.status || 502).json({error:plainError(error.message)}); }
  });
  app.post(`${base}/upload`, async (req,res) => {
    try {
      const key = safeAccountId(req.params.accountId);
      const result = await lock(key, async () => {
        const ctx = await context(key);
        const w = (await readUserData(key)).workouts.find(w => w.id === req.body?.workoutId);
        if (!w || !completedWorkout(w)) throw Object.assign(new Error('Select a completed, synced workout. Update Quantivita if this is an older upload screen.'), {status:400});
        const id = externalId(w);
        if (ctx.records[id]) await poll(ctx.records[id], ctx.token);
        const record = reconcile(w, ctx.records, await activities([w], ctx.token));
        if (['ready','processing','existing','blocked','uncertain'].includes(record.state)) {
          await saveLedger(key, ctx.ledger);
          return row(w, record);
        }
        const strength = Boolean(w.progressaDetails?.exercises?.some(e => e.sets?.length));
        const type = strength ? 'json' : 'tcx';
        const options = req.body?.options && typeof req.body.options === 'object' ? req.body.options : {};
        const visibility = STRAVA_VISIBILITIES.has(options.visibility) ? options.visibility : null;
        let payload;
        try {
          payload = strength ? JSON.stringify(strengthJSON(w, req.body.utcOffset, ctx.ledger.exerciseOverrides || {}, options)) : req.body.tcx;
          if (typeof payload !== 'string' || !payload.length || payload.length > 2_000_000) throw new Error('Open this workout on the device to prepare its activity file.');
          if (!strength) {
            // Reject old clients that shifted the timeline to bypass Strava duplicate detection.
            const first = payload.match(/<(?:Id|Time)>([^<]+)<\//)?.[1];
            if (Math.abs(Date.parse(first) - workoutBounds(w).start) > 1000 || !Number.isFinite(Date.parse(first))) throw new Error('The activity file must retain the original start time.');
          }
        } catch (error) {
          ctx.records[id] = {state:'failed', error:plainError(error.message), sourceIds:identities(w), ...(error.unmapped ? {unmappedExercises: error.unmapped} : {})};
          await saveLedger(key, ctx.ledger);
          return row(w, ctx.records[id]);
        }
        const form = new FormData();
        form.set('name', (typeof options.title === 'string' && options.title.trim()) || w.progressaWorkoutTitle || w.title || 'Quantivita workout');
        form.set('description', uploadDescription(w, options));
        form.set('sport_type', (typeof options.sportType === 'string' && options.sportType.trim()) || (strength && !['WeightTraining','HighIntensityIntervalTraining','Workout','Crossfit'].includes(stravaSport(w)) ? 'WeightTraining' : stravaSport(w)));
        form.set('data_type', type);
        form.set('external_id', `${id}.${type}`);
        form.set('file', new Blob([payload], {type:strength ? 'application/json' : 'application/vnd.garmin.tcx+xml'}), `${id}.${type}`);
        // Persist BEFORE sending. A timeout/crash may occur after Strava accepted the upload.
        ctx.records[id] = {state:'uncertain', sourceIds:identities(w), error:'Acceptance could not be confirmed. Refresh to check Strava; this workout will not be sent twice.', ...(visibility ? {pendingVisibility: visibility} : {})};
        await saveLedger(key, ctx.ledger);
        try {
          const response = await fetchWithTimeout(new URL('/api/v3/uploads', stravaApiBaseUrl), {method:'POST',headers:{authorization:`Bearer ${ctx.token}`},body:form});
          const body = await response.json().catch(() => ({}));
          const uploadId = body.id_str || (body.id == null ? null : String(body.id));
          if (uploadId) {
            Object.assign(ctx.records[id], {uploadId, state:body.error ? (/duplicate/i.test(body.error) ? 'blocked' : 'failed') : body.activity_id ? 'ready' : 'processing', activityId:body.activity_id == null ? null : String(body.activity_id), error:body.error ? plainError(body.error) : null});
            if (ctx.records[id].state === 'ready') await applyVisibility(ctx.records[id], visibility, ctx.token, fetchWithTimeout, stravaApiBaseUrl);
          } else if (response.status >= 400 && response.status < 500) {
            Object.assign(ctx.records[id], {state: /duplicate/i.test(body.error || body.message || '') ? 'blocked' : 'failed', error:plainError(body.error || body.message || `Strava rejected the upload (${response.status}).`)});
          }
        } catch { /* Leave uncertain: never retry a potentially accepted POST blindly. */ }
        await saveLedger(key, ctx.ledger);
        return row(w, ctx.records[id]);
      });
      res.status(202).json(result);
    } catch (error) { res.status(error.status || 502).json({error:plainError(error.message)}); }
  });
  app.get(`${base}/exercise-types`, (req, res) => { res.json({types: stravaExerciseTypes()}); });
  app.get(`${base}/exercise-mapping/status`, async (req, res) => {
    try {
      const key = safeAccountId(req.params.accountId);
      const names = String(req.query?.names || '').split(',').map(n => n.trim()).filter(Boolean);
      const ledger = await readLedger(key);
      const overrides = ledger.exerciseOverrides || {};
      res.json({matches: names.map(name => ({name, stravaType: exerciseType(name, overrides)}))});
    } catch (error) { res.status(500).json({error:plainError(error.message)}); }
  });
  app.post(`${base}/exercise-mapping`, async (req, res) => {
    try {
      const key = safeAccountId(req.params.accountId);
      const name = String(req.body?.name || '').trim();
      const stravaType = String(req.body?.stravaType || '').trim().toUpperCase();
      if (!name) throw Object.assign(new Error('An exercise name is required.'), {status:400});
      if (!exercises.has(stravaType)) throw Object.assign(new Error('Choose a valid Strava exercise.'), {status:400});
      const result = await lock(key, async () => {
        const ledger = await readLedger(key);
        ledger.exerciseOverrides ||= {};
        ledger.exerciseOverrides[normalizeExerciseKey(name)] = stravaType;
        await saveLedger(key, ledger);
        return {name, stravaType};
      });
      res.json(result);
    } catch (error) { res.status(error.status || 502).json({error:plainError(error.message)}); }
  });
}

// Quantivita for Mac reads its dashboard here. The Mac signs in with Apple like the Vita apps
// (src/vita-apps.js) and gets a token that can only read: these routes, and nothing else.
import { readFile } from 'node:fs/promises';
import path from 'node:path';
import crypto from 'node:crypto';
import { timeInZones } from './heart-rate-zones.js';
import { ACCOUNT_TIME_ZONE, localDateOf } from './local-date.js';
import { DEFAULT_MIN_WORKOUT_MINUTES, groupDuplicateWorkouts, isEmptyProgressaLog } from './week-progress.js';
import { workoutDisplayTitle } from './workout-docs.js';
import { swimmingMetrics } from './sport-metrics.js';

export const MAC_APP = 'mac';

/** What a Mac token may do: read its own routes, and sign itself out. */
export function macTokenMayAccess(method, subPath) {
  if (method === 'GET') return subPath === '/mac' || String(subPath).startsWith('/mac/');
  return method === 'POST' && subPath === '/vita/sign-out';
}

// 39 is Apple Health's skating.
const SPORT_BY_TYPE = { 1: 'running', 3: 'cycling', 4: 'swimming', 5: 'strength', 6: 'strength', 18: 'strength', 39: 'skating' };
const RUN_KIND_BY_STYLE = {
  easy: 'easy', recovery: 'easy', endurance: 'easy', shakeout: 'easy',
  long: 'long', tempo: 'quality', intervals: 'quality', threshold: 'quality', race: 'race',
};
// Fields a duplicate may fill in when the kept copy lacks them (the Watch copy of a Zwift ride
// has heart rate, the Zwift copy has power).
const FILL_FIELDS = ['averageHeartRate', 'maxHeartRate', 'avgPowerWatts', 'normalizedPowerWatts', 'avgCadenceRpm',
  'distanceMeters', 'elevationGainMeters', 'durationMinutes'];

const positive = (value) => (Number(value) > 0 ? Number(value) : null);
const round = (value, digits = 0) => (value === null ? null : Math.round(value * 10 ** digits) / 10 ** digits);
const typeOf = (workout) => Math.round(Number(workout?.typeCode ?? workout?.workoutType ?? workout?.type ?? 0)) || 0;

function richness(workout) {
  return (typeOf(workout) === 0 ? 0 : 1000)
    + (workout.progressaDetails ? 100 : 0)
    + (Array.isArray(workout.heartRateSamples) && workout.heartRateSamples.length ? 10 : 0)
    + (Number(workout.averageHeartRate) > 0 ? 5 : 0)
    + Number(workout.durationMinutes || 0) / 1000;
}

function isNoise(workout, minMinutes) {
  const minutes = Number(workout.durationMinutes || 0);
  if (minutes >= minMinutes) return false;
  // A Progressa log with real sets is training, however short it was timed.
  return !(workout.progressaDetails && !isEmptyProgressaLog(workout));
}

/** Minutes after local midnight of an instant. */
function localMinuteOf(iso, timeZone) {
  const parts = new Intl.DateTimeFormat('en-GB', { timeZone, hour: '2-digit', minute: '2-digit', hourCycle: 'h23' })
    .formatToParts(new Date(iso));
  const part = (type) => Number(parts.find((p) => p.type === type)?.value || 0);
  return part('hour') * 60 + part('minute');
}

/** Seconds per full kilometre, in order. A last, shorter stretch is left out. */
function fullKilometreSplits(workout) {
  const splits = Array.isArray(workout.kilometerSplits) ? workout.kilometerSplits : [];
  return splits
    .filter((split) => Number(split.distanceMeters) >= 990 && Number(split.durationSeconds) > 0)
    .map((split) => round(Number(split.durationSeconds) * 1000 / Number(split.distanceMeters), 1));
}

// The Mac counts sets in these seven groups. The first rule that fits wins, so the order
// matters: "leg raise" is core before it is legs, "leg curl" is legs before it is arms.
const MUSCLE_RULES = [
  ['Core', /\babs?\b|abdominal|crunch|plank|oblique|leg raise|sit.?up|\bcore\b|torso|around the world/],
  ['Glutes', /glute|hip thrust|abduct/],
  ['Legs', /\bleg|quad|hamstring|cal(f|ves)|squat|lunge|deadlift|adduct/],
  ['Shoulders', /shoulder|delt|lat(eral)? raise|overhead press|military press|face pull/],
  ['Arms', /bicep|tricep|curl|forearm|pushdown|\bdips?\b|skull.?crusher|overhead ext|^arms?$/],
  ['Chest', /chest|\bpec|bench|\bfly|push.?up|floor press/],
  ['Back', /\brow|\blats?\b|pull|\bback\b|trap|rhomboid/],
];

function muscleFrom(text) {
  const value = String(text || '').toLowerCase();
  return value ? (MUSCLE_RULES.find(([, rule]) => rule.test(value))?.[0] ?? null) : null;
}

/**
 * The muscle group of an exercise: the one Progressa stores, and for an exercise without one
 * (every exercise the user added themselves) the one its name points to. Null when neither tells.
 */
export function muscleGroupFor(exercise) {
  return muscleFrom(exercise?.muscleGroup) ?? muscleFrom(exercise?.name);
}

/** What only a swim has. A value the watch did not record is null. */
function swimFields(members) {
  const metrics = members.map((workout) => swimmingMetrics(workout)).find(Boolean);
  if (!metrics) return null;
  return {
    distanceMeters: metrics.distanceMeters,
    pacePer100mSeconds: metrics.pacePer100mSeconds,
    swolf: metrics.avgSwolf,
    poolLengthMeters: metrics.lapLengthMeters,
    lengths: metrics.lapCount,
    strokeRate: metrics.strokeRatePerMinute,
    openWater: metrics.locationType === 'openWater' ? true : metrics.locationType === 'pool' ? false : null,
  };
}

/** Working sets per exercise, with the heaviest estimated one-rep max (Epley). */
function strengthFields(details) {
  if (!details || isEmptyProgressaLog({ progressaDetails: details })) return null;
  const exercises = (details.exercises || []).map((exercise) => {
    const sets = (exercise.sets || []).filter((set) => !set.isWarmup && Number(set.reps) > 0);
    let best = null;
    for (const set of sets) {
      const kg = Number(set.totalWeightKg ?? set.weightKg ?? 0);
      const estimate = kg > 0 ? kg * (1 + Number(set.reps) / 30) : 0;
      if (!best || estimate > best.estimate) best = { kg, reps: Number(set.reps), estimate };
    }
    return {
      name: String(exercise.name || '').slice(0, 80),
      muscle: muscleGroupFor(exercise),
      sets: sets.length,
      reps: best?.reps ?? null,
      kg: best && best.kg > 0 ? best.kg : null,
      // Always an estimate: the Mac labels it as one.
      estimatedMax: best && best.estimate > 0 ? round(best.estimate, 1) : null,
    };
  }).filter((exercise) => exercise.name && exercise.sets > 0);
  return {
    sets: Number(details.totalSets || 0) || exercises.reduce((sum, exercise) => sum + exercise.sets, 0),
    volumeKg: positive(details.totalVolumeKg),
    exercises,
  };
}

/** The kind of run each planned running day asks for, by local date. */
export function plannedRunKinds(library, timeZone = ACCOUNT_TIME_ZONE) {
  const kinds = new Map();
  for (const session of library?.sessions || []) {
    const ref = session.source?.plan;
    const day = ref && (library.plans || []).find((plan) => plan.id === ref.planId)?.days?.find((d) => d.id === ref.dayId);
    const kind = day?.kind === 'running' ? RUN_KIND_BY_STYLE[day.runTarget?.style] : null;
    const date = localDateOf(session.date, timeZone);
    if (kind && date) kinds.set(date, kind);
  }
  return kinds;
}

/**
 * The kind of run. The plan says it when a run was planned that day. Otherwise it is derived:
 * a run with half its time in the top two heart rate zones, or a tenth in the highest, is a hard
 * one; a run well beyond the usual distance is a long run; the rest is easy.
 */
function runKindOf(row, plannedKind, usualKm) {
  if (plannedKind) return { runKind: plannedKind, runKindSource: 'plan' };
  const zones = row.zoneSeconds;
  const total = zones ? zones.reduce((sum, seconds) => sum + seconds, 0) : 0;
  if (total > 0 && ((zones[3] + zones[4]) / total >= 0.5 || zones[4] / total >= 0.1)) return { runKind: 'quality', runKindSource: 'derived' };
  if (usualKm > 0 && row.distanceKm >= Math.max(12, usualKm * 1.5)) return { runKind: 'long', runKindSource: 'derived' };
  return { runKind: 'easy', runKindSource: 'derived' };
}

function median(values) {
  const sorted = values.filter((value) => value > 0).sort((a, b) => a - b);
  return sorted.length ? sorted[sorted.length >> 1] : 0;
}

/**
 * One row per activity. Copies of the same activity (Apple Health, Strava, Progressa, or a
 * device that wrote it twice) become one row, so nothing is counted twice; the richest copy
 * leads and the others fill in what it lacks. A value that was not measured is null, never 0.
 */
export function dashboardWorkouts(data, { heartRate = null, library = null, minMinutes = DEFAULT_MIN_WORKOUT_MINUTES, timeZone = ACCOUNT_TIME_ZONE } = {}) {
  const kept = (data?.workouts || []).filter((workout) => workout && !isNoise(workout, minMinutes));
  const planned = plannedRunKinds(library, timeZone);
  const rows = groupDuplicateWorkouts(kept).map(({ members }) => {
    const ranked = [...members].sort((a, b) => richness(b) - richness(a));
    const merged = { ...ranked[0] };
    for (const field of FILL_FIELDS) {
      if (Number(merged[field]) > 0) continue;
      const donor = ranked.find((workout) => Number(workout[field]) > 0);
      if (donor) merged[field] = donor[field];
    }
    // Power and heart rate of a Zwift ride come from Strava when Apple Health has none.
    const strava = ranked.map((workout) => workout.stravaMetrics).find(Boolean) || null;
    for (const field of ['averageHeartRate', 'avgPowerWatts', 'normalizedPowerWatts', 'avgCadenceRpm']) {
      if (!(Number(merged[field]) > 0) && Number(strava?.[field]) > 0) merged[field] = strava[field];
    }
    const details = ranked.map((workout) => workout.progressaDetails).find((d) => d && !isEmptyProgressaLog({ progressaDetails: d })) || null;
    const sampled = ranked.find((workout) => Array.isArray(workout.heartRateSamples) && workout.heartRateSamples.length);
    const zones = heartRate && sampled ? timeInZones(sampled, heartRate)?.timeInZonesSeconds : null;
    const split = ranked.find((workout) => fullKilometreSplits(workout).length);
    const start = merged.startTime || merged.date;
    const type = typeOf(merged);
    const sport = SPORT_BY_TYPE[type] || (details ? 'strength' : 'other');
    const swim = sport === 'swimming' ? swimFields(ranked) : null;
    const distance = positive(swim?.distanceMeters) ?? (merged.distanceAvailable === false ? null : positive(merged.distanceMeters));
    return {
      id: String(merged.id),
      // Every copy this row stands for, so the Mac never shows one of them again.
      sourceIds: members.map((workout) => String(workout.id)).sort(),
      sport,
      title: workoutDisplayTitle(details && ranked.find((w) => w.progressaWorkoutTitle)
        ? { ...merged, title: ranked.find((w) => w.progressaWorkoutTitle).progressaWorkoutTitle } : merged),
      startTime: new Date(start).toISOString(),
      localDate: localDateOf(start, timeZone),
      startMinute: localMinuteOf(start, timeZone),
      seconds: round(Number(merged.durationMinutes || 0) * 60),
      distanceKm: distance === null ? null : round(distance / 1000, 3),
      heartRate: round(positive(merged.averageHeartRate)),
      // Active energy of the workout itself; the highest any copy of it reports.
      energyKcal: round(Math.max(0, ...members.map((w) => Number(w.energyKcal ?? w.activeEnergyKcal) || 0))) || null,
      climbMeters: round(positive(merged.elevationGainMeters)),
      zoneSeconds: zones ? Object.keys(zones).sort().map((key) => zones[key]) : null,
      kmSplits: split ? fullKilometreSplits(split) : null,
      powerWatts: round(positive(merged.avgPowerWatts)),
      normalizedPowerWatts: round(positive(merged.normalizedPowerWatts)),
      cadence: round(positive(merged.avgCadenceRpm)),
      // Strava knows a trainer ride; otherwise Apple Health's own indoor flag from the iPhone.
      indoor: sport !== 'cycling' ? null
        : strava && typeof strava.indoor === 'boolean' ? strava.indoor
        : members.map((w) => w.indoorWorkout).find((flag) => typeof flag === 'boolean') ?? null,
      strength: strengthFields(details),
      swim,
      sources: [...new Set(members.map((workout) => workout.sourceName || workout.source || 'quantivita'))],
      strava: Boolean(strava) || members.some((workout) => /strava/i.test(`${workout.sourceName || ''} ${workout.provider || ''}`)),
    };
  }).filter((row) => row.localDate && row.seconds > 0);

  const usualKm = median(rows.filter((row) => row.sport === 'running').map((row) => row.distanceKm || 0));
  for (const row of rows) {
    if (row.sport === 'running' && row.distanceKm) Object.assign(row, runKindOf(row, planned.get(row.localDate), usualKm));
  }
  return rows.sort((a, b) => (a.startTime < b.startTime ? 1 : -1));
}

// Swift writes a date as seconds since 1 January 2001.
const APPLE_EPOCH_MS = Date.UTC(2001, 0, 1);
// A Vitaskate session and its Apple Health copy start this close together.
const SAME_SESSION_MS = 5 * 60_000;

/**
 * Adds the sessions Vitaskate recorded. A session that is also in Apple Health becomes one row:
 * distance and laps come from Vitaskate, heart rate from Apple Health.
 * A best lap is only given for a 400 m track, without laps that had a pause or an unsure start.
 */
export function withSkating(rows, sessions, { timeZone = ACCOUNT_TIME_ZONE } = {}) {
  const out = [...rows];
  for (const session of sessions || []) {
    const startMs = APPLE_EPOCH_MS + Number(session?.start) * 1000;
    const seconds = Number(session?.movingTime) || Number(session?.duration) || 0;
    if (!session?.id || !Number.isFinite(startMs) || !(seconds > 0) || session.source === 'simulation') continue;
    const laps = Array.isArray(session.laps) ? session.laps : [];
    const track = Math.abs(Number(session.lapLength) - 400) <= 20;
    const clean = laps.filter((lap) => !lap.hasPause && !lap.startIsUncertain && Number(lap.duration) > 0).map((lap) => Number(lap.duration));
    const copyIndex = out.findIndex((row) => (row.sport === 'skating' || row.sport === 'other') && !row.vitaskate
      && Math.abs(Date.parse(row.startTime) - startMs) <= SAME_SESSION_MS);
    const copy = copyIndex >= 0 ? out.splice(copyIndex, 1)[0] : null;
    const start = new Date(startMs).toISOString();
    const id = `vitaskate-${String(session.id).toLowerCase()}`;
    out.push({
      id,
      sourceIds: [id, ...(copy?.sourceIds || [])].sort(),
      sport: 'skating',
      title: session.sport === 'inline' ? 'Inline skating' : 'Ice skating',
      startTime: start,
      localDate: localDateOf(start, timeZone),
      startMinute: localMinuteOf(start, timeZone),
      seconds: round(seconds),
      distanceKm: Number(session.distance) > 0 ? round(Number(session.distance) / 1000, 3) : null,
      heartRate: copy?.heartRate ?? null,
      climbMeters: null,
      zoneSeconds: copy?.zoneSeconds ?? null,
      kmSplits: null,
      powerWatts: null,
      normalizedPowerWatts: null,
      cadence: null,
      indoor: null,
      strength: null,
      onIce: session.sport === 'ice',
      lapMeters: laps.length && Number(session.lapLength) > 0 ? Number(session.lapLength) : null,
      lapSeconds: track && laps.length ? laps.map((lap) => round(Number(lap.duration), 1)) : null,
      bestLapSeconds: track && clean.length ? round(Math.min(...clean), 1) : null,
      sources: [...new Set(['Vitaskate', ...(copy?.sources || [])])],
      strava: Boolean(copy?.strava),
      vitaskate: true,
    });
  }
  return out.sort((a, b) => (a.startTime < b.startTime ? 1 : -1));
}

/** The sessions Vitaskate stored for this account, without the ones that were removed. */
export async function readSkateSessions(folder) {
  let index = {};
  try { index = JSON.parse(await readFile(path.join(folder, 'sessions.json'), 'utf8')); } catch { return []; }
  const ids = Object.keys(index).filter((id) => /^[0-9a-f-]{36}$/.test(id) && !index[id]?.deleted);
  const read = await Promise.all(ids.map(async (id) => {
    try { return JSON.parse(await readFile(path.join(folder, `session-${id}.json`), 'utf8'))?.session || null; } catch { return null; }
  }));
  return read.filter(Boolean);
}

const DAY_FIELDS = ['steps', 'activeEnergyKcal', 'basalEnergyKcal', 'restingHeartBpm', 'hrvMs', 'sleepMinutes', 'recoveryScore'];

/** The last days of Apple Health values, over a year so the Heart page can show "This year". A value that was not measured is left out. */
export function dashboardDays(data, { days = 400 } = {}) {
  return [...(data?.daily || [])].filter((row) => row?.date).sort((a, b) => a.date.localeCompare(b.date)).slice(-days)
    .map((row) => {
      const out = { date: row.date, computedAt: row.computedAt || null };
      for (const field of DAY_FIELDS) if (Number(row[field]) > 0) out[field] = Number(row[field]);
      return out;
    });
}

/**
 * What was eaten per day, and the plan it is held against. A day logged in Vitaplate wins over
 * the same day from Apple Health, which still fills what Vitaplate does not have: water, and a
 * macro that was not logged. A day without energy is left out.
 */
export function dashboardNutrition(data, nutritionDoc, foodDays, { days = 400 } = {}) {
  const byDate = new Map();
  for (const row of data?.daily || []) {
    const kcal = positive(row?.dietaryEnergyKcal);
    const waterMl = positive(row?.dietaryWaterMl);
    if (!row?.date || !(kcal || waterMl)) continue;
    byDate.set(row.date, {
      date: row.date, kcal: kcal ? Math.round(kcal) : null, protein: positive(row.dietaryProteinG), carbs: positive(row.dietaryCarbohydratesG),
      fat: positive(row.dietaryFatG), waterMl: waterMl ? Math.round(waterMl) : null, source: 'health',
    });
  }
  for (const day of foodDays || []) {
    const totals = { kcal: 0, protein: 0, carbs: 0, fat: 0 };
    for (const entry of day?.entries || []) for (const key of Object.keys(totals)) totals[key] += Number(entry[key]) || 0;
    if (!day?.date || !(totals.kcal > 0)) continue;
    const health = byDate.get(day.date);
    const grams = (key) => (totals[key] > 0 ? Math.round(totals[key]) : health?.[key] ?? null);
    byDate.set(day.date, {
      date: day.date, kcal: Math.round(totals.kcal), protein: grams('protein'), carbs: grams('carbs'), fat: grams('fat'),
      waterMl: health?.waterMl ?? null, source: 'vitaplate',
    });
  }
  const plan = nutritionDoc?.current?.plan || null;
  return {
    plan: plan ? {
      restDayMaximum: Number(plan.restDayMaximum), trainingExtra: Number(plan.trainingExtra) || 0,
      trainingWeekdays: plan.trainingWeekdays || [], proteinGrams: positive(plan.proteinGrams), fatGrams: positive(plan.fatGrams),
    } : null,
    days: [...byDate.values()].filter((day) => day.kcal).sort((a, b) => a.date.localeCompare(b.date)).slice(-days),
  };
}

const SPORT_BY_PLAN_KIND = { running: 'running', cycling: 'cycling', strength: 'strength' };

/** Planned sessions from four weeks back, for the week grid. */
export function dashboardPlan(library, { now = Date.now(), timeZone = ACCOUNT_TIME_ZONE } = {}) {
  const from = localDateOf(now - 28 * 86_400_000, timeZone);
  const sessions = [];
  for (const session of library?.sessions || []) {
    const date = localDateOf(session.date, timeZone);
    if (!date || date < from) continue;
    const ref = session.source?.plan;
    const plan = ref ? (library.plans || []).find((p) => p.id === ref.planId && p.status !== 'archived') : null;
    if (ref && !plan) continue;
    const day = plan?.days?.find((d) => d.id === ref.dayId) || null;
    const kind = day?.kind || ((day?.exercises || []).length ? 'strength' : null);
    sessions.push({
      date,
      sport: SPORT_BY_PLAN_KIND[kind] || 'other',
      title: String(day?.name || session.name || 'Planned').slice(0, 80),
      seconds: Number(day?.runTarget?.durationMin) > 0 ? Math.round(day.runTarget.durationMin * 60) : null,
      km: Number(day?.runTarget?.distanceKm) > 0 ? Number(day.runTarget.distanceKm) : null,
    });
  }
  return sessions.sort((a, b) => a.date.localeCompare(b.date));
}

function latest(...times) {
  const valid = times.map((time) => Date.parse(time)).filter(Number.isFinite);
  return valid.length ? new Date(Math.max(...valid)).toISOString() : null;
}

/** When each source last brought something in. null when it never did, or is not connected. */
export function dashboardSources(data, { account = {}, enrichment = {}, foodDays = null, nutritionDoc = null, skating = null } = {}) {
  const workouts = data?.workouts || [];
  const ended = (workout) => new Date(Date.parse(workout.startTime) + Number(workout.durationMinutes || 0) * 60_000).toISOString();
  const lastOf = (keep) => latest(...workouts.filter((w) => w?.startTime && keep(w)).map(ended));
  return {
    // The moment the iPhone last sent Apple Health data.
    iphone: { connected: true, lastReceivedAt: latest(data?.lastHealthSyncAt, ...(data?.daily || []).map((row) => row.computedAt)) },
    // The server only sees the Watch through the iPhone: this is the end of its last workout.
    watch: { connected: true, lastReceivedAt: lastOf((w) => /watch/i.test(w.sourceName || '')) },
    strava: {
      connected: Boolean(account.strava),
      lastReceivedAt: latest(...Object.values(enrichment.activities || {}).map((activity) => activity?.fetchedAt)),
    },
    progressa: { connected: Boolean(account.progressa), lastReceivedAt: lastOf((w) => w.source === 'progressa' || w.progressaDetails) },
    // The last thing logged in Vitaplate, or the last change of its plan.
    vitaplate: {
      connected: Boolean((foodDays || []).length || nutritionDoc?.current),
      lastReceivedAt: latest(nutritionDoc?.current?.updatedAt, ...(foodDays || []).flatMap((day) => (day.entries || []).map((entry) => entry.loggedAt))),
    },
    // The end of the last session Vitaskate uploaded.
    vitaskate: {
      connected: Boolean((skating || []).length),
      lastReceivedAt: latest(...(skating || []).filter((s) => s?.source !== 'simulation' && Number.isFinite(Number(s?.start)))
        .map((s) => new Date(APPLE_EPOCH_MS + (Number(s.start) + (Number(s.duration) || 0)) * 1000).toISOString())),
    },
  };
}

// Open connections one account may hold, and how often a quiet one gets a line.
const MAX_LISTENERS = 6;
const HEARTBEAT_MS = 25_000;

const MAX_DETAIL_POINTS = 600;
/** Keeps at most `limit` items, evenly spread, always with the first and the last. */
function thinned(items, limit = MAX_DETAIL_POINTS) {
  if (items.length <= limit) return items;
  return Array.from({ length: limit }, (_, i) => items[Math.round(i * (items.length - 1) / (limit - 1))]);
}

/**
 * What was measured along one workout, for the Mac's workout page: heart rate as
 * [seconds after the start, bpm] and the route as [latitude, longitude, altitude or null].
 * Heart rate and route come from the iPhone's upload; where that has none, from the linked
 * Strava activity. Copies of the same session count as one workout. null when the id is unknown.
 */
export function workoutDetail(workouts, id, stravaFor = () => null) {
  const group = groupDuplicateWorkouts(workouts || []).find(({ members }) => members.some((w) => String(w.id) === String(id)));
  if (!group) return null;
  const most = (pick) => group.members.map(pick).filter(Array.isArray).sort((a, b) => b.length - a.length)[0] || [];
  const start = Date.parse(group.members.map((w) => w.startTime).filter(Boolean).sort()[0]);
  const strava = group.members.map((w) => stravaFor(w.id)).find(Boolean) || null;

  let heartRate = most((w) => w.heartRateSamples)
    .map((sample) => [Math.round((Date.parse(sample.time) - start) / 1000), Number(sample.bpm)])
    .filter(([second, bpm]) => Number.isFinite(second) && second >= 0 && bpm > 0);
  const stream = strava?.streams;
  if (!heartRate.length && stream?.time?.data && stream?.heartrate?.data) {
    heartRate = stream.time.data.map((second, i) => [second, stream.heartrate.data[i]]).filter(([, bpm]) => bpm > 0);
  }

  let route = most((w) => w.routePoints).filter((point) => Array.isArray(point) && Number.isFinite(point[0]) && Number.isFinite(point[1]))
    .map(([latitude, longitude, altitude]) => [latitude, longitude, Number.isFinite(altitude) ? altitude : null]);
  let routeSource = route.length ? 'apple' : null;
  const line = strava?.computed?.mapPolyline;
  if (!route.length && Array.isArray(line) && line.length > 1) {
    route = line.map(([latitude, longitude]) => [latitude, longitude, null]);
    routeSource = 'strava';
  }
  return { id: String(id), heartRate: thinned(heartRate), route: thinned(route), routeSource };
}

// A workout in progress, as the iPhone reports it every few seconds. Kept in memory only: it is
// passed on to the Mac and never stored. The finished workout arrives through the normal upload.
const LIVE_SPORTS = ['running', 'cycling', 'strength', 'skating', 'walking', 'other'];
const LIVE_STATES = ['running', 'paused', 'ended'];
const LIVE_TRAIL = 1500;
const LIVE_HEART_RATES = 90;
/** How long after the last report a workout in progress is still shown, as "connection lost". */
export const LIVE_FORGET_MS = 30 * 60_000;

const liveNumber = (value, min, max) => (Number.isFinite(value) && value >= min && value <= max ? value : null);

/**
 * The next live state from what the iPhone sent, or null when that is not a usable report.
 * The route so far and the recent heart rates are built up here, so the iPhone only sends
 * its latest values and a Mac that connects halfway still gets the whole trail.
 */
export function nextLive(previous, body, now = Date.now()) {
  const id = typeof body?.id === 'string' ? body.id.slice(0, 80) : '';
  if (!id || !LIVE_SPORTS.includes(body.sport) || !LIVE_STATES.includes(body.state)) return null;
  const same = previous?.id === id ? previous : null;
  const heartRate = liveNumber(body.heartRate, 20, 260);
  const position = Array.isArray(body.position) ? [liveNumber(body.position[0], -90, 90), liveNumber(body.position[1], -180, 180)] : [];
  const trail = same ? [...same.trail] : [];
  const last = trail.at(-1);
  if (position.length === 2 && position[0] !== null && position[1] !== null && !(last && last[0] === position[0] && last[1] === position[1])) {
    trail.push(position);
  }
  const heartRates = same ? [...same.heartRates] : [];
  if (heartRate !== null && body.state === 'running') heartRates.push([Math.round(now / 1000), Math.round(heartRate)]);
  const startedAt = Number.isFinite(Date.parse(body.startedAt)) ? new Date(body.startedAt).toISOString() : same?.startedAt ?? new Date(now).toISOString();
  return {
    id, sport: body.sport, state: body.state, startedAt,
    title: typeof body.title === 'string' ? body.title.slice(0, 80) : same?.title ?? null,
    receivedAt: new Date(now).toISOString(),
    elapsedSeconds: liveNumber(body.elapsedSeconds, 0, 172_800),
    heartRate,
    distanceMeters: liveNumber(body.distanceMeters, 0, 1_000_000),
    speedMetersPerSecond: liveNumber(body.speedMetersPerSecond, 0, 40),
    powerWatts: liveNumber(body.powerWatts, 0, 3000),
    cadence: liveNumber(body.cadence, 0, 300),
    trail: trail.slice(-LIVE_TRAIL),
    heartRates: heartRates.slice(-LIVE_HEART_RATES),
  };
}

export function registerMacRoutes(app, { safeAccountId, readDashboard, readWorkoutDetail = async () => null }) {
  const live = new Map();
  const listeners = new Map();
  /** Tells the account's open Macs that something changed; they then fetch the dashboard. */
  const notify = (accountId, what) => {
    for (const response of listeners.get(safeAccountId(accountId)) || []) response.write(`data: ${what}\n\n`);
  };

  // The whole dashboard, with a revision. A Mac that already holds that revision gets 304, so
  // catching up after a lost connection costs one small request and can never duplicate a row.
  app.get('/api/users/:accountId/mac/dashboard', async (request, response) => {
    const body = await readDashboard(request.params.accountId);
    const revision = crypto.createHash('sha256').update(JSON.stringify(body)).digest('hex').slice(0, 24);
    response.setHeader('Cache-Control', 'no-store');
    if (request.query.revision === revision) {
      response.status(304).end();
      return;
    }
    response.json({ revision, serverTime: new Date().toISOString(), ...body });
  });

  // Heart rate and route of one workout, fetched when it is opened on the Mac.
  app.get('/api/users/:accountId/mac/workouts/:workoutId', async (request, response) => {
    const detail = await readWorkoutDetail(request.params.accountId, request.params.workoutId);
    response.setHeader('Cache-Control', 'no-store');
    if (!detail) {
      response.status(404).json({ error: 'Workout not found' });
      return;
    }
    response.json(detail);
  });

  // The iPhone reports a workout in progress. Not a Mac route: the Mac's token cannot write.
  app.post('/api/users/:accountId/live', (request, response) => {
    const key = safeAccountId(request.params.accountId);
    const state = nextLive(live.get(key), request.body);
    if (!state) {
      response.status(400).json({ error: 'Not a live workout report' });
      return;
    }
    live.set(key, state);
    notify(request.params.accountId, 'live');
    response.json({ ok: true });
  });

  // The workout in progress, or null. An ended or long silent one is forgotten.
  app.get('/api/users/:accountId/mac/live', (request, response) => {
    const key = safeAccountId(request.params.accountId);
    const state = live.get(key);
    if (state && (state.state === 'ended' ? Date.now() - Date.parse(state.receivedAt) > 60_000 : Date.now() - Date.parse(state.receivedAt) > LIVE_FORGET_MS)) live.delete(key);
    response.setHeader('Cache-Control', 'no-store');
    response.json({ serverTime: new Date().toISOString(), live: live.get(key) ?? null });
  });

  // Kept open by the Mac. Only says that something changed, never what: no health data in it.
  app.get('/api/users/:accountId/mac/events', (request, response) => {
    const key = safeAccountId(request.params.accountId);
    const open = listeners.get(key) || new Set();
    if (open.size >= MAX_LISTENERS) {
      response.status(429).json({ error: 'Too many open connections for this account' });
      return;
    }
    response.writeHead(200, {
      'Content-Type': 'text/event-stream', 'Cache-Control': 'no-cache, no-transform', Connection: 'keep-alive',
      'X-Accel-Buffering': 'no',
    });
    response.write(': connected\n\n');
    listeners.set(key, open.add(response));
    const beat = setInterval(() => response.write(': still here\n\n'), HEARTBEAT_MS);
    request.on('close', () => {
      clearInterval(beat);
      open.delete(response);
      if (open.size === 0) listeners.delete(key);
    });
  });

  return { notify };
}

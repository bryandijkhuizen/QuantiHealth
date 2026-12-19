// Heart-rate zone settings (user-set) and time-in-zone for a workout. Read-only over health
// data; the settings file is the only thing written, through its own REST endpoint.

export const DEFAULT_EASY_CEILING_BPM = 150;
// Cardio sports whose heart rate says something about max HR: running, walking, cycling, hiking,
// elliptical, rowing, stair climbing, HIIT, swimming, cross-country skiing.
const CARDIO_TYPE_CODES = new Set([1, 2, 3, 8, 9, 10, 11, 12, 13, 18]);
const SUSTAINED_SECONDS = 15;
const ABSOLUTE_MAX_BPM = 210;
const MIN_PLAUSIBLE_MAX_BPM = 120;

/**
 * Highest heart rate held for at least 15 s in one workout: for every run of samples spanning
 * ≥15 s, its lowest value; the best of those. A single optical spike can't set it.
 */
export function sustainedMaxHeartRate(samples, minSeconds = SUSTAINED_SECONDS) {
  const series = (Array.isArray(samples) ? samples : [])
    .map((sample) => ({ t: Date.parse(sample.time), bpm: Number(sample.bpm) }))
    .filter((sample) => Number.isFinite(sample.t) && sample.bpm > 0)
    .sort((a, b) => a.t - b.t);
  let best = null;
  let end = 0;
  for (let start = 0; start < series.length; start += 1) {
    if (end < start) end = start;
    while (end < series.length && series[end].t - series[start].t < minSeconds * 1000) end += 1;
    if (end >= series.length) break;
    // Samples more than 30 s apart are a gap, not a sustained effort.
    let held = Infinity;
    let gap = false;
    for (let i = start; i <= end; i += 1) {
      held = Math.min(held, series[i].bpm);
      if (i > start && series[i].t - series[i - 1].t > 30_000) gap = true;
    }
    if (!gap && (best === null || held > best)) best = held;
  }
  return best;
}

/**
 * Max HR estimate from the last year of cardio workouts: the best 15-s sustained value,
 * ignoring values above min(210, 220 − age + 15). Returns which workout it came from.
 */
export function estimateMaxHeartRate(workouts, { birthYear = null, now = Date.now(), days = 365 } = {}) {
  const age = Number(birthYear) > 1900 ? new Date(now).getUTCFullYear() - Number(birthYear) : null;
  const ceiling = Math.min(ABSOLUTE_MAX_BPM, age ? 220 - age + 15 : ABSOLUTE_MAX_BPM);
  const since = now - days * 86_400_000;
  let best = null;
  for (const workout of workouts || []) {
    const start = Date.parse(workout?.startTime || workout?.date || '');
    if (!Number.isFinite(start) || start < since) continue;
    if (!CARDIO_TYPE_CODES.has(Math.round(Number(workout.typeCode ?? workout.workoutType)))) continue;
    const value = sustainedMaxHeartRate(workout.heartRateSamples);
    if (value === null || value > ceiling || value < MIN_PLAUSIBLE_MAX_BPM) continue;
    if (!best || value > best.value) {
      best = { value: Math.round(value), workoutId: String(workout.id), date: String(workout.startTime || workout.date).slice(0, 10) };
    }
  }
  return best ? { ...best, method: `sustained-${SUSTAINED_SECONDS}s`, ceilingBpm: ceiling } : null;
}
const MAX_SAMPLE_HOLD_MS = 30_000;

const bpmOrNull = (value) => {
  const number = Number(value);
  return value === null || value === undefined || value === '' || !Number.isFinite(number) ? null : Math.round(number);
};

/** Validates a settings update; throws with a readable message on bad input. */
export function normalizeHeartRateSettings(input = {}, current = {}) {
  const next = { ...current };
  for (const key of ['maxHeartRate', 'lactateThresholdHeartRate', 'easyCeilingBpm']) {
    if (!(key in input)) continue;
    const value = bpmOrNull(input[key]);
    if (input[key] !== null && (value === null || value < 80 || value > 230)) {
      throw new Error(`${key} must be a heart rate between 80 and 230 bpm, or null.`);
    }
    next[key] = value;
  }
  if (next.lactateThresholdHeartRate && next.maxHeartRate && next.lactateThresholdHeartRate >= next.maxHeartRate) {
    throw new Error('lactateThresholdHeartRate must be below maxHeartRate.');
  }
  return { ...next, updatedAt: new Date().toISOString() };
}

/**
 * Five zones. With a lactate threshold: Friel-style bands on % of LTHR (<85, 85–89, 90–94,
 * 95–99, ≥100). Otherwise % of max HR (50–60, 60–70, 70–80, 80–90, 90–100).
 */
export function buildZones({ maxHeartRate, lactateThresholdHeartRate }) {
  if (lactateThresholdHeartRate) {
    const lt = lactateThresholdHeartRate;
    const edges = [0.85, 0.9, 0.95, 1].map((pct) => Math.round(lt * pct));
    return {
      basis: 'lactateThresholdHeartRate',
      zones: [
        { zone: 1, name: 'Recovery', minBpm: null, maxBpm: edges[0] - 1 },
        { zone: 2, name: 'Aerobic', minBpm: edges[0], maxBpm: edges[1] - 1 },
        { zone: 3, name: 'Tempo', minBpm: edges[1], maxBpm: edges[2] - 1 },
        { zone: 4, name: 'Threshold', minBpm: edges[2], maxBpm: edges[3] - 1 },
        { zone: 5, name: 'VO2max', minBpm: edges[3], maxBpm: maxHeartRate || null },
      ],
    };
  }
  if (!maxHeartRate) return { basis: null, zones: [] };
  const edges = [0.5, 0.6, 0.7, 0.8, 0.9].map((pct) => Math.round(maxHeartRate * pct));
  const names = ['Recovery', 'Aerobic', 'Tempo', 'Threshold', 'VO2max'];
  return {
    basis: 'maxHeartRate',
    zones: names.map((name, index) => ({
      zone: index + 1,
      name,
      minBpm: index === 0 ? null : edges[index],
      maxBpm: index === 4 ? maxHeartRate : edges[index + 1] - 1,
    })),
  };
}

/**
 * Effective settings: what the user set, otherwise the highest heart rate seen in a workout
 * in the last year. `source` says which was used for maxHeartRate.
 */
export function resolveHeartRateSettings(stored = {}, { observedMaxHeartRate = null, observed = null } = {}) {
  let maxHeartRate = stored.maxHeartRate ?? null;
  let source = maxHeartRate ? 'settings' : null;
  const estimate = observed ?? (observedMaxHeartRate > 0 ? { value: observedMaxHeartRate } : null);
  if (!maxHeartRate && estimate?.value > 0) {
    maxHeartRate = Math.round(estimate.value);
    source = 'observed';
  }
  const settings = {
    maxHeartRate,
    lactateThresholdHeartRate: stored.lactateThresholdHeartRate ?? null,
    easyCeilingBpm: stored.easyCeilingBpm ?? DEFAULT_EASY_CEILING_BPM,
  };
  return {
    ...settings,
    maxHeartRateSource: source,
    maxHeartRateWorkoutId: source === 'observed' ? estimate?.workoutId ?? null : null,
    maxHeartRateDate: source === 'observed' ? estimate?.date ?? null : null,
    maxHeartRateMethod: source === 'observed' ? estimate?.method ?? null : null,
    easyCeilingSource: stored.easyCeilingBpm ? 'settings' : 'default',
    updatedAt: stored.updatedAt ?? null,
    ...buildZones(settings),
    note: source === 'settings' || stored.lactateThresholdHeartRate ? null
      : 'Zones are estimated; set maxHeartRate (and optionally lactateThresholdHeartRate) for accurate zones.',
  };
}

/** Seconds per zone and above the easy ceiling; each sample holds until the next (max 30 s). */
export function timeInZones(workout, resolved) {
  const samples = (Array.isArray(workout.heartRateSamples) ? workout.heartRateSamples : [])
    .map((sample) => ({ t: Date.parse(sample.time), bpm: Number(sample.bpm) }))
    .filter((sample) => Number.isFinite(sample.t) && sample.bpm > 0)
    .sort((a, b) => a.t - b.t);
  if (!samples.length) return null;
  const endOfWorkout = Date.parse(workout.workoutEndTime || '')
    || Date.parse(workout.startTime) + Number(workout.durationMinutes || 0) * 60_000;
  const perZone = Object.fromEntries(resolved.zones.map((zone) => [`z${zone.zone}`, 0]));
  let above = 0;
  samples.forEach((sample, index) => {
    const next = index + 1 < samples.length ? samples[index + 1].t : endOfWorkout;
    const seconds = Math.max(0, Math.min(next - sample.t, MAX_SAMPLE_HOLD_MS)) / 1000;
    if (sample.bpm > resolved.easyCeilingBpm) above += seconds;
    const zone = resolved.zones.find((z) => (z.minBpm === null || sample.bpm >= z.minBpm) && (z.maxBpm === null || sample.bpm <= z.maxBpm))
      ?? (sample.bpm > (resolved.zones.at(-1)?.maxBpm ?? Infinity) ? resolved.zones.at(-1) : resolved.zones[0]);
    if (zone) perZone[`z${zone.zone}`] += seconds;
  });
  for (const key of Object.keys(perZone)) perZone[key] = Math.round(perZone[key]);
  return {
    timeInZonesSeconds: resolved.zones.length ? perZone : null,
    timeAboveEasyCeilingSeconds: Math.round(above),
    easyCeilingBpm: resolved.easyCeilingBpm,
    zoneBasis: resolved.basis,
    maxHeartRateSource: resolved.maxHeartRateSource,
  };
}

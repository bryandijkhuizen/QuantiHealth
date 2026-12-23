// Running and swimming metrics from the Apple Health fields the app uploads with a workout
// (running speed/power/cadence/form, swimming distance/strokes/lengths). Read-only: nothing
// here is estimated. A field the watch did not record stays null.
import { groupDuplicateWorkouts } from './week-progress.js';
import { localDateOf } from './local-date.js';

const RUNNING = 1;
const SWIMMING = 4;

const round = (value, digits = 1) => {
  const factor = 10 ** digits;
  return Math.round(value * factor) / factor;
};
const positive = (value) => {
  const number = Number(value);
  return value !== null && value !== undefined && value !== '' && Number.isFinite(number) && number > 0 ? number : null;
};
const typeOf = (workout) => Math.round(Number(workout?.typeCode ?? workout?.workoutType ?? workout?.type ?? 0));
const rounded = (value, digits) => (value === null ? null : round(value, digits));

function clock(seconds) {
  if (seconds === null) return null;
  const total = Math.round(seconds);
  return `${Math.floor(total / 60)}:${String(total % 60).padStart(2, '0')}`;
}

/** Running summary for one workout, or null when it is not a run. */
export function runningMetrics(workout) {
  if (typeOf(workout) !== RUNNING) return null;
  const distance = workout.distanceAvailable === false ? null : positive(workout.distanceMeters);
  const minutes = positive(workout.durationMinutes);
  const measuredSpeed = positive(workout.runningSpeedMetersPerSecond);
  const speed = measuredSpeed ?? (distance && minutes ? distance / (minutes * 60) : null);
  const oscillation = positive(workout.runningVerticalOscillationMeters);
  const metrics = {
    distanceMeters: rounded(distance, 0),
    avgSpeedMps: rounded(speed, 2),
    avgSpeedKmh: speed === null ? null : round(speed * 3.6, 2),
    avgSpeedSource: measuredSpeed ? 'healthkit-running-speed' : speed === null ? null : 'distance-over-duration',
    maxSpeedMps: rounded(positive(workout.maxRunningSpeedMetersPerSecond), 2),
    cadenceStepsPerMinute: rounded(positive(workout.cadenceStepsPerMinute), 1),
    avgPowerWatts: rounded(positive(workout.runningPowerWatts), 0),
    maxPowerWatts: rounded(positive(workout.maxRunningPowerWatts), 0),
    strideLengthMeters: rounded(positive(workout.runningStrideLengthMeters), 2),
    groundContactTimeMs: rounded(positive(workout.runningGroundContactTimeMilliseconds), 0),
    verticalOscillationCm: oscillation === null ? null : round(oscillation * 100, 1),
  };
  return Object.values(metrics).some((value) => value !== null) ? metrics : null;
}

/**
 * Swimming summary for one workout, or null when it is not a swim. A lap is one pool length
 * (Apple Watch lap event). SWOLF = seconds + strokes for one length, pool swims only.
 */
export function swimmingMetrics(workout, { includeLaps = false } = {}) {
  if (typeOf(workout) !== SWIMMING) return null;
  const distance = positive(workout.swimmingDistanceMeters)
    ?? (workout.distanceAvailable === false ? null : positive(workout.distanceMeters));
  const minutes = positive(workout.durationMinutes);
  const lapLength = positive(workout.swimmingLapLengthMeters);
  const rawLaps = (Array.isArray(workout.swimLaps) ? workout.swimLaps : [])
    .filter((lap) => positive(lap?.durationSeconds));
  const laps = rawLaps.map((lap, index) => {
    const seconds = Number(lap.durationSeconds);
    const strokes = positive(lap.strokeCount);
    return {
      index: index + 1,
      startTime: lap.startTime ?? null,
      durationSeconds: round(seconds, 1),
      distanceMeters: lapLength,
      strokeStyle: lap.strokeStyle ?? null,
      strokeCount: strokes,
      swolf: lapLength && strokes ? Math.round(seconds + strokes) : null,
    };
  });
  const counted = laps.filter((lap) => lap.strokeCount !== null);
  const lapStrokes = counted.reduce((sum, lap) => sum + lap.strokeCount, 0);
  const strokeCount = positive(workout.swimmingStrokeCount) ?? (lapStrokes > 0 ? lapStrokes : null);
  const swolfs = laps.map((lap) => lap.swolf).filter((value) => value !== null);
  const countedSeconds = counted.reduce((sum, lap) => sum + lap.durationSeconds, 0);
  const strokeRate = countedSeconds > 0
    ? lapStrokes / (countedSeconds / 60)
    : strokeCount && minutes ? strokeCount / minutes : null;
  const styles = {};
  for (const lap of laps) if (lap.strokeStyle) styles[lap.strokeStyle] = (styles[lap.strokeStyle] || 0) + 1;
  const pace = distance && minutes ? (minutes * 60) / (distance / 100) : null;
  const metrics = {
    distanceMeters: rounded(distance, 0),
    strokeCount: rounded(strokeCount, 0),
    locationType: workout.swimmingLocationType ?? null,
    lapLengthMeters: lapLength,
    lapCount: laps.length || null,
    pacePer100mSeconds: rounded(pace, 1),
    pacePer100m: clock(pace),
    avgStrokesPerLap: counted.length ? round(lapStrokes / counted.length, 1) : null,
    avgSwolf: swolfs.length ? round(swolfs.reduce((sum, value) => sum + value, 0) / swolfs.length, 1) : null,
    strokeRatePerMinute: rounded(strokeRate, 1),
    strokeRateBasis: countedSeconds > 0 ? 'laps-with-strokes' : strokeRate === null ? null : 'whole-workout',
    strokeStyleLaps: Object.keys(styles).length ? styles : null,
  };
  if (!Object.values(metrics).some((value) => value !== null)) return null;
  return includeLaps ? { ...metrics, laps } : metrics;
}

/** `{ running }` / `{ swimming }` for the workout's sport, or `{}`: spread into a document. */
export function sportMetricFields(workout, options) {
  const running = runningMetrics(workout);
  if (running) return { running };
  const swimming = swimmingMetrics(workout, options);
  return swimming ? { swimming } : {};
}

// Per-day running/swimming values for get_metric_history. kind 'sum' adds the day's sessions
// up; 'mean' is weighted by each session's duration.
const DAY_FIELDS = [
  ['runningDistanceKm', 'running', 'sum', (m) => (m.distanceMeters === null ? null : m.distanceMeters / 1000)],
  ['runningSpeedKmh', 'running', 'mean', (m) => m.avgSpeedKmh],
  ['runningCadenceSpm', 'running', 'mean', (m) => m.cadenceStepsPerMinute],
  ['runningPowerWatts', 'running', 'mean', (m) => m.avgPowerWatts],
  ['runningStrideLengthMeters', 'running', 'mean', (m) => m.strideLengthMeters],
  ['runningGroundContactTimeMs', 'running', 'mean', (m) => m.groundContactTimeMs],
  ['runningVerticalOscillationCm', 'running', 'mean', (m) => m.verticalOscillationCm],
  ['swimmingDistanceMeters', 'swimming', 'sum', (m) => m.distanceMeters],
  ['swimmingStrokeCount', 'swimming', 'sum', (m) => m.strokeCount],
  ['swimmingPacePer100mSeconds', 'swimming', 'mean', (m) => m.pacePer100mSeconds],
  ['swimmingSwolf', 'swimming', 'mean', (m) => m.avgSwolf],
];

export const SPORT_DAY_METRICS = Object.freeze(DAY_FIELDS.map(([key]) => key));

/**
 * Daily rows ({ date, runningDistanceKm, ... }) built from the workouts, by local start date.
 * Duplicate recordings of one session count once (the copy with the most sport fields).
 */
export function sportMetricDays(workouts) {
  const days = new Map();
  const filled = (metrics) => Object.values(metrics).filter((value) => value !== null).length;
  for (const { members } of groupDuplicateWorkouts(workouts || [])) {
    const best = members
      .map((workout) => ({ workout, fields: sportMetricFields(workout) }))
      .filter(({ fields }) => fields.running || fields.swimming)
      .sort((a, b) => filled(b.fields.running || b.fields.swimming) - filled(a.fields.running || a.fields.swimming))[0];
    if (!best) continue;
    const date = localDateOf(best.workout.startTime || best.workout.date);
    const weight = positive(best.workout.durationMinutes) ?? 1;
    const day = days.get(date) || {};
    for (const [key, sport, kind, read] of DAY_FIELDS) {
      const value = best.fields[sport] ? read(best.fields[sport]) : null;
      if (value === null || value === undefined) continue;
      const slot = day[key] || { kind, total: 0, weight: 0 };
      slot.total += kind === 'sum' ? value : value * weight;
      slot.weight += weight;
      day[key] = slot;
    }
    days.set(date, day);
  }
  return [...days.entries()].sort(([a], [b]) => a.localeCompare(b)).map(([date, day]) => ({
    date,
    ...Object.fromEntries(Object.entries(day).map(([key, slot]) => [
      key, round(slot.kind === 'sum' ? slot.total : slot.total / slot.weight, 2),
    ])),
  }));
}

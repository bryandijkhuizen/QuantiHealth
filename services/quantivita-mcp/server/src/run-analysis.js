// Per-kilometre split analysis and run/walk segments for get_workout_details.
// Pure functions over the telemetry the app already syncs (kilometerSplits, heartRateSamples,
// speedSamples). Nothing here writes data.

export const DEFAULT_WALK_SPEED_MPS = 1.9; // ~8:45 min/km
export const DEFAULT_MIN_SEGMENT_SECONDS = 10;
// A speed sample is never stretched further than this over a gap in the series.
const MAX_SAMPLE_HOLD_SECONDS = 30;

export function walkSpeedThresholdMps(env = process.env) {
  const value = Number(env.QV_WALK_SPEED_MPS);
  return Number.isFinite(value) && value > 0 ? value : DEFAULT_WALK_SPEED_MPS;
}

const round = (value, digits = 2) => {
  if (value === null || value === undefined || !Number.isFinite(value)) return null;
  const factor = 10 ** digits;
  return Math.round(value * factor) / factor;
};
const toMs = (value) => {
  const time = Date.parse(String(value || ''));
  return Number.isFinite(time) ? time : null;
};
const iso = (ms) => new Date(ms).toISOString();

export function formatPace(minutesPerKm) {
  if (!Number.isFinite(minutesPerKm) || minutesPerKm <= 0) return null;
  let minutes = Math.floor(minutesPerKm);
  let seconds = Math.round((minutesPerKm - minutes) * 60);
  if (seconds === 60) { minutes += 1; seconds = 0; }
  return `${minutes}:${String(seconds).padStart(2, '0')}`;
}

function workoutBounds(workout) {
  const start = toMs(workout.startTime || workout.date);
  if (start === null) return null;
  const end = toMs(workout.workoutEndTime)
    ?? (Number(workout.elapsedDurationMinutes || workout.durationMinutes) > 0
      ? start + Number(workout.elapsedDurationMinutes || workout.durationMinutes) * 60_000
      : null);
  return end === null || end <= start ? null : { start, end };
}

function heartRateSeries(workout) {
  return (Array.isArray(workout.heartRateSamples) ? workout.heartRateSamples : [])
    .map((sample) => ({ t: toMs(sample.time), bpm: Number(sample.bpm) }))
    .filter((sample) => sample.t !== null && Number.isFinite(sample.bpm) && sample.bpm > 0)
    .sort((a, b) => a.t - b.t);
}

export function heartRateInWindow(series, start, end) {
  const inWindow = series.filter((sample) => sample.t >= start && sample.t < end);
  if (!inWindow.length) return { avgHeartRate: null, maxHeartRate: null };
  return {
    avgHeartRate: round(inWindow.reduce((sum, sample) => sum + sample.bpm, 0) / inWindow.length, 1),
    maxHeartRate: Math.max(...inWindow.map((sample) => sample.bpm)),
  };
}

/** Speed as a step function: each sample holds until the next one (capped), the last until the end. */
function speedIntervals(workout, bounds) {
  const samples = (Array.isArray(workout.speedSamples) ? workout.speedSamples : [])
    .map((sample) => ({ t: toMs(sample.time), v: Number(sample.metersPerSecond) }))
    .filter((sample) => sample.t !== null && Number.isFinite(sample.v) && sample.v >= 0)
    .sort((a, b) => a.t - b.t);
  if (samples.length < 2) return [];
  const intervals = [];
  samples.forEach((sample, index) => {
    const hold = MAX_SAMPLE_HOLD_SECONDS * 1000;
    // The first sample also covers the few seconds before it, back to the workout start.
    const start = index === 0 ? Math.max(bounds.start, sample.t - hold) : Math.max(sample.t, bounds.start);
    const next = index + 1 < samples.length ? samples[index + 1].t : bounds.end;
    const end = Math.min(next, sample.t + hold, bounds.end);
    if (end > start) intervals.push({ start, end, v: sample.v });
  });
  return intervals;
}

/**
 * Contiguous run/walk stretches. Intervals below the walk threshold are "walk"; stretches
 * shorter than minSegmentSeconds are folded into their neighbours.
 */
export function runWalkSegments(workout, {
  walkSpeedMps = DEFAULT_WALK_SPEED_MPS,
  minSegmentSeconds = DEFAULT_MIN_SEGMENT_SECONDS,
} = {}) {
  const bounds = workoutBounds(workout);
  if (!bounds) return [];
  const intervals = speedIntervals(workout, bounds);
  if (!intervals.length) return [];

  let segments = [];
  for (const interval of intervals) {
    const type = interval.v < walkSpeedMps ? 'walk' : 'run';
    const last = segments.at(-1);
    if (last && last.type === type) last.parts.push(interval);
    else segments.push({ type, start: interval.start, end: interval.end, parts: [interval] });
    segments.at(-1).end = interval.end;
  }

  // Fold short blips into the surrounding segment, shortest first, until none remain.
  const duration = (segment) => segment.end - segment.start;
  for (;;) {
    if (segments.length < 2) break;
    let index = -1;
    segments.forEach((segment, i) => {
      if (duration(segment) < minSegmentSeconds * 1000 && (index < 0 || duration(segment) < duration(segments[index]))) index = i;
    });
    if (index < 0) break;
    const before = segments[index - 1];
    const after = segments[index + 1];
    const target = !before ? after : !after ? before
      : before.type === after.type ? before
        : duration(before) >= duration(after) ? before : after;
    const absorbed = segments[index];
    target.parts.push(...absorbed.parts);
    target.start = Math.min(target.start, absorbed.start);
    target.end = Math.max(target.end, absorbed.end);
    segments.splice(index, 1);
    // Neighbours of the same type now touch: join them.
    segments = segments.reduce((joined, segment) => {
      const last = joined.at(-1);
      if (last && last.type === segment.type) {
        last.parts.push(...segment.parts);
        last.end = Math.max(last.end, segment.end);
      } else joined.push(segment);
      return joined;
    }, []);
  }

  const hr = heartRateSeries(workout);
  return segments.map((segment) => {
    const distance = segment.parts.reduce((sum, part) => sum + part.v * (part.end - part.start) / 1000, 0);
    const seconds = (segment.end - segment.start) / 1000;
    return {
      type: segment.type,
      startTime: iso(segment.start),
      endTime: iso(segment.end),
      durationSeconds: round(seconds, 0),
      distanceMeters: round(distance, 1),
      avgSpeedMps: round(seconds > 0 ? distance / seconds : null, 2),
      ...heartRateInWindow(hr, segment.start, segment.end),
    };
  });
}

function overlapSeconds(aStart, aEnd, bStart, bEnd) {
  return Math.max(0, Math.min(aEnd, bEnd) - Math.max(aStart, bStart)) / 1000;
}

/**
 * Adds pace, heart rate and walk time to each synced kilometre split. Split windows are the
 * workout start plus cumulative split durations; the app only syncs splits for workouts
 * without pauses, so that matches the real clock.
 */
export function analyzedSplits(workout, rawSplits, segments) {
  const bounds = workoutBounds(workout);
  const hr = heartRateSeries(workout);
  const walks = (segments || []).filter((segment) => segment.type === 'walk')
    .map((segment) => ({ start: toMs(segment.startTime), end: toMs(segment.endTime) }));
  let cursor = bounds?.start ?? null;
  return rawSplits.map((split) => {
    const seconds = Number(split.durationSeconds);
    const meters = Number(split.distanceMeters);
    const pace = split.paceMinPerKm ?? (seconds > 0 && meters > 0 ? (seconds / 60) / (meters / 1000) : null);
    const result = {
      ...split,
      paceMinPerKm: round(pace, 2),
      pace: formatPace(pace),
      avgHeartRate: null,
      maxHeartRate: null,
      walkSeconds: null,
      elevationGainMeters: numberOrNull(split.elevationGainMeters),
    };
    if (cursor !== null && seconds > 0) {
      const start = cursor;
      const end = cursor + seconds * 1000;
      cursor = end;
      result.startTime = iso(start);
      result.endTime = iso(end);
      Object.assign(result, heartRateInWindow(hr, start, end));
      if (segments?.length) {
        result.walkSeconds = round(walks.reduce((sum, walk) => sum + overlapSeconds(start, end, walk.start, walk.end), 0), 0);
      }
    }
    return result;
  });
}

function numberOrNull(value) {
  const number = Number(value);
  return value === null || value === undefined || !Number.isFinite(number) ? null : number;
}

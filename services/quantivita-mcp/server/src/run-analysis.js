// Per-kilometre split analysis and run/walk segments for get_workout_details.
// Pure functions over the telemetry the app already syncs (kilometerSplits, heartRateSamples,
// speedSamples). Nothing here writes data.

export const DEFAULT_WALK_SPEED_MPS = 1.9; // ~8:45 min/km
export const DEFAULT_STOP_SPEED_MPS = 0.8; // standing still, waiting at a crossing
export const DEFAULT_MIN_SEGMENT_SECONDS = 10;
// A first segment shorter than this (GPS settling, pressing start) joins the next one.
export const DEFAULT_MIN_START_SEGMENT_SECONDS = 15;
// A distance left after the last full kilometre below this is GPS noise, not a split.
const MIN_PARTIAL_SPLIT_METERS = 5;
// A partial split shorter than this gets no pace: a few metres over a few seconds gives
// nonsense like 29:25 min/km.
export const MIN_PACE_SPLIT_METERS = 50;
// A speed sample is never stretched further than this over a gap in the series.
const MAX_SAMPLE_HOLD_SECONDS = 30;

export function walkSpeedThresholdMps(env = process.env) {
  const value = Number(env.QV_WALK_SPEED_MPS);
  return Number.isFinite(value) && value > 0 ? value : DEFAULT_WALK_SPEED_MPS;
}

export function stopSpeedThresholdMps(env = process.env) {
  const value = Number(env.QV_STOP_SPEED_MPS);
  return Number.isFinite(value) && value >= 0 ? value : DEFAULT_STOP_SPEED_MPS;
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
 * Contiguous run/walk/stop stretches. Intervals below the stop threshold are "stop", below the
 * walk threshold "walk"; stretches shorter than minSegmentSeconds are folded into their
 * neighbours, and a first stretch shorter than minStartSegmentSeconds joins the next one.
 */
export function runWalkSegments(workout, {
  walkSpeedMps = DEFAULT_WALK_SPEED_MPS,
  stopSpeedMps = DEFAULT_STOP_SPEED_MPS,
  minSegmentSeconds = DEFAULT_MIN_SEGMENT_SECONDS,
  minStartSegmentSeconds = DEFAULT_MIN_START_SEGMENT_SECONDS,
} = {}) {
  const bounds = workoutBounds(workout);
  if (!bounds) return [];
  const intervals = speedIntervals(workout, bounds);
  if (!intervals.length) return [];

  let segments = [];
  for (const interval of intervals) {
    const type = interval.v < Math.min(stopSpeedMps, walkSpeedMps) ? 'stop' : interval.v < walkSpeedMps ? 'walk' : 'run';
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

  if (segments.length > 1 && duration(segments[0]) < minStartSegmentSeconds * 1000) {
    const [first, next] = segments;
    next.parts.unshift(...first.parts);
    next.start = first.start;
    segments.shift();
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
  const windows = (type) => (segments || []).filter((segment) => segment.type === type)
    .map((segment) => ({ start: toMs(segment.startTime), end: toMs(segment.endTime) }));
  const walks = windows('walk');
  const stops = windows('stop');
  const secondsIn = (list, start, end) => round(list.reduce((sum, item) => sum + overlapSeconds(start, end, item.start, item.end), 0), 0);
  let cursor = bounds?.start ?? null;
  const splits = [...rawSplits];
  // The app only syncs whole kilometres; the distance after the last one gets its own split
  // up to the workout end, so the splits cover the full run.
  const last = splits.at(-1);
  const coveredMeters = splits.reduce((sum, split) => sum + (Number(split.distanceMeters) || 0), 0);
  const coveredSeconds = splits.reduce((sum, split) => sum + (Number(split.durationSeconds) || 0), 0);
  const remainingMeters = Number(workout.distanceMeters) - coveredMeters;
  const remainingSeconds = bounds ? (bounds.end - bounds.start) / 1000 - coveredSeconds : 0;
  if (last && Number(last.distanceMeters) >= 990 && remainingMeters >= MIN_PARTIAL_SPLIT_METERS && remainingSeconds >= 1) {
    splits.push({
      kilometer: Number(last.kilometer ?? splits.length) + 1,
      durationSeconds: round(remainingSeconds, 0),
      paceMinPerKm: null,
      distanceMeters: round(remainingMeters, 1),
      partial: true,
    });
  }
  return splits.map((split) => {
    const seconds = Number(split.durationSeconds);
    const meters = Number(split.distanceMeters);
    const tooShort = meters > 0 && meters < MIN_PACE_SPLIT_METERS;
    const pace = tooShort ? null : split.paceMinPerKm ?? (seconds > 0 && meters > 0 ? (seconds / 60) / (meters / 1000) : null);
    const notes = tooShort ? [`Only ${round(meters, 1)} m: too short for a meaningful pace.`] : [];
    const result = {
      ...split,
      partial: split.partial === true || (Number(split.distanceMeters) > 0 && Number(split.distanceMeters) < 990),
      paceMinPerKm: round(pace, 2),
      pace: formatPace(pace),
      avgHeartRate: null,
      maxHeartRate: null,
      walkSeconds: null,
      stopSeconds: null,
      elevationGainMeters: numberOrNull(split.elevationGainMeters),
    };
    if (cursor !== null && seconds > 0) {
      const start = cursor;
      const end = cursor + seconds * 1000;
      cursor = end;
      result.startTime = iso(start);
      result.endTime = iso(end);
      Object.assign(result, heartRateInWindow(hr, start, end));
      if (result.avgHeartRate === null) notes.push('No heart-rate data in this split.');
      if (segments?.length) {
        result.walkSeconds = secondsIn(walks, start, end);
        result.stopSeconds = secondsIn(stops, start, end);
      }
    }
    if (notes.length) result.note = notes.join(' ');
    return result;
  });
}

function numberOrNull(value) {
  const number = Number(value);
  return value === null || value === undefined || !Number.isFinite(number) ? null : number;
}

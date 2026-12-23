// get_metric_history: one daily metric over time, read straight from the daily rows so a
// trend never needs the multi-megabyte summary:latest document. Read-only.
import { sportMetricDays } from './sport-metrics.js';

export const METRIC_HISTORY_METRICS = Object.freeze({
  vo2Max: { unit: 'ml/kg/min', keys: ['vo2Max', 'vo2max', 'vo2MaxMlKgMin'], source: (day) => day.vo2MaxSource || 'healthkit' },
  restingHeartBpm: { unit: 'bpm', keys: ['restingHeartBpm', 'restingHeartRate'], source: () => 'healthkit' },
  hrvMs: { unit: 'ms', keys: ['hrvMs', 'hrv'], source: () => 'healthkit' },
  bodyMassKg: { unit: 'kg', keys: ['bodyMassKg'], source: () => 'healthkit' },
  sleepMinutes: { unit: 'min', keys: ['sleepMinutes'], source: () => 'healthkit' },
  recoveryScore: { unit: 'score', keys: ['recoveryScore'], source: () => 'quantivita' },
  strainScore: { unit: 'percent', keys: ['strainScore'], source: () => 'quantivita', allowZero: true },
  // Built per day from the synced workouts (sport-metrics.js), not from the daily rows.
  runningDistanceKm: { unit: 'km', keys: ['runningDistanceKm'], source: () => 'healthkit-workouts', workouts: true },
  runningSpeedKmh: { unit: 'km/h', keys: ['runningSpeedKmh'], source: () => 'healthkit-workouts', workouts: true },
  runningCadenceSpm: { unit: 'steps/min', keys: ['runningCadenceSpm'], source: () => 'healthkit-workouts', workouts: true },
  runningPowerWatts: { unit: 'W', keys: ['runningPowerWatts'], source: () => 'healthkit-workouts', workouts: true },
  runningStrideLengthMeters: { unit: 'm', keys: ['runningStrideLengthMeters'], source: () => 'healthkit-workouts', workouts: true },
  runningGroundContactTimeMs: { unit: 'ms', keys: ['runningGroundContactTimeMs'], source: () => 'healthkit-workouts', workouts: true },
  runningVerticalOscillationCm: { unit: 'cm', keys: ['runningVerticalOscillationCm'], source: () => 'healthkit-workouts', workouts: true },
  swimmingDistanceMeters: { unit: 'm', keys: ['swimmingDistanceMeters'], source: () => 'healthkit-workouts', workouts: true },
  swimmingStrokeCount: { unit: 'strokes', keys: ['swimmingStrokeCount'], source: () => 'healthkit-workouts', workouts: true },
  swimmingPacePer100mSeconds: { unit: 's/100m', keys: ['swimmingPacePer100mSeconds'], source: () => 'healthkit-workouts', workouts: true },
  swimmingSwolf: { unit: 'swolf', keys: ['swimmingSwolf'], source: () => 'healthkit-workouts', workouts: true },
});

export const METRIC_HISTORY_AGGREGATES = Object.freeze(['none', 'week', 'month']);
export const METRIC_HISTORY_DEFAULT_DAYS = 90;
const DAY_MS = 86_400_000;

const round2 = (value) => Math.round(value * 100) / 100;
const isYmd = (value) => /^\d{4}-\d{2}-\d{2}$/.test(String(value || ''));
const ymd = (time) => new Date(time).toISOString().slice(0, 10);

function valueFor(day, keys, allowZero = false) {
  for (const key of keys) {
    const raw = day?.[key];
    if (raw === null || raw === undefined || raw === '') continue;
    const number = Number(raw);
    if (Number.isFinite(number) && (number > 0 || (allowZero && number === 0))) return { key, value: number };
  }
  return null;
}

/** ISO week start (Monday) for a YYYY-MM-DD date. */
export function isoWeekStart(date) {
  const time = Date.parse(`${date}T00:00:00Z`);
  const weekday = (new Date(time).getUTCDay() + 6) % 7;
  return ymd(time - weekday * DAY_MS);
}

function periodStartFor(date, aggregate) {
  if (aggregate === 'week') return isoWeekStart(date);
  if (aggregate === 'month') return `${date.slice(0, 7)}-01`;
  return date;
}

function periodEndFor(periodStart, aggregate) {
  if (aggregate === 'week') return ymd(Date.parse(`${periodStart}T00:00:00Z`) + 6 * DAY_MS);
  const [year, month] = periodStart.split('-').map(Number);
  return ymd(Date.UTC(year, month, 0)); // day 0 of the next month = last day of this one
}

/** `workouts` is only read for the running/swimming metrics (days with such a session). */
export function metricHistory(daily, { metric, from, to, aggregate = 'none' } = {}, now = Date.now(), workouts = []) {
  const spec = METRIC_HISTORY_METRICS[metric];
  if (!spec) throw new Error(`Unknown metric: ${metric}. Use one of ${Object.keys(METRIC_HISTORY_METRICS).join(', ')}.`);
  if (!METRIC_HISTORY_AGGREGATES.includes(aggregate)) throw new Error(`Unknown aggregate: ${aggregate}. Use none, week or month.`);
  const toDate = isYmd(to) ? to : String(to || '').slice(0, 10) || ymd(now);
  const fromDate = isYmd(from)
    ? from
    : String(from || '').slice(0, 10) || ymd(Date.parse(`${toDate}T00:00:00Z`) - (METRIC_HISTORY_DEFAULT_DAYS - 1) * DAY_MS);
  if (!isYmd(fromDate) || !isYmd(toDate)) throw new Error('from/to must be dates (YYYY-MM-DD).');

  const measured = [];
  for (const day of (spec.workouts ? sportMetricDays(workouts) : daily) || []) {
    if (!isYmd(day?.date) || day.date < fromDate || day.date > toDate) continue;
    const hit = valueFor(day, spec.keys, spec.allowZero);
    if (!hit) continue;
    const point = { date: day.date, value: round2(hit.value), source: spec.source(day) };
    const measuredAt = day[`${hit.key}MeasuredAt`] ?? day[`${metric}MeasuredAt`];
    if (measuredAt) point.measuredAt = measuredAt;
    measured.push(point);
  }
  measured.sort((a, b) => a.date.localeCompare(b.date));

  let points = measured;
  if (aggregate !== 'none') {
    const buckets = new Map();
    for (const point of measured) {
      const key = periodStartFor(point.date, aggregate);
      const bucket = buckets.get(key) || { values: [], sources: new Set() };
      bucket.values.push(point.value);
      bucket.sources.add(point.source);
      buckets.set(key, bucket);
    }
    // periodStart stays the calendar start of the week/month; a period cut by from/to is
    // marked partial, with coveredFrom/coveredTo giving the dates it actually spans.
    points = [...buckets.entries()].map(([periodStart, { values, sources }]) => {
      const periodEnd = periodEndFor(periodStart, aggregate);
      const coveredFrom = periodStart < fromDate ? fromDate : periodStart;
      const coveredTo = periodEnd > toDate ? toDate : periodEnd;
      return {
        periodStart,
        periodEnd,
        partial: coveredFrom !== periodStart || coveredTo !== periodEnd,
        coveredFrom,
        coveredTo,
        value: round2(values.reduce((sum, value) => sum + value, 0) / values.length),
        min: round2(Math.min(...values)),
        max: round2(Math.max(...values)),
        count: values.length,
        source: [...sources].join('+'),
      };
    });
  }

  const values = measured.map((point) => point.value);
  return {
    metric,
    unit: spec.unit,
    aggregate,
    from: fromDate,
    to: toDate,
    count: points.length,
    measuredDays: measured.length,
    summary: values.length
      ? {
          first: values[0],
          latest: values.at(-1),
          change: round2(values.at(-1) - values[0]),
          min: round2(Math.min(...values)),
          max: round2(Math.max(...values)),
          mean: round2(values.reduce((sum, value) => sum + value, 0) / values.length),
        }
      : null,
    points,
  };
}

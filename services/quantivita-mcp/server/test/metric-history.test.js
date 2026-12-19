import assert from 'node:assert/strict';
import test from 'node:test';
import { isoWeekStart, metricHistory } from '../src/metric-history.js';

const NOW = Date.parse('2026-12-18T10:00:00Z');
const daily = [
  { date: '2026-08-01', vo2Max: 40.123 },
  { date: '2026-11-30', vo2Max: 41.0, vo2MaxMeasuredAt: '2026-11-30T08:00:00Z', vo2MaxSource: 'healthkit', restingHeartBpm: 58 },
  { date: '2026-12-01', vo2Max: 41.5, restingHeartBpm: 0 },
  { date: '2026-12-02', restingHeartBpm: 56 },
  { date: '2026-12-06', vo2Max: 42.004 },
  { date: '2026-12-07', vo2Max: 42.5, strainScore: 0 },
  { date: '2026-12-17', vo2Max: null, bodyMassKg: 77.2 },
];

test('daily values in the default 90-day window, skipping days without a measurement', () => {
  const result = metricHistory(daily, { metric: 'vo2Max' }, NOW);
  assert.equal(result.from, '2026-09-20');
  assert.equal(result.to, '2026-12-18');
  assert.deepEqual(result.points.map((p) => p.date), ['2026-11-30', '2026-12-01', '2026-12-06', '2026-12-07']);
  assert.deepEqual(result.points[0], { date: '2026-11-30', value: 41, source: 'healthkit', measuredAt: '2026-11-30T08:00:00Z' });
  assert.equal(result.points[2].value, 42);
  assert.deepEqual(result.summary, { first: 41, latest: 42.5, change: 1.5, min: 41, max: 42.5, mean: 41.75 });
});

test('zero is "no measurement" for vitals but a real value for strain', () => {
  assert.deepEqual(metricHistory(daily, { metric: 'restingHeartBpm' }, NOW).points.map((p) => p.value), [58, 56]);
  assert.deepEqual(metricHistory(daily, { metric: 'strainScore' }, NOW).points.map((p) => p.value), [0]);
});

test('ISO weeks start on Monday', () => {
  assert.equal(isoWeekStart('2026-11-30'), '2026-11-30'); // Monday
  assert.equal(isoWeekStart('2026-12-06'), '2026-11-30'); // Sunday
  assert.equal(isoWeekStart('2026-12-07'), '2026-12-07');
  assert.equal(isoWeekStart('2027-01-01'), '2026-12-28');
});

test('week aggregation: mean, min, max and count per ISO week', () => {
  const result = metricHistory(daily, { metric: 'vo2Max', aggregate: 'week' }, NOW);
  assert.deepEqual(result.points, [
    { periodStart: '2026-11-30', periodEnd: '2026-12-06', partial: false, coveredFrom: '2026-11-30', coveredTo: '2026-12-06', value: 41.5, min: 41, max: 42, count: 3, source: 'healthkit' },
    { periodStart: '2026-12-07', periodEnd: '2026-12-13', partial: false, coveredFrom: '2026-12-07', coveredTo: '2026-12-13', value: 42.5, min: 42.5, max: 42.5, count: 1, source: 'healthkit' },
  ]);
});

test('month aggregation over an explicit range', () => {
  const result = metricHistory(daily, { metric: 'vo2Max', aggregate: 'month', from: '2026-01-01', to: '2026-12-31' }, NOW);
  assert.deepEqual(result.points.map((p) => [p.periodStart, p.value, p.count]), [
    ['2026-08-01', 40.12, 1], ['2026-11-01', 41, 1], ['2026-12-01', 42, 3],
  ]);
});

test('periods cut by from/to are marked partial with the dates they cover', () => {
  // from on a Wednesday: the first ISO week starts two days earlier.
  const week = metricHistory(daily, { metric: 'vo2Max', aggregate: 'week', from: '2026-12-02', to: '2026-12-09' }, NOW);
  assert.deepEqual(week.points.map((p) => [p.periodStart, p.partial, p.coveredFrom, p.coveredTo]), [
    ['2026-11-30', true, '2026-12-02', '2026-12-06'],
    ['2026-12-07', true, '2026-12-07', '2026-12-09'],
  ]);
  const month = metricHistory(daily, { metric: 'vo2Max', aggregate: 'month', from: '2026-01-01', to: '2026-12-18' }, NOW);
  assert.deepEqual(month.points.map((p) => [p.periodStart, p.periodEnd, p.partial]), [
    ['2026-08-01', '2026-08-31', false], ['2026-11-01', '2026-11-30', false], ['2026-12-01', '2026-12-31', true],
  ]);
});

test('rejects unknown metrics and aggregates', () => {
  assert.throws(() => metricHistory(daily, { metric: 'steps' }), /Unknown metric/);
  assert.throws(() => metricHistory(daily, { metric: 'vo2Max', aggregate: 'year' }), /Unknown aggregate/);
});

test('a year of daily values stays well under 50 KB', () => {
  const year = Array.from({ length: 365 }, (_, i) => ({
    date: new Date(Date.parse('2026-01-01') + i * 86_400_000).toISOString().slice(0, 10),
    vo2Max: 40 + i / 100 + 0.123456, vo2MaxMeasuredAt: '2026-01-01T07:12:33Z', vo2MaxSource: 'healthkit',
  }));
  const result = metricHistory(year, { metric: 'vo2Max', from: '2026-01-01', to: '2026-12-31' }, NOW);
  assert.equal(result.points.length, 365);
  assert.ok(JSON.stringify(result).length < 50_000, `size ${JSON.stringify(result).length}`);
});

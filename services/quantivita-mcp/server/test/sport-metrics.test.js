import assert from 'node:assert/strict';
import test from 'node:test';
import { runningMetrics, swimmingMetrics, sportMetricFields, sportMetricDays } from '../src/sport-metrics.js';
import { metricHistory } from '../src/metric-history.js';

const run = {
  id: 'run', typeCode: 1, startTime: '2026-12-20T08:00:00Z', durationMinutes: 30, distanceMeters: 5400,
  runningSpeedMetersPerSecond: 3.04, maxRunningSpeedMetersPerSecond: 4.4, cadenceStepsPerMinute: 168.4,
  runningPowerWatts: 243.6, maxRunningPowerWatts: 410, runningStrideLengthMeters: 1.084,
  runningGroundContactTimeMilliseconds: 251.3, runningVerticalOscillationMeters: 0.0912,
};
const swim = {
  id: 'swim', typeCode: 4, startTime: '2026-12-21T07:00:00Z', durationMinutes: 20, distanceMeters: 1000,
  swimmingDistanceMeters: 1000, swimmingStrokeCount: 640, swimmingLocationType: 'pool', swimmingLapLengthMeters: 25,
  swimLaps: [
    { startTime: '2026-12-21T07:00:00Z', endTime: '2026-12-21T07:00:28Z', durationSeconds: 28, strokeStyle: 'freestyle', strokeCount: 16 },
    { startTime: '2026-12-21T07:00:28Z', endTime: '2026-12-21T07:01:00Z', durationSeconds: 32, strokeStyle: 'freestyle', strokeCount: 18 },
    { startTime: '2026-12-21T07:01:10Z', endTime: '2026-12-21T07:01:50Z', durationSeconds: 40, strokeStyle: 'breaststroke' },
  ],
};

test('running metrics come from the Apple Health fields, in readable units', () => {
  assert.deepEqual(runningMetrics(run), {
    distanceMeters: 5400, avgSpeedMps: 3.04, avgSpeedKmh: 10.94, avgSpeedSource: 'healthkit-running-speed',
    maxSpeedMps: 4.4, cadenceStepsPerMinute: 168.4, avgPowerWatts: 244, maxPowerWatts: 410,
    strideLengthMeters: 1.08, groundContactTimeMs: 251, verticalOscillationCm: 9.1,
  });
});

test('a run from an older app build still gets distance and speed, the rest stays null', () => {
  const metrics = runningMetrics({ typeCode: 1, durationMinutes: 30, distanceMeters: 5400 });
  assert.equal(metrics.avgSpeedMps, 3);
  assert.equal(metrics.avgSpeedSource, 'distance-over-duration');
  assert.equal(metrics.avgPowerWatts, null);
  assert.equal(metrics.cadenceStepsPerMinute, null);
  assert.equal(runningMetrics({ typeCode: 3, distanceMeters: 20_000, durationMinutes: 60 }), null);
  assert.deepEqual(sportMetricFields({ typeCode: 5, durationMinutes: 45 }), {});
});

test('swimming metrics: strokes, pace per 100 m, SWOLF per measured length', () => {
  const metrics = swimmingMetrics(swim, { includeLaps: true });
  assert.equal(metrics.distanceMeters, 1000);
  assert.equal(metrics.strokeCount, 640);
  assert.equal(metrics.locationType, 'pool');
  assert.equal(metrics.lapCount, 3);
  assert.equal(metrics.pacePer100m, '2:00');
  assert.equal(metrics.avgStrokesPerLap, 17);
  assert.equal(metrics.avgSwolf, 47); // (28+16 + 32+18) / 2; the length without strokes has none
  assert.equal(metrics.strokeRatePerMinute, 34);
  assert.deepEqual(metrics.strokeStyleLaps, { freestyle: 2, breaststroke: 1 });
  assert.deepEqual(metrics.laps[2], {
    index: 3, startTime: '2026-12-21T07:01:10Z', durationSeconds: 40, distanceMeters: 25,
    strokeStyle: 'breaststroke', strokeCount: null, swolf: null,
  });
  assert.equal(swimmingMetrics(swim).laps, undefined);
});

test('open water or an older build: no lengths, no SWOLF, stroke rate over the whole swim', () => {
  const metrics = swimmingMetrics({ typeCode: 4, durationMinutes: 30, distanceMeters: 1500, swimmingStrokeCount: 900, swimmingLocationType: 'openWater' });
  assert.equal(metrics.avgSwolf, null);
  assert.equal(metrics.lapCount, null);
  assert.equal(metrics.strokeRatePerMinute, 30);
  assert.equal(metrics.strokeRateBasis, 'whole-workout');
  assert.equal(swimmingMetrics({ typeCode: 4, durationMinutes: 30, distanceMeters: 1500 }).strokeCount, null);
});

test('daily sport metrics count a duplicated session once and feed get_metric_history', () => {
  const stravaCopy = { id: 'run-strava', typeCode: 1, startTime: '2026-12-20T08:00:40Z', durationMinutes: 30, distanceMeters: 5390 };
  const second = { ...run, id: 'run-2', startTime: '2026-12-20T18:00:00Z', durationMinutes: 10, distanceMeters: 1600, runningPowerWatts: 204, runningSpeedMetersPerSecond: 2.67 };
  const days = sportMetricDays([run, stravaCopy, second, swim]);
  assert.deepEqual(days.map((day) => day.date), ['2026-12-20', '2026-12-21']);
  assert.equal(days[0].runningDistanceKm, 7);
  assert.equal(days[0].runningPowerWatts, 234); // (244 * 30 + 204 * 10) / 40
  assert.equal(days[1].swimmingStrokeCount, 640);
  assert.equal(days[1].swimmingSwolf, 47);
  const now = Date.parse('2026-12-22T10:00:00Z');
  const history = metricHistory([], { metric: 'runningDistanceKm' }, now, [run, stravaCopy, second, swim]);
  assert.deepEqual(history.points, [{ date: '2026-12-20', value: 7, source: 'healthkit-workouts' }]);
  assert.equal(metricHistory([{ date: '2026-12-20', vo2Max: 42 }], { metric: 'vo2Max' }, now, [run]).points[0].value, 42);
  assert.equal(metricHistory([], { metric: 'swimmingStrokeCount' }, now).count, 0);
});

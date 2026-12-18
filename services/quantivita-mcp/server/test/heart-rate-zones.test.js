import assert from 'node:assert/strict';
import test from 'node:test';
import { buildZones, estimateMaxHeartRate, normalizeHeartRateSettings, resolveHeartRateSettings, sustainedMaxHeartRate, timeInZones } from '../src/heart-rate-zones.js';
import { runFixture } from './fixtures/run-2026-12-18.js';

test('zones from max heart rate are contiguous', () => {
  const { basis, zones } = buildZones({ maxHeartRate: 190 });
  assert.equal(basis, 'maxHeartRate');
  assert.deepEqual(zones.map((z) => [z.minBpm, z.maxBpm]), [[null, 113], [114, 132], [133, 151], [152, 170], [171, 190]]);
});

test('zones from lactate threshold use % of LTHR', () => {
  const { basis, zones } = buildZones({ maxHeartRate: 190, lactateThresholdHeartRate: 170 });
  assert.equal(basis, 'lactateThresholdHeartRate');
  assert.deepEqual(zones.map((z) => [z.minBpm, z.maxBpm]), [[null, 144], [145, 152], [153, 161], [162, 169], [170, 190]]);
});

test('without settings, max HR is estimated from workouts and the easy ceiling defaults to 150', () => {
  const resolved = resolveHeartRateSettings({}, { observedMaxHeartRate: 186.4 });
  assert.equal(resolved.maxHeartRate, 186);
  assert.equal(resolved.maxHeartRateSource, 'observed');
  assert.equal(resolved.easyCeilingBpm, 150);
  assert.equal(resolved.easyCeilingSource, 'default');
  assert.ok(resolved.note);
  assert.equal(resolveHeartRateSettings({ maxHeartRate: 192 }, { observedMaxHeartRate: 186 }).maxHeartRateSource, 'settings');
});

test('settings validation', () => {
  assert.equal(normalizeHeartRateSettings({ maxHeartRate: '191' }).maxHeartRate, 191);
  assert.throws(() => normalizeHeartRateSettings({ maxHeartRate: 40 }), /between 80 and 230/);
  assert.throws(() => normalizeHeartRateSettings({ maxHeartRate: 180, lactateThresholdHeartRate: 185 }), /below maxHeartRate/);
  assert.equal(normalizeHeartRateSettings({ lactateThresholdHeartRate: null }, { lactateThresholdHeartRate: 170 }).lactateThresholdHeartRate, null);
});

test('time in zones and above the easy ceiling for the 18 Dec run', () => {
  // Fixture HR: 140 bpm for the first 450 s (one 170 spike), then +5 bpm every 450 s up to 160.
  const resolved = resolveHeartRateSettings({ maxHeartRate: 190, easyCeilingBpm: 150 });
  const result = timeInZones(runFixture(), resolved);
  const total = Object.values(result.timeInZonesSeconds).reduce((sum, value) => sum + value, 0);
  assert.equal(total, 2231);
  assert.equal(result.timeInZonesSeconds.z5, 0);
  assert.equal(result.timeInZonesSeconds.z4, 10 + 450 + 431); // spike + 155 and 160 bpm blocks
  // >150 bpm: the 170 spike, the 155 block (1350–1800 s) and the 160 block (1800–2231 s).
  assert.equal(result.timeAboveEasyCeilingSeconds, 10 + 450 + 431);
  assert.equal(timeInZones({ startTime: '2026-12-18T09:00:00Z' }, resolved), null);
});

const series = (start, values, stepSeconds = 5) => values.map((bpm, i) => ({ time: new Date(Date.parse(start) + i * stepSeconds * 1000).toISOString(), bpm }));

test('a single optical spike does not set the sustained max', () => {
  // 182 bpm held for 20 s, then one 201 spike.
  const samples = series('2026-12-06T10:00:00Z', [170, 180, 182, 183, 182, 184, 201, 175, 170]);
  assert.equal(sustainedMaxHeartRate(samples), 182);
  assert.equal(sustainedMaxHeartRate(series('2026-12-06T10:00:00Z', [150, 201])), null);
});

test('max HR estimate: cardio only, plausible values, with the source workout', () => {
  const now = Date.parse('2026-12-18T12:00:00Z');
  const workouts = [
    { id: 'run-6', typeCode: 1, startTime: '2026-12-06T09:57:31Z', heartRateSamples: series('2026-12-06T10:30:00Z', [180, 184, 185, 186, 185, 201, 170]) },
    { id: 'strength', typeCode: 5, startTime: '2026-12-10T08:35:58Z', heartRateSamples: series('2026-12-10T09:00:00Z', [195, 196, 197, 196, 195]) },
    { id: 'glitch-ride', typeCode: 3, startTime: '2026-12-02T11:22:03Z', heartRateSamples: series('2026-12-02T11:30:00Z', [215, 216, 217, 216, 215]) },
    { id: 'old-run', typeCode: 1, startTime: '2025-06-01T09:00:00Z', heartRateSamples: series('2025-06-01T09:10:00Z', [190, 191, 192, 191, 190]) },
  ];
  const estimate = estimateMaxHeartRate(workouts, { now });
  assert.deepEqual(estimate, { value: 185, workoutId: 'run-6', date: '2026-12-06', method: 'sustained-15s', ceilingBpm: 210 });
  // Age-based ceiling: born 1996 → 30 → 220 − 30 + 15 = 205.
  assert.equal(estimateMaxHeartRate(workouts, { now, birthYear: 1996 }).ceilingBpm, 205);
  const resolved = resolveHeartRateSettings({}, { observed: estimate });
  assert.equal(resolved.maxHeartRate, 185);
  assert.equal(resolved.maxHeartRateWorkoutId, 'run-6');
  assert.equal(resolved.maxHeartRateDate, '2026-12-06');
  assert.equal(resolveHeartRateSettings({ maxHeartRate: 190 }, { observed: estimate }).maxHeartRateWorkoutId, null);
});

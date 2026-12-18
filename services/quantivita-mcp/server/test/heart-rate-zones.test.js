import assert from 'node:assert/strict';
import test from 'node:test';
import { buildZones, normalizeHeartRateSettings, resolveHeartRateSettings, timeInZones } from '../src/heart-rate-zones.js';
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

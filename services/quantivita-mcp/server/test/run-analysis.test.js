import assert from 'node:assert/strict';
import test from 'node:test';
import { analyzedSplits, formatPace, runWalkSegments, walkSpeedThresholdMps } from '../src/run-analysis.js';
import { runFixture, WALKS, START } from './fixtures/run-2026-12-18.js';

const rawSplits = (workout) => workout.kilometerSplits.map((split, index) => ({ kilometer: index + 1, ...split }));

test('segments: 8 walk breaks between 9 run stretches, short blips folded in', () => {
  const segments = runWalkSegments(runFixture());
  const walks = segments.filter((segment) => segment.type === 'walk');
  assert.equal(walks.length, 8);
  assert.equal(segments.length, 17);
  assert.deepEqual(segments.map((s) => s.type), ['run', ...Array(8).fill(['walk', 'run']).flat()]);
  walks.forEach((walk, index) => {
    const [offset, length] = WALKS[index];
    assert.equal(walk.startTime, new Date(START + offset * 1000).toISOString());
    assert.equal(walk.durationSeconds, length);
    assert.equal(walk.avgSpeedMps, 1.4);
    assert.equal(walk.distanceMeters, Math.round(length * 1.4 * 10) / 10);
  });
  // Segments tile the workout without gaps.
  for (let i = 1; i < segments.length; i += 1) assert.equal(segments[i].startTime, segments[i - 1].endTime);
  assert.equal(segments[0].maxHeartRate, 170);
  assert.ok(segments.every((s) => s.avgHeartRate > 0 && s.maxHeartRate >= s.avgHeartRate));
});

test('a blip shorter than the minimum becomes its own segment when the minimum is lowered', () => {
  const segments = runWalkSegments(runFixture(), { minSegmentSeconds: 1 });
  assert.equal(segments.filter((segment) => segment.type === 'walk').length, 9);
});

test('walk threshold is configurable', () => {
  assert.equal(walkSpeedThresholdMps({}), 1.9);
  assert.equal(walkSpeedThresholdMps({ QV_WALK_SPEED_MPS: '1.5' }), 1.5);
  assert.equal(walkSpeedThresholdMps({ QV_WALK_SPEED_MPS: 'nope' }), 1.9);
  // Above the walk speed: everything is walking.
  assert.equal(runWalkSegments(runFixture(), { walkSpeedMps: 3 }).length, 1);
});

test('splits get pace, heart rate and walk seconds from their own time window', () => {
  const workout = runFixture();
  const splits = analyzedSplits(workout, rawSplits(workout), runWalkSegments(workout));
  assert.deepEqual(splits.map((s) => s.pace), ['7:02', '7:10', '7:55', '7:30', '7:20']);
  assert.deepEqual(splits.map((s) => s.paceMinPerKm), [7.03, 7.17, 7.92, 7.5, 7.33]);
  assert.deepEqual(splits.map((s) => s.walkSeconds), [0, 60, 117, 120, 153]);
  assert.equal(splits.reduce((sum, s) => sum + s.walkSeconds, 0), 450);
  assert.equal(splits[0].maxHeartRate, 170);
  assert.equal(splits[1].maxHeartRate, 145);
  assert.equal(splits[0].startTime, '2026-12-18T09:39:10.000Z');
  assert.equal(splits[1].startTime, '2026-12-18T09:46:12.000Z');
  assert.ok(splits.every((s) => s.avgHeartRate > 0));
  assert.ok(splits.every((s) => s.elevationGainMeters === null));
});

test('splits without telemetry still get pace but no invented heart rate or walk time', () => {
  const splits = analyzedSplits({ startTime: '2026-12-18T09:39:10Z', durationMinutes: 10 }, [{ durationSeconds: 300, distanceMeters: 1000 }], []);
  assert.equal(splits[0].pace, '5:00');
  assert.equal(splits[0].avgHeartRate, null);
  assert.equal(splits[0].walkSeconds, null);
});

test('formatPace rounds seconds and carries into minutes', () => {
  assert.equal(formatPace(7.0333), '7:02');
  assert.equal(formatPace(6.999), '7:00');
  assert.equal(formatPace(null), null);
});

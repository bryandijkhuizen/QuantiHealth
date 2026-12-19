import assert from 'node:assert/strict';
import test from 'node:test';
import { analyzedSplits, formatPace, runWalkSegments, stopSpeedThresholdMps, walkSpeedThresholdMps } from '../src/run-analysis.js';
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
  const full = splits.slice(0, 5);
  assert.deepEqual(full.map((s) => s.pace), ['7:02', '7:10', '7:55', '7:30', '7:20']);
  assert.deepEqual(full.map((s) => s.paceMinPerKm), [7.03, 7.17, 7.92, 7.5, 7.33]);
  assert.deepEqual(splits.map((s) => s.walkSeconds), [0, 60, 117, 120, 153, 0]);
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

test('the distance after the last full kilometre becomes a partial split up to the workout end', () => {
  const workout = runFixture();
  const splits = analyzedSplits(workout, rawSplits(workout), runWalkSegments(workout));
  assert.equal(splits.length, 6);
  assert.ok(splits.slice(0, 5).every((s) => s.partial === false));
  const partial = splits[5];
  assert.deepEqual(
    [partial.kilometer, partial.partial, partial.distanceMeters, partial.durationSeconds, partial.endTime],
    [6, true, 8.5, 14, workout.workoutEndTime.replace('Z', '.000Z')],
  );
  assert.equal(partial.startTime, splits[4].endTime);
  // 8.5 m is too short for a pace: null plus a note, still partial.
  assert.deepEqual([partial.paceMinPerKm, partial.pace], [null, null]);
  assert.match(partial.note, /too short for a meaningful pace/);
  assert.ok(splits.slice(0, 5).every((s) => s.note === undefined));
  // Splits now cover the full distance and duration.
  assert.equal(splits.reduce((sum, s) => sum + s.distanceMeters, 0), workout.distanceMeters);
  // No partial split when the workout distance is unknown or already covered.
  assert.equal(analyzedSplits({ ...workout, distanceMeters: 5000 }, rawSplits(workout), []).length, 5);
  assert.equal(analyzedSplits({ ...workout, distanceMeters: undefined }, rawSplits(workout), []).length, 5);
});

test('standing still is a stop segment, not a walk', () => {
  const workout = runFixture();
  // Replace the 60 s walk break at 640 s with a 30 s stop followed by 30 s walking.
  workout.speedSamples = workout.speedSamples.map((sample) => {
    const offset = (Date.parse(sample.time) - START) / 1000;
    return offset >= 640 && offset < 670 ? { ...sample, metersPerSecond: 0.3 } : sample;
  });
  const segments = runWalkSegments(workout);
  const stop = segments.filter((s) => s.type === 'stop');
  assert.equal(stop.length, 1);
  assert.equal(stop[0].durationSeconds, 30);
  assert.equal(stop[0].startTime, new Date(START + 640_000).toISOString());
  assert.equal(segments.filter((s) => s.type === 'walk').length, 8);
  const splits = analyzedSplits(workout, rawSplits(workout), segments);
  assert.deepEqual(splits.map((s) => s.stopSeconds), [0, 30, 0, 0, 0, 0]);
  assert.deepEqual(splits.map((s) => s.walkSeconds), [0, 30, 117, 120, 153, 0]);
  assert.equal(stopSpeedThresholdMps({}), 0.8);
  assert.equal(stopSpeedThresholdMps({ QV_STOP_SPEED_MPS: '0.5' }), 0.5);
});

test('a first segment shorter than 15 s joins the next one', () => {
  const workout = runFixture();
  // 12 s of walking at the very start (GPS settling) before the run begins.
  workout.speedSamples = [
    { time: workout.startTime, metersPerSecond: 1.2 },
    ...workout.speedSamples.filter((sample) => Date.parse(sample.time) - START >= 12_000)
      .map((sample, index) => (index === 0 ? { ...sample, time: new Date(START + 12_000).toISOString() } : sample)),
  ];
  const segments = runWalkSegments(workout);
  assert.equal(segments[0].type, 'run');
  assert.equal(segments[0].startTime, new Date(START).toISOString());
  assert.equal(runWalkSegments(workout, { minStartSegmentSeconds: 0 })[0].type, 'walk');
});

test('a partial split of 50 m or more keeps its pace', () => {
  const workout = { ...runFixture(), distanceMeters: 5060 };
  const partial = analyzedSplits(workout, rawSplits(workout), runWalkSegments(workout)).at(-1);
  assert.deepEqual([partial.partial, partial.distanceMeters, partial.pace, partial.note], [true, 60, '3:53', undefined]);
});

test('a split without heart-rate samples says so instead of leaving a silent gap', () => {
  const workout = runFixture();
  // No HR during the first 7 minutes (like a strap that connects late).
  workout.heartRateSamples = workout.heartRateSamples.filter((sample) => Date.parse(sample.time) - START >= 430_000);
  const splits = analyzedSplits(workout, rawSplits(workout), runWalkSegments(workout));
  assert.equal(splits[0].avgHeartRate, null);
  assert.equal(splits[0].note, 'No heart-rate data in this split.');
  assert.ok(splits[1].avgHeartRate > 0);
  assert.equal(splits[1].note, undefined);
});

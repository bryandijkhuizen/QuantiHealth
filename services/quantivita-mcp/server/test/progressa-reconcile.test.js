import assert from 'node:assert/strict';
import test from 'node:test';
import { attachProgressaToHealthWorkouts, foldStandaloneProgressa } from '../src/progressa-reconcile.js';

test('matches by apple_health_workout_id even when the time-overlap heuristic would pick a different workout', () => {
  const current = [
    { id: 'hk-1', source: 'healthkit', title: 'Lift', startTime: '2026-12-05T18:00:00.000Z', durationMinutes: 30 },
    // A second health workout much closer in time to the link below, which the old
    // time-only heuristic would have matched instead of the identifier-correct one.
    { id: 'hk-2', source: 'healthkit', title: 'Walk', startTime: '2026-12-05T18:00:02.000Z', durationMinutes: 30 },
  ];
  const linkedProgressa = [
    {
      externalWorkoutId: 'p1',
      title: 'Leg day',
      appleHealthWorkoutId: 'hk-1',
      healthActivityLink: { healthStart: '2026-12-05T18:00:02.000Z', healthEnd: '2026-12-05T18:30:00.000Z' },
      progressaDetails: { exerciseCount: 1, totalSets: 3, totalVolumeKg: 300, hasVolumeData: true, exercises: [] },
    },
  ];
  const result = attachProgressaToHealthWorkouts(current, linkedProgressa);
  const matched = result.find((w) => w.id === 'hk-1');
  assert.equal(matched.progressaDetails.totalVolumeKg, 300);
  assert.equal(result.find((w) => w.id === 'hk-2').progressaDetails, undefined, 'the closer-in-time workout must not be attached instead');
});

test('matches by strava_activity_id against externalWorkoutId', () => {
  const current = [{ id: 'hk-1', source: 'healthkit', title: 'Ride', startTime: '2026-12-05T18:00:00.000Z', durationMinutes: 45, externalWorkoutId: '555' }];
  const linkedProgressa = [
    { externalWorkoutId: 'p2', title: 'Cardio', stravaActivityId: '555', progressaDetails: { exerciseCount: 0, totalSets: 0, totalVolumeKg: 0, hasVolumeData: false, exercises: [] } },
  ];
  const result = attachProgressaToHealthWorkouts(current, linkedProgressa);
  assert.equal(result[0].progressaWorkoutTitle, 'Cardio');
});

test('falls back to the time-overlap heuristic when no identifier is present (unchanged behavior)', () => {
  const current = [{ id: 'hk-1', source: 'healthkit', title: 'Lift', startTime: '2026-12-05T18:00:00.000Z', durationMinutes: 30 }];
  const linkedProgressa = [
    {
      externalWorkoutId: 'p1',
      title: 'Leg day',
      healthActivityLink: { healthStart: '2026-12-05T18:00:00.500Z', healthEnd: '2026-12-05T18:30:00.000Z' },
      progressaDetails: { exerciseCount: 1, totalSets: 3, totalVolumeKg: 300, hasVolumeData: true, exercises: [] },
    },
  ];
  const result = attachProgressaToHealthWorkouts(current, linkedProgressa);
  assert.equal(result[0].progressaDetails.totalVolumeKg, 300);
});

test('leaves a tied time-overlap match unmatched instead of guessing', () => {
  const current = [
    { id: 'hk-1', source: 'healthkit', title: 'Lift A', startTime: '2026-12-05T18:00:00.000Z', durationMinutes: 30 },
    { id: 'hk-2', source: 'healthkit', title: 'Lift B', startTime: '2026-12-05T18:00:00.200Z', durationMinutes: 30 },
  ];
  const linkedProgressa = [
    {
      externalWorkoutId: 'p1',
      title: 'Leg day',
      healthActivityLink: { healthStart: '2026-12-05T18:00:00.100Z', healthEnd: '2026-12-05T18:30:00.000Z' },
      progressaDetails: { exerciseCount: 1, totalSets: 3, totalVolumeKg: 300, hasVolumeData: true, exercises: [] },
    },
  ];
  const result = attachProgressaToHealthWorkouts(current, linkedProgressa);
  assert.ok(result.filter((w) => w.source === 'healthkit').every((w) => w.progressaDetails === undefined), 'neither near-tied candidate should be force-matched');
  assert.equal(result.filter((w) => w.source === 'progressa').length, 1, 'the log itself is kept');
});

test('an unmatched Progressa log is kept as its own row instead of being dropped', () => {
  const current = [{ id: 'hk-1', source: 'healthkit', title: 'Lift', startTime: '2026-12-05T18:00:00.000Z', durationMinutes: 30 }];
  const linkedProgressa = [{ id: 'progressa:p1', source: 'progressa', externalWorkoutId: 'p1', title: 'Leg day', startTime: '2026-12-06T18:00:00.000Z', progressaDetails: { exerciseCount: 1, totalSets: 3, totalVolumeKg: 300, hasVolumeData: true, exercises: [] } }];
  const result = attachProgressaToHealthWorkouts(current, linkedProgressa);
  assert.deepEqual(result.map((w) => w.id), ['progressa:p1', 'hk-1']);
  assert.equal(result[1].progressaDetails, undefined);
  // Fetching again does not duplicate it.
  assert.equal(attachProgressaToHealthWorkouts(result, linkedProgressa).length, 2);
});

test('a fetch never drops stored Progressa rows it did not return', () => {
  const current = [
    { id: 'hk-1', source: 'healthkit', title: 'Lift', startTime: '2026-12-05T18:00:00.000Z', durationMinutes: 30 },
    { id: 'progressa:old', source: 'progressa', externalWorkoutId: 'old', title: 'Older log', startTime: '2026-11-01T18:00:00.000Z', progressaDetails: { totalSets: 9 } },
  ];
  assert.deepEqual(attachProgressaToHealthWorkouts(current, []).map((w) => w.id), ['hk-1', 'progressa:old']);
});

test('a stored Progressa row moves onto its Health workout once that one matches', () => {
  const log = { id: 'progressa:p1', source: 'progressa', externalWorkoutId: 'p1', title: 'Leg day', startTime: '2026-12-05T18:00:01.000Z', appleHealthWorkoutId: 'hk-1', progressaDetails: { totalSets: 3 } };
  // First fetch: the Health workout has not synced yet.
  const before = attachProgressaToHealthWorkouts([], [log]);
  assert.deepEqual(before.map((w) => w.id), ['progressa:p1']);
  const after = attachProgressaToHealthWorkouts([...before, { id: 'hk-1', source: 'healthkit', startTime: '2026-12-05T18:00:00.000Z', durationMinutes: 30 }], [log]);
  assert.deepEqual(after.map((w) => w.id), ['hk-1']);
  assert.equal(after[0].progressaDetails.totalSets, 3);
});

test('for reading, a standalone log of the same session is shown on its Health workout, not next to it', () => {
  const health = { id: 'hk-1', source: 'healthkit', typeCode: 5, startTime: '2026-12-05T18:00:00.000Z', durationMinutes: 45, energyKcal: 300 };
  // 40 s apart: outside the 5 s match window, so it was stored as its own row.
  const log = { id: 'progressa:p1', source: 'progressa', externalWorkoutId: 'p1', title: 'Leg day', typeCode: 5, startTime: '2026-12-05T18:00:40.000Z', durationMinutes: 44, progressaDetails: { totalSets: 12, totalVolumeKg: 3000 } };
  const lonely = { id: 'progressa:p2', source: 'progressa', externalWorkoutId: 'p2', typeCode: 5, startTime: '2026-12-07T18:00:00.000Z', durationMinutes: 30, progressaDetails: { totalSets: 8 } };
  const ride = { id: 'ride', source: 'healthkit', typeCode: 3, startTime: '2026-12-07T18:00:10.000Z', durationMinutes: 60 };
  const stored = [health, log, lonely, ride];
  const result = foldStandaloneProgressa(stored);
  assert.deepEqual(result.map((w) => w.id), ['hk-1', 'progressa:p2', 'ride']);
  assert.equal(result[0].progressaDetails.totalSets, 12);
  assert.equal(result[0].durationMinutes, 45, 'the Health workout keeps its own duration');
  assert.equal(result[2].progressaDetails, undefined, 'a ride is not the same session as a strength log');
  assert.equal(stored.length, 4, 'the stored list is not changed');

  // The Health workout already carries a log: the standalone copy is only left out.
  const carrying = { ...health, progressaDetails: { totalSets: 12 } };
  assert.deepEqual(foldStandaloneProgressa([carrying, log]), [carrying]);
});

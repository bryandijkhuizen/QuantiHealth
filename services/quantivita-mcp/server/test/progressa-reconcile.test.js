import assert from 'node:assert/strict';
import test from 'node:test';
import { attachProgressaToHealthWorkouts } from '../src/progressa-reconcile.js';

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
  assert.ok(result.every((w) => w.progressaDetails === undefined), 'neither near-tied candidate should be force-matched');
});

test('an unmatched Progressa workout with no health link is dropped, same as before this phase', () => {
  const current = [{ id: 'hk-1', source: 'healthkit', title: 'Lift', startTime: '2026-12-05T18:00:00.000Z', durationMinutes: 30 }];
  const linkedProgressa = [{ externalWorkoutId: 'p1', title: 'Leg day', progressaDetails: { exerciseCount: 0, totalSets: 0, totalVolumeKg: 0, hasVolumeData: false, exercises: [] } }];
  const result = attachProgressaToHealthWorkouts(current, linkedProgressa);
  assert.equal(result.length, 1);
  assert.equal(result[0].progressaDetails, undefined);
});

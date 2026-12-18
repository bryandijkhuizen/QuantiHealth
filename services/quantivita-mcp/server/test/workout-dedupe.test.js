import assert from 'node:assert/strict';
import test from 'node:test';
import { groupDuplicateWorkouts, distinctActivities } from '../src/week-progress.js';
import { runFixture } from './fixtures/run-2026-12-18.js';

const ride = (id, extra = {}) => ({ id, typeCode: 3, title: 'Cycling', startTime: '2026-12-15T18:00:00Z', durationMinutes: 60, ...extra });

test('the same ride written 4 times collapses into one group', () => {
  const groups = groupDuplicateWorkouts([
    ride('zwift'), ride('strava', { startTime: '2026-12-15T18:00:40Z' }), ride('watch', { averageHeartRate: 128 }), ride('again'),
  ]);
  assert.equal(groups.length, 1);
  assert.equal(groups[0].members.length, 4);
});

test('different sports or starts more than 3 minutes apart stay separate', () => {
  const groups = groupDuplicateWorkouts([
    ride('a'), ride('b', { startTime: '2026-12-15T18:04:00Z' }), { ...ride('c'), typeCode: 1 },
  ]);
  assert.equal(groups.length, 3);
});

test('an untyped "Workout" with the same span joins the typed strength session, in either order', () => {
  const strength = { id: 'strength', typeCode: 5, title: 'Traditional Strength Training', startTime: '2026-12-16T17:00:00Z', durationMinutes: 45 };
  const untyped = { id: 'bare', typeCode: null, title: 'Workout', startTime: '2026-12-16T17:00:20Z', durationMinutes: 45.2 };
  for (const order of [[strength, untyped], [untyped, strength]]) {
    const groups = groupDuplicateWorkouts(order);
    assert.equal(groups.length, 1);
    assert.equal(groups[0].type, 5);
  }
  // Same start but a different end is a different session.
  assert.equal(groupDuplicateWorkouts([strength, { ...untyped, durationMinutes: 10 }]).length, 2);
});

test('the 18 Dec run and its Strava copy count once in the weekly goals', () => {
  const run = runFixture();
  const strava = { id: 'strava-run', typeCode: 1, startTime: '2026-12-18T09:39:12Z', durationMinutes: 37.1, distanceMeters: 5010 };
  const activities = distinctActivities([run, strava]);
  assert.equal(activities.length, 1);
  assert.equal(activities[0].distanceKm, 5.01);
});

import assert from 'node:assert/strict';
import test from 'node:test';
import { weekProgress, plannedByDate } from '../src/week-progress.js';
import { planSummary } from '../src/training-plans.js';
import { localDateOf, ACCOUNT_TIME_ZONE } from '../src/local-date.js';
import { sportMetricDays } from '../src/sport-metrics.js';

const NOW = Date.parse('2026-12-20T20:00:00Z'); // Sunday of the week starting Monday 14 Dec
const GOALS = { trackingStart: '2026-12-14' };
const emptyLog = { exerciseCount: 1, totalSets: 1, totalVolumeKg: 0, exercises: [{ name: 'Exercise', sets: [{ reps: 0, weightKg: 0 }] }] };
const realLog = { exerciseCount: 2, totalSets: 8, totalVolumeKg: 2400, exercises: [{ name: 'Squat', sets: [{ reps: 8, weightKg: 60 }] }] };
const week = (workouts) => weekProgress(workouts, { goals: GOALS, now: NOW }).weeks[0];

test('a ride with an empty Progressa log attached stays a ride', () => {
  const result = week([
    { id: 'zwift', typeCode: 3, startTime: '2026-12-19T09:00:00Z', durationMinutes: 83, progressaDetails: emptyLog },
    { id: 'ride-2', typeCode: 3, startTime: '2026-12-16T18:00:00Z', durationMinutes: 77 },
  ]);
  assert.equal(result.strengthSessions, 0);
  assert.equal(result.rideCount, 2);
  assert.equal(result.rideMinutes, 160);
  assert.equal(result.days.find((d) => d.date === '2026-12-19').status, 'done');
});

test('an empty Progressa log is not a strength session, whatever its duration', () => {
  const result = week([
    { id: 'progressa:empty', source: 'progressa', typeCode: 5, startTime: '2026-12-15T18:00:00Z', durationMinutes: 45, progressaDetails: emptyLog },
    { id: 'walk', typeCode: 0, startTime: '2026-12-16T12:00:00Z', durationMinutes: 30, progressaDetails: emptyLog },
  ]);
  assert.equal(result.strengthSessions, 0);
  assert.ok(result.days.every((d) => d.status !== 'done'));
});

test('real strength still counts: a Progressa log with sets, and a watch strength workout with an empty log', () => {
  const result = week([
    { id: 'progressa:real', source: 'progressa', typeCode: 5, startTime: '2026-12-15T18:00:00Z', durationMinutes: 5, progressaDetails: realLog },
    { id: 'untyped', startTime: '2026-12-16T18:00:00Z', durationMinutes: 40, progressaDetails: realLog },
    { id: 'watch', typeCode: 5, startTime: '2026-12-17T18:00:00Z', durationMinutes: 35, progressaDetails: emptyLog },
  ]);
  assert.equal(result.strengthSessions, 3);
  assert.equal(result.strengthOk, true);
});

test('a ride shorter than the minimum duration is not a ride', () => {
  const result = week([
    { id: 'test-1', typeCode: 3, startTime: '2026-12-18T10:00:00Z', durationMinutes: 1 },
    { id: 'test-2', typeCode: 3, startTime: '2026-12-18T11:00:00Z', durationMinutes: 1.9 },
    { id: 'real', typeCode: 3, startTime: '2026-12-17T11:00:00Z', durationMinutes: 2 },
  ]);
  assert.equal(result.rideCount, 1);
  assert.equal(result.rideMinutes, 2);
  assert.equal(result.days.find((d) => d.date === '2026-12-18').status, 'rest');
});

test('localDateOf gives the calendar day in the account time zone', () => {
  assert.equal(ACCOUNT_TIME_ZONE, 'Europe/Amsterdam');
  assert.equal(localDateOf('2026-12-20T23:00:00Z'), '2026-12-21'); // 00:00 CET
  assert.equal(localDateOf('2026-12-20T22:59:59Z'), '2026-12-20');
  assert.equal(localDateOf('2026-06-30T22:00:00Z'), '2026-07-01'); // 00:00 CEST
  assert.equal(localDateOf(Date.parse('2026-06-30T21:59:00Z')), '2026-06-30');
  assert.equal(localDateOf('2026-12-20T23:00:00Z', 'UTC'), '2026-12-20');
  assert.equal(localDateOf('not a date'), null);
  assert.equal(localDateOf(''), null);
});

test('list_plans and the week calendar agree on the date of a planned session', () => {
  const plan = { id: 'P1', name: 'Kettlebell', status: 'scheduled', days: [{ id: 'D1', name: 'Push – Kettlebell' }] };
  const library = {
    plans: [plan], proposals: [],
    // Scheduled by the app at local midnight of 21 and 23 December.
    sessions: [
      { id: 'S1', date: '2026-12-20T23:00:00Z', source: { plan: { planId: 'P1', dayId: 'D1' } } },
      { id: 'S2', date: '2026-12-22T23:00:00Z', source: { plan: { planId: 'P1', dayId: 'D1' } } },
    ],
  };
  const summary = planSummary(library, plan, { now: NOW });
  assert.equal(summary.scheduledFrom, '2026-12-21');
  assert.equal(summary.scheduledTo, '2026-12-23');
  assert.deepEqual([...plannedByDate(library).keys()], ['2026-12-21', '2026-12-23']);
});

test('sport metrics land on the local day of the workout', () => {
  const days = sportMetricDays([
    { id: 'late-run', typeCode: 1, startTime: '2026-12-20T23:30:00Z', durationMinutes: 30, distanceMeters: 5000, running: { avgCadenceSpm: 170 } },
  ]);
  assert.equal(days.length, 1);
  assert.equal(days[0].date, '2026-12-21');
});

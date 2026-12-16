import assert from 'node:assert/strict';
import test from 'node:test';
import {
  emptyLibrary, createPlanInLibrary, buildPlanFromInput, mergeAppLibrary, deletePlanInLibrary, eventsSince, planWeekOverview,
  libraryForApp,
} from '../src/training-plans.js';
import { expandTemplatePlan } from '../src/plan-templates.js';
import { weekProgress, distinctActivities } from '../src/week-progress.js';

const NOW = Date.parse('2026-12-16T12:00:00Z');

const ex = (name, sets, lo, hi) => ({ exercise: name, sets, repMin: lo, repMax: hi, targetRIR: 2 });
const halfMarathon = () => ({
  name: 'Halve marathon 2027 – Hybrid + fiets', type: 'hybrid', weeks: 16, startDate: '2026-12-21',
  templates: {
    push: { name: 'Push', kind: 'strength', exercises: [ex('Chest Press', 3, 8, 12), ex('Overhead Tricep', 2, 10, 15)] },
    pull: { name: 'Pull', kind: 'strength', exercises: [ex('Lat Pull', 3, 8, 12)] },
    legs: { name: 'Legs', kind: 'strength', exercises: [ex('Linear Leg Press', 3, 8, 12), ex('Hip Thrust', 3, 8, 12)] },
    ride: { name: 'Fiets Z2', kind: 'cycling', runTarget: { style: 'endurance', durationMin: 60, powerWMin: 85, powerWMax: 110, indoor: true, platform: 'zwift' } },
    easy: { name: 'Rustige run', kind: 'running', runTarget: { style: 'easy', distanceKm: 5, hrMax: 150 } },
    long: { name: 'Lange duurloop', kind: 'running', runTarget: { style: 'long', distanceKm: 8, hrMax: 150 } },
    tempo: {
      name: 'Tempo 3×1,5 km', kind: 'running',
      runTarget: {
        style: 'tempo', distanceKm: 7, description: '2 km in, 3×1,5 km, 1 km uit',
        structure: [
          { kind: 'warmup', distanceKm: 2 },
          { kind: 'repeat', repeat: 3, segments: [{ kind: 'work', distanceKm: 1.5, paceMin: '6:20', paceMax: '6:30' }, { kind: 'recovery', durationMin: 2 }] },
          { kind: 'cooldown', distanceKm: 1 },
        ],
      },
    },
  },
  pattern: [
    { weekday: 'mon', template: 'push' },
    { weekday: 'tue', template: 'legs' },
    { weekday: 'wed', template: 'ride' },
    { weekday: 'thu', template: 'easy', weeks: '1-4' },
    { weekday: 'thu', template: 'tempo', weeks: '5-15' },
    { weekday: 'fri', template: 'pull' },
    { weekday: 'sat', template: 'ride', weeks: '1-4', set: { durationMin: 45 } },
    { weekday: 'sat', template: 'easy', weeks: '5-15' },
    { weekday: 'sun', template: 'long' },
  ],
  rules: [
    { kind: 'deload', weeks: [4, 8, 12], setDelta: -1, set: { durationMin: 45 } },
    { kind: 'capSets', template: 'legs', weeks: '13-15', max: 2 },
    { kind: 'skip', template: 'legs', weeks: [16] },
    { kind: 'series', template: 'long', field: 'distanceKm', values: [8, 9, 10, 8, 11, 12, 13, 10, 14, 15, 16, 12, 17, 18, 14, 21.1] },
  ],
  overrides: [
    { week: 16, weekday: 'wed', set: { durationMin: 30, name: 'Fiets rustig' } },
    { week: 16, weekday: 'thu', replace: 'easy' },
    { week: 16, weekday: 'sat', remove: true },
    { week: 16, weekday: 'sun', replace: { name: 'Halve marathon', kind: 'running', runTarget: { style: 'race', distanceKm: 21.1, paceMax: '6:24' } } },
  ],
});

test('template form expands into weekday-ordered weeks with rules and overrides', () => {
  const { plan, warnings } = buildPlanFromInput(halfMarathon(), { now: NOW });
  assert.equal(plan.weeksCount, 16);
  assert.equal(plan.startDate, '2026-12-21');
  const perWeek = (w) => plan.days.filter((d) => d.week === w);
  assert.equal(perWeek(1).length, 7);
  assert.equal(perWeek(16).length, 5); // no legs, no saturday
  assert.equal(plan.sessionsPerWeek, 7);
  assert.ok(!warnings.some((w) => /Expected|sessionsPerWeek|no exercises/.test(w)), warnings.join(' | '));
  assert.deepEqual(perWeek(1).map((d) => d.weekday), ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun']);
  assert.deepEqual(perWeek(1).map((d) => d.index), [0, 1, 2, 3, 4, 5, 6]);

  const ride = (w, day) => perWeek(w).find((d) => d.weekday === day);
  assert.equal(ride(1, 'wed').runTarget.durationMin, 60);
  assert.equal(ride(1, 'sat').runTarget.durationMin, 45);
  assert.equal(ride(4, 'wed').runTarget.durationMin, 45, 'deload shortens rides');
  assert.equal(ride(4, 'sun').runTarget.durationMin, undefined, 'deload does not give runs a duration');
  assert.equal(ride(16, 'wed').runTarget.durationMin, 30);
  assert.equal(ride(16, 'wed').name, 'Fiets rustig');
  assert.equal(ride(1, 'wed').runTarget.powerWMax, 110);

  const legs = (w) => perWeek(w).find((d) => d.name === 'Legs');
  assert.equal(legs(1).exercises[0].targetSets, 3);
  assert.equal(legs(4).exercises[0].targetSets, 2);
  assert.equal(legs(13).exercises[0].targetSets, 2);
  assert.equal(legs(16), undefined);
  assert.equal(perWeek(4).find((d) => d.name === 'Push').exercises[1].targetSets, 1);

  assert.equal(ride(2, 'sun').runTarget.distanceKm, 9);
  assert.equal(ride(16, 'sun').runTarget.style, 'race');
  const tempo = ride(5, 'thu').runTarget;
  assert.equal(tempo.description, '2 km in, 3×1,5 km, 1 km uit');
  assert.equal(tempo.structure[1].repeat, 3);
  assert.equal(tempo.structure[1].segments[0].paceMin, '6:20');
  assert.equal(planWeekOverview(plan)[0].rideMin, 105);
});

test('validation reports every problem with the received value', () => {
  const input = halfMarathon();
  input.pattern.push({ weekday: 'funday', template: 'push' }, { weekday: 'mon', template: 'nope' });
  input.templates.ride.runTarget.style = 'bike';
  assert.throws(() => buildPlanFromInput(input), (e) => {
    assert.equal(e.code, 'validation_failed');
    assert.match(e.message, /pattern\[9\]\.weekday .*"funday"/);
    assert.match(e.message, /unknown template "nope"/);
    return true;
  });
  assert.throws(() => buildPlanFromInput({ ...halfMarathon(), rules: [], overrides: [], pattern: [{ weekday: 'wed', template: 'ride' }], templates: { ride: { name: 'R', kind: 'cycling', runTarget: { style: '__invalid__' } } } }),
    (e) => /style must be one of/.test(e.message) && /"__invalid__"/.test(e.message));
});

test('explicit form keeps weekday, description and targets; no per-week count warning', () => {
  const { plan, warnings } = buildPlanFromInput({
    name: 'Mini', type: 'hybrid', weeks: 1,
    days: [
      { week: 1, weekday: 'sun', name: 'Long', kind: 'running', runTarget: { style: 'long', distanceKm: 8, description: 'Rustig' } },
      { week: 1, weekday: 'mon', name: 'Ride', kind: 'ride', runTarget: { style: 'z2', durationMin: 60, powerW: { min: 85, max: 110 } } },
    ],
  });
  assert.deepEqual(plan.days.map((d) => d.weekday), ['mon', 'sun']);
  assert.equal(plan.days[0].kind, 'cycling');
  assert.deepEqual(plan.days[0].runTarget, { style: 'endurance', durationMin: 60, powerWMin: 85, powerWMax: 110 });
  assert.equal(plan.days[1].runTarget.description, 'Rustig');
  assert.equal(plan.sessionsPerWeek, 2);
  assert.deepEqual(warnings, []);
});

test('an old app build round-trip keeps new fields and is not an edit', () => {
  const { library, plan } = createPlanInLibrary(emptyLibrary(), halfMarathon(), { now: NOW });
  const stripped = JSON.parse(JSON.stringify(plan));
  delete stripped.startDate;
  for (const day of stripped.days) {
    delete day.weekday;
    if (day.runTarget) day.runTarget = { style: day.runTarget.style, ...(day.runTarget.distanceKm ? { distanceKm: day.runTarget.distanceKm } : {}) };
  }
  const merged = mergeAppLibrary(library, { plans: [stripped] }, { now: NOW }).library;
  const back = merged.plans[0];
  assert.equal(back.revision, 1);
  assert.equal(back.editedByUserAt, undefined);
  assert.equal(back.days.find((d) => d.week === 5 && d.weekday === 'thu').runTarget.structure.length, 3);
  assert.equal(libraryForApp(merged).events, undefined);
});

test('replace_plan archives the replaced plan only when the new plan is kept; events record it', () => {
  let { library, plan: old } = createPlanInLibrary(emptyLibrary(), { name: 'Kracht', type: 'strength', weeks: 1, days: [{ week: 1, name: 'A', exercises: [ex('Lat Pull', 3, 8, 12)] }] }, { now: NOW });
  library = mergeAppLibrary(library, { plans: [{ ...old, reviewedAt: '2026-12-16T12:00:00Z' }] }, { now: NOW }).library;
  assert.throws(() => createPlanInLibrary(library, { ...halfMarathon(), replacesPlanIds: ['missing'] }), (e) => e.code === 'plan_not_found');
  const created = createPlanInLibrary(library, { ...halfMarathon(), replacesPlanIds: [old.id] }, { now: NOW });
  assert.match(created.warnings.join(' '), /archived: Kracht/);
  library = created.library;
  assert.equal(library.plans.find((p) => p.id === old.id).status, 'draft');

  const app = libraryForApp(library);
  const kept = app.plans.map((p) => (p.id === created.plan.id ? { ...p, reviewedAt: '2026-12-16T13:00:00Z' } : p));
  library = mergeAppLibrary(library, { plans: kept }, { now: NOW + 1000 }).library;
  assert.equal(library.plans.find((p) => p.id === old.id).status, 'archived');
  const types = eventsSince(library).map((e) => e.type);
  assert.ok(types.includes('plan_kept') && types.includes('plan_archived') && types.includes('plan_created'), types.join(','));

  // A user deleting a plan in the app is reported.
  const withoutNew = libraryForApp(library).plans.filter((p) => p.id !== created.plan.id);
  library = mergeAppLibrary(library, { plans: withoutNew, deletedPlanIds: [created.plan.id] }, { now: NOW + 2000 }).library;
  assert.equal(eventsSince(library, { planId: created.plan.id }).at(-1).type, 'plan_deleted_by_user');
});

test('delete_plan records an event', () => {
  const { library, plan } = createPlanInLibrary(emptyLibrary(), { name: 'X', type: 'strength', weeks: 1, days: [{ week: 1, name: 'A' }] }, { now: NOW });
  const after = deletePlanInLibrary(library, plan.id, 1, { now: NOW }).library;
  assert.equal(eventsSince(after).at(-1).type, 'plan_deleted');
});

test('expandTemplatePlan rejects bad week specs', () => {
  assert.throws(() => expandTemplatePlan({ weeks: 4, templates: { a: { name: 'A' } }, pattern: [{ weekday: 'mon', template: 'a', weeks: '3-9' }] }),
    (e) => /outside 1-4/.test(e.message));
});

// Bryan's weeks 1–5 from 9 November 2026 (Strava/Health): only weeks 3–5 meet the run goal.
const w = (startTime, typeCode, extra = {}) => ({ id: startTime + typeCode, startTime, typeCode, durationMinutes: 50, ...extra });
const workouts = [
  w('2026-11-09T12:00:00Z', 5), w('2026-11-11T11:00:00Z', 5), w('2026-11-13T09:00:00Z', 5),
  w('2026-11-16T10:00:00Z', 5), w('2026-11-21T12:00:00Z', 5), w('2026-11-17T16:00:00Z', 3),
  w('2026-11-23T11:00:00Z', 1, { distanceMeters: 14063 }), w('2026-11-24T11:00:00Z', 5), w('2026-11-25T13:40:00Z', 5), w('2026-11-27T07:40:00Z', 5),
  w('2026-11-30T09:19:00Z', 5), w('2026-12-01T11:20:00Z', 5), w('2026-12-03T09:49:00Z', 5), w('2026-12-06T09:57:00Z', 1, { distanceMeters: 10050 }),
  w('2026-12-07T11:18:00Z', 5), w('2026-12-08T13:48:00Z', 1, { distanceMeters: 5019 }), w('2026-12-08T11:46:00Z', 5), w('2026-12-10T08:35:00Z', 5),
  w('2026-12-11T05:32:00Z', 1, { distanceMeters: 10003 }),
  // Duplicate copies of one ride and of one strength session count once.
  w('2026-12-15T17:56:32Z', 3), w('2026-12-15T17:56:32Z', 3), w('2026-12-16T10:24:37Z', 5, { durationMinutes: 34 }),
  w('2026-12-16T10:25:00Z', 5, { progressaDetails: { totalSets: 14 } }),
  // Too short to count as strength.
  w('2026-12-14T17:40:59Z', 5, { durationMinutes: 0.1 }),
];

test('week progress: goals, streak and duplicate handling', () => {
  const progress = weekProgress(workouts, { now: NOW });
  assert.equal(progress.weeks.length, 6);
  assert.deepEqual(progress.weeks.slice(0, 5).map((x) => x.weekOk), [false, false, true, true, true]);
  assert.deepEqual(progress.weeks.slice(0, 5).map((x) => x.strengthOk), [true, true, true, true, true]);
  assert.equal(progress.strengthStreak, 5);
  assert.equal(progress.weeksOk, 3);
  const current = progress.weeks[5];
  assert.equal(current.current, true);
  assert.equal(current.strengthSessions, 1);
  assert.equal(current.rideCount, 1);
  assert.equal(current.days[0].status, 'rest');
  assert.equal(current.days[1].status, 'done');
  assert.equal(distinctActivities(workouts).length, workouts.length - 2);
});

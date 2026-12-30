import assert from 'node:assert/strict';
import test from 'node:test';
import {
  emptyLibrary, createPlanInLibrary, buildPlanFromInput, mergeAppLibrary, deletePlanInLibrary, eventsSince, planWeekOverview,
  libraryForApp,
} from '../src/training-plans.js';
import { mixedPlan } from './fixtures/mixed-plan.js';
import { expandTemplatePlan } from '../src/plan-templates.js';
import { weekProgress, distinctActivities } from '../src/week-progress.js';

const NOW = Date.parse('2026-12-16T12:00:00Z');

const ex = (name, sets, lo, hi) => ({ exercise: name, sets, repMin: lo, repMax: hi, targetRIR: 2 });
const strengthBlock = () => ({
  name: 'Push / pull / legs', type: 'strength', weeks: 16, startDate: '2026-12-21',
  templates: {
    push: { name: 'Push', kind: 'strength', exercises: [ex('Chest Press', 3, 8, 12), ex('Overhead Tricep', 2, 10, 15)] },
    pull: { name: 'Pull', kind: 'strength', exercises: [ex('Lat Pull', 3, 8, 12)] },
    legs: { name: 'Legs', exercises: [ex('Linear Leg Press', 3, 8, 12), ex('Hip Thrust', 3, 8, 12)] },
  },
  pattern: [
    { weekday: 'mon', template: 'push' },
    { weekday: 'tue', template: 'legs' },
    { weekday: 'fri', template: 'pull' },
    { weekday: 'sat', template: 'push', weeks: '5-15', set: { name: 'Push light' } },
  ],
  rules: [
    { kind: 'deload', weeks: [4, 8, 12], setDelta: -1 },
    { kind: 'capSets', template: 'legs', weeks: '13-15', max: 2 },
    { kind: 'skip', template: 'legs', weeks: [16] },
    { kind: 'series', template: 'pull', field: 'notes', values: ['Start light', 'Add 2.5 kg'] },
  ],
  overrides: [
    { week: 16, weekday: 'mon', set: { name: 'Push test' } },
    { week: 15, weekday: 'sat', remove: true },
    { week: 16, weekday: 'sun', replace: { name: 'Full body', exercises: [ex('Chest Press', 1, 5, 5)] } },
  ],
});

test('template form expands into weekday-ordered weeks with rules and overrides', () => {
  const { plan, warnings } = buildPlanFromInput(strengthBlock(), { now: NOW });
  assert.equal(plan.weeksCount, 16);
  assert.equal(plan.startDate, '2026-12-21');
  const perWeek = (w) => plan.days.filter((d) => d.week === w);
  assert.deepEqual([1, 5, 15, 16].map((w) => perWeek(w).length), [3, 4, 3, 3]);
  assert.equal(plan.sessionsPerWeek, 4);
  assert.deepEqual(warnings, []);
  assert.ok(plan.days.every((d) => d.kind === 'strength'));
  assert.deepEqual(perWeek(5).map((d) => d.weekday), ['mon', 'tue', 'fri', 'sat']);
  assert.deepEqual(perWeek(5).map((d) => d.index), [0, 1, 2, 3]);

  const on = (w, day) => perWeek(w).find((d) => d.weekday === day);
  assert.equal(on(5, 'sat').name, 'Push light');
  assert.equal(on(16, 'mon').name, 'Push test');
  assert.equal(on(16, 'sun').name, 'Full body');
  assert.deepEqual([1, 2, 3].map((w) => on(w, 'fri').notes), ['Start light', 'Add 2.5 kg', undefined]);

  const legs = (w) => perWeek(w).find((d) => d.name === 'Legs');
  assert.equal(legs(1).exercises[0].targetSets, 3);
  assert.equal(legs(4).exercises[0].targetSets, 2);
  assert.equal(legs(13).exercises[0].targetSets, 2);
  assert.equal(legs(16), undefined);
  assert.equal(on(4, 'mon').exercises[1].targetSets, 1);
  assert.equal(planWeekOverview(plan)[0].strengthSessions, 3);
});

test('validation reports every problem with the received value', () => {
  const input = strengthBlock();
  input.pattern.push({ weekday: 'funday', template: 'push' }, { weekday: 'mon', template: 'nope' });
  assert.throws(() => buildPlanFromInput(input), (e) => {
    assert.equal(e.code, 'validation_failed');
    assert.match(e.message, /pattern\[4\]\.weekday .*"funday"/);
    assert.match(e.message, /unknown template "nope"/);
    return true;
  });
});

test('explicit form sorts by weekday; no per-week count warning', () => {
  const { plan, warnings } = buildPlanFromInput({
    name: 'Mini', type: 'strength', weeks: 1,
    days: [
      { week: 1, weekday: 'sun', name: 'Pull', exercises: [ex('Lat Pull', 3, 8, 12)] },
      { week: 1, weekday: 'mon', name: 'Push', kind: 'kracht', exercises: [ex('Chest Press', 3, 8, 12)] },
    ],
  });
  assert.deepEqual(plan.days.map((d) => [d.weekday, d.kind]), [['mon', 'strength'], ['sun', 'strength']]);
  assert.equal(plan.sessionsPerWeek, 2);
  assert.deepEqual(warnings, []);
});

test('an old app build round-trip keeps new fields and is not an edit', () => {
  const plan = mixedPlan({ startDate: '2026-12-21' });
  const stripped = structuredClone(plan);
  delete stripped.startDate;
  for (const day of stripped.days) {
    delete day.weekday;
    if (day.runTarget) day.runTarget = { style: day.runTarget.style, ...(day.runTarget.distanceKm ? { distanceKm: day.runTarget.distanceKm } : {}) };
  }
  const merged = mergeAppLibrary({ ...emptyLibrary(), plans: [plan] }, { plans: [stripped] }, { now: NOW }).library;
  assert.deepEqual(merged.plans[0], plan);
  assert.equal(libraryForApp(merged).events, undefined);
});

test('replace_plan archives the replaced plan only when the new plan is kept; events record it', () => {
  let { library, plan: old } = createPlanInLibrary(emptyLibrary(), { name: 'Kracht', type: 'strength', weeks: 1, days: [{ week: 1, name: 'A', exercises: [ex('Lat Pull', 3, 8, 12)] }] }, { now: NOW });
  library = mergeAppLibrary(library, { plans: [{ ...old, reviewedAt: '2026-12-16T12:00:00Z' }] }, { now: NOW }).library;
  assert.throws(() => createPlanInLibrary(library, { ...strengthBlock(), replacesPlanIds: ['missing'] }), (e) => e.code === 'plan_not_found');
  const created = createPlanInLibrary(library, { ...strengthBlock(), replacesPlanIds: [old.id] }, { now: NOW });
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

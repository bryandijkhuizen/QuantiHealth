// Plans are strength only for what MCP clients add. Runs and rides that are already stored stay
// readable, editable and scheduled, whichever way the plan is saved.
import assert from 'node:assert/strict';
import test from 'node:test';
import {
  acceptProposal, buildPlanFromInput, createPlanInLibrary, emptyLibrary, libraryForApp, mergeAppLibrary, mergeProgressaChanges,
  normalizeLibrary, planDetail, undoProposal, updatePlanInLibrary,
} from '../src/training-plans.js';
import { dashboardPlan } from '../src/mac-dashboard.js';
import { plannedByDate, weekProgress } from '../src/week-progress.js';
import { enduranceDays, mixedPlan, mixedSessions } from './fixtures/mixed-plan.js';

const NOW = Date.parse('2026-12-30T12:00:00Z');
const MONDAY = Date.parse('2027-01-04T07:00:00Z');
const push = { name: 'Push', exercises: [{ exercise: 'Chest Press', sets: 3, repMin: 8 }] };
const run = { name: 'Run', kind: 'running', runTarget: { style: 'easy', distanceKm: 5 } };
const stored = (extra) => normalizeLibrary({ revision: 5, plans: [mixedPlan(extra)], sessions: mixedSessions(MONDAY) });
const copy = (value) => JSON.parse(JSON.stringify(value));
const refused = (fields) => (error) => {
  assert.equal(error.code, 'validation_failed');
  assert.match(error.message, /strength only/);
  assert.deepEqual(error.details.map((d) => d.field), fields);
  return true;
};

test('new plans with runs, rides or hybrid parts are refused with a clear reason', () => {
  const explicit = (day, type = 'strength') => () => buildPlanFromInput({ name: 'P', type, weeks: 1, days: [{ week: 1, ...push }, { week: 1, ...day }] });
  for (const type of ['running', 'cycling', 'hybrid']) assert.throws(explicit(push, type), refused(['type']), type);
  for (const kind of ['running', 'run', 'cycling', 'ride', 'hybrid']) assert.throws(explicit({ ...push, kind }), refused(['days[1].kind']), kind);
  assert.throws(explicit(run), refused(['days[1].kind', 'days[1].runTarget']));
  assert.throws(explicit({ ...push, runTarget: { style: 'easy' } }), refused(['days[1].runTarget']));

  const template = (extra) => () => buildPlanFromInput({
    name: 'P', type: 'strength', weeks: 4, templates: { push }, pattern: [{ weekday: 'mon', template: 'push' }], ...extra,
  });
  assert.doesNotThrow(template({}));
  assert.throws(template({ templates: { push, run } }), refused(['templates.run.kind', 'templates.run.runTarget']), 'once, not per week');
  assert.throws(template({ pattern: [{ weekday: 'mon', session: run }] }), refused(['pattern[0].template.kind', 'pattern[0].template.runTarget']));
  assert.throws(template({ pattern: [{ weekday: 'mon', template: 'push', set: { distanceKm: 5 } }] }), refused(['pattern[0].set.distanceKm']));
  assert.throws(template({ rules: [{ kind: 'deload', weeks: [4], set: { durationMin: 45 } }] }), refused(['rules[0].set.durationMin']));
  assert.throws(template({ rules: [{ kind: 'series', template: 'push', field: 'distanceKm', values: [5] }] }), /must be one of name, notes/);
  assert.throws(template({ overrides: [{ week: 2, weekday: 'sun', replace: run }] }), refused(['overrides[0].replace.kind', 'overrides[0].replace.runTarget']));
});

test('a replacement copied from a mixed plan is refused and leaves that plan alone', () => {
  const library = stored();
  const before = copy(library);
  assert.throws(() => createPlanInLibrary(library, { name: 'New', type: 'hybrid', weeks: 4, days: mixedPlan().days, replacesPlanIds: ['MIXED'] }), /strength only/);
  assert.deepEqual(library, before);
  const { library: next } = createPlanInLibrary(library, { name: 'New', type: 'strength', weeks: 1, days: [{ week: 1, ...push }], replacesPlanIds: ['MIXED'] }, { now: NOW });
  assert.deepEqual(next.plans[0], before.plans[0]);
  assert.deepEqual(next.sessions, before.sessions);
});

test('no edit adds endurance to a plan, whatever type the plan has', () => {
  for (const type of ['strength', 'hybrid', 'running']) {
    const library = stored({ type });
    const edit = (change) => updatePlanInLibrary(library, 'MIXED', 3, [change], { now: NOW });
    assert.throws(() => edit({ op: 'add_day', weeks: [1], day: run }), refused(['changes[0] (add_day).day.kind', 'changes[0] (add_day).day.runTarget']));
    assert.throws(() => edit({ op: 'update_day', dayName: 'Push', kind: 'running' }), refused(['changes[0] (update_day).kind']));
    assert.throws(() => edit({ op: 'update_day', dayName: 'Tempo', runTarget: { style: 'long', distanceKm: 20 } }), refused(['changes[0] (update_day).runTarget']));
    const { proposal } = edit({ op: 'add_day', weeks: [1], day: push });
    const added = acceptProposal({ ...library, proposals: [proposal] }, proposal.id, { now: NOW }).plan.days.at(-1);
    assert.equal(added.kind, 'strength', 'a day without a kind is a strength day');
  }
});

test('editing the strength days of a mixed plan keeps its runs, rides and sessions', () => {
  const library = stored();
  const { library: proposed, proposal } = updatePlanInLibrary(library, 'MIXED', 3, [
    { op: 'update_exercise', dayName: 'Push', exercise: 'Chest Press', sets: 5 },
    { op: 'update_day', dayName: 'Tempo', weeks: [1], name: 'Tempo run', notes: 'Flat route' },
    { op: 'move_session', sessionId: 'S-W1D3', date: '2027-01-10' },
  ], { now: NOW });
  const accepted = acceptProposal(proposed, proposal.id, { now: NOW });
  assert.ok(accepted.plan.days.filter((d) => d.kind === 'strength').every((d) => d.exercises[0].targetSets === 5));
  assert.equal(enduranceDays(accepted.plan).length, 14);
  assert.deepEqual(enduranceDays(accepted.plan).map((d) => d.runTarget), enduranceDays(mixedPlan()).map((d) => d.runTarget));
  assert.equal(accepted.library.sessions.length, 24);
  assert.equal(accepted.library.sessions.find((s) => s.id === 'S-W1D3').date, '2027-01-10T07:00:00Z');
  assert.deepEqual(undoProposal(accepted.library, proposal.id, { now: NOW }).plan.days, mixedPlan().days);
});

test('scheduling a mixed plan again keeps a session for every run and ride', () => {
  const library = { ...stored(), assistantMaySchedule: true };
  const { library: next, mode } = updatePlanInLibrary(library, 'MIXED', 3, [{ op: 'schedule_plan', startDate: '2027-01-11' }], { now: NOW });
  assert.equal(mode, 'applied');
  assert.deepEqual(next.sessions.map((s) => s.source.plan.dayId).sort(), mixedPlan().days.map((d) => d.id).sort());
  assert.deepEqual(next.plans[0].days, mixedPlan().days);
});

test('a run becomes a strength day only when asked, and undo brings the run back', () => {
  const { library, proposal } = updatePlanInLibrary(stored(), 'MIXED', 3, [{ op: 'update_day', dayId: 'W1D1', kind: 'strength' }], { now: NOW });
  assert.deepEqual(proposal.descriptions, ['Week 1 · Tempo: make it a strength day']);
  const accepted = acceptProposal(library, proposal.id, { now: NOW });
  const day = accepted.plan.days.find((d) => d.id === 'W1D1');
  assert.equal(day.kind, 'strength');
  assert.equal('runTarget' in day, false);
  assert.equal(enduranceDays(accepted.plan).length, 13);
  assert.deepEqual(undoProposal(accepted.library, proposal.id, { now: NOW }).plan.days, mixedPlan().days);
});

test('both app uploads keep existing runs and rides', () => {
  const server = stored();
  const app = copy(libraryForApp(server));
  const renamed = { ...app.plans[0], name: 'Renamed' };
  // An app that knows no targets leaves them out; they stay.
  const withoutTargets = { ...renamed, days: renamed.days.map(({ runTarget, ...day }) => day) };
  const moved = { ...app.sessions[1], date: '2027-01-09T07:00:00Z' };
  for (const plan of [renamed, withoutTargets]) {
    const quantivita = mergeAppLibrary(server, { ...app, plans: [plan], sessions: app.sessions.map((s) => (s.id === moved.id ? moved : s)) }, { now: NOW });
    const progressa = mergeProgressaChanges(server, { plans: [plan], sessions: { updated: [moved] } }, { now: NOW });
    for (const { library, conflicts } of [quantivita, progressa]) {
      assert.deepEqual(conflicts, []);
      assert.equal(library.plans[0].name, 'Renamed');
      assert.equal(library.plans[0].type, 'hybrid');
      assert.deepEqual(library.plans[0].days, mixedPlan().days);
      assert.equal(library.sessions.length, 24);
      assert.equal(library.sessions.find((s) => s.id === moved.id).date, moved.date);
    }
  }
  // A plan an app made offline before this rule is stored, not dropped.
  const offline = mixedPlan({ id: 'OFFLINE', source: 'app' });
  for (const merge of [mergeAppLibrary, mergeProgressaChanges]) {
    assert.deepEqual(merge(emptyLibrary(), { plans: [offline] }, { now: NOW }).library.plans[0].days, offline.days);
  }
});

test('get_plan, the Mac and the weekly calendar still show existing runs and rides', () => {
  const library = stored();
  assert.equal(enduranceDays(planDetail(library, library.plans[0], { now: NOW })).length, 14);
  const overview = planDetail(library, library.plans[0], { view: 'summary', now: NOW }).weeksOverview[0];
  assert.deepEqual([overview.strengthSessions, overview.runKm, overview.rideMin], [3, 14, 60]);
  const sports = dashboardPlan(library, { now: NOW }).map((s) => s.sport);
  assert.deepEqual(['strength', 'running', 'cycling'].map((sport) => sports.filter((s) => s === sport).length), [10, 10, 4]);
  assert.equal(plannedByDate(library).size, 24);
});

test('the app gets the kinds of the days each proposed change touches', () => {
  const changes = [
    { op: 'rename_plan', name: 'New' },
    { op: 'update_exercise', dayName: 'Push', exercise: 'Chest Press', sets: 5 },
    { op: 'update_day', dayName: 'Tempo', name: 'Easy' },
    { op: 'remove_day', dayName: 'Easy', weeks: [1] },
    { op: 'move_session', sessionId: 'S-W1D3', date: '2027-01-10' },
    { op: 'update_day', dayId: 'W2D1', kind: 'strength' },
    { op: 'add_day', weeks: [1], day: push },
  ];
  const kinds = [[], ['strength'], ['running'], ['running'], ['cycling'], ['running', 'strength'], ['strength']];
  const { library, proposal } = updatePlanInLibrary(stored(), 'MIXED', 3, changes, { now: NOW });
  const forApp = (value) => libraryForApp(value).proposals[0];
  assert.deepEqual(forApp(library).changeKinds, kinds);
  assert.equal(forApp(library).changeKinds.length, forApp(library).changeSummaries.length);
  // Still right once the changes have been applied and can be undone.
  assert.deepEqual(forApp(acceptProposal(library, proposal.id, { now: NOW }).library).changeKinds, kinds);

  // Stored before plans were strength only.
  const old = { ...proposal, changes: [
    { op: 'add_day', weeks: [1], day: { name: 'Park loop', kind: 'run' } },
    { op: 'add_day', weeks: [1], day: { name: 'Park loop 2', runTarget: { style: 'easy' } } },
    { op: 'update_day', dayName: 'Push', kind: 'cycling' },
    { op: 'update_day', dayName: 'Gone', name: 'X' },
  ] };
  assert.deepEqual(forApp({ ...library, proposals: [old] }).changeKinds, [['running'], ['running'], ['strength', 'cycling'], []]);
});

test('the weekly calendar says per day whether strength was trained', () => {
  const workout = (startTime, typeCode) => ({ id: startTime, startTime, typeCode, durationMinutes: 50, distanceMeters: 5000 });
  const { weeks } = weekProgress([workout('2026-12-28T09:00:00Z', 1), workout('2026-12-29T09:00:00Z', 5), workout('2026-12-30T08:00:00Z', 1),
    workout('2026-12-30T10:00:00Z', 5)], { now: NOW, goals: { trackingStart: '2026-12-28' } });
  assert.deepEqual(weeks[0].days.slice(0, 4).map((d) => [d.status, d.strengthDone]), [['done', false], ['done', true], ['done', true], ['rest', false]]);
});

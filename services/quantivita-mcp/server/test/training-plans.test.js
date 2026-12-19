import assert from 'node:assert/strict';
import test from 'node:test';
import {
  PlanError, emptyLibrary, buildPlanFromInput, createPlanInLibrary, updatePlanInLibrary, deletePlanInLibrary,
  mergeAppLibrary, acceptProposal, dismissProposal, undoProposal, libraryForApp, exerciseLibrary, displayClientName, planDetail,
} from '../src/training-plans.js';

const NOW = Date.parse('2026-12-15T12:00:00Z');

function planInput(overrides = {}) {
  const days = [];
  for (let week = 1; week <= 2; week += 1) {
    days.push({ week, name: 'Upper', exercises: [{ exercise: 'Bench Press', sets: 3, repMin: 6, repMax: 8, targetRIR: 2 }, { exercise: 'Row', sets: 3, repMin: 8, repMax: 10 }] });
    days.push({ week, name: 'Lower', exercises: [{ exercise: 'Back Squat', sets: 4, repMin: 5, repMax: 6 }] });
  }
  return { name: 'Upper / Lower', type: 'strength', weeks: 2, sessionsPerWeek: 2, days, ...overrides };
}

function libraryWithDraft() {
  return createPlanInLibrary(emptyLibrary(), planInput(), { sourceClient: 'Claude', now: NOW });
}

test('create_plan builds a draft that matches the Swift model shape', () => {
  const { library, plan, warnings } = libraryWithDraft();
  assert.equal(library.plans.length, 1);
  assert.equal(plan.status, 'draft');
  assert.equal(plan.source, 'mcp');
  assert.equal(plan.sourceClient, 'Claude');
  assert.equal(plan.weeksCount, 2);
  assert.equal(plan.revision, 1);
  assert.equal(plan.createdAt, '2026-12-15T12:00:00Z', 'whole-second ISO-8601 for Swift .iso8601');
  assert.deepEqual(plan.days.map((d) => [d.week, d.index, d.kind]), [[1, 0, 'strength'], [1, 1, 'strength'], [2, 0, 'strength'], [2, 1, 'strength']]);
  const bench = plan.days[0].exercises[0];
  assert.deepEqual(Object.keys(bench).sort(), ['exerciseName', 'id', 'order', 'repRangeHigh', 'repRangeLow', 'targetRIR', 'targetSets']);
  assert.deepEqual(warnings, []);
});

test('create_plan rejects invalid input with per-field details and writes nothing', () => {
  assert.throws(() => buildPlanFromInput(planInput({ weeks: 30, days: [{ week: 1, name: '', exercises: [{ exercise: 'X', sets: 0, repMin: 8, repMax: 6 }] }] })), (error) => {
    assert.ok(error instanceof PlanError);
    assert.equal(error.code, 'validation_failed');
    const fields = error.details.map((d) => d.field);
    assert.ok(fields.includes('weeks'));
    return true;
  });
  assert.throws(() => buildPlanFromInput(planInput({ days: [{ week: 1, name: 'A', exercises: [{ exercise: 'X', sets: 3, repMin: 8, repMax: 6 }] }] })), /repMax must be at least repMin/);
  assert.throws(() => buildPlanFromInput(planInput({ days: [{ week: 3, name: 'A' }] })), /after the last week/);
});

test('create_plan is idempotent per key and caps open AI drafts', () => {
  const first = createPlanInLibrary(emptyLibrary(), planInput({ idempotencyKey: 'k1' }), { now: NOW });
  const again = createPlanInLibrary(first.library, planInput({ idempotencyKey: 'k1' }), { now: NOW });
  assert.equal(again.duplicate, true);
  assert.equal(again.plan.id, first.plan.id);
  let library = emptyLibrary();
  for (let i = 0; i < 20; i += 1) library = createPlanInLibrary(library, planInput({ name: `P${i}` }), { now: NOW + i * 3_600_000 }).library;
  assert.throws(() => createPlanInLibrary(library, planInput(), { now: NOW }), /20 unreviewed AI plans/);
});

test('unknown exercises are reported against the user library', () => {
  const exercises = exerciseLibrary({ workouts: [{ progressaDetails: { exercises: [{ name: 'Bench Press' }, { name: 'back squat' }] } }] }, emptyLibrary());
  const { plan } = createPlanInLibrary(emptyLibrary(), planInput(), { now: NOW, exercises });
  assert.deepEqual(plan.unmappedExercises, ['Row']);
});

test('update_plan applies directly to an unreviewed, unedited AI draft', () => {
  const { library, plan } = libraryWithDraft();
  const result = updatePlanInLibrary(library, plan.id, 1, [
    { op: 'update_exercise', dayName: 'Lower', weeks: [2], exercise: 'back squat', sets: 3, targetRIR: 3 },
    { op: 'replace_exercise', dayName: 'Upper', exercise: 'Row', with: 'Seated Cable Row' },
  ], { now: NOW });
  assert.equal(result.mode, 'applied');
  assert.equal(result.plan.revision, 2);
  const week2Lower = result.plan.days.find((d) => d.week === 2 && d.name === 'Lower');
  assert.equal(week2Lower.exercises[0].targetSets, 3);
  assert.equal(week2Lower.exercises[0].targetRIR, 3);
  assert.equal(result.plan.days.find((d) => d.week === 1 && d.name === 'Lower').exercises[0].targetSets, 4);
  assert.equal(result.plan.days.filter((d) => d.name === 'Upper').every((d) => d.exercises[1].exerciseName === 'Seated Cable Row'), true);
  assert.equal(result.descriptions.length, 3);
});

test('update_plan on a reviewed or app plan only creates a proposal; stale revisions are rejected', () => {
  const created = libraryWithDraft();
  const reviewed = mergeAppLibrary(created.library, {
    plans: [{ ...created.plan, reviewedAt: '2026-12-15T12:05:00Z' }], sessions: [], templates: [],
  }, { now: NOW }).library;
  const plan = reviewed.plans[0];
  assert.equal(plan.revision, 2);
  assert.equal(plan.editedByUserAt, undefined, 'Keep plan is not a content edit');
  assert.throws(() => updatePlanInLibrary(reviewed, plan.id, 1, [{ op: 'rename_plan', name: 'X' }]), (e) => e.code === 'revision_conflict');

  const proposed = updatePlanInLibrary(reviewed, plan.id, 2, [{ op: 'rename_plan', name: 'UL v2' }], { summary: 'Shorter name', now: NOW });
  assert.equal(proposed.mode, 'proposed');
  assert.equal(proposed.library.plans[0].name, 'Upper / Lower', 'plan unchanged until accepted');
  const second = updatePlanInLibrary(proposed.library, plan.id, 2, [{ op: 'rename_plan', name: 'UL v3' }], { now: NOW });
  const open = libraryForApp(second.library).proposals;
  assert.equal(open.length, 1, 'newer proposal supersedes the open one');
  assert.equal(open[0].summary, 'Rename plan "Upper / Lower" → "UL v3"');
  assert.equal(open[0].changes, undefined);
});

test('accepting part of a proposal applies only the chosen changes and can be undone', () => {
  const created = libraryWithDraft();
  const app = mergeAppLibrary(created.library, { plans: [{ ...created.plan, reviewedAt: '2026-12-15T12:05:00Z' }] }, { now: NOW }).library;
  const { library, proposal } = updatePlanInLibrary(app, created.plan.id, 2, [
    { op: 'rename_plan', name: 'UL v2' },
    { op: 'remove_exercise', dayName: 'Upper', exercise: 'Row' },
  ], { now: NOW });
  assert.deepEqual(proposal.changeSummaries, ['Rename plan "Upper / Lower" → "UL v2"', 'Week 1 · Upper: remove Row\nWeek 2 · Upper: remove Row']);
  const accepted = acceptProposal(library, proposal.id, { changeIndexes: [1], now: NOW });
  assert.equal(accepted.plan.name, 'Upper / Lower');
  assert.equal(accepted.plan.days[0].exercises.length, 1);
  assert.equal(accepted.plan.revision, 3);
  assert.throws(() => acceptProposal(accepted.library, proposal.id, { now: NOW }), /Proposal is partially_accepted/);
  const undone = undoProposal(accepted.library, proposal.id, { now: NOW + 60_000 });
  assert.equal(undone.plan.days[0].exercises.length, 2);
  assert.equal(undone.plan.revision, 4);
  assert.throws(() => undoProposal(accepted.library, proposal.id, { now: NOW + 25 * 3_600_000 }), /24 hours/);
});

test('a user edit makes an open proposal stale and stops direct AI edits', () => {
  const created = libraryWithDraft();
  const edited = mergeAppLibrary(created.library, { plans: [{ ...created.plan, name: 'Mine now' }] }, { now: NOW }).library;
  assert.ok(edited.plans[0].editedByUserAt);
  const proposed = updatePlanInLibrary(edited, created.plan.id, 2, [{ op: 'rename_plan', name: 'Back' }], { now: NOW });
  assert.equal(proposed.mode, 'proposed');
  const editedAgain = mergeAppLibrary(proposed.library, { plans: [{ ...edited.plans[0], name: 'Mine again' }] }, { now: NOW }).library;
  assert.equal(libraryForApp(editedAgain).proposals.length, 0);
  assert.throws(() => acceptProposal(editedAgain, proposed.proposal.id), /Proposal is stale/);
  assert.equal(dismissProposal(editedAgain, proposed.proposal.id).library.proposals[0].status, 'dismissed');
});

test('days that already happened are never changed; sessions move only forward', () => {
  const created = libraryWithDraft();
  const [w1Upper, w1Lower] = created.plan.days;
  const sessions = [
    { id: 'S1', date: '2026-12-14T07:00:00Z', weekNumber: 1, source: { plan: { planId: created.plan.id, dayId: w1Upper.id } } },
    { id: 'S2', date: '2026-12-17T07:00:00Z', weekNumber: 1, source: { plan: { planId: created.plan.id, dayId: w1Lower.id } } },
  ];
  const library = { ...created.library, sessions };
  const result = updatePlanInLibrary(library, created.plan.id, 1, [{ op: 'update_exercise', dayName: 'Upper', exercise: 'Bench Press', sets: 5 }], { now: NOW });
  assert.equal(result.plan.days.find((d) => d.id === w1Upper.id).exercises[0].targetSets, 3);
  assert.equal(result.plan.days.find((d) => d.week === 2 && d.name === 'Upper').exercises[0].targetSets, 5);
  assert.match(result.warnings[0], /already happened/);
  assert.throws(() => updatePlanInLibrary(library, created.plan.id, 1, [{ op: 'remove_day', dayId: w1Upper.id }], { now: NOW }), (e) => e.code === 'past_day');

  const moved = updatePlanInLibrary(library, created.plan.id, 1, [{ op: 'move_session', sessionId: 'S2', date: '2026-12-19' }], { now: NOW, forceProposal: true });
  assert.equal(moved.mode, 'proposed');
  const accepted = acceptProposal(moved.library, moved.proposal.id, { now: NOW });
  assert.equal(accepted.library.sessions.find((s) => s.id === 'S2').date, '2026-12-19T07:00:00Z');
  assert.throws(() => updatePlanInLibrary(library, created.plan.id, 1, [{ op: 'move_session', sessionId: 'S1', date: '2026-12-20' }], { now: NOW }), /already happened/);
  assert.throws(() => updatePlanInLibrary(library, created.plan.id, 1, [{ op: 'move_session', sessionId: 'S2', date: '2026-12-01' }], { now: NOW }), /into the past/);
});

test('app sync keeps AI-created plans the app has not seen and honours deletions', () => {
  const created = libraryWithDraft();
  const appOnly = { id: 'APP-1', name: 'Mine', type: 'running', weeksCount: 1, sessionsPerWeek: 1, status: 'draft', source: 'app', createdAt: '2026-12-01T00:00:00Z', days: [] };
  const merged = mergeAppLibrary(created.library, { plans: [appOnly], sessions: [], templates: [] }, { now: NOW });
  assert.deepEqual(merged.library.plans.map((p) => p.id).sort(), ['APP-1', created.plan.id].sort());
  const deleted = mergeAppLibrary(merged.library, { plans: [appOnly], deletedPlanIds: [created.plan.id] }, { now: NOW });
  assert.deepEqual(deleted.library.plans.map((p) => p.id), ['APP-1']);
  const stale = mergeAppLibrary(updatePlanInLibrary(created.library, created.plan.id, 1, [{ op: 'rename_plan', name: 'New' }]).library,
    { plans: [{ ...created.plan, name: 'Old edit' }] }, { now: NOW });
  assert.deepEqual(stale.conflicts, [created.plan.id]);
  assert.equal(stale.library.plans[0].name, 'New');
});

test('re-uploading an unchanged plan with other key order is not a user edit', () => {
  const { library, plan } = libraryWithDraft();
  const reordered = JSON.parse(JSON.stringify({ ...plan, days: plan.days.map((d) => Object.fromEntries(Object.entries(d).reverse())), updatedBy: undefined, progressionNote: null }));
  const merged = mergeAppLibrary(library, { plans: [reordered] }, { now: NOW }).library;
  assert.equal(merged.plans[0].revision, 1);
  assert.equal(merged.plans[0].editedByUserAt, undefined);
});

test('cycling is a valid plan and day type', () => {
  const { plan } = createPlanInLibrary(emptyLibrary(), {
    name: 'Base miles', type: 'cycling', weeks: 1, sessionsPerWeek: 1,
    days: [{ week: 1, name: 'Zone 2 ride', kind: 'cycling', runTarget: { distanceKm: 40, style: 'Zone 2' } }],
  }, { now: NOW });
  assert.equal(plan.type, 'cycling');
  assert.equal(plan.days[0].kind, 'cycling');
  assert.deepEqual(plan.days[0].runTarget, { distanceKm: 40, style: 'endurance' });
});

test('delete_plan removes its own unreviewed draft outright, but not any other plan', () => {
  const { library, plan } = libraryWithDraft();
  const deleted = deletePlanInLibrary(library, plan.id, 1);
  assert.deepEqual(deleted.library.plans, []);
  assert.deepEqual(deleted.library.deletedPlanIds, [plan.id]);
  assert.throws(() => deletePlanInLibrary(library, plan.id, 0), (e) => e.code === 'revision_conflict');

  const reviewed = mergeAppLibrary(library, { plans: [{ ...plan, reviewedAt: '2026-12-15T12:05:00Z' }] }, { now: NOW }).library;
  assert.throws(() => deletePlanInLibrary(reviewed, plan.id, reviewed.plans[0].revision), (e) => e.code === 'not_directly_deletable');
});

test('a plan deleted via MCP is never resurrected by a stale app upload', () => {
  const { library, plan } = libraryWithDraft();
  const { library: afterDelete } = deletePlanInLibrary(library, plan.id, 1);
  // The app still has its old local copy and syncs before learning about the deletion.
  const synced = mergeAppLibrary(afterDelete, { plans: [plan], sessions: [], templates: [] }, { now: NOW });
  assert.deepEqual(synced.library.plans, []);
  assert.deepEqual(synced.library.deletedPlanIds, [plan.id]);
});

test('schedule_plan only applies directly once the plan is reviewed and the setting is on', () => {
  const { library, plan } = libraryWithDraft();
  // Never reviewed (Claude's own fresh draft): still a proposal, unlike every other op.
  const onDraft = updatePlanInLibrary(library, plan.id, 1, [{ op: 'schedule_plan' }], { now: NOW });
  assert.equal(onDraft.mode, 'proposed');
  assert.equal(onDraft.library.plans[0].status, 'draft', 'nothing applied yet');

  const reviewedLib = mergeAppLibrary(library, { plans: [{ ...plan, reviewedAt: '2026-12-15T12:05:00Z' }] }, { now: NOW }).library;
  const reviewedPlan = reviewedLib.plans[0];
  // Reviewed, but the setting is off: still a proposal.
  const stillProposed = updatePlanInLibrary(reviewedLib, reviewedPlan.id, reviewedPlan.revision, [{ op: 'schedule_plan' }], { now: NOW });
  assert.equal(stillProposed.mode, 'proposed');

  // Reviewed AND "assistant may schedule reviewed plans" is on: applies directly.
  const withSetting = { ...reviewedLib, assistantMaySchedule: true };
  const applied = updatePlanInLibrary(withSetting, reviewedPlan.id, reviewedPlan.revision, [{ op: 'schedule_plan' }], { now: NOW });
  assert.equal(applied.mode, 'applied');
  assert.equal(applied.plan.status, 'scheduled');
  assert.equal(applied.scheduleInfo.sessionsScheduled, 4);
  // NOW is 2026-12-15 (Tuesday); no startDate given, so it falls back to the next Monday.
  assert.equal(applied.scheduleInfo.scheduledFrom, '2026-12-21');
  assert.equal(applied.scheduleInfo.scheduledTo, '2026-12-29');
  assert.equal(applied.library.sessions.length, 4);
});

test('schedule_plan places one session per day (week + weekday) and is idempotent', () => {
  const { library, plan } = libraryWithDraft();
  const reviewedLib = { ...mergeAppLibrary(library, { plans: [{ ...plan, reviewedAt: '2026-12-15T12:05:00Z' }] }, { now: NOW }).library, assistantMaySchedule: true };
  const reviewedPlan = reviewedLib.plans[0];
  const first = updatePlanInLibrary(reviewedLib, reviewedPlan.id, reviewedPlan.revision, [{ op: 'schedule_plan' }], { now: NOW });
  assert.deepEqual(first.library.sessions.map((s) => s.date.slice(0, 10)).sort(), ['2026-12-21', '2026-12-22', '2026-12-28', '2026-12-29']);

  // Calling again (even with a different startDate) replaces this plan's own sessions, never duplicates them.
  const updatedPlan = first.library.plans[0];
  const second = updatePlanInLibrary(first.library, updatedPlan.id, updatedPlan.revision, [{ op: 'schedule_plan', startDate: '2026-12-28' }], { now: NOW });
  assert.equal(second.library.sessions.filter((s) => s.source.plan.planId === plan.id).length, 4);
  assert.deepEqual(second.library.sessions.map((s) => s.date.slice(0, 10)).sort(), ['2026-12-28', '2026-12-29', '2027-01-04', '2027-01-05']);
});

test('schedule_plan validates startDate, rejects overlap with another scheduled plan, and archives replacesPlanIds', () => {
  const { library, plan } = libraryWithDraft();
  const reviewedLib = { ...mergeAppLibrary(library, { plans: [{ ...plan, reviewedAt: '2026-12-15T12:05:00Z' }] }, { now: NOW }).library, assistantMaySchedule: true };
  const reviewedPlan = reviewedLib.plans[0];

  assert.throws(() => updatePlanInLibrary(reviewedLib, reviewedPlan.id, reviewedPlan.revision, [{ op: 'schedule_plan', startDate: '2026-12-22' }], { now: NOW }), /must be a Monday/);
  assert.throws(() => updatePlanInLibrary(reviewedLib, reviewedPlan.id, reviewedPlan.revision, [{ op: 'schedule_plan', startDate: '2026-12-07' }], { now: NOW }), /cannot be in the past/);
  assert.throws(() => updatePlanInLibrary(reviewedLib, reviewedPlan.id, reviewedPlan.revision,
    [{ op: 'schedule_plan' }, { op: 'rename_plan', name: 'x' }], { now: NOW }), /must be the only change/);

  const other = createPlanInLibrary(reviewedLib, planInput({ name: 'Other plan' }), { now: NOW });
  const overlapDay = other.plan.days[0];
  const libWithOtherScheduled = {
    ...other.library,
    sessions: [{ id: 'X1', date: '2026-12-21T07:00:00Z', weekNumber: 1, source: { plan: { planId: other.plan.id, dayId: overlapDay.id } } }],
  };
  assert.throws(() => updatePlanInLibrary(libWithOtherScheduled, reviewedPlan.id, reviewedPlan.revision, [{ op: 'schedule_plan' }], { now: NOW }),
    (e) => e.code === 'schedule_overlap');

  // replacesPlanIds exempts that plan from the overlap check and archives it once applied.
  const withReplaces = updatePlanInLibrary(libWithOtherScheduled, reviewedPlan.id, reviewedPlan.revision,
    [{ op: 'schedule_plan', replacesPlanIds: [other.plan.id] }], { now: NOW });
  assert.equal(withReplaces.mode, 'applied');
  assert.deepEqual(withReplaces.archivedPlanIds, [other.plan.id]);
  assert.equal(withReplaces.library.plans.find((p) => p.id === other.plan.id).status, 'archived');
  assert.equal(withReplaces.library.sessions.some((s) => s.source.plan.planId === other.plan.id), false);
});

test('unschedule_plan removes only future sessions and puts the plan back to draft', () => {
  const { library, plan } = libraryWithDraft();
  const sessions = [
    { id: 'S1', date: '2026-12-14T07:00:00Z', weekNumber: 1, source: { plan: { planId: plan.id, dayId: plan.days[0].id } } }, // past
    { id: 'S2', date: '2026-12-21T07:00:00Z', weekNumber: 1, source: { plan: { planId: plan.id, dayId: plan.days[1].id } } }, // future
  ];
  const scheduledLib = { ...library, sessions, plans: library.plans.map((p) => (p.id === plan.id ? { ...p, status: 'scheduled' } : p)) };
  const result = updatePlanInLibrary(scheduledLib, plan.id, 1, [{ op: 'unschedule_plan' }], { now: NOW });
  assert.equal(result.mode, 'applied', 'own unreviewed draft: direct, like any other op');
  assert.equal(result.plan.status, 'draft');
  assert.deepEqual(result.library.sessions.map((s) => s.id), ['S1'], 'the past session stays; the future one is removed');
});

test('client names and plan detail', () => {
  assert.equal(displayClientName({ name: 'claude-ai' }), 'Claude');
  assert.equal(displayClientName({ name: 'openai-mcp' }), 'ChatGPT');
  assert.equal(displayClientName(null), null);
  const { library, plan } = libraryWithDraft();
  const detail = planDetail(library, plan);
  assert.equal(detail.editMode, 'direct');
  assert.equal(detail.days.length, 4);
});

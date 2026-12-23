import assert from 'node:assert/strict';
import test from 'node:test';
import {
  NutritionError, acceptProposal, dateRange, dayTotals, dismissProposal, emptyNutrition, maximumFor,
  nutritionForApp, openProposal, planPreview, proposePlan, setCurrentPlan, validateDays, validatePlan,
} from '../src/nutrition.js';

const plan = { restDayMaximum: 2400, trainingExtra: 300, trainingWeekdays: [5, 1, 3], proteinGrams: 160, fatGrams: 70 };
const now = new Date('2026-12-23T10:00:00Z');

test('a plan is rounded, sorted and gets its carbs from what is left', () => {
  const valid = validatePlan({ ...plan, restDayMaximum: 2400.4 });
  assert.deepEqual(valid, { restDayMaximum: 2400, trainingExtra: 300, trainingWeekdays: [1, 3, 5], proteinGrams: 160, fatGrams: 70, carbGrams: 283 });
  const preview = planPreview(valid);
  assert.equal(preview.trainingDay.kcal, 2700);
  assert.equal(preview.trainingDay.carbGrams, 358);
  assert.equal(preview.weeklyKcal, 2400 * 7 + 300 * 3);
  assert.equal(maximumFor(valid, '2026-12-21'), 2700, 'Monday trains');
  assert.equal(maximumFor(valid, '2026-12-27'), 2400, 'Sunday rests');
  assert.equal(maximumFor(null, '2026-12-27'), null);
});

test('a plan that cannot work is refused with every reason', () => {
  const refused = (input, pattern, options) => assert.throws(() => validatePlan(input, options), (error) => {
    assert.ok(error instanceof NutritionError);
    assert.match(error.message, pattern);
    return true;
  });
  refused({}, /restDayMaximum is required.*proteinGrams is required.*fatGrams is required/);
  refused({ ...plan, restDayMaximum: 900 }, /at least 1000/);
  refused({ ...plan, restDayMaximum: 1700 }, /at least 1800 kcal, the resting energy Vitaplate reported/, { floorKcal: 1800 });
  refused({ ...plan, restDayMaximum: 7000 }, /at most 6000/);
  refused({ ...plan, trainingWeekdays: [0, 8] }, /ISO weekdays/);
  refused({ ...plan, proteinGrams: 300, fatGrams: 200 }, /nothing is left for carbs/);
  refused({ ...plan, trainingExtra: -5 }, /trainingExtra/);
});

test('the app reports its plan and floor; an assistant proposal waits until the app answers', () => {
  let doc = setCurrentPlan(emptyNutrition(), { plan, floorKcal: 1850 }, { now }).library;
  assert.equal(doc.current.floorKcal, 1850);
  assert.equal(doc.current.plan.carbGrams, 283);
  assert.equal(nutritionForApp(doc).proposal, null);

  assert.throws(() => proposePlan(doc, { ...plan, restDayMaximum: 1800 }), /at least 1850/);
  const first = proposePlan(doc, { ...plan, restDayMaximum: 2200, reason: 'Slower pace.' }, { now, id: 'p1' });
  doc = first.library;
  assert.equal(doc.current.plan.restDayMaximum, 2400, 'a proposal never changes the plan');
  assert.equal(nutritionForApp(doc).proposal.id, 'p1');

  doc = proposePlan(doc, { ...plan, restDayMaximum: 2300 }, { now, id: 'p2' }).library;
  assert.deepEqual(doc.proposals.map((item) => item.status), ['replaced', 'open'], 'one open proposal at a time');
  assert.throws(() => acceptProposal(doc, 'p1'), (error) => error.status === 409);
  assert.throws(() => acceptProposal(doc, 'nope'), (error) => error.status === 404);

  doc = acceptProposal(doc, 'p2', { now }).library;
  assert.equal(openProposal(doc), null);
  assert.equal(doc.proposals.at(-1).status, 'accepted');
  doc = proposePlan(doc, plan, { now, id: 'p3' }).library;
  assert.equal(dismissProposal(doc, 'p3', { now }).proposal.status, 'dismissed');
  assert.equal(doc.revision, 5);
});

test('the app may keep a plan below the floor and can clear its plan', () => {
  const doc = setCurrentPlan(emptyNutrition(), { plan: { ...plan, restDayMaximum: 1500, proteinGrams: 100, fatGrams: 50 }, floorKcal: 1800 }).library;
  assert.equal(doc.current.plan.restDayMaximum, 1500);
  assert.equal(setCurrentPlan(doc, {}).library.current, null);
});

test('uploaded days are checked, rounded and totalled', () => {
  const [day, cleared] = validateDays([
    { date: '2026-12-22', entries: [
      { id: 'a', meal: 'breakfast', name: ' Oats ', amount: 80, unit: 'g', kcal: 296.04, protein: 10.4, carbs: 48, fat: 5.6, fibre: 8, loggedAt: '2026-12-22T07:30:00+01:00' },
      { id: 'b', meal: 'snacks', name: 'Milk', amount: 250, unit: 'ml', kcal: 115, protein: 8.5, carbs: 12, fat: 3.8, unit2: 'x' },
    ] },
    { date: '2026-12-21', entries: [] },
  ]);
  assert.deepEqual(day.entries[0], { id: 'a', meal: 'breakfast', name: 'Oats', unit: 'g', amount: 80, kcal: 296, protein: 10.4, carbs: 48, fat: 5.6, fibre: 8, loggedAt: '2026-12-22T06:30:00.000Z' });
  assert.deepEqual(day.totals, { kcal: 411, protein: 18.9, carbs: 60, fat: 9.4 });
  assert.deepEqual(cleared, { date: '2026-12-21', entries: [], totals: dayTotals([]) });

  const entry = { id: 'a', meal: 'lunch', name: 'Soup', amount: 1, kcal: 1, protein: 0, carbs: 0, fat: 0 };
  assert.throws(() => validateDays('x'), /must be a list/);
  assert.throws(() => validateDays([{ date: '2026-02-30', entries: [] }]), /not a date/);
  assert.throws(() => validateDays([{ date: '2026-12-22' }, { date: '2026-12-22' }]), /twice/);
  assert.throws(() => validateDays([{ date: '2026-12-22', entries: [{ ...entry, meal: 'brunch' }] }]), /meal must be one of/);
  assert.throws(() => validateDays([{ date: '2026-12-22', entries: [{ ...entry, kcal: -1 }] }]), /kcal must be a number/);
  assert.throws(() => validateDays([{ date: '2026-12-22', entries: [{ ...entry, name: '' }] }]), /name is required/);
  assert.throws(() => validateDays([{ date: '2026-12-22', entries: Array(201).fill(entry) }]), (error) => error.status === 413);
});

test('a date range defaults to the last two weeks and has a limit', () => {
  assert.deepEqual(dateRange({}, { today: '2026-12-23' }), { from: '2026-12-10', to: '2026-12-23' });
  assert.deepEqual(dateRange({ from: '2026-12-01', to: '2026-12-02' }), { from: '2026-12-01', to: '2026-12-02' });
  assert.throws(() => dateRange({ from: '2026-12-03', to: '2026-12-02' }), /must not be after/);
  assert.throws(() => dateRange({ from: '2025-01-01', to: '2026-12-02' }), /at most 400 days/);
  assert.throws(() => dateRange({ from: 'yesterday' }), /not a date/);
});

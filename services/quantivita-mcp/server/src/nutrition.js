// Vitaplate nutrition: the plan the app reports, plan proposals an assistant makes over MCP,
// and the food the app logged. Pure functions; storage and routes live in server.js.
//
// The iPhone stays the source of truth. The app uploads its plan and its logged days; the
// server never changes a plan by itself. An assistant can only add a proposal, which the
// person accepts or dismisses in Vitaplate. The numbers are an estimate, not medical advice.
import crypto from 'node:crypto';

export class NutritionError extends Error {
  constructor(message, { status = 400, code = 'invalid_nutrition', details } = {}) {
    super(message);
    this.status = status;
    this.code = code;
    this.details = details;
  }
}

export const MEALS = ['breakfast', 'afterBreakfast', 'lunch', 'afterLunch', 'dinner', 'afterDinner', 'snacks'];
export const UNITS = ['g', 'ml'];
/** Sanity bounds for a day maximum. The real floor is the person's resting energy, which the app reports. */
export const KCAL_BOUNDS = { min: 1000, max: 6000 };
export const LIMITS = { daysPerUpload: 400, entriesPerDay: 200, nameLength: 120, reasonLength: 600, keptProposals: 20, rangeDays: 400 };

const DATE = /^\d{4}-\d{2}-\d{2}$/;

export function emptyNutrition() {
  return { revision: 0, current: null, proposals: [] };
}

export function normalizeNutrition(doc) {
  return {
    revision: Number.isFinite(Number(doc?.revision)) ? Number(doc.revision) : 0,
    current: doc?.current || null,
    proposals: Array.isArray(doc?.proposals) ? doc.proposals : [],
  };
}

function isDate(value) {
  if (!DATE.test(String(value || ''))) return false;
  const parsed = new Date(`${value}T00:00:00Z`);
  return !Number.isNaN(parsed.getTime()) && parsed.toISOString().slice(0, 10) === value;
}

function amount(value) {
  const number = Number(value);
  return Number.isFinite(number) && number >= 0 ? Math.round(number * 10) / 10 : null;
}

/**
 * A plan as Vitaplate keeps it: a maximum for a rest day, an extra for a training day, the
 * training weekdays (ISO, Monday is 1), and protein and fat in grams. Carbs are what is left.
 */
export function validatePlan(input, { floorKcal } = {}) {
  const problems = [];
  const restDayMaximum = amount(input?.restDayMaximum);
  const trainingExtra = input?.trainingExtra == null ? 0 : amount(input.trainingExtra);
  const proteinGrams = amount(input?.proteinGrams);
  const fatGrams = amount(input?.fatGrams);
  const weekdays = Array.isArray(input?.trainingWeekdays) ? input.trainingWeekdays.map(Number) : input?.trainingWeekdays == null ? [] : null;

  const floor = Math.max(KCAL_BOUNDS.min, Number(floorKcal) > 0 ? Number(floorKcal) : 0);
  if (restDayMaximum == null) problems.push('restDayMaximum is required (kcal on a rest day).');
  else if (restDayMaximum < floor) problems.push(`restDayMaximum must be at least ${floor} kcal${Number(floorKcal) > 0 ? ', the resting energy Vitaplate reported' : ''}.`);
  else if (restDayMaximum > KCAL_BOUNDS.max) problems.push(`restDayMaximum must be at most ${KCAL_BOUNDS.max} kcal.`);
  if (trainingExtra == null || trainingExtra > 2000) problems.push('trainingExtra must be between 0 and 2000 kcal.');
  if (proteinGrams == null) problems.push('proteinGrams is required.');
  if (fatGrams == null) problems.push('fatGrams is required.');
  if (!weekdays || weekdays.some((day) => !Number.isInteger(day) || day < 1 || day > 7)) {
    problems.push('trainingWeekdays must be ISO weekdays: 1 (Monday) to 7 (Sunday).');
  }
  if (restDayMaximum != null && proteinGrams != null && fatGrams != null && proteinGrams * 4 + fatGrams * 9 > restDayMaximum) {
    problems.push('Protein and fat together hold more energy than restDayMaximum, so nothing is left for carbs.');
  }
  if (problems.length) throw new NutritionError(problems.join(' '), { details: problems });

  const plan = {
    restDayMaximum: Math.round(restDayMaximum),
    trainingExtra: Math.round(trainingExtra),
    trainingWeekdays: [...new Set(weekdays)].sort((a, b) => a - b),
    proteinGrams: Math.round(proteinGrams),
    fatGrams: Math.round(fatGrams),
  };
  return { ...plan, carbGrams: carbGrams(plan, plan.restDayMaximum) };
}

function carbGrams(plan, kcal) {
  return Math.max(0, Math.round((kcal - plan.proteinGrams * 4 - plan.fatGrams * 9) / 4));
}

/** What a plan means per kind of day, for a preview. */
export function planPreview(plan) {
  const trainingMaximum = plan.restDayMaximum + plan.trainingExtra;
  return {
    restDay: { kcal: plan.restDayMaximum, proteinGrams: plan.proteinGrams, fatGrams: plan.fatGrams, carbGrams: carbGrams(plan, plan.restDayMaximum) },
    trainingDay: { kcal: trainingMaximum, proteinGrams: plan.proteinGrams, fatGrams: plan.fatGrams, carbGrams: carbGrams(plan, trainingMaximum) },
    trainingWeekdays: plan.trainingWeekdays,
    weeklyKcal: plan.restDayMaximum * 7 + plan.trainingExtra * plan.trainingWeekdays.length,
  };
}

/** The app reports the plan it uses, and the floor it calculated from the person's resting energy. */
export function setCurrentPlan(doc, body, { now = new Date() } = {}) {
  const current = normalizeNutrition(doc);
  const floorKcal = Number(body?.floorKcal) > 0 ? Math.round(Number(body.floorKcal)) : null;
  // The app's own plan is not held to the floor: the person may have set it by hand.
  const plan = body?.plan == null ? null : validatePlan(body.plan);
  const next = plan || floorKcal ? { plan, floorKcal, updatedAt: now.toISOString() } : null;
  return { library: { ...current, current: next, revision: current.revision + 1 } };
}

/** An assistant proposes a plan. One proposal is open at a time: a new one replaces the open one. */
export function proposePlan(doc, input, { now = new Date(), id = crypto.randomUUID() } = {}) {
  const current = normalizeNutrition(doc);
  const plan = validatePlan(input, { floorKcal: current.current?.floorKcal });
  const reason = String(input?.reason || '').trim().slice(0, LIMITS.reasonLength);
  const at = now.toISOString();
  const proposal = { id, status: 'open', plan, reason, createdAt: at };
  const earlier = current.proposals.map((item) => (item.status === 'open' ? { ...item, status: 'replaced', resolvedAt: at } : item));
  return {
    proposal,
    library: { ...current, proposals: [...earlier, proposal].slice(-LIMITS.keptProposals), revision: current.revision + 1 },
  };
}

function resolveProposal(doc, proposalId, status, { now = new Date() } = {}) {
  const current = normalizeNutrition(doc);
  const proposal = current.proposals.find((item) => item.id === proposalId);
  if (!proposal) throw new NutritionError('This proposal does not exist.', { status: 404, code: 'proposal_not_found' });
  if (proposal.status !== 'open') throw new NutritionError(`This proposal is already ${proposal.status}.`, { status: 409, code: 'proposal_closed' });
  const resolved = { ...proposal, status, resolvedAt: now.toISOString() };
  return {
    proposal: resolved,
    library: { ...current, proposals: current.proposals.map((item) => (item.id === proposalId ? resolved : item)), revision: current.revision + 1 },
  };
}

/** The app accepted the proposal: it becomes the person's plan there, and the app reports it back. */
export function acceptProposal(doc, proposalId, options) {
  return resolveProposal(doc, proposalId, 'accepted', options);
}

export function dismissProposal(doc, proposalId, options) {
  return resolveProposal(doc, proposalId, 'dismissed', options);
}

export function openProposal(doc) {
  return normalizeNutrition(doc).proposals.find((item) => item.status === 'open') || null;
}

/** What the app gets: its plan as the server knows it, and the proposal waiting for an answer. */
export function nutritionForApp(doc) {
  const current = normalizeNutrition(doc);
  return { revision: current.revision, current: current.current, proposal: openProposal(current) };
}

function validateEntry(entry, date, index) {
  const where = `${date} entry ${index + 1}`;
  const id = String(entry?.id || '').trim();
  const name = String(entry?.name || '').trim().slice(0, LIMITS.nameLength);
  if (!id || id.length > 64) throw new NutritionError(`${where}: id is required.`);
  if (!name) throw new NutritionError(`${where}: name is required.`);
  if (!MEALS.includes(entry?.meal)) throw new NutritionError(`${where}: meal must be one of ${MEALS.join(', ')}.`);
  const unit = UNITS.includes(entry?.unit) ? entry.unit : 'g';
  const numbers = {};
  for (const key of ['amount', 'kcal', 'protein', 'carbs', 'fat']) {
    numbers[key] = amount(entry?.[key]);
    if (numbers[key] == null) throw new NutritionError(`${where}: ${key} must be a number of 0 or more.`);
  }
  const result = { id, meal: entry.meal, name, unit, ...numbers };
  for (const key of ['saturatedFat', 'fibre', 'salt']) {
    if (entry?.[key] != null && amount(entry[key]) != null) result[key] = amount(entry[key]);
  }
  const loggedAt = entry?.loggedAt ? new Date(entry.loggedAt) : null;
  if (loggedAt && !Number.isNaN(loggedAt.getTime())) result.loggedAt = loggedAt.toISOString();
  return result;
}

/**
 * The days the app uploads. Each day replaces what the server had for that date; a day with
 * no entries is removed.
 */
export function validateDays(input) {
  const days = Array.isArray(input) ? input : null;
  if (!days) throw new NutritionError('days must be a list.');
  if (days.length > LIMITS.daysPerUpload) throw new NutritionError(`Send at most ${LIMITS.daysPerUpload} days at a time.`, { status: 413, code: 'too_many_days' });
  const seen = new Set();
  return days.map((day) => {
    const date = String(day?.date || '');
    if (!isDate(date)) throw new NutritionError(`"${date}" is not a date. Use YYYY-MM-DD.`);
    if (seen.has(date)) throw new NutritionError(`${date} is in the list twice.`);
    seen.add(date);
    const entries = Array.isArray(day?.entries) ? day.entries : [];
    if (entries.length > LIMITS.entriesPerDay) throw new NutritionError(`${date}: at most ${LIMITS.entriesPerDay} entries a day.`, { status: 413, code: 'too_many_entries' });
    const valid = entries.map((entry, index) => validateEntry(entry, date, index));
    return { date, entries: valid, totals: dayTotals(valid) };
  });
}

export function dayTotals(entries) {
  const totals = { kcal: 0, protein: 0, carbs: 0, fat: 0 };
  for (const entry of entries || []) for (const key of Object.keys(totals)) totals[key] += Number(entry[key]) || 0;
  for (const key of Object.keys(totals)) totals[key] = Math.round(totals[key] * 10) / 10;
  return totals;
}

/** A date range from a query or tool arguments; defaults to the last `defaultDays` days. */
export function dateRange({ from, to } = {}, { today = new Date().toISOString().slice(0, 10), defaultDays = 14 } = {}) {
  const end = to == null || to === '' ? today : String(to);
  if (!isDate(end)) throw new NutritionError(`"${end}" is not a date. Use YYYY-MM-DD.`);
  const start = from == null || from === '' ? shiftDate(end, -(defaultDays - 1)) : String(from);
  if (!isDate(start)) throw new NutritionError(`"${start}" is not a date. Use YYYY-MM-DD.`);
  if (start > end) throw new NutritionError('from must not be after to.');
  if (daysBetween(start, end) >= LIMITS.rangeDays) throw new NutritionError(`Ask for at most ${LIMITS.rangeDays} days at a time.`);
  return { from: start, to: end };
}

function shiftDate(date, days) {
  const value = new Date(`${date}T00:00:00Z`);
  value.setUTCDate(value.getUTCDate() + days);
  return value.toISOString().slice(0, 10);
}

function daysBetween(from, to) {
  return Math.round((new Date(`${to}T00:00:00Z`) - new Date(`${from}T00:00:00Z`)) / 86400000);
}

/** The maximum that counts on a date under a plan, or null without a plan. */
export function maximumFor(plan, date) {
  if (!plan) return null;
  const weekday = new Date(`${date}T00:00:00Z`).getUTCDay() || 7;
  return plan.restDayMaximum + (plan.trainingWeekdays.includes(weekday) ? plan.trainingExtra : 0);
}

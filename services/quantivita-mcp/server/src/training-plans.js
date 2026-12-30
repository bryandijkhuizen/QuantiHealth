// Training plans (docs/design/plans/PLANS_HANDOFF.md, "Plans created by Claude or ChatGPT via MCP").
// Plans are never log data: nothing here reads from or writes to workouts, Apple Health, Strava
// or Progressa. The JSON shape mirrors the Swift `TrainingPlanLibrary` Codable model (ISO-8601
// dates), so the app can upload and download its library without a separate DTO.
import { muscleGroupFor, secondaryMusclesFor } from './muscle-groups.js';
import crypto from 'node:crypto';
import { expandTemplatePlan, isTemplateInput } from './plan-templates.js';
import { localDateOf } from './local-date.js';

export const LIMITS = Object.freeze({
  weeks: 24, sessionsPerWeek: 7, exercisesPerDay: 15, sets: 10, reps: 50, rir: 5,
  name: 60, notes: 500, openMcpDrafts: 20, changesPerCall: 50,
});
const PLAN_TYPES = ['strength', 'running', 'hybrid', 'cycling'];
const UNDO_WINDOW_MS = 24 * 60 * 60 * 1000;

export class PlanError extends Error {
  constructor(message, { status = 400, code = 'invalid_plan', details } = {}) {
    super(message);
    this.status = status;
    this.code = code;
    if (details) this.details = details;
  }
}

const id = () => crypto.randomUUID().toUpperCase();
// Whole seconds: Swift's JSONDecoder .iso8601 strategy rejects fractional seconds.
const isoSeconds = (ms) => new Date(ms).toISOString().replace(/\.\d{3}Z$/, 'Z');
const nowIso = (now) => isoSeconds(now ?? Date.now());
const text = (value) => (value === undefined || value === null ? '' : String(value).trim());
const norm = (value) => text(value).toLowerCase().replace(/\s+/g, ' ');
const isDateOnly = (value) => /^\d{4}-\d{2}-\d{2}$/.test(String(value || ''));
const startOfDayMs = (value) => {
  const date = new Date(value);
  return Date.UTC(date.getUTCFullYear(), date.getUTCMonth(), date.getUTCDate());
};

export function emptyLibrary() {
  return { revision: 0, plans: [], sessions: [], templates: [], proposals: [], deletedPlanIds: [], assistantMaySchedule: false, events: [] };
}

export function normalizeLibrary(value) {
  const library = value && typeof value === 'object' ? value : {};
  return {
    revision: Number.isInteger(library.revision) ? library.revision : 0,
    plans: Array.isArray(library.plans) ? library.plans : [],
    sessions: Array.isArray(library.sessions) ? library.sessions : [],
    templates: Array.isArray(library.templates) ? library.templates : [],
    proposals: Array.isArray(library.proposals) ? library.proposals : [],
    // Plan ids permanently gone (deleted via MCP, or confirmed deleted by the app): kept so a stale
    // app upload never resurrects them. Never sent to the app (see libraryForApp).
    deletedPlanIds: Array.isArray(library.deletedPlanIds) ? library.deletedPlanIds : [],
    // "Assistant may schedule reviewed plans" (Progressa: Plans). Off by default; only this lets
    // schedule_plan apply directly to a plan the user has already reviewed (see schedule_plan below).
    assistantMaySchedule: library.assistantMaySchedule === true,
    // Loose sessions (no plan) and templates: what Progressa added that no Quantivita version has
    // sent back yet, and what Progressa removed. See mergeAppLibrary. Never sent to an app.
    unseenIds: Array.isArray(library.unseenIds) ? library.unseenIds : [],
    removedIds: Array.isArray(library.removedIds) ? library.removedIds : [],
    // What happened to plans and proposals, newest last (get_plan_events). Never sent to the app.
    events: Array.isArray(library.events) ? library.events : [],
  };
}

const MAX_EVENTS = 300;
/** Appends events to a library copy; keeps the newest MAX_EVENTS. */
export function withEvents(library, events, { now } = {}) {
  const at = nowIso(now);
  const added = events.filter(Boolean).map((event) => compact({ id: id(), at, ...event }));
  if (!added.length) return library;
  return { ...library, events: [...(library.events || []), ...added].slice(-MAX_EVENTS) };
}

export function eventsSince(library, { since, planId, limit = 50 } = {}) {
  const from = since ? Date.parse(since) : Number.NEGATIVE_INFINITY;
  return (library.events || [])
    .filter((e) => Date.parse(e.at) > from && (!planId || e.planId === planId))
    .slice(-Math.min(Math.max(Number(limit) || 50, 1), 200));
}

// --- Client name -------------------------------------------------------------------------------

export function displayClientName(clientInfo) {
  const raw = text(clientInfo?.title || clientInfo?.name);
  if (!raw) return null;
  if (/claude/i.test(raw)) return 'Claude';
  if (/chatgpt|openai/i.test(raw)) return 'ChatGPT';
  return raw.slice(0, 40);
}

// --- Validation --------------------------------------------------------------------------------

function boundedText(value, field, max, errors, { required = false } = {}) {
  const result = text(value);
  if (required && !result) errors.push({ field, message: 'is required' });
  if (result.length > max) errors.push({ field, message: `must be at most ${max} characters` });
  return result || null;
}

function boundedInt(value, field, min, max, errors, { required = false } = {}) {
  if (value === undefined || value === null || value === '') {
    if (required) errors.push({ field, message: 'is required' });
    return null;
  }
  const number = Number(value);
  if (!Number.isInteger(number) || number < min || number > max) {
    errors.push({ field, message: `must be a whole number from ${min} to ${max}` });
    return null;
  }
  return number;
}

// Run/ride styles accepted from MCP input. The app keeps any string it already has.
export const TARGET_STYLES = ['easy', 'long', 'tempo', 'intervals', 'threshold', 'recovery', 'endurance', 'race', 'shakeout'];
export const WEEKDAYS = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];
export const SEGMENT_KINDS = ['warmup', 'work', 'recovery', 'cooldown', 'repeat'];
const STYLE_ALIASES = {
  z2: 'endurance', 'zone 2': 'endurance', zone2: 'endurance', 'zone two': 'endurance', duurloop: 'long',
  rustig: 'easy', interval: 'intervals', 'long run': 'long', 'easy run': 'easy',
};
const PACE = /^\d{1,2}:[0-5]\d$/;

function boundedNumber(value, field, min, max, errors, unit = '') {
  if (value === undefined || value === null || value === '') return null;
  const number = Number(value);
  if (!Number.isFinite(number) || number < min || number > max) {
    errors.push({ field, message: `must be a number from ${min} to ${max}${unit}`, received: value });
    return null;
  }
  return Math.round(number * 100) / 100;
}

function paceText(value, field, errors) {
  if (value === undefined || value === null || value === '') return null;
  const result = text(value);
  if (!PACE.test(result)) {
    errors.push({ field, message: 'must be a pace per km like "6:20"', received: value });
    return null;
  }
  return result;
}

/** Targets shared by a whole session and by each segment of its structure. */
function parseTargets(value, field, errors) {
  const powerWMin = boundedInt(value.powerWMin ?? value.powerW?.min, `${field}.powerWMin`, 1, 2000, errors);
  const powerWMax = boundedInt(value.powerWMax ?? value.powerW?.max, `${field}.powerWMax`, 1, 2000, errors);
  if (powerWMin !== null && powerWMax !== null && powerWMax < powerWMin) {
    errors.push({ field: `${field}.powerWMax`, message: 'must be at least powerWMin' });
  }
  return {
    durationMin: boundedNumber(value.durationMin, `${field}.durationMin`, 0.1, 600, errors, ' minutes'),
    paceMin: paceText(value.paceMin ?? value.pace?.min, `${field}.paceMin`, errors),
    paceMax: paceText(value.paceMax ?? value.pace?.max, `${field}.paceMax`, errors),
    hrMax: boundedInt(value.hrMax, `${field}.hrMax`, 60, 230, errors),
    powerWMin, powerWMax,
  };
}

function parseSegment(input, field, errors, depth = 0) {
  const value = input && typeof input === 'object' ? input : {};
  const kind = SEGMENT_KINDS.includes(value.kind) ? value.kind : null;
  if (!kind) errors.push({ field: `${field}.kind`, message: `must be one of ${SEGMENT_KINDS.join(', ')}`, received: value.kind });
  if (kind === 'repeat') {
    if (depth > 0) errors.push({ field, message: 'a repeat cannot contain another repeat' });
    const repeat = boundedInt(value.repeat, `${field}.repeat`, 1, 50, errors, { required: true });
    const inner = Array.isArray(value.segments) ? value.segments : [];
    if (!inner.length) errors.push({ field: `${field}.segments`, message: 'must contain at least one segment' });
    return compact({ kind, repeat, segments: inner.slice(0, 10).map((s, i) => parseSegment(s, `${field}.segments[${i}]`, errors, depth + 1)) });
  }
  return compact({
    kind,
    distanceKm: boundedNumber(value.distanceKm, `${field}.distanceKm`, 0.01, 100, errors, ' km'),
    ...parseTargets(value, field, errors),
    notes: boundedText(value.notes, `${field}.notes`, 120, errors),
  });
}

function parseRunTarget(value, field, errors) {
  if (value === undefined || value === null) return null;
  if (typeof value !== 'object') {
    errors.push({ field, message: 'must be an object with style and optional distanceKm, durationMin, targets and structure' });
    return null;
  }
  const rawStyle = boundedText(value.style, `${field}.style`, LIMITS.name, errors, { required: true });
  const style = rawStyle ? (STYLE_ALIASES[norm(rawStyle)] ?? norm(rawStyle)) : rawStyle;
  if (style && !TARGET_STYLES.includes(style)) {
    errors.push({ field: `${field}.style`, message: `must be one of ${TARGET_STYLES.join(', ')}`, received: value.style });
  }
  const structureInput = Array.isArray(value.structure) ? value.structure : [];
  if (structureInput.length > 20) errors.push({ field: `${field}.structure`, message: 'at most 20 segments' });
  const structure = structureInput.slice(0, 20).map((s, i) => parseSegment(s, `${field}.structure[${i}]`, errors));
  return compact({
    distanceKm: boundedNumber(value.distanceKm, `${field}.distanceKm`, 0.01, 300, errors, ' km'),
    style,
    ...parseTargets(value, field, errors),
    description: boundedText(value.description, `${field}.description`, LIMITS.notes, errors),
    indoor: typeof value.indoor === 'boolean' ? value.indoor : null,
    platform: boundedText(value.platform, `${field}.platform`, 30, errors),
    structure: structure.length ? structure : null,
  });
}

export function parseExercise(input, field, order, errors) {
  const value = input && typeof input === 'object' ? input : {};
  const reps = Array.isArray(value.reps) ? value.reps : (value.reps !== undefined ? [value.reps] : []);
  const exerciseName = boundedText(value.exercise ?? value.exerciseName ?? value.name, `${field}.exercise`, LIMITS.name, errors, { required: true });
  const targetSets = boundedInt(value.sets ?? value.targetSets, `${field}.sets`, 1, LIMITS.sets, errors, { required: true });
  const repRangeLow = boundedInt(value.repMin ?? value.repRangeLow ?? reps[0], `${field}.repMin`, 1, LIMITS.reps, errors, { required: true });
  const repRangeHigh = boundedInt(value.repMax ?? value.repRangeHigh ?? reps[1], `${field}.repMax`, 1, LIMITS.reps, errors);
  const targetRIR = boundedInt(value.targetRIR ?? value.rir, `${field}.targetRIR`, 0, LIMITS.rir, errors);
  const notes = boundedText(value.notes, `${field}.notes`, LIMITS.notes, errors);
  if (repRangeLow !== null && repRangeHigh !== null && repRangeHigh < repRangeLow) {
    errors.push({ field: `${field}.repMax`, message: 'must be at least repMin' });
  }
  return compact({ id: id(), order, exerciseName, targetSets, repRangeLow, repRangeHigh, targetRIR, notes });
}

function parseDay(input, field, defaults, errors) {
  const value = input && typeof input === 'object' ? input : {};
  const kindInput = KIND_ALIASES[value.kind] ?? value.kind;
  const kind = PLAN_TYPES.includes(kindInput) ? kindInput : defaults.kind;
  if (value.kind !== undefined && !PLAN_TYPES.includes(kindInput)) {
    errors.push({ field: `${field}.kind`, message: `must be one of ${PLAN_TYPES.join(', ')}`, received: value.kind });
  }
  const week = boundedInt(value.week ?? defaults.week, `${field}.week`, 1, LIMITS.weeks, errors, { required: true });
  const name = boundedText(value.name, `${field}.name`, LIMITS.name, errors, { required: true });
  const notes = boundedText(value.notes, `${field}.notes`, LIMITS.notes, errors);
  const runTarget = parseRunTarget(value.runTarget, `${field}.runTarget`, errors);
  let weekday = null;
  if (value.weekday !== undefined && value.weekday !== null) {
    weekday = WEEKDAYS.includes(norm(value.weekday).slice(0, 3)) ? norm(value.weekday).slice(0, 3) : null;
    if (!weekday) errors.push({ field: `${field}.weekday`, message: `must be one of ${WEEKDAYS.join(', ')}`, received: value.weekday });
  }
  const exercisesInput = Array.isArray(value.exercises) ? value.exercises : [];
  if (exercisesInput.length > LIMITS.exercisesPerDay) {
    errors.push({ field: `${field}.exercises`, message: `at most ${LIMITS.exercisesPerDay} exercises per day` });
  }
  const exercises = exercisesInput.slice(0, LIMITS.exercisesPerDay)
    .map((exercise, index) => parseExercise(exercise, `${field}.exercises[${index}]`, index, errors));
  return compact({ id: id(), week, index: defaults.index, weekday, name, kind, runTarget, notes, exercises });
}
const KIND_ALIASES = { run: 'running', ride: 'cycling', bike: 'cycling', fiets: 'cycling', kracht: 'strength' };

function compact(object) {
  return Object.fromEntries(Object.entries(object).filter(([, value]) => value !== null && value !== undefined));
}

function throwIfErrors(errors) {
  if (errors.length) {
    const describe = (e) => `${e.field} ${e.message}${e.received !== undefined ? ` (got ${JSON.stringify(e.received)})` : ''}`;
    throw new PlanError(`Invalid plan: ${errors.slice(0, 20).map(describe).join('; ')}${errors.length > 20 ? `; and ${errors.length - 20} more` : ''}`, {
      code: 'validation_failed', details: errors,
    });
  }
}

export function incompleteDayWarnings(plan) {
  const isTargetKind = (kind) => kind === 'running' || kind === 'cycling';
  return plan.days
    .filter((day) => (isTargetKind(day.kind) ? !day.runTarget
      : day.kind === 'hybrid' ? !(day.exercises || []).length && !day.runTarget
        : !(day.exercises || []).length))
    .map((day) => `Week ${day.week} · ${day.name} has no ${isTargetKind(day.kind) ? 'target' : 'exercises'} yet.`);
}

/** Builds a new MCP draft from create_plan input. Throws PlanError with per-field details. */
export function buildPlanFromInput(input, { sourceClient = null, now } = {}) {
  const raw = input && typeof input === 'object' ? input : {};
  const templateForm = isTemplateInput(raw);
  const expanded = templateForm ? expandTemplatePlan(raw) : null;
  const value = expanded ? { ...raw, days: expanded.days, weeks: expanded.weeks } : raw;
  const errors = [];
  const name = boundedText(value.name, 'name', LIMITS.name, errors, { required: true });
  const type = PLAN_TYPES.includes(value.type) ? value.type : null;
  if (!type) errors.push({ field: 'type', message: `must be one of ${PLAN_TYPES.join(', ')}`, received: value.type });
  const weeksCount = boundedInt(value.weeks ?? value.weeksCount, 'weeks', 1, LIMITS.weeks, errors, { required: true });
  const givenPerWeek = boundedInt(value.sessionsPerWeek, 'sessionsPerWeek', 1, LIMITS.sessionsPerWeek, errors);
  const progressionNote = boundedText(value.progressionNote, 'progressionNote', LIMITS.notes, errors);
  const daysInput = Array.isArray(value.days) ? value.days : [];
  if (!daysInput.length) errors.push({ field: 'days', message: 'must contain at least one day (or use templates + pattern)' });
  let startDate = null;
  if (value.startDate !== undefined && value.startDate !== null) {
    if (isDateOnly(value.startDate)) startDate = value.startDate;
    else errors.push({ field: 'startDate', message: 'must be YYYY-MM-DD', received: value.startDate });
  }
  const replacesPlanIds = Array.isArray(value.replacesPlanIds) ? value.replacesPlanIds.map(text).filter(Boolean).slice(0, 10) : [];
  throwIfErrors(errors);

  const perWeek = new Map();
  const parsed = daysInput.map((day, index) => {
    const week = Number(day?.week ?? 1);
    perWeek.set(week, (perWeek.get(week) ?? 0) + 1);
    return parseDay(day, `days[${index}]`, { kind: type === 'hybrid' ? 'strength' : type, week, index: 0 }, errors);
  });
  for (const day of parsed) {
    if (day.week > weeksCount) errors.push({ field: `days (week ${day.week})`, message: `is after the last week (${weeksCount})` });
  }
  for (const [week, count] of perWeek) {
    if (count > LIMITS.sessionsPerWeek) errors.push({ field: `days (week ${week})`, message: `has more than ${LIMITS.sessionsPerWeek} days` });
  }
  throwIfErrors(errors);

  // 0-based index per week, in weekday order when weekdays are given, otherwise in input order.
  const days = [];
  for (let week = 1; week <= weeksCount; week += 1) {
    const inWeek = parsed.filter((d) => d.week === week);
    const sorted = inWeek.every((d) => d.weekday)
      ? [...inWeek].sort((a, b) => WEEKDAYS.indexOf(a.weekday) - WEEKDAYS.indexOf(b.weekday))
      : inWeek;
    sorted.forEach((day, index) => days.push({ ...day, index }));
  }

  const counts = [...perWeek.values()];
  const sessionsPerWeek = givenPerWeek ?? Math.max(1, ...counts);
  const warnings = [];
  if (!templateForm && givenPerWeek) {
    const off = [...perWeek].filter(([, count]) => count > givenPerWeek).map(([week]) => week);
    if (off.length) warnings.push(`Weeks ${off.join(', ')} have more days than sessionsPerWeek (${givenPerWeek}).`);
  }
  const plan = compact({
    id: id(), name, type, weeksCount, sessionsPerWeek, progressionNote, startDate,
    replacesPlanIds: replacesPlanIds.length ? replacesPlanIds : null,
    status: 'draft', source: 'mcp', sourceClient, createdAt: nowIso(now), revision: 1, updatedAt: nowIso(now), updatedBy: 'mcp',
    days,
  });
  warnings.push(...incompleteDayWarnings(plan));
  return { plan, warnings };
}

/** Per-week totals for previews (validate_plan, create_plan, get_plan view=summary). */
export function planWeekOverview(plan) {
  const weeks = [];
  for (let week = 1; week <= plan.weeksCount; week += 1) {
    const days = plan.days.filter((d) => d.week === week).sort((a, b) => a.index - b.index);
    const strength = days.filter((d) => (d.exercises || []).length).length;
    const runKm = days.filter((d) => d.kind === 'running').reduce((sum, d) => sum + Number(d.runTarget?.distanceKm || 0), 0);
    const rideMin = days.filter((d) => d.kind === 'cycling').reduce((sum, d) => sum + Number(d.runTarget?.durationMin || 0), 0);
    weeks.push({
      week,
      sessions: days.map((d) => [d.weekday, d.name].filter(Boolean).join(' ')),
      strengthSessions: strength,
      runKm: Math.round(runKm * 10) / 10,
      rideMin: Math.round(rideMin),
    });
  }
  return weeks;
}

// --- Exercise library --------------------------------------------------------------------------

/** Exercise names the user has logged (Progressa details) or already uses in plans/templates. */
export function exerciseLibrary(userData, library) {
  const counts = new Map();
  const add = (name, weight = 1) => {
    const label = text(name);
    if (!label || label === 'Exercise') return;
    const key = norm(label);
    const current = counts.get(key) || { name: label, timesLogged: 0, inPlans: false };
    if (weight) current.timesLogged += weight; else current.inPlans = true;
    counts.set(key, current);
  };
  for (const workout of userData?.workouts || []) {
    for (const exercise of workout?.progressaDetails?.exercises || []) add(exercise?.name);
  }
  for (const plan of library?.plans || []) for (const day of plan.days || []) for (const e of day.exercises || []) add(e.exerciseName, 0);
  for (const template of library?.templates || []) for (const e of template.exercises || []) add(e.exerciseName, 0);
  return [...counts.values()]
    .map((e) => ({ ...e, muscleGroup: muscleGroupFor(e), secondaryMuscleGroups: secondaryMusclesFor(e) }))
    .sort((a, b) => b.timesLogged - a.timesLogged || a.name.localeCompare(b.name));
}

export function unmappedExercises(plan, exercises) {
  const known = new Set(exercises.map((e) => norm(e.name)));
  if (!known.size) return [];
  const names = new Map();
  for (const day of plan.days || []) for (const e of day.exercises || []) {
    if (!known.has(norm(e.exerciseName))) names.set(norm(e.exerciseName), e.exerciseName);
  }
  return [...names.values()];
}

// --- Plan editing ------------------------------------------------------------------------------

/** A plan Claude may change in place: its own draft, never reviewed and never edited by the user. */
export function isDirectlyEditableByMcp(plan) {
  return plan.source === 'mcp' && !plan.reviewedAt && !plan.editedByUserAt && plan.status !== 'archived';
}

function sessionsForPlan(sessions, planId) {
  return sessions.filter((s) => s?.source?.plan?.planId === planId);
}

/** Day ids that already have a scheduled session before today: the past never changes. */
function pastDayIds(plan, sessions, now) {
  const today = startOfDayMs(now ?? Date.now());
  return new Set(sessionsForPlan(sessions, plan.id)
    .filter((s) => startOfDayMs(s.date) < today)
    .map((s) => s.source.plan.dayId));
}

function selectDays(plan, change, label) {
  if (change.dayId) {
    const day = plan.days.find((d) => d.id === change.dayId);
    if (!day) throw new PlanError(`${label}: no day with id ${change.dayId}`, { code: 'day_not_found' });
    return [day];
  }
  if (!text(change.dayName)) throw new PlanError(`${label}: give dayId, or dayName with optional weeks`, { code: 'validation_failed' });
  const weeks = Array.isArray(change.weeks) && change.weeks.length ? new Set(change.weeks.map(Number)) : null;
  const days = plan.days.filter((d) => norm(d.name) === norm(change.dayName) && (!weeks || weeks.has(d.week)));
  if (!days.length) throw new PlanError(`${label}: no day named "${change.dayName}"${weeks ? ` in weeks ${[...weeks].join(', ')}` : ''}`, { code: 'day_not_found' });
  return days;
}

function findExercise(day, name, label) {
  const exercise = (day.exercises || []).find((e) => norm(e.exerciseName) === norm(name));
  if (!exercise) throw new PlanError(`${label}: "${name}" is not in week ${day.week} · ${day.name}`, { code: 'exercise_not_found' });
  return exercise;
}

function renumber(day) {
  day.exercises = (day.exercises || []).map((e, index) => ({ ...e, order: index }));
}

export const CHANGE_OPS = [
  'rename_plan', 'set_progression_note', 'archive_plan', 'schedule_plan', 'unschedule_plan',
  'update_day', 'add_day', 'remove_day',
  'add_exercise', 'remove_exercise', 'update_exercise', 'replace_exercise', 'reorder_exercises',
  'move_session',
];

const DAY_MS = 24 * 60 * 60 * 1000;

/** The next Monday on/after `now` (or today itself, if it's already a Monday). */
function nextMondayMs(now) {
  const today = startOfDayMs(now ?? Date.now());
  const weekday = new Date(today).getUTCDay(); // 0=Sun..6=Sat
  return today + ((8 - weekday) % 7) * DAY_MS;
}

/**
 * Archives each plan (future, not-yet-happened sessions removed, status set to 'archived'),
 * skipping ids that don't exist or are already archived. Shared by updatePlanInLibrary's direct
 * apply and acceptProposal, so schedule_plan's replacesPlanIds behaves the same whether it lands
 * immediately or only once the user accepts the proposal later.
 */
function archivePlans(plans, sessions, planIds, now) {
  const today = startOfDayMs(now ?? Date.now());
  let nextPlans = plans;
  let nextSessions = sessions;
  const archivedPlanIds = [];
  for (const planId of planIds) {
    const target = nextPlans.find((p) => p.id === planId);
    if (!target || target.status === 'archived') continue;
    nextSessions = nextSessions.filter((s) => s?.source?.plan?.planId !== planId || startOfDayMs(s.date) < today);
    nextPlans = nextPlans.map((p) => (p.id === planId
      ? { ...p, status: 'archived', revision: (p.revision ?? 0) + 1, updatedAt: nowIso(now), updatedBy: 'mcp' }
      : p));
    archivedPlanIds.push(planId);
  }
  return { plans: nextPlans, sessions: nextSessions, archivedPlanIds };
}

/**
 * Applies change operations to a copy of the plan (and its sessions). Days that already have a
 * session in the past are skipped with a warning; the log is never touched.
 * Returns { plan, sessions, warnings, descriptions }.
 */
export function applyChanges(plan, sessions, changes, { now } = {}) {
  if (!Array.isArray(changes) || !changes.length) throw new PlanError('changes must contain at least one operation', { code: 'validation_failed' });
  if (changes.length > LIMITS.changesPerCall) throw new PlanError(`at most ${LIMITS.changesPerCall} changes per call`, { code: 'validation_failed' });
  // schedule_plan has its own permission rule (see updatePlanInLibrary) that only makes sense when
  // it's the only change in the call.
  if (changes.length > 1 && changes.some((c) => c?.op === 'schedule_plan')) {
    throw new PlanError('schedule_plan must be the only change in the call', { code: 'validation_failed' });
  }
  const next = structuredClone(plan);
  let nextSessions = structuredClone(sessions);
  const past = pastDayIds(plan, sessions, now);
  const warnings = [];
  const descriptions = [];
  const today = startOfDayMs(now ?? Date.now());
  let scheduleInfo = null;

  const editableDays = (days, label) => {
    const kept = days.filter((d) => !past.has(d.id));
    if (kept.length < days.length) warnings.push(`${label}: skipped ${days.length - kept.length} day(s) that already happened.`);
    if (!kept.length) throw new PlanError(`${label}: only targets days that already happened`, { code: 'past_day' });
    return kept;
  };

  const perChange = [];
  changes.forEach((change, index) => {
    const before = descriptions.length;
    applyOne(change, index);
    perChange.push(descriptions.slice(before).join('\n'));
  });
  return { plan: next, sessions: nextSessions, warnings, descriptions, perChange, scheduleInfo };

  function applyOne(change, index) {
    const label = `changes[${index}] (${change?.op})`;
    const errors = [];
    switch (change?.op) {
      case 'rename_plan': {
        const name = boundedText(change.name, `${label}.name`, LIMITS.name, errors, { required: true });
        throwIfErrors(errors);
        descriptions.push(`Rename plan "${next.name}" → "${name}"`);
        next.name = name;
        break;
      }
      case 'set_progression_note': {
        next.progressionNote = boundedText(change.note, `${label}.note`, LIMITS.notes, errors) ?? undefined;
        throwIfErrors(errors);
        descriptions.push('Update progression note');
        break;
      }
      case 'archive_plan': {
        const upcoming = sessionsForPlan(nextSessions, next.id).filter((s) => startOfDayMs(s.date) >= today);
        nextSessions = nextSessions.filter((s) => !upcoming.includes(s));
        next.status = 'archived';
        descriptions.push(upcoming.length ? `Archive plan (${upcoming.length} upcoming sessions will be removed)` : 'Archive plan');
        break;
      }
      case 'schedule_plan': {
        if (!next.days.length) throw new PlanError(`${label}: plan has no days to schedule`, { code: 'validation_failed' });
        // Defaults to the plan's own startDate (set at create_plan time) when given, else the next Monday.
        const requestedStartDate = change.startDate !== undefined && change.startDate !== null ? change.startDate : next.startDate;
        let startMs;
        if (requestedStartDate) {
          if (!isDateOnly(requestedStartDate)) throw new PlanError(`${label}: startDate must be YYYY-MM-DD`, { code: 'validation_failed' });
          startMs = Date.parse(`${requestedStartDate}T00:00:00Z`);
          if (new Date(startMs).getUTCDay() !== 1) throw new PlanError(`${label}: startDate must be a Monday`, { code: 'validation_failed' });
        } else {
          startMs = nextMondayMs(now);
        }
        if (startMs < today) throw new PlanError(`${label}: startDate cannot be in the past`, { code: 'validation_failed' });
        // One session per PlanDay, placed at the date offset from startMs (a Monday): the day's own
        // weekday when set (Mon=0..Sun=6), otherwise its index — a deterministic placement, not the
        // app's own interactive weekday-picker (RDSchedulePlanScreen), which stays a separate, app-only path.
        const generated = next.days.map((day) => {
          const weekdayOffset = day.weekday ? WEEKDAYS.indexOf(day.weekday) : day.index;
          return {
            id: id(),
            date: isoSeconds(startMs + ((day.week - 1) * 7 + weekdayOffset) * DAY_MS),
            weekNumber: day.week,
            source: { plan: { planId: next.id, dayId: day.id } },
          };
        });
        // Falls back to the plan's own persisted replacesPlanIds (set at create_plan time) when the
        // call doesn't pass one, so scheduling a plan created with it needs no extra argument.
        const replaceIds = new Set(
          (Array.isArray(change.replacesPlanIds) ? change.replacesPlanIds : next.replacesPlanIds || [])
            .map(String).filter((pid) => pid !== next.id),
        );
        const generatedDates = new Set(generated.map((s) => startOfDayMs(s.date)));
        const conflict = nextSessions.find((s) => s?.source?.plan && s.source.plan.planId !== next.id
          && !replaceIds.has(s.source.plan.planId) && generatedDates.has(startOfDayMs(s.date)));
        if (conflict) throw new PlanError(`${label}: overlaps with an already-scheduled plan on ${localDateOf(conflict.date)}`, { code: 'schedule_overlap' });
        // Idempotent: replace this plan's own future sessions instead of duplicating them, so a
        // second schedule_plan call (same or different startDate) never leaves doubles behind.
        nextSessions = nextSessions.filter((s) => s?.source?.plan?.planId !== next.id || startOfDayMs(s.date) < today);
        nextSessions = [...nextSessions, ...generated];
        next.status = 'scheduled';
        const scheduledFrom = localDateOf(generated[0].date);
        const scheduledTo = localDateOf([...generated].sort((a, b) => a.date.localeCompare(b.date)).at(-1).date);
        scheduleInfo = { sessionsScheduled: generated.length, scheduledFrom, scheduledTo, replacesPlanIds: [...replaceIds] };
        descriptions.push(`Schedule ${generated.length} session(s) from ${scheduledFrom} to ${scheduledTo}`);
        break;
      }
      case 'unschedule_plan': {
        const upcoming = sessionsForPlan(nextSessions, next.id).filter((s) => startOfDayMs(s.date) >= today);
        nextSessions = nextSessions.filter((s) => !upcoming.includes(s));
        next.status = 'draft';
        descriptions.push(upcoming.length ? `Unschedule plan (${upcoming.length} upcoming sessions removed)` : 'Unschedule plan');
        break;
      }
      case 'update_day': {
        for (const day of editableDays(selectDays(next, change, label), label)) {
          if (change.name !== undefined) day.name = boundedText(change.name, `${label}.name`, LIMITS.name, errors, { required: true });
          if (change.notes !== undefined) day.notes = boundedText(change.notes, `${label}.notes`, LIMITS.notes, errors) ?? undefined;
          if (change.runTarget !== undefined) day.runTarget = parseRunTarget(change.runTarget, `${label}.runTarget`, errors) ?? undefined;
          if (change.weekday !== undefined) {
            const weekday = norm(change.weekday).slice(0, 3);
            if (WEEKDAYS.includes(weekday)) day.weekday = weekday;
            else errors.push({ field: `${label}.weekday`, message: `must be one of ${WEEKDAYS.join(', ')}`, received: change.weekday });
          }
          if (change.kind !== undefined) {
            const kind = KIND_ALIASES[change.kind] ?? change.kind;
            if (PLAN_TYPES.includes(kind)) day.kind = kind;
            else errors.push({ field: `${label}.kind`, message: `must be one of ${PLAN_TYPES.join(', ')}`, received: change.kind });
          }
          descriptions.push(`Week ${day.week} · ${day.name}: update day`);
        }
        throwIfErrors(errors);
        break;
      }
      case 'add_day': {
        const weeks = Array.isArray(change.weeks) && change.weeks.length ? change.weeks.map(Number) : [Number(change.day?.week)];
        for (const week of weeks) {
          if (!Number.isInteger(week) || week < 1 || week > next.weeksCount) {
            throw new PlanError(`${label}: week must be from 1 to ${next.weeksCount}`, { code: 'validation_failed' });
          }
          const inWeek = next.days.filter((d) => d.week === week);
          if (inWeek.length >= LIMITS.sessionsPerWeek) throw new PlanError(`${label}: week ${week} already has ${LIMITS.sessionsPerWeek} days`, { code: 'validation_failed' });
          const day = parseDay({ ...change.day, week }, `${label}.day`, { kind: next.type === 'hybrid' ? 'strength' : next.type, week, index: inWeek.length }, errors);
          throwIfErrors(errors);
          next.days.push(day);
          descriptions.push(`Week ${week}: add day "${day.name}"`);
        }
        break;
      }
      case 'remove_day': {
        for (const day of editableDays(selectDays(next, change, label), label)) {
          next.days = next.days.filter((d) => d.id !== day.id);
          nextSessions = nextSessions.filter((s) => s?.source?.plan?.dayId !== day.id);
          next.days.filter((d) => d.week === day.week).sort((a, b) => a.index - b.index).forEach((d, i) => { d.index = i; });
          descriptions.push(`Week ${day.week}: remove day "${day.name}"`);
        }
        break;
      }
      case 'add_exercise': {
        for (const day of editableDays(selectDays(next, change, label), label)) {
          if ((day.exercises || []).length >= LIMITS.exercisesPerDay) throw new PlanError(`${label}: week ${day.week} · ${day.name} already has ${LIMITS.exercisesPerDay} exercises`, { code: 'validation_failed' });
          const exercise = parseExercise(change.exercise, `${label}.exercise`, 0, errors);
          throwIfErrors(errors);
          const position = Number.isInteger(change.position) ? Math.max(0, Math.min(change.position, day.exercises.length)) : day.exercises.length;
          day.exercises.splice(position, 0, exercise);
          renumber(day);
          descriptions.push(`Week ${day.week} · ${day.name}: add ${exercise.exerciseName} ${exercise.targetSets}×${repLabel(exercise)}`);
        }
        break;
      }
      case 'remove_exercise': {
        for (const day of editableDays(selectDays(next, change, label), label)) {
          const exercise = findExercise(day, change.exercise, label);
          day.exercises = day.exercises.filter((e) => e.id !== exercise.id);
          renumber(day);
          descriptions.push(`Week ${day.week} · ${day.name}: remove ${exercise.exerciseName}`);
        }
        break;
      }
      case 'update_exercise': {
        for (const day of editableDays(selectDays(next, change, label), label)) {
          const exercise = findExercise(day, change.exercise, label);
          const before = `${exercise.targetSets}×${repLabel(exercise)}${exercise.targetRIR !== undefined ? ` @RIR ${exercise.targetRIR}` : ''}`;
          const merged = parseExercise({
            exercise: exercise.exerciseName,
            sets: change.sets ?? exercise.targetSets,
            repMin: change.repMin ?? exercise.repRangeLow,
            repMax: change.repMax !== undefined ? change.repMax : exercise.repRangeHigh,
            targetRIR: change.targetRIR !== undefined ? change.targetRIR : exercise.targetRIR,
            notes: change.notes !== undefined ? change.notes : exercise.notes,
          }, label, exercise.order, errors);
          throwIfErrors(errors);
          Object.assign(exercise, { ...merged, id: exercise.id });
          for (const key of ['repRangeHigh', 'targetRIR', 'notes']) if (merged[key] === undefined) delete exercise[key];
          const after = `${exercise.targetSets}×${repLabel(exercise)}${exercise.targetRIR !== undefined ? ` @RIR ${exercise.targetRIR}` : ''}`;
          descriptions.push(`Week ${day.week} · ${day.name}: ${exercise.exerciseName} ${before} → ${after}`);
        }
        break;
      }
      case 'replace_exercise': {
        const replacement = boundedText(change.with, `${label}.with`, LIMITS.name, errors, { required: true });
        throwIfErrors(errors);
        for (const day of editableDays(selectDays(next, change, label), label)) {
          const exercise = findExercise(day, change.exercise, label);
          descriptions.push(`Week ${day.week} · ${day.name}: ${exercise.exerciseName} → ${replacement}`);
          exercise.exerciseName = replacement;
          for (const key of ['sets', 'repMin', 'repMax', 'targetRIR']) {
            if (change[key] === undefined) continue;
            const field = { sets: 'targetSets', repMin: 'repRangeLow', repMax: 'repRangeHigh', targetRIR: 'targetRIR' }[key];
            exercise[field] = change[key];
          }
          parseExercise(exercise, label, exercise.order, errors);
          throwIfErrors(errors);
        }
        break;
      }
      case 'reorder_exercises': {
        const order = Array.isArray(change.order) ? change.order.map(norm) : [];
        for (const day of editableDays(selectDays(next, change, label), label)) {
          const current = day.exercises.map((e) => norm(e.exerciseName));
          if (order.length !== current.length || order.some((n) => !current.includes(n))) {
            throw new PlanError(`${label}: order must list every exercise of week ${day.week} · ${day.name} exactly once`, { code: 'validation_failed' });
          }
          day.exercises.sort((a, b) => order.indexOf(norm(a.exerciseName)) - order.indexOf(norm(b.exerciseName)));
          renumber(day);
          descriptions.push(`Week ${day.week} · ${day.name}: reorder exercises`);
        }
        break;
      }
      case 'move_session': {
        const session = nextSessions.find((s) => s.id === change.sessionId && s?.source?.plan?.planId === next.id);
        if (!session) throw new PlanError(`${label}: no scheduled session ${change.sessionId} in this plan`, { code: 'session_not_found' });
        if (!isDateOnly(change.date)) throw new PlanError(`${label}: date must be YYYY-MM-DD`, { code: 'validation_failed' });
        if (startOfDayMs(session.date) < today) throw new PlanError(`${label}: that session already happened`, { code: 'past_day' });
        const target = Date.parse(`${change.date}T00:00:00Z`);
        if (target < today) throw new PlanError(`${label}: cannot move a session into the past`, { code: 'past_day' });
        const time = new Date(session.date);
        const moved = isoSeconds(target + (time.getUTCHours() * 3600 + time.getUTCMinutes() * 60) * 1000);
        if (nextSessions.some((s) => s.id !== session.id && startOfDayMs(s.date) === target)) {
          warnings.push(`${change.date} already has a session.`);
        }
        descriptions.push(`Move session ${localDateOf(session.date)} → ${change.date}`);
        session.date = moved;
        break;
      }
      default:
        throw new PlanError(`${label}: unknown op. Use one of ${CHANGE_OPS.join(', ')}`, { code: 'validation_failed' });
    }
  }
}

function repLabel(exercise) {
  return exercise.repRangeHigh && exercise.repRangeHigh !== exercise.repRangeLow
    ? `${exercise.repRangeLow}–${exercise.repRangeHigh}` : String(exercise.repRangeLow);
}

// --- Library-level operations (MCP) ------------------------------------------------------------

export function proposalState(library, proposal) {
  if (proposal.status !== 'open') return proposal.status;
  const plan = library.plans.find((p) => p.id === proposal.planId);
  if (!plan) return 'stale';
  return (plan.revision ?? 0) === proposal.baseRevision ? 'open' : 'stale';
}

export function planSummary(library, plan, { now } = {}) {
  const sessions = sessionsForPlan(library.sessions, plan.id);
  const dates = sessions.map((s) => s.date).sort();
  const today = startOfDayMs(now ?? Date.now());
  const openProposal = library.proposals.find((p) => p.planId === plan.id && proposalState(library, p) === 'open');
  return compact({
    id: plan.id, name: plan.name, type: plan.type, status: plan.status, source: plan.source,
    sourceClient: plan.sourceClient, reviewed: Boolean(plan.reviewedAt), revision: plan.revision ?? 0,
    weeks: plan.weeksCount, sessionsPerWeek: plan.sessionsPerWeek,
    scheduledFrom: localDateOf(dates[0]) ?? undefined, scheduledTo: localDateOf(dates.at(-1)) ?? undefined,
    sessionsScheduled: sessions.length,
    sessionsPast: sessions.filter((s) => startOfDayMs(s.date) < today).length,
    editMode: isDirectlyEditableByMcp(plan) ? 'direct' : 'proposal',
    openProposalId: openProposal?.id,
  });
}

export function planDetail(library, plan, options = {}) {
  const latest = library.proposals.filter((p) => p.planId === plan.id).sort((a, b) => b.createdAt.localeCompare(a.createdAt))[0];
  const view = options.view || 'full';
  const head = {
    ...planSummary(library, plan, options),
    progressionNote: plan.progressionNote ?? null,
    startDate: plan.startDate ?? null,
    replacesPlanIds: plan.replacesPlanIds ?? [],
  };
  if (view === 'summary') {
    return { ...head, weeksOverview: planWeekOverview(plan), latestProposal: latest ? { id: latest.id, status: proposalState(library, latest), summary: latest.summary } : null };
  }
  const weekFilter = Number.isInteger(options.week) ? options.week : null;
  return {
    ...head,
    days: [...plan.days].filter((d) => !weekFilter || d.week === weekFilter).sort((a, b) => a.week - b.week || a.index - b.index),
    scheduledSessions: sessionsForPlan(library.sessions, plan.id)
      .filter((s) => !weekFilter || s.weekNumber === weekFilter)
      .map((s) => ({ id: s.id, date: s.date, weekNumber: s.weekNumber, dayId: s.source.plan.dayId }))
      .sort((a, b) => a.date.localeCompare(b.date)),
    latestProposal: latest ? { id: latest.id, status: proposalState(library, latest), summary: latest.summary, createdAt: latest.createdAt } : null,
  };
}

export function requirePlan(library, planId) {
  const plan = library.plans.find((p) => p.id === planId);
  if (!plan) throw new PlanError(`No plan with id ${planId}`, { status: 404, code: 'plan_not_found' });
  return plan;
}

export function createPlanInLibrary(library, input, { sourceClient, now, exercises = [] } = {}) {
  const key = text(input?.idempotencyKey).slice(0, 100);
  if (key) {
    const existing = library.plans.find((p) => p.mcpIdempotencyKey === key);
    if (existing) return { library, plan: existing, warnings: ['Already created with this idempotencyKey.'], duplicate: true };
  }
  const openDrafts = library.plans.filter((p) => p.source === 'mcp' && !p.reviewedAt).length;
  if (openDrafts >= LIMITS.openMcpDrafts) {
    throw new PlanError(`There are already ${LIMITS.openMcpDrafts} unreviewed AI plans. Ask the user to review or delete some in Progressa first.`, { code: 'too_many_drafts', status: 409 });
  }
  const { plan, warnings } = buildPlanFromInput(input, { sourceClient, now });
  if (key) plan.mcpIdempotencyKey = key;
  const unmapped = unmappedExercises(plan, exercises);
  if (unmapped.length) plan.unmappedExercises = unmapped;
  const recentTwin = library.plans.find((p) => norm(p.name) === norm(plan.name) && Date.parse(plan.createdAt) - Date.parse(p.createdAt) < 10 * 60 * 1000);
  if (recentTwin) warnings.push(`A plan named "${recentTwin.name}" was created less than 10 minutes ago (${recentTwin.id}).`);
  for (const replacedId of plan.replacesPlanIds || []) {
    const replaced = library.plans.find((p) => p.id === replacedId);
    if (!replaced) throw new PlanError(`replacesPlanIds: no plan with id ${replacedId}`, { status: 404, code: 'plan_not_found' });
  }
  if (plan.replacesPlanIds) {
    const names = plan.replacesPlanIds.map((pid) => library.plans.find((p) => p.id === pid).name);
    warnings.push(`When the user keeps or schedules this plan, these plans are archived: ${names.join(', ')}.`);
  }
  const next = { ...library, revision: library.revision + 1, plans: [...library.plans, plan] };
  return {
    library: withEvents(next, [{ type: 'plan_created', planId: plan.id, planName: plan.name, by: 'mcp', replacesPlanIds: plan.replacesPlanIds }], { now }),
    plan, warnings, unmapped,
  };
}

/** update_plan: direct on Claude's own unreviewed draft, otherwise a change proposal. */
export function updatePlanInLibrary(library, planId, baseRevision, changes, { sourceClient, summary, now, exercises = [], forceProposal = false } = {}) {
  const plan = requirePlan(library, planId);
  if (!Number.isInteger(baseRevision) || baseRevision !== (plan.revision ?? 0)) {
    throw new PlanError(`Plan changed since revision ${baseRevision}; current revision is ${plan.revision ?? 0}. Call get_plan and try again.`, { status: 409, code: 'revision_conflict' });
  }
  if (plan.status === 'archived' && !changes.every((c) => c?.op === 'rename_plan')) {
    throw new PlanError('This plan is archived. Create a new plan instead.', { code: 'plan_archived' });
  }
  const result = applyChanges(plan, library.sessions, changes, { now });
  const unmapped = unmappedExercises(result.plan, exercises);
  // schedule_plan has its own permission rule (see PLANS_HANDOFF.md): it only ever applies
  // directly once the plan has been reviewed AND the user turned on "assistant may schedule
  // reviewed plans" — a plan that was never reviewed is never scheduled directly, even if it's
  // Claude's own draft. (applyChanges already rejects mixing schedule_plan with other changes.)
  const scheduleChange = changes.length === 1 ? changes.find((c) => c?.op === 'schedule_plan') : null;
  const canApplyDirect = scheduleChange
    ? Boolean(plan.reviewedAt) && library.assistantMaySchedule === true
    : isDirectlyEditableByMcp(plan);
  if (!forceProposal && canApplyDirect) {
    const updated = { ...result.plan, revision: (plan.revision ?? 0) + 1, updatedAt: nowIso(now), updatedBy: 'mcp' };
    if (unmapped.length) updated.unmappedExercises = unmapped; else delete updated.unmappedExercises;
    let plans = library.plans.map((p) => (p.id === planId ? updated : p));
    let sessions = result.sessions;
    let archivedPlanIds = [];
    if (result.scheduleInfo?.replacesPlanIds?.length) {
      const archived = archivePlans(plans, sessions, result.scheduleInfo.replacesPlanIds, now);
      plans = archived.plans; sessions = archived.sessions; archivedPlanIds = archived.archivedPlanIds;
    }
    return {
      mode: 'applied',
      library: withEvents(
        { ...library, revision: library.revision + 1, plans, sessions },
        [{ type: 'plan_updated', planId, planName: updated.name, by: 'mcp', summary: result.descriptions.slice(0, 3).join('; ') }],
        { now },
      ),
      plan: plans.find((p) => p.id === planId), warnings: result.warnings, descriptions: result.descriptions, unmapped,
      scheduleInfo: result.scheduleInfo, archivedPlanIds,
    };
  }
  const proposal = {
    id: id(), planId, baseRevision: plan.revision ?? 0, changes, descriptions: result.descriptions,
    // One line (possibly multi-line) per change, in the same order as `changes`: what the app toggles.
    changeSummaries: result.perChange,
    summary: text(summary).slice(0, 200) || result.descriptions.slice(0, 2).join('; '),
    sourceClient, createdAt: nowIso(now), status: 'open', warnings: result.warnings,
    unmappedExercises: unmapped.length ? unmapped : undefined,
  };
  // One open proposal per plan: a new one supersedes the previous.
  const proposals = library.proposals.map((p) => (p.planId === planId && p.status === 'open' ? { ...p, status: 'superseded' } : p));
  return {
    mode: 'proposed',
    library: withEvents({ ...library, revision: library.revision + 1, proposals: [...proposals, compact(proposal)] },
      [{ type: 'proposal_created', planId, planName: plan.name, proposalId: proposal.id, by: 'mcp', summary: proposal.summary }], { now }),
    plan, proposal, warnings: result.warnings, descriptions: result.descriptions, unmapped,
    scheduleInfo: result.scheduleInfo, archivedPlanIds: [],
  };
}

/**
 * delete_plan: only Claude's own unreviewed, unedited draft can be removed outright over MCP —
 * the same boundary as updatePlanInLibrary's direct-apply case. Every other plan must be archived
 * (update_plan, op: archive_plan) or deleted by the user in the app.
 */
export function deletePlanInLibrary(library, planId, baseRevision, { now } = {}) {
  const plan = requirePlan(library, planId);
  if (!Number.isInteger(baseRevision) || baseRevision !== (plan.revision ?? 0)) {
    throw new PlanError(`Plan changed since revision ${baseRevision}; current revision is ${plan.revision ?? 0}. Call get_plan and try again.`, { status: 409, code: 'revision_conflict' });
  }
  if (!isDirectlyEditableByMcp(plan)) {
    throw new PlanError(
      'Only an unreviewed draft this assistant created can be deleted over MCP. Archive it instead with update_plan '
        + '(op: archive_plan), or ask the user to delete it in Progressa.',
      { code: 'not_directly_deletable', status: 409 },
    );
  }
  return {
    library: withEvents({
      ...library,
      revision: library.revision + 1,
      plans: library.plans.filter((p) => p.id !== planId),
      sessions: library.sessions.filter((s) => s?.source?.plan?.planId !== planId),
      proposals: library.proposals.filter((p) => p.planId !== planId),
      deletedPlanIds: [...new Set([...(library.deletedPlanIds || []), planId])],
    }, [{ type: 'plan_deleted', planId, planName: plan.name, by: 'mcp' }], { now }),
    planId,
  };
}

// --- Library-level operations (app) ------------------------------------------------------------

// What counts as the user editing a plan (Keep plan, status and bookkeeping fields do not).
const CONTENT_KEYS = ['name', 'type', 'weeksCount', 'sessionsPerWeek', 'progressionNote', 'days'];
function stableStringify(value) {
  if (Array.isArray(value)) return `[${value.map(stableStringify).join(',')}]`;
  if (value && typeof value === 'object') {
    return `{${Object.keys(value).sort().filter((k) => value[k] !== undefined && value[k] !== null)
      .map((k) => `${JSON.stringify(k)}:${stableStringify(value[k])}`).join(',')}}`;
  }
  return JSON.stringify(value ?? null);
}
function planContent(plan) {
  return stableStringify(Object.fromEntries(CONTENT_KEYS.map((key) => [key, plan[key]])));
}

/**
 * Fields an older app build does not know (runTarget targets/structure, weekday, startDate,
 * replacesPlanIds) are taken from the server copy, so an app round-trip never drops them and is
 * not mistaken for a user edit.
 */
function hydrateFromServer(appPlan, serverPlan) {
  const serverDays = new Map((serverPlan.days || []).map((d) => [d.id, d]));
  const days = appPlan.days.map((day) => {
    const known = serverDays.get(day.id);
    if (!known) return day;
    const merged = { ...known, ...day };
    if (known.runTarget && day.runTarget) merged.runTarget = compact({ ...known.runTarget, ...day.runTarget });
    return compact(merged);
  });
  const plan = { ...appPlan, days };
  for (const key of ['startDate', 'replacesPlanIds']) if (plan[key] === undefined && serverPlan[key] !== undefined) plan[key] = serverPlan[key];
  return plan;
}

/** Archives plans a kept/scheduled replacement plan says it replaces. */
function archiveReplaced(plans, sessions, replacement, { now }) {
  const ids = new Set(replacement.replacesPlanIds || []);
  if (!ids.size) return { plans, sessions, events: [] };
  const today = startOfDayMs(now ?? Date.now());
  const events = [];
  const nextPlans = plans.map((plan) => {
    if (!ids.has(plan.id) || plan.status === 'archived') return plan;
    events.push({ type: 'plan_archived', planId: plan.id, planName: plan.name, by: 'replacement', replacedBy: replacement.id });
    return { ...plan, status: 'archived', revision: (plan.revision ?? 0) + 1, updatedAt: nowIso(now), updatedBy: 'server' };
  });
  const nextSessions = sessions.filter((s) => !(ids.has(s?.source?.plan?.planId) && startOfDayMs(s.date) >= today));
  return { plans: nextPlans, sessions: nextSessions, events };
}

/**
 * Merges Quantivita's whole library into the server copy. Per plan: the app's version wins when it
 * was based on the server's current revision; if the server moved on (Claude or Progressa changed
 * it), the server's version wins and is returned in `conflicts`.
 *
 * Quantivita uploads what it has cached before it reads anything, so its sessions and templates
 * only count where it was up to date: a plan the server won, or that this upload does not know,
 * keeps the server's sessions, and loose sessions and templates Progressa added stay until this
 * app has had them (`unseenIds`).
 */
export function mergeAppLibrary(server, incoming, { now } = {}) {
  const plansIn = Array.isArray(incoming?.plans) ? incoming.plans : [];
  // Union with the server's own tombstones so a plan deleted via MCP (delete_plan) since the app's
  // last pull is dropped rather than resurrected by this stale upload.
  const appDeleted = Array.isArray(incoming?.deletedPlanIds) ? incoming.deletedPlanIds : [];
  const deleted = new Set([...appDeleted, ...(server.deletedPlanIds || [])]);
  const byId = new Map(server.plans.map((p) => [p.id, p]));
  const conflicts = [];
  const plans = [];
  const events = [];
  const activated = [];
  for (const raw of plansIn) {
    if (!raw || typeof raw.id !== 'string' || !Array.isArray(raw.days)) continue;
    if (deleted.has(raw.id)) continue;
    const current = byId.get(raw.id);
    byId.delete(raw.id);
    if (!current) {
      // Progressa sends cleared fields as null; a new plan stores no empty ones.
      const days = raw.days.map((day) => compact({ ...day, runTarget: day.runTarget ? compact(day.runTarget) : null }));
      plans.push(compact({ ...raw, days, revision: Math.max(1, raw.revision ?? 1), updatedBy: 'app' }));
      continue;
    }
    const plan = hydrateFromServer(raw, current);
    if ((plan.revision ?? 0) < (current.revision ?? 0)) { conflicts.push(plan.id); plans.push(current); continue; }
    const contentChanged = planContent(plan) !== planContent(current);
    const metaChanged = plan.reviewedAt !== current.reviewedAt || plan.status !== current.status;
    if (!contentChanged && !metaChanged) { plans.push(current); continue; }
    const merged = compact({
      ...current, ...plan,
      unmappedExercises: contentChanged ? undefined : current.unmappedExercises,
      mcpIdempotencyKey: current.mcpIdempotencyKey,
      editedByUserAt: contentChanged ? nowIso(now) : current.editedByUserAt,
      revision: (current.revision ?? 0) + 1, updatedAt: nowIso(now), updatedBy: 'app',
    });
    plans.push(merged);
    if (contentChanged) events.push({ type: 'plan_edited_by_user', planId: merged.id, planName: merged.name, by: 'user' });
    if (plan.reviewedAt && !current.reviewedAt) events.push({ type: 'plan_kept', planId: merged.id, planName: merged.name, by: 'user' });
    if (plan.status !== current.status) events.push({ type: 'plan_status_changed', planId: merged.id, planName: merged.name, by: 'user', status: merged.status });
    const nowActive = (merged.reviewedAt || merged.status === 'scheduled') && !(current.reviewedAt || current.status === 'scheduled');
    if (nowActive && merged.replacesPlanIds?.length) activated.push(merged);
  }
  // Plans only the server has: created elsewhere since the app's last pull, unless the app deleted them.
  const serverOwned = new Set(conflicts);
  for (const plan of byId.values()) {
    if (!deleted.has(plan.id)) { plans.push(plan); serverOwned.add(plan.id); }
    else events.push({ type: 'plan_deleted_by_user', planId: plan.id, planName: plan.name, by: 'user' });
  }
  for (const planId of appDeleted) {
    const known = server.plans.find((p) => p.id === planId);
    if (known && !server.deletedPlanIds?.includes(planId) && !events.some((e) => e.planId === planId && e.type === 'plan_deleted_by_user')) {
      events.push({ type: 'plan_deleted_by_user', planId, planName: known.name, by: 'user' });
    }
  }
  let finalPlans = plans;
  const unseen = new Set(server.unseenIds || []);
  const removed = new Set(server.removedIds || []);
  const mergeLoose = (fromApp, fromServer) => {
    const sent = new Set(fromApp.map((item) => item?.id));
    const kept = fromServer.filter((item) => unseen.has(item.id) && !sent.has(item.id));
    for (const itemId of sent) unseen.delete(itemId);
    return [...fromApp.filter((item) => !removed.has(item?.id)), ...kept];
  };
  let sessions = server.sessions;
  if (Array.isArray(incoming?.sessions)) {
    sessions = [
      ...incoming.sessions.filter((s) => planIdOf(s) && !serverOwned.has(planIdOf(s))),
      ...server.sessions.filter((s) => planIdOf(s) && serverOwned.has(planIdOf(s))),
      ...mergeLoose(incoming.sessions.filter((s) => !planIdOf(s)), server.sessions.filter((s) => !planIdOf(s))),
    ];
  }
  const templates = Array.isArray(incoming?.templates) ? mergeLoose(incoming.templates, server.templates) : server.templates;
  for (const replacement of activated) {
    const result = archiveReplaced(finalPlans, sessions, replacement, { now });
    finalPlans = result.plans;
    sessions = result.sessions;
    events.push(...result.events);
  }
  const planIds = new Set(finalPlans.map((p) => p.id));
  return {
    library: withEvents({
      revision: server.revision + 1,
      plans: finalPlans,
      sessions: sessions.filter((s) => !s?.source?.plan || planIds.has(s.source.plan.planId)),
      templates,
      proposals: server.proposals.filter((p) => planIds.has(p.planId)),
      deletedPlanIds: [...deleted],
      assistantMaySchedule: typeof incoming?.assistantMaySchedule === 'boolean' ? incoming.assistantMaySchedule : server.assistantMaySchedule,
      events: server.events || [],
      unseenIds: [...unseen],
      removedIds: [...removed],
    }, events, { now }),
    conflicts,
  };
}

/**
 * Adds a Quantivita account's plan file to the library its user already made in Progressa. Skipped
 * when anything in it is known there: then this file was imported before, and what is missing now
 * was deleted on purpose.
 */
export function addLegacyLibrary(existing, legacyFile) {
  const current = normalizeLibrary(existing);
  const legacy = normalizeLibrary(legacyFile);
  const known = new Set([...current.deletedPlanIds, ...current.removedIds,
    ...['plans', 'sessions', 'templates'].flatMap((key) => current[key].map((item) => item?.id))]);
  if (['plans', 'sessions', 'templates'].some((key) => legacy[key].some((item) => known.has(item?.id)))) return current;
  const joined = Object.fromEntries(['plans', 'sessions', 'templates', 'proposals', 'deletedPlanIds', 'unseenIds', 'removedIds']
    .map((key) => [key, [...current[key], ...legacy[key]]]));
  const events = [...legacy.events, ...current.events].sort((a, b) => String(a.at).localeCompare(String(b.at))).slice(-MAX_EVENTS);
  return { ...current, ...joined, events, revision: Math.max(current.revision, legacy.revision) + 1 };
}

const MAX_LOOSE_IDS = 500;
const planIdOf = (session) => session?.source?.plan?.planId;
const isRecord = (value) => Boolean(value) && typeof value === 'object' && !Array.isArray(value) && typeof value.id === 'string' && value.id !== '';
const listOf = (value) => (Array.isArray(value) ? value : []);

/**
 * Progressa's upload: only what changed on that phone, never its whole library, so an old copy
 * cannot overwrite anything it did not touch:
 *   { plans, deletedPlanIds, assistantMaySchedule,
 *     sessions: { added, updated, removedIds }, templates: { added, removedIds } }
 * Plans follow the revision rule of mergeAppLibrary. When the server's version of a plan wins,
 * the session changes of that plan are left out too, and its id is in `conflicts`.
 */
export function mergeProgressaChanges(server, incoming, { now } = {}) {
  const merged = mergeAppLibrary(server, {
    plans: listOf(incoming?.plans), deletedPlanIds: incoming?.deletedPlanIds, assistantMaySchedule: incoming?.assistantMaySchedule,
  }, { now });
  const before = new Map(server.plans.map((p) => [p.id, p]));
  const sent = new Map(listOf(incoming?.plans).filter(isRecord).map((p) => [p.id, p]));
  // A retry of an upload whose answer got lost carries an old revision but the same plan.
  const conflicts = merged.conflicts.filter((planId) => {
    const current = before.get(planId);
    const plan = hydrateFromServer(sent.get(planId), current);
    return planContent(plan) !== planContent(current) || plan.status !== current.status
      || (plan.reviewedAt ?? null) !== (current.reviewedAt ?? null);
  });

  let { plans, sessions, templates, proposals } = merged.library;
  const plansById = new Map(plans.map((p) => [p.id, p]));
  const unseen = new Set(merged.library.unseenIds);
  const removed = new Set(merged.library.removedIds);
  const touched = new Set();
  const mayChange = (session) => !conflicts.includes(planIdOf(session));
  const isUsable = (session) => {
    if (!isRecord(session) || !Number.isFinite(Date.parse(session.date)) || !session.source || typeof session.source !== 'object') return false;
    if (!session.source.plan) return true;
    const plan = plansById.get(planIdOf(session));
    return Boolean(plan) && plan.status !== 'archived' && plan.days.some((d) => d.id === session.source.plan.dayId);
  };
  const note = (session) => { if (planIdOf(session)) touched.add(planIdOf(session)); };

  const removedSessions = new Set(listOf(incoming?.sessions?.removedIds));
  sessions = sessions.filter((session) => {
    if (!removedSessions.has(session.id) || !mayChange(session)) return true;
    if (planIdOf(session)) note(session); else { removed.add(session.id); unseen.delete(session.id); }
    return false;
  });
  // A session that is gone here was removed elsewhere: moving it does not bring it back.
  for (const session of listOf(incoming?.sessions?.updated).filter(isUsable)) {
    const current = sessions.find((s) => s.id === session.id);
    if (!current || !mayChange(current) || !mayChange(session)) continue;
    sessions = sessions.map((s) => (s === current ? session : s));
    note(current); note(session);
  }
  for (const session of listOf(incoming?.sessions?.added).filter(isUsable)) {
    if (!mayChange(session) || removed.has(session.id) || sessions.some((s) => s.id === session.id)) continue;
    sessions = [...sessions, session];
    if (planIdOf(session)) note(session); else unseen.add(session.id);
  }

  const removedTemplates = new Set(listOf(incoming?.templates?.removedIds));
  for (const template of templates) if (removedTemplates.has(template.id)) { removed.add(template.id); unseen.delete(template.id); }
  templates = templates.filter((t) => !removedTemplates.has(t.id));
  for (const template of listOf(incoming?.templates?.added).filter(isRecord)) {
    if (removed.has(template.id) || templates.some((t) => t.id === template.id)) continue;
    templates = [...templates, template];
    unseen.add(template.id);
  }

  // New revision for a plan whose calendar changed, so a Quantivita version that still has the old
  // calendar loses in mergeAppLibrary. The plan itself is the same, so an open proposal stays open.
  const recalendared = new Set([...touched].filter((planId) => before.has(planId)
    && (plansById.get(planId)?.revision ?? 0) === (before.get(planId).revision ?? 0)));
  if (recalendared.size) {
    plans = plans.map((p) => (recalendared.has(p.id) ? { ...p, revision: (p.revision ?? 0) + 1, updatedAt: nowIso(now), updatedBy: 'app' } : p));
    proposals = proposals.map((proposal) => {
      if (!recalendared.has(proposal.planId)) return proposal;
      const previous = before.get(proposal.planId).revision ?? 0;
      const next = { ...proposal };
      if (proposal.baseRevision === previous) next.baseRevision = previous + 1;
      if (proposal.undo?.resultRevision === previous) next.undo = { ...proposal.undo, resultRevision: previous + 1 };
      return next;
    });
  }
  return {
    library: {
      ...merged.library, plans, sessions, templates, proposals,
      unseenIds: [...unseen].slice(-MAX_LOOSE_IDS), removedIds: [...removed].slice(-MAX_LOOSE_IDS),
    },
    conflicts,
  };
}

export function acceptProposal(library, proposalId, { changeIndexes, now } = {}) {
  const proposal = library.proposals.find((p) => p.id === proposalId);
  if (!proposal) throw new PlanError('Proposal not found', { status: 404, code: 'proposal_not_found' });
  const state = proposalState(library, proposal);
  if (state !== 'open') throw new PlanError(`Proposal is ${state}`, { status: 409, code: `proposal_${state}` });
  const plan = requirePlan(library, proposal.planId);
  const indexes = Array.isArray(changeIndexes) ? new Set(changeIndexes.map(Number)) : null;
  const chosen = proposal.changes.filter((_, index) => !indexes || indexes.has(index));
  if (!chosen.length) throw new PlanError('Select at least one change', { code: 'validation_failed' });
  const result = applyChanges(plan, library.sessions, chosen, { now });
  const updated = { ...result.plan, revision: (plan.revision ?? 0) + 1, updatedAt: nowIso(now), updatedBy: 'mcp' };
  if (proposal.unmappedExercises) updated.unmappedExercises = proposal.unmappedExercises;
  let plans = library.plans.map((p) => (p.id === plan.id ? updated : p));
  let sessions = result.sessions;
  // A schedule_plan proposal's replacesPlanIds is archived only now, on accept — never while the
  // schedule itself is still pending. Note: undo below only restores this plan, not plans archived
  // here; undoing a schedule-with-replacesPlanIds leaves the replaced plans archived.
  if (result.scheduleInfo?.replacesPlanIds?.length) {
    const archived = archivePlans(plans, sessions, result.scheduleInfo.replacesPlanIds, now);
    plans = archived.plans; sessions = archived.sessions;
  }
  const accepted = {
    ...proposal, status: chosen.length === proposal.changes.length ? 'accepted' : 'partially_accepted',
    acceptedAt: nowIso(now), acceptedChangeIndexes: indexes ? [...indexes] : proposal.changes.map((_, i) => i),
    undo: { plan, sessions: library.sessions.filter((s) => s?.source?.plan?.planId === plan.id), resultRevision: updated.revision },
  };
  return {
    library: withEvents({
      ...library, revision: library.revision + 1,
      plans,
      sessions,
      proposals: library.proposals.map((p) => (p.id === proposalId ? accepted : p)),
    }, [{ type: `proposal_${accepted.status}`, planId: plan.id, planName: plan.name, proposalId, by: 'user' }], { now }),
    plan: plans.find((p) => p.id === plan.id),
  };
}

export function dismissProposal(library, proposalId, { now } = {}) {
  const proposal = library.proposals.find((p) => p.id === proposalId);
  if (!proposal) throw new PlanError('Proposal not found', { status: 404, code: 'proposal_not_found' });
  if (proposal.status !== 'open') return { library };
  return {
    library: withEvents({
      ...library, revision: library.revision + 1,
      proposals: library.proposals.map((p) => (p.id === proposalId ? { ...p, status: 'dismissed', dismissedAt: nowIso(now) } : p)),
    }, [{ type: 'proposal_dismissed', planId: proposal.planId, proposalId, by: 'user' }], { now }),
  };
}

export function undoProposal(library, proposalId, { now } = {}) {
  const proposal = library.proposals.find((p) => p.id === proposalId);
  if (!proposal?.undo) throw new PlanError('Nothing to undo', { status: 404, code: 'undo_unavailable' });
  if (Date.parse(nowIso(now)) - Date.parse(proposal.acceptedAt) > UNDO_WINDOW_MS) {
    throw new PlanError('Undo is only available for 24 hours', { status: 409, code: 'undo_expired' });
  }
  const plan = requirePlan(library, proposal.planId);
  if ((plan.revision ?? 0) !== proposal.undo.resultRevision) {
    throw new PlanError('The plan changed after this was accepted', { status: 409, code: 'undo_conflict' });
  }
  const restored = { ...proposal.undo.plan, revision: (plan.revision ?? 0) + 1, updatedAt: nowIso(now), updatedBy: 'app' };
  return {
    library: {
      ...library, revision: library.revision + 1,
      plans: library.plans.map((p) => (p.id === plan.id ? restored : p)),
      sessions: [...library.sessions.filter((s) => s?.source?.plan?.planId !== plan.id), ...proposal.undo.sessions],
      proposals: library.proposals.map((p) => (p.id === proposalId ? { ...p, status: 'undone', undo: undefined } : p)),
    },
    plan: restored,
  };
}

/** The library as the app receives it: open proposals only, without undo snapshots. */
export function libraryForApp(library) {
  return {
    revision: library.revision,
    plans: library.plans.map(({ mcpIdempotencyKey, ...plan }) => plan),
    sessions: library.sessions,
    templates: library.templates,
    proposals: library.proposals
      .filter((p) => proposalState(library, p) === 'open' || (p.undo && p.status !== 'undone'))
      .map(({ undo, changes, ...p }) => ({ ...p, status: proposalState(library, p), changeCount: changes.length, undoAvailable: Boolean(undo) })),
    assistantMaySchedule: library.assistantMaySchedule === true,
  };
}

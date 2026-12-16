// Training plans (docs/design/plans/PLANS_HANDOFF.md, "Plans created by Claude or ChatGPT via MCP").
// Plans are never log data: nothing here reads from or writes to workouts, Apple Health, Strava
// or Progressa. The JSON shape mirrors the Swift `TrainingPlanLibrary` Codable model (ISO-8601
// dates), so the app can upload and download its library without a separate DTO.
import crypto from 'node:crypto';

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
  return { revision: 0, plans: [], sessions: [], templates: [], proposals: [], deletedPlanIds: [], assistantMaySchedule: false };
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
    // "Assistant may schedule reviewed plans" (You > Connections). Off by default; only this lets
    // schedule_plan apply directly to a plan the user has already reviewed (see schedule_plan below).
    assistantMaySchedule: library.assistantMaySchedule === true,
  };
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

function parseRunTarget(value, field, errors) {
  if (value === undefined || value === null) return null;
  if (typeof value !== 'object') {
    errors.push({ field, message: 'must be an object with style and optional distanceKm' });
    return null;
  }
  const style = boundedText(value.style, `${field}.style`, LIMITS.name, errors, { required: true });
  let distanceKm = null;
  if (value.distanceKm !== undefined && value.distanceKm !== null) {
    distanceKm = Number(value.distanceKm);
    if (!Number.isFinite(distanceKm) || distanceKm <= 0 || distanceKm > 100) {
      errors.push({ field: `${field}.distanceKm`, message: 'must be between 0 and 100 km' });
      distanceKm = null;
    }
  }
  return distanceKm === null ? { style } : { distanceKm, style };
}

export function parseExercise(input, field, order, errors) {
  const value = input && typeof input === 'object' ? input : {};
  const exerciseName = boundedText(value.exercise ?? value.exerciseName, `${field}.exercise`, LIMITS.name, errors, { required: true });
  const targetSets = boundedInt(value.sets ?? value.targetSets, `${field}.sets`, 1, LIMITS.sets, errors, { required: true });
  const repRangeLow = boundedInt(value.repMin ?? value.repRangeLow, `${field}.repMin`, 1, LIMITS.reps, errors, { required: true });
  const repRangeHigh = boundedInt(value.repMax ?? value.repRangeHigh, `${field}.repMax`, 1, LIMITS.reps, errors);
  const targetRIR = boundedInt(value.targetRIR, `${field}.targetRIR`, 0, LIMITS.rir, errors);
  const notes = boundedText(value.notes, `${field}.notes`, LIMITS.notes, errors);
  if (repRangeLow !== null && repRangeHigh !== null && repRangeHigh < repRangeLow) {
    errors.push({ field: `${field}.repMax`, message: 'must be at least repMin' });
  }
  return compact({ id: id(), order, exerciseName, targetSets, repRangeLow, repRangeHigh, targetRIR, notes });
}

function parseDay(input, field, defaults, errors) {
  const value = input && typeof input === 'object' ? input : {};
  const kind = PLAN_TYPES.includes(value.kind) ? value.kind : defaults.kind;
  if (value.kind !== undefined && !PLAN_TYPES.includes(value.kind)) {
    errors.push({ field: `${field}.kind`, message: `must be one of ${PLAN_TYPES.join(', ')}` });
  }
  const week = boundedInt(value.week ?? defaults.week, `${field}.week`, 1, LIMITS.weeks, errors, { required: true });
  const name = boundedText(value.name, `${field}.name`, LIMITS.name, errors, { required: true });
  const notes = boundedText(value.notes, `${field}.notes`, LIMITS.notes, errors);
  const runTarget = parseRunTarget(value.runTarget, `${field}.runTarget`, errors);
  const exercisesInput = Array.isArray(value.exercises) ? value.exercises : [];
  if (exercisesInput.length > LIMITS.exercisesPerDay) {
    errors.push({ field: `${field}.exercises`, message: `at most ${LIMITS.exercisesPerDay} exercises per day` });
  }
  const exercises = exercisesInput.slice(0, LIMITS.exercisesPerDay)
    .map((exercise, index) => parseExercise(exercise, `${field}.exercises[${index}]`, index, errors));
  return compact({ id: id(), week, index: defaults.index, name, kind, runTarget, notes, exercises });
}

function compact(object) {
  return Object.fromEntries(Object.entries(object).filter(([, value]) => value !== null && value !== undefined));
}

function throwIfErrors(errors) {
  if (errors.length) {
    throw new PlanError(`Invalid plan: ${errors.map((e) => `${e.field} ${e.message}`).join('; ')}`, {
      code: 'validation_failed', details: errors,
    });
  }
}

export function incompleteDayWarnings(plan) {
  const isTargetKind = (kind) => kind === 'running' || kind === 'cycling';
  return plan.days
    .filter((day) => (isTargetKind(day.kind) ? !day.runTarget : !(day.exercises || []).length))
    .map((day) => `Week ${day.week} · ${day.name} has no ${isTargetKind(day.kind) ? 'target' : 'exercises'} yet.`);
}

/** Builds a new MCP draft from create_plan input. Throws PlanError with per-field details. */
export function buildPlanFromInput(input, { sourceClient = null, now } = {}) {
  const value = input && typeof input === 'object' ? input : {};
  const errors = [];
  const name = boundedText(value.name, 'name', LIMITS.name, errors, { required: true });
  const type = PLAN_TYPES.includes(value.type) ? value.type : null;
  if (!type) errors.push({ field: 'type', message: `must be one of ${PLAN_TYPES.join(', ')}` });
  const weeksCount = boundedInt(value.weeks ?? value.weeksCount, 'weeks', 1, LIMITS.weeks, errors, { required: true });
  const sessionsPerWeek = boundedInt(value.sessionsPerWeek, 'sessionsPerWeek', 1, LIMITS.sessionsPerWeek, errors, { required: true });
  const progressionNote = boundedText(value.progressionNote, 'progressionNote', LIMITS.notes, errors);
  const daysInput = Array.isArray(value.days) ? value.days : [];
  if (!daysInput.length) errors.push({ field: 'days', message: 'must contain at least one day' });
  throwIfErrors(errors);

  const perWeek = new Map();
  const days = daysInput.map((day, index) => {
    const week = Number(day?.week ?? 1);
    const dayIndex = perWeek.get(week) ?? 0;
    perWeek.set(week, dayIndex + 1);
    return parseDay(day, `days[${index}]`, { kind: type === 'hybrid' ? 'strength' : type, week, index: dayIndex }, errors);
  });
  for (const day of days) {
    if (day.week > weeksCount) errors.push({ field: `days (week ${day.week})`, message: `is after the last week (${weeksCount})` });
  }
  for (const [week, count] of perWeek) {
    if (count > LIMITS.sessionsPerWeek) errors.push({ field: `days (week ${week})`, message: `has more than ${LIMITS.sessionsPerWeek} days` });
  }
  throwIfErrors(errors);

  const warnings = [];
  if (days.length !== weeksCount * sessionsPerWeek) {
    warnings.push(`Expected ${weeksCount * sessionsPerWeek} days (weeks × sessionsPerWeek), got ${days.length}.`);
  }
  const plan = compact({
    id: id(), name, type, weeksCount, sessionsPerWeek, progressionNote,
    status: 'draft', source: 'mcp', sourceClient, createdAt: nowIso(now), revision: 1, updatedAt: nowIso(now), updatedBy: 'mcp',
    days,
  });
  warnings.push(...incompleteDayWarnings(plan));
  return { plan, warnings };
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
  return [...counts.values()].sort((a, b) => b.timesLogged - a.timesLogged || a.name.localeCompare(b.name));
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
        let startMs;
        if (change.startDate !== undefined && change.startDate !== null) {
          if (!isDateOnly(change.startDate)) throw new PlanError(`${label}: startDate must be YYYY-MM-DD`, { code: 'validation_failed' });
          startMs = Date.parse(`${change.startDate}T00:00:00Z`);
          if (new Date(startMs).getUTCDay() !== 1) throw new PlanError(`${label}: startDate must be a Monday`, { code: 'validation_failed' });
        } else {
          startMs = nextMondayMs(now);
        }
        if (startMs < today) throw new PlanError(`${label}: startDate cannot be in the past`, { code: 'validation_failed' });
        // One session per PlanDay: week/index become the date offset from startMs (a Monday), so
        // index 0 = Monday, 1 = Tuesday, etc. — a deterministic placement, not the app's own
        // interactive weekday-picker (RDSchedulePlanScreen), which stays a separate, app-only path.
        const generated = next.days.map((day) => ({
          id: id(),
          date: isoSeconds(startMs + ((day.week - 1) * 7 + day.index) * DAY_MS),
          weekNumber: day.week,
          source: { plan: { planId: next.id, dayId: day.id } },
        }));
        const replaceIds = new Set(Array.isArray(change.replacesPlanIds) ? change.replacesPlanIds.map(String) : []);
        const generatedDates = new Set(generated.map((s) => startOfDayMs(s.date)));
        const conflict = nextSessions.find((s) => s?.source?.plan && s.source.plan.planId !== next.id
          && !replaceIds.has(s.source.plan.planId) && generatedDates.has(startOfDayMs(s.date)));
        if (conflict) throw new PlanError(`${label}: overlaps with an already-scheduled plan on ${conflict.date.slice(0, 10)}`, { code: 'schedule_overlap' });
        // Idempotent: replace this plan's own future sessions instead of duplicating them, so a
        // second schedule_plan call (same or different startDate) never leaves doubles behind.
        nextSessions = nextSessions.filter((s) => s?.source?.plan?.planId !== next.id || startOfDayMs(s.date) < today);
        nextSessions = [...nextSessions, ...generated];
        next.status = 'scheduled';
        const scheduledFrom = generated[0].date.slice(0, 10);
        const scheduledTo = [...generated].sort((a, b) => a.date.localeCompare(b.date)).at(-1).date.slice(0, 10);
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
        descriptions.push(`Move session ${session.date.slice(0, 10)} → ${change.date}`);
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
    scheduledFrom: dates[0]?.slice(0, 10), scheduledTo: dates.at(-1)?.slice(0, 10),
    sessionsScheduled: sessions.length,
    sessionsPast: sessions.filter((s) => startOfDayMs(s.date) < today).length,
    editMode: isDirectlyEditableByMcp(plan) ? 'direct' : 'proposal',
    openProposalId: openProposal?.id,
  });
}

export function planDetail(library, plan, options) {
  const latest = library.proposals.filter((p) => p.planId === plan.id).sort((a, b) => b.createdAt.localeCompare(a.createdAt))[0];
  return {
    ...planSummary(library, plan, options),
    progressionNote: plan.progressionNote ?? null,
    days: [...plan.days].sort((a, b) => a.week - b.week || a.index - b.index),
    scheduledSessions: sessionsForPlan(library.sessions, plan.id)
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
    throw new PlanError(`There are already ${LIMITS.openMcpDrafts} unreviewed AI plans. Ask the user to review or delete some in Quantivita first.`, { code: 'too_many_drafts', status: 409 });
  }
  const { plan, warnings } = buildPlanFromInput(input, { sourceClient, now });
  if (key) plan.mcpIdempotencyKey = key;
  const unmapped = unmappedExercises(plan, exercises);
  if (unmapped.length) plan.unmappedExercises = unmapped;
  const recentTwin = library.plans.find((p) => norm(p.name) === norm(plan.name) && Date.parse(plan.createdAt) - Date.parse(p.createdAt) < 10 * 60 * 1000);
  if (recentTwin) warnings.push(`A plan named "${recentTwin.name}" was created less than 10 minutes ago (${recentTwin.id}).`);
  return {
    library: { ...library, revision: library.revision + 1, plans: [...library.plans, plan] },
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
      library: { ...library, revision: library.revision + 1, plans, sessions },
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
    library: { ...library, revision: library.revision + 1, proposals: [...proposals, compact(proposal)] },
    plan, proposal, warnings: result.warnings, descriptions: result.descriptions, unmapped,
    scheduleInfo: result.scheduleInfo, archivedPlanIds: [],
  };
}

/**
 * delete_plan: only Claude's own unreviewed, unedited draft can be removed outright over MCP —
 * the same boundary as updatePlanInLibrary's direct-apply case. Every other plan must be archived
 * (update_plan, op: archive_plan) or deleted by the user in the app.
 */
export function deletePlanInLibrary(library, planId, baseRevision) {
  const plan = requirePlan(library, planId);
  if (!Number.isInteger(baseRevision) || baseRevision !== (plan.revision ?? 0)) {
    throw new PlanError(`Plan changed since revision ${baseRevision}; current revision is ${plan.revision ?? 0}. Call get_plan and try again.`, { status: 409, code: 'revision_conflict' });
  }
  if (!isDirectlyEditableByMcp(plan)) {
    throw new PlanError(
      'Only an unreviewed draft this assistant created can be deleted over MCP. Archive it instead with update_plan '
        + '(op: archive_plan), or ask the user to delete it in Quantivita.',
      { code: 'not_directly_deletable', status: 409 },
    );
  }
  return {
    library: {
      ...library,
      revision: library.revision + 1,
      plans: library.plans.filter((p) => p.id !== planId),
      sessions: library.sessions.filter((s) => s?.source?.plan?.planId !== planId),
      proposals: library.proposals.filter((p) => p.planId !== planId),
      deletedPlanIds: [...new Set([...(library.deletedPlanIds || []), planId])],
    },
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
 * Merges the app's library into the server copy. Per plan: the app's version wins when it was
 * based on the server's current revision; if the server moved on (Claude changed its draft), the
 * server's version wins and is returned in `conflicts`. Sessions and templates are the app's.
 */
export function mergeAppLibrary(server, incoming, { now } = {}) {
  const plansIn = Array.isArray(incoming?.plans) ? incoming.plans : [];
  // Union with the server's own tombstones so a plan deleted via MCP (delete_plan) since the app's
  // last pull is dropped rather than resurrected by this stale upload.
  const deleted = new Set([
    ...(Array.isArray(incoming?.deletedPlanIds) ? incoming.deletedPlanIds : []),
    ...(server.deletedPlanIds || []),
  ]);
  const byId = new Map(server.plans.map((p) => [p.id, p]));
  const conflicts = [];
  const plans = [];
  for (const plan of plansIn) {
    if (!plan || typeof plan.id !== 'string' || !Array.isArray(plan.days)) continue;
    if (deleted.has(plan.id)) continue;
    const current = byId.get(plan.id);
    byId.delete(plan.id);
    if (!current) { plans.push({ ...plan, revision: Math.max(1, plan.revision ?? 1), updatedBy: 'app' }); continue; }
    if ((plan.revision ?? 0) < (current.revision ?? 0)) { conflicts.push(plan.id); plans.push(current); continue; }
    const contentChanged = planContent(plan) !== planContent(current);
    const metaChanged = plan.reviewedAt !== current.reviewedAt || plan.status !== current.status;
    if (!contentChanged && !metaChanged) { plans.push(current); continue; }
    plans.push(compact({
      ...current, ...plan,
      unmappedExercises: contentChanged ? undefined : current.unmappedExercises,
      mcpIdempotencyKey: current.mcpIdempotencyKey,
      editedByUserAt: contentChanged ? nowIso(now) : current.editedByUserAt,
      revision: (current.revision ?? 0) + 1, updatedAt: nowIso(now), updatedBy: 'app',
    }));
  }
  // Plans only the server has: created by MCP since the app's last pull, unless the app deleted them.
  for (const plan of byId.values()) if (!deleted.has(plan.id)) plans.push(plan);
  const planIds = new Set(plans.map((p) => p.id));
  return {
    library: {
      revision: server.revision + 1,
      plans,
      sessions: (Array.isArray(incoming?.sessions) ? incoming.sessions : server.sessions)
        .filter((s) => !s?.source?.plan || planIds.has(s.source.plan.planId)),
      templates: Array.isArray(incoming?.templates) ? incoming.templates : server.templates,
      proposals: server.proposals.filter((p) => planIds.has(p.planId)),
      deletedPlanIds: [...deleted],
      assistantMaySchedule: typeof incoming?.assistantMaySchedule === 'boolean' ? incoming.assistantMaySchedule : server.assistantMaySchedule,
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
    library: {
      ...library, revision: library.revision + 1,
      plans,
      sessions,
      proposals: library.proposals.map((p) => (p.id === proposalId ? accepted : p)),
    },
    plan: plans.find((p) => p.id === plan.id),
  };
}

export function dismissProposal(library, proposalId, { now } = {}) {
  const proposal = library.proposals.find((p) => p.id === proposalId);
  if (!proposal) throw new PlanError('Proposal not found', { status: 404, code: 'proposal_not_found' });
  if (proposal.status !== 'open') return { library };
  return {
    library: {
      ...library, revision: library.revision + 1,
      proposals: library.proposals.map((p) => (p.id === proposalId ? { ...p, status: 'dismissed', dismissedAt: nowIso(now) } : p)),
    },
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

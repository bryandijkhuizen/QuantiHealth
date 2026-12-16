// Template form for create_plan / validate_plan (docs: "Quantivita MCP – workflow voor trainingsplannen").
// A plan is described once — session templates, a weekly pattern, progression rules and per-week
// overrides — and expanded here into the explicit per-week `days` the rest of the code already uses.
import { PlanError, WEEKDAYS } from './training-plans.js';

const RULE_KINDS = ['deload', 'capSets', 'series', 'set', 'skip'];
const SERIES_FIELDS = ['distanceKm', 'durationMin', 'name', 'description', 'notes', 'powerWMin', 'powerWMax', 'hrMax'];
const TARGET_FIELDS = new Set(['distanceKm', 'durationMin', 'description', 'powerWMin', 'powerWMax', 'hrMax', 'paceMin', 'paceMax', 'style', 'indoor', 'platform', 'structure']);

export function isTemplateInput(input) {
  return Boolean(input && typeof input === 'object' && (input.pattern || input.templates));
}

/** "1-4", "5-15,17", [4, 8, 12], 7, "all" → Set of week numbers within 1..weeks. */
export function parseWeeks(spec, weeks, field, errors) {
  const all = new Set(Array.from({ length: weeks }, (_, i) => i + 1));
  if (spec === undefined || spec === null || spec === 'all') return all;
  const result = new Set();
  const parts = Array.isArray(spec) ? spec : String(spec).split(',');
  for (const part of parts) {
    const textPart = String(part).trim();
    const range = textPart.match(/^(\d+)\s*-\s*(\d+)$/);
    if (range) {
      for (let w = Number(range[1]); w <= Number(range[2]); w += 1) result.add(w);
    } else if (/^\d+$/.test(textPart)) {
      result.add(Number(textPart));
    } else {
      errors.push({ field, message: 'must be "all", a week number, a range like "5-15" or a list', received: spec });
      return new Set();
    }
  }
  for (const w of result) {
    if (w < 1 || w > weeks) {
      errors.push({ field, message: `contains week ${w}, outside 1-${weeks}`, received: spec });
      result.delete(w);
    }
  }
  return result;
}

const clone = (value) => structuredClone(value);

/** Applies a `set` patch: name/notes/kind at the day level, every target field into runTarget. */
function patchSession(session, patch) {
  if (!patch || typeof patch !== 'object') return session;
  const next = clone(session);
  for (const [key, value] of Object.entries(patch)) {
    if (key === 'runTarget' && value && typeof value === 'object') {
      next.runTarget = { ...(next.runTarget || {}), ...value };
    } else if (TARGET_FIELDS.has(key)) {
      next.runTarget = { ...(next.runTarget || {}), [key]: value };
    } else if (key === 'exercises' && Array.isArray(value)) {
      next.exercises = value;
    } else if (['name', 'notes', 'kind'].includes(key)) {
      next[key] = value;
    }
  }
  return next;
}

function sessionFromTemplate(ref, templates, field, errors) {
  if (typeof ref === 'string') {
    if (!templates[ref]) {
      errors.push({ field, message: `refers to unknown template "${ref}"`, received: ref, allowed: Object.keys(templates) });
      return null;
    }
    return { templateKey: ref, ...clone(templates[ref]) };
  }
  if (ref && typeof ref === 'object') return { templateKey: null, ...clone(ref) };
  errors.push({ field, message: 'must be a template key or a session object', received: ref });
  return null;
}

/**
 * Expands template form into explicit days. Returns { days, weeks, sessionsPerWeek, perWeek }.
 * Throws PlanError (validation_failed) with every problem at once.
 */
export function expandTemplatePlan(input) {
  const errors = [];
  const weeks = Number(input.weeks ?? input.weeksCount);
  if (!Number.isInteger(weeks) || weeks < 1 || weeks > 24) {
    throw new PlanError('Invalid plan: weeks must be a whole number from 1 to 24', {
      code: 'validation_failed', details: [{ field: 'weeks', message: 'must be a whole number from 1 to 24', received: input.weeks }],
    });
  }
  const templates = input.templates && typeof input.templates === 'object' ? input.templates : {};
  for (const [key, template] of Object.entries(templates)) {
    if (!template || typeof template !== 'object') errors.push({ field: `templates.${key}`, message: 'must be a session object' });
    else if (!template.name) errors.push({ field: `templates.${key}.name`, message: 'is required' });
  }
  const pattern = Array.isArray(input.pattern) ? input.pattern : [];
  if (!pattern.length) errors.push({ field: 'pattern', message: 'must contain at least one { weekday, template }' });

  // grid[week][weekday] = session
  const grid = new Map(Array.from({ length: weeks }, (_, i) => [i + 1, new Map()]));
  pattern.forEach((entry, index) => {
    const field = `pattern[${index}]`;
    const weekday = String(entry?.weekday || '').toLowerCase().slice(0, 3);
    if (!WEEKDAYS.includes(weekday)) {
      errors.push({ field: `${field}.weekday`, message: `must be one of ${WEEKDAYS.join(', ')}`, received: entry?.weekday });
      return;
    }
    const base = sessionFromTemplate(entry.template ?? entry.session, templates, `${field}.template`, errors);
    if (!base) return;
    for (const week of parseWeeks(entry.weeks, weeks, `${field}.weeks`, errors)) {
      grid.get(week).set(weekday, patchSession(base, entry.set));
    }
  });

  const rules = Array.isArray(input.rules) ? input.rules : [];
  rules.forEach((rule, index) => {
    const field = `rules[${index}]`;
    if (!RULE_KINDS.includes(rule?.kind)) {
      errors.push({ field: `${field}.kind`, message: `must be one of ${RULE_KINDS.join(', ')}`, received: rule?.kind });
      return;
    }
    const matches = (session) => !rule.template || session.templateKey === rule.template;
    if (rule.template && !templates[rule.template]) {
      errors.push({ field: `${field}.template`, message: `refers to unknown template "${rule.template}"`, received: rule.template });
      return;
    }
    if (rule.kind === 'series') {
      if (!SERIES_FIELDS.includes(rule.field)) {
        errors.push({ field: `${field}.field`, message: `must be one of ${SERIES_FIELDS.join(', ')}`, received: rule.field });
        return;
      }
      const values = Array.isArray(rule.values) ? rule.values : [];
      if (!values.length || values.length > weeks) {
        errors.push({ field: `${field}.values`, message: `must have 1 to ${weeks} values (one per week from week 1)` });
        return;
      }
      values.forEach((value, i) => {
        if (value === null || value === undefined) return;
        for (const [weekday, session] of grid.get(i + 1)) {
          if (matches(session)) grid.get(i + 1).set(weekday, patchSession(session, { [rule.field]: value }));
        }
      });
      return;
    }
    const ruleWeeks = parseWeeks(rule.weeks, weeks, `${field}.weeks`, errors);
    for (const week of ruleWeeks) {
      for (const [weekday, session] of [...grid.get(week)]) {
        if (!matches(session)) continue;
        if (rule.kind === 'skip') { grid.get(week).delete(weekday); continue; }
        if (rule.kind === 'set') { grid.get(week).set(weekday, patchSession(session, rule.set)); continue; }
        if (!Array.isArray(session.exercises) || !session.exercises.length) continue;
        const next = clone(session);
        next.exercises = next.exercises.map((exercise) => {
          const sets = Number(exercise.sets ?? exercise.targetSets);
          let target = sets;
          if (rule.kind === 'deload') target = Math.max(1, sets + Number(rule.setDelta ?? -1));
          if (rule.kind === 'capSets') target = Math.min(sets, Math.max(1, Number(rule.max)));
          const { targetSets, ...rest } = exercise;
          return { ...rest, sets: target };
        });
        grid.get(week).set(weekday, next);
      }
      if (rule.kind === 'deload' && rule.set && rule.template === undefined) {
        // deload.set (e.g. shorter rides) changes only fields a non-strength session already has,
        // so { durationMin: 45 } shortens rides without giving runs a duration.
        for (const [weekday, session] of [...grid.get(week)]) {
          if (session.exercises?.length) continue;
          const own = Object.fromEntries(Object.entries(rule.set).filter(([key]) => session.runTarget?.[key] !== undefined || session[key] !== undefined));
          if (Object.keys(own).length) grid.get(week).set(weekday, patchSession(session, own));
        }
      }
    }
  });

  const overrides = Array.isArray(input.overrides) ? input.overrides : [];
  overrides.forEach((override, index) => {
    const field = `overrides[${index}]`;
    const week = Number(override?.week);
    const weekday = String(override?.weekday || '').toLowerCase().slice(0, 3);
    if (!grid.has(week)) { errors.push({ field: `${field}.week`, message: `must be from 1 to ${weeks}`, received: override?.week }); return; }
    if (!WEEKDAYS.includes(weekday)) { errors.push({ field: `${field}.weekday`, message: `must be one of ${WEEKDAYS.join(', ')}`, received: override?.weekday }); return; }
    if (override.remove) { grid.get(week).delete(weekday); return; }
    if (override.set && grid.get(week).has(weekday)) {
      grid.get(week).set(weekday, patchSession(grid.get(week).get(weekday), override.set));
      return;
    }
    const session = sessionFromTemplate(override.replace ?? override.template, templates, `${field}.replace`, errors);
    if (session) grid.get(week).set(weekday, session);
  });

  if (errors.length) {
    const describe = (e) => `${e.field} ${e.message}${e.received !== undefined ? ` (got ${JSON.stringify(e.received)})` : ''}`;
    throw new PlanError(`Invalid plan: ${errors.map(describe).join('; ')}`, { code: 'validation_failed', details: errors });
  }

  const days = [];
  const perWeek = [];
  for (const [week, byDay] of grid) {
    const ordered = WEEKDAYS.filter((d) => byDay.has(d));
    perWeek.push({ week, sessions: ordered.length });
    for (const weekday of ordered) {
      const { templateKey, ...session } = byDay.get(weekday);
      days.push({ ...session, week, weekday });
    }
  }
  const sessionsPerWeek = Math.max(1, ...perWeek.map((w) => w.sessions));
  return { days, weeks, sessionsPerWeek, perWeek };
}

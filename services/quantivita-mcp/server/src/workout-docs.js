// Pure helpers for the Quantivita health document, shared by the server and the
// migration script (scripts/migrate-to-postgres.js).

export function workoutDisplayTitle(workout) {
  const title = String(workout?.title || '').trim();
  if (title && !/^(workout|quantivita workout|healthkit workout|apple health workout)$/i.test(title)) {
    return title;
  }
  return activityTitleForCode(workout?.typeCode ?? workout?.workoutType ?? workout?.type)
    || title
    || 'Workout';
}

export function activityTitleForCode(value) {
  switch (Math.round(Number(value || 0))) {
    case 1: return 'Running';
    case 2: return 'Walking';
    case 3: return 'Cycling';
    case 4: return 'Swimming';
    case 5: return 'Strength Training';
    case 6: return 'HIIT';
    case 7: return 'Yoga';
    case 8: return 'Hiking';
    case 9: return 'Elliptical';
    case 10: return 'Rowing';
    case 11: return 'Rock Climbing';
    case 12: return 'Pilates';
    case 13: return 'Dance';
    case 14: return 'Stair Climbing';
    case 15: return 'Tennis';
    case 16: return 'Soccer';
    case 17: return 'Basketball';
    case 18: return 'Core Training';
    case 19: return 'Paddling';
    default: return '';
  }
}

export function normalizeWorkoutLog(workout) {
  if (!workout || typeof workout !== 'object') return workout;
  return {
    ...workout,
    title: workoutDisplayTitle(workout),
  };
}

// Day values the phone computes from Apple Health. A row in the day-row format (one that
// carries `computedAt`) owns these for its date.
const HEALTH_DAY_FIELDS = [
  'steps', 'activeEnergyKcal', 'basalEnergyKcal', 'dietaryEnergyKcal', 'dietaryWaterMl',
  'dietaryCarbohydratesG', 'dietaryProteinG', 'dietaryFatG',
  'hrvMs', 'restingHeartBpm', 'respiratoryRate', 'oxygenSaturation', 'bodyTemperatureC', 'wristTemperatureC',
  'bodyMassKg', 'vo2Max', 'vo2MaxMeasuredAt', 'vo2MaxSource',
  'sleepMinutes', 'sleepREMMinutes', 'sleepCoreMinutes', 'sleepDeepMinutes', 'sleepAwakeMinutes',
  'sleepInBedMinutes', 'sleepStart', 'sleepEnd', 'recoveryScore', 'sleepScore',
];

// A body weight is entered rarely and by hand, and the server may hold entries Apple Health
// no longer returns. "Nothing measured that day" therefore never removes a stored weight.
const KEPT_WHEN_NOT_MEASURED = new Set(['bodyMassKg']);

const isComputedDayRow = (row) => typeof row?.computedAt === 'string' && row.computedAt !== '';

// A computed day row replaces the day's Health values instead of merging into them:
// - a field it carries wins, and `null` (read, but nothing measured) removes the value,
//   except a stored body weight, which stays;
// - a Health field it leaves out (the phone could not read that kind of data) keeps a real
//   value, but loses the 0 an older app version stored for "missing";
// - everything else on the row (fields from other sources) stays.
// An older computation never replaces a newer one.
function replaceHealthDay(existing = {}, row) {
  if (isComputedDayRow(existing) && existing.computedAt > row.computedAt) return existing;
  const next = { ...existing, ...row };
  for (const key of HEALTH_DAY_FIELDS) {
    if (!(key in row) && typeof next[key] === 'number' && !(next[key] > 0)) delete next[key];
  }
  for (const key of Object.keys(row)) {
    if (row[key] !== null) continue;
    if (KEPT_WHEN_NOT_MEASURED.has(key) && existing[key] > 0) next[key] = existing[key];
    else delete next[key];
  }
  return next;
}

// Once a day holds a computed row, an upload in the old format (an older app version on
// another device) no longer touches its Health values: those are snapshots, zeros for
// "missing" and UTC-dated values. Its other fields still merge.
function withoutHealthFields(row) {
  const rest = { ...row };
  for (const key of HEALTH_DAY_FIELDS) delete rest[key];
  return rest;
}

export function mergeByDate(current = [], incoming = []) {
  const rows = new Map(current.map((row) => [row.date, row]));
  for (const row of incoming) {
    if (!row?.date) continue;
    const existing = rows.get(row.date);
    if (isComputedDayRow(row)) rows.set(row.date, replaceHealthDay(existing, row));
    else if (isComputedDayRow(existing)) rows.set(row.date, { ...existing, ...withoutHealthFields(row) });
    else rows.set(row.date, { ...existing, ...row });
  }
  return [...rows.values()].sort((a, b) => a.date.localeCompare(b.date));
}

export function mergeById(current = [], incoming = []) {
  const rows = new Map(current.map((row) => [row.id, row]));
  for (const row of incoming) {
    const id = row?.id || `workout-${row?.startTime || Date.now()}`;
    rows.set(id, normalizeWorkoutLog({ ...rows.get(id), ...row, id }));
  }
  return [...rows.values()].sort((a, b) => String(b.startTime).localeCompare(String(a.startTime)));
}

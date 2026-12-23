// Finds, and with --apply removes, the demo data an older server version put into a real
// account: the workout `seed-run` and day rows that still hold the exact demo values.
//
//   node scripts/remove-seed-data.js --data-dir /data --account <accountId>            (dry run)
//   node scripts/remove-seed-data.js --data-dir /data --account <accountId> --apply
//
// Without --apply nothing is written. With --apply the account file is first copied to
// <file>.before-seed-cleanup-<timestamp> and then replaced through a temporary file. Stop the
// server while applying: it writes the same file.
//
// JSON storage only (QUANTIVITA_STORAGE=json). An account that already lives in Postgres is
// not touched by this script.
//
// A day row counts as demo data only when it has exactly the demo fields and every value
// matches the demo formula. A row the app has written to since is real (at least in part) and
// is reported, never removed. The report holds ids, dates and field names, never health values.
import { copyFile, readFile, rename, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const SEED_WORKOUT_ID = 'seed-run';
const SEED_WORKOUT = { title: 'Run', durationMinutes: 42, energyKcal: 480, distanceMeters: 8200, averageHeartRate: 151 };
const SEED_DAYS = 14;

/** The demo day row for position `index` (0..13), without its date. */
function seedDay(index) {
  return {
    recoveryScore: 62 + Math.round(Math.sin(index / 2) * 14),
    sleepMinutes: 390 + Math.round(Math.cos(index / 2) * 55),
    hrvMs: 42 + Math.round(Math.sin(index / 3) * 8),
    restingHeartBpm: 57 + Math.round(Math.cos(index / 3) * 5),
    respiratoryRate: 14.5 + Math.sin(index) * 0.7,
    oxygenSaturation: 97 + Math.round(Math.sin(index / 4)),
    activeEnergyKcal: 420 + index * 18,
    steps: 6200 + index * 310,
  };
}

const SEED_FIELDS = Object.keys(seedDay(0));
const same = (a, b) => typeof a === 'number' && Math.abs(a - b) < 1e-9;

/** Which of the demo fields of `day` still hold a demo value (for any of the 14 positions). */
function seedFieldsOf(day) {
  let best = [];
  for (let index = 0; index < SEED_DAYS; index += 1) {
    const seed = seedDay(index);
    const fields = SEED_FIELDS.filter((field) => same(day?.[field], seed[field]));
    if (fields.length > best.length) best = fields;
  }
  return best;
}

function isExactSeedDay(day) {
  if (!day || typeof day !== 'object') return false;
  const fields = Object.keys(day).filter((key) => key !== 'date');
  return fields.length === SEED_FIELDS.length && seedFieldsOf(day).length === SEED_FIELDS.length;
}

function isExactSeedWorkout(workout) {
  return workout?.id === SEED_WORKOUT_ID && Object.entries(SEED_WORKOUT).every(([key, value]) => workout[key] === value);
}

/**
 * Pure: what is demo data in this account document.
 *   workoutIds    seed workouts that would be removed
 *   changedWorkoutIds  workouts with the seed id whose values differ (kept)
 *   dayDates      day rows that are exactly demo data (would be removed)
 *   partialDays   [{ date, fields }] real rows where 4+ fields still hold a demo value (kept)
 */
export function findSeedData(data) {
  const workouts = Array.isArray(data?.workouts) ? data.workouts : [];
  const daily = Array.isArray(data?.daily) ? data.daily : [];
  const seedIdRows = workouts.filter((workout) => workout?.id === SEED_WORKOUT_ID);
  const dayDates = daily.filter(isExactSeedDay).map((day) => day.date);
  const partialDays = daily
    .filter((day) => day && !isExactSeedDay(day))
    .map((day) => ({ date: day.date, fields: seedFieldsOf(day) }))
    .filter((row) => row.fields.length >= 4);
  return {
    workoutIds: seedIdRows.filter(isExactSeedWorkout).map((workout) => workout.id),
    changedWorkoutIds: seedIdRows.filter((workout) => !isExactSeedWorkout(workout)).map((workout) => workout.id),
    dayDates,
    partialDays,
  };
}

/** Pure: the document without the exact demo rows. Everything else is returned unchanged. */
export function withoutSeedData(data) {
  const found = findSeedData(data);
  const days = new Set(found.dayDates);
  return {
    ...data,
    workouts: (data.workouts || []).filter((workout) => !isExactSeedWorkout(workout)),
    daily: (data.daily || []).filter((day) => !(isExactSeedDay(day) && days.has(day.date))),
  };
}

const safeAccountId = (accountId) => String(accountId).replace(/[^a-zA-Z0-9_-]/g, '_');

export async function run({ dataDir, accountId, apply = false, now = new Date() }) {
  const file = path.join(dataDir, `${safeAccountId(accountId)}.json`);
  const data = JSON.parse(await readFile(file, 'utf8'));
  const found = findSeedData(data);
  const report = { file, mode: apply ? 'apply' : 'dry-run', ...found, written: false, backup: null };
  if (!apply || (!found.workoutIds.length && !found.dayDates.length)) return report;
  const backup = `${file}.before-seed-cleanup-${now.toISOString().replace(/[:.]/g, '-')}`;
  await copyFile(file, backup);
  const temporary = `${file}.${process.pid}.seed-cleanup.tmp`;
  await writeFile(temporary, `${JSON.stringify(withoutSeedData(data), null, 2)}\n`);
  await rename(temporary, file);
  return { ...report, written: true, backup };
}

function parseArgs(argv) {
  const args = { apply: false };
  for (let i = 0; i < argv.length; i += 1) {
    if (argv[i] === '--apply') args.apply = true;
    else if (argv[i] === '--data-dir') args.dataDir = argv[++i];
    else if (argv[i] === '--account') args.accountId = argv[++i];
    else throw new Error(`Unknown argument ${argv[i]}`);
  }
  if (!args.dataDir || !args.accountId) throw new Error('Usage: remove-seed-data.js --data-dir <dir> --account <accountId> [--apply]');
  return args;
}

if (import.meta.url === pathToFileURL(process.argv[1] || '').href) {
  run(parseArgs(process.argv.slice(2)))
    .then((report) => { console.log(JSON.stringify(report, null, 2)); })
    .catch((error) => { console.error(error.message); process.exitCode = 1; });
}

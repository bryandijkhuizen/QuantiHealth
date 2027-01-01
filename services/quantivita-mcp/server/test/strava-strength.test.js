import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';
import { mergedDescription, strengthDescription, strengthFile, stravaExerciseType, UNKNOWN_EXERCISE } from '../src/strava-strength.js';

const official = new Set((await readFile(new URL('./fixtures/strava-exercise-types.txt', import.meta.url), 'utf8')).trim().split('\n'));

test('every exercise type this code can give is one Strava knows', async () => {
  const source = await readFile(new URL('../src/strava-strength.js', import.meta.url), 'utf8');
  const used = [...source.slice(0, source.indexOf('export function stravaExerciseType')).matchAll(/'([A-Z][A-Z_]{3,})'/g)].map((match) => match[1]);
  assert.ok(used.length > 100);
  assert.deepEqual(used.filter((type) => !official.has(type)), []);
});

test('names in any spelling get their exercise type', () => {
  for (const [name, type] of Object.entries({
    'Bench Press': 'BENCH_PRESS_GENERIC', 'Shoulder Press': 'SHOULDER_PRESS_GENERIC', 'Converging Shoulder Press': 'MACHINE_SEATED_SHOULDER_PRESS',
    'Seated Leg Curl': 'MACHINE_LEG_CURL_SEATED', 'Arm Curl': 'CURL_GENERIC', 'Lat Pull': 'LAT_PULLDOWN', 'Reardelt Fly': 'MACHINE_REAR_DELT_REVERSE_FLY',
    'Cable Lateral Raise': 'CABLE_LATERAL_RAISE', 'Triceps Pushdown (Kabel)': 'CABLE_TRICEPS_PUSHDOWN', 'incline dumbell press': 'INCLINE_DUMBBELL_BENCH_PRESS',
    'dummble curl': 'STANDING_DUMBBELL_BICEPS_CURL', 'Paloff Press': 'PALLOF_PRESS', 'Push-Ups': 'PUSH_UP_GENERIC', 'Pull Up': 'PULL_UP_GENERIC',
    'Leg Press': 'MACHINE_LEG_PRESS', 'Hip Abduction': 'MACHINE_HIP_ABDUCTION', 'Hip Adduction': 'MACHINE_HIP_ADDUCTION', 'Romanian Deadlift': 'ROMANIAN_DEADLIFTS',
    Dips: 'TRICEP_DIP', Crunches: 'CRUNCH', 'Something new': UNKNOWN_EXERCISE, '': UNKNOWN_EXERCISE,
  })) assert.equal(stravaExerciseType(name), type, name);
});

const exercises = [
  { exerciseName: 'Bench Press', sets: [
    { weightKg: 40, reps: 10, isWarmup: true }, { weightKg: 80, reps: 8 }, { weightKg: 80, reps: 7 }, { weightKg: 82.5, reps: 5 }, { weightKg: 90, reps: null },
  ] },
  { exerciseName: 'Pull Up', sets: [{ weightKg: 0, reps: 10 }, { weightKg: null, reps: 8 }] },
  { exerciseName: 'Row', sets: [{ weightKg: 20, reps: 12, side: 'left' }, { weightKg: 20, reps: 12, side: 'right' }] },
  { exerciseName: 'Skipped', sets: [] },
];

test('the description has one line per exercise, in the unit of the user', () => {
  assert.equal(strengthDescription(exercises), [
    'Bench Press: warm-up 40 kg × 10 · 80 kg × 8, 7 · 82.5 kg × 5', 'Pull Up: 10, 8 reps', 'Row: 20 kg × 12 L, 12 R', '', 'Logged with Progressa',
  ].join('\n'));
  assert.match(strengthDescription(exercises, { usesPounds: true }), /176\.4 lb × 8, 7/);
});

test('sharing again replaces our text and never the text of the user', () => {
  const ours = strengthDescription(exercises);
  assert.equal(mergedDescription('', ours), ours);
  const withMine = mergedDescription('Heavy day!', ours);
  assert.equal(withMine, `Heavy day!\n\n${ours}`);
  assert.equal(mergedDescription(withMine, ours), withMine);
  const corrected = strengthDescription([{ exerciseName: 'Bench Press', sets: [{ weightKg: 85, reps: 8 }] }, ...exercises.slice(1)]);
  assert.equal(mergedDescription(`${withMine}\n\nSee you`, corrected), `Heavy day!\n\n${corrected}\n\nSee you`);
});

test('the upload has every set that was done, and heart rate only inside the workout', () => {
  const start = Date.parse('2027-01-01T09:00:00.500Z');
  const file = strengthFile({
    start, end: start + 1_800_000, utcOffset: 3600, exercises, calories: 210.4,
    heartRate: [[30, 101.6], [0, 90], [30.2, 105], [-5, 80], [9000, 120], [60, 0], [61, 'x']],
  });
  assert.equal(file.start_time, '2027-01-01T09:00:00Z');
  assert.equal(file.elapsed_time, 1800);
  assert.equal(file.total_calories, 210);
  assert.deepEqual(file.streams, { time: [0, 30], heartrate: [90, 102] });
  assert.equal(file.sets.length, 8);
  assert.deepEqual(file.sets[1], { exercise_type: 'BENCH_PRESS_GENERIC', repetitions: 8, weight: 80 });
  assert.deepEqual(file.sets[4], { exercise_type: 'PULL_UP_GENERIC', repetitions: 10 });
  assert.equal(strengthFile({ start, end: start + 60_000, exercises }).streams, undefined);
});

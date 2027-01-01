// A strength workout in the forms Strava takes: its JSON upload with sets (developers.strava.com/docs/uploads,
// since May 2026) and a readable text for the description.

/**
 * From an exercise name to Strava's `exercise_type`. Progressa's names are free text in any spelling,
 * so the first rule that fits wins: specific before general.
 */
const RULES = [
  // Shoulders, before the presses and rows that share words with them
  [/face ?pull/, 'FACE_PULL'],
  [/(rear|reverse|achter).*(delt|fly|shoulder|schouder)|reardelt|(delt|fly).*(rear|reverse)/, (n) => (/cable|kabel/.test(n) ? 'CABLE_REAR_DELT_FLY' : /dumbbell|kettlebell/.test(n) ? 'DUMBBELL_REAR_DELT_FLY' : 'MACHINE_REAR_DELT_REVERSE_FLY')],
  [/around the world/, 'KETTLEBELL_AROUND_THE_WORLD'],
  [/external rotation/, 'FORTY_FIVE_DEGREE_CABLE_EXTERNAL_ROTATION'],
  [/front raise/, 'FRONT_RAISE'],
  [/(lat|lateral|side) raise/, (n) => (/cable|kabel/.test(n) ? 'CABLE_LATERAL_RAISE' : 'LATERAL_RAISE_GENERIC')],
  [/shoulder.*pull/, 'LATERAL_RAISE_GENERIC'],
  [/upright row/, (n) => (/cable|kabel/.test(n) ? 'CABLE_UPRIGHT_ROW' : 'BARBELL_UPRIGHT_ROW')],
  [/shrug/, (n) => (/dumbbell/.test(n) ? 'DUMBBELL_SHRUG' : /barbell/.test(n) ? 'BARBELL_SHRUG' : 'SHRUG_GENERIC')],
  [/arnold/, 'ARNOLD_PRESS'],
  [/curl.*(to|and) .*press/, 'DUMBBELL_PUSH_PRESS'],
  [/(shoulder|overhead|military|schouder).*(press|push)/, (n) => (/smith/.test(n) ? 'SMITH_MACHINE_OVERHEAD_PRESS' : /dumbbell/.test(n) ? 'OVERHEAD_DUMBBELL_PRESS' : /barbell|military/.test(n) ? 'OVERHEAD_BARBELL_PRESS' : /machine|converging|iso/.test(n) ? 'MACHINE_SEATED_SHOULDER_PRESS' : 'SHOULDER_PRESS_GENERIC')],
  // Triceps
  [/skull ?(crusher|crasher)/, (n) => (/dumbbell|kettlebell/.test(n) ? 'DUMBBELL_SKULLCRUSHER' : 'SKULL_CRUSHER')],
  [/tricep.*(push|press) ?down|(push|press) ?down/, 'CABLE_TRICEPS_PUSHDOWN'],
  [/overhead.*(extension|tricep)/, (n) => (/dumbbell/.test(n) ? 'OVERHEAD_DUMBBELL_TRICEPS_EXTENSION' : 'CABLE_OVERHEAD_TRICEPS_EXTENSION')],
  [/tricep.*(push|press|machine)/, 'MACHINE_TRICEP_EXTENSION'],
  [/kick ?back/, (n) => (/tricep|dumbbell/.test(n) ? 'DUMBBELL_KICKBACK' : 'CABLE_KICKBACK')],
  [/bench dip/, 'BENCH_DIP'],
  [/\bdips?\b/, 'TRICEP_DIP'],
  [/tricep/, 'TRICEPS_EXTENSION_GENERIC'],
  // Legs
  [/leg press/, (n) => (/single|one/.test(n) ? 'MACHINE_SINGLE_LEG_PRESS' : 'MACHINE_LEG_PRESS')],
  [/leg extension|quad extension/, 'MACHINE_LEG_EXTENSION'],
  [/(leg|hamstring) curl/, (n) => (/seated/.test(n) ? 'MACHINE_LEG_CURL_SEATED' : /standing/.test(n) ? 'STANDING_LEG_CURL' : 'LEG_CURL_GENERIC')],
  [/calf|calves|kuit/, (n) => (/extension/.test(n) ? 'MACHINE_CALF_EXTENSION' : /seated/.test(n) ? 'SEATED_CALF_RAISE' : 'STANDING_CALF_RAISE')],
  [/abduct/, 'MACHINE_HIP_ABDUCTION'],
  [/adduct/, 'MACHINE_HIP_ADDUCTION'],
  [/hip thrust/, (n) => (/barbell/.test(n) ? 'BARBELL_HIP_THRUST' : /machine/.test(n) ? 'MACHINE_HIP_THRUST' : 'HIP_THRUST')],
  [/glute bridge/, 'GLUTE_BRIDGE'],
  [/romanian|\brdl\b/, (n) => (/single|one/.test(n) ? 'SINGLE_LEG_ROMANIAN_DEADLIFTS' : /dumbbell/.test(n) ? 'DUMBBELL_ROMANIAN_DEADLIFTS' : 'ROMANIAN_DEADLIFTS')],
  [/dead ?lift/, (n) => (/sumo/.test(n) ? 'SUMO_DEADLIFT' : /trap|hex/.test(n) ? 'TRAP_BAR_DEADLIFT' : /dumbbell/.test(n) ? 'DUMBBELL_DEADLIFT' : /barbell/.test(n) ? 'BARBELL_DEADLIFT' : 'DEADLIFT_GENERIC')],
  [/step ?up/, 'STEP_UP'],
  [/bulgarian/, (n) => (/barbell/.test(n) ? 'BARBELL_BULGARIAN_SPLIT_SQUAT' : 'DUMBBELL_BULGARIAN_SPLIT_SQUATS')],
  [/lunge/, (n) => (/walking/.test(n) ? 'WALKING_LUNGE' : /reverse/.test(n) ? 'REVERSE_LUNGE' : 'LUNGE_GENERIC')],
  [/hack squat/, 'MACHINE_HACK_SQUAT'],
  [/squat/, (n) => (/smith/.test(n) ? 'SMITH_MACHINE_SQUAT' : /goblet/.test(n) ? 'GOBLET_SQUAT' : /front/.test(n) ? 'BARBELL_FRONT_SQUAT' : /kettlebell/.test(n) ? 'KETTLEBELL_SQUAT' : /dumbbell/.test(n) ? 'DUMBBELL_SQUAT' : /back/.test(n) ? 'BARBELL_BACK_SQUAT' : /barbell/.test(n) ? 'BARBELL_SQUAT' : 'SQUAT_GENERIC')],
  [/glute/, 'HIP_RAISE_GENERIC'],
  [/swing/, 'KETTLEBELL_SWING'],
  // Back
  [/straight arm/, 'STRAIGHT_ARM_PULLDOWN'],
  [/pull ?over/, 'DUMBBELL_PULLOVER'],
  [/assisted.*(pull|chin)|(pull|chin).*assisted/, 'MACHINE_ASSISTED_PULL_UP'],
  [/chin ?(up|n)/, 'CLOSE_GRIP_CHIN_UP'],
  [/pull ups?\b|pullup/, 'PULL_UP_GENERIC'],
  [/(lat|pull).*(pull|down)|pull ?down/, (n) => (/single|one/.test(n) ? 'SINGLE_ARM_LAT_PULLDOWN' : /neutral/.test(n) ? 'NEUTRAL_GRIP_LAT_PULLDOWN' : /close/.test(n) ? 'CABLE_LAT_PULLDOWN_CLOSE_GRIP' : 'LAT_PULLDOWN')],
  [/gorilla/, 'GORILLA_ROW'],
  [/rowing|\brower\b/, 'ROWING_MACHINE'],
  [/\brow\b/, (n) => (/dumbbell/.test(n) ? 'DUMBBELL_ROW' : /kettlebell/.test(n) ? 'KETTLEBELL_ROW' : /barbell/.test(n) ? 'BENT_OVER_BARBELL_ROW' : /t bar/.test(n) ? 'T_BAR_ROW' : /cable|pulley/.test(n) ? 'SEATED_CABLE_ROW' : /machine|iso|diverging|seated/.test(n) ? 'MACHINE_SEATED_ROW' : 'ROW_GENERIC')],
  [/machine back/, 'MACHINE_SEATED_ROW'],
  [/back extension|hyperextension/, 'BACK_EXTENSION'],
  // Biceps
  [/hammer/, (n) => (/cable|rope/.test(n) ? 'CABLE_HAMMER_CURL' : 'DUMBBELL_HAMMER_CURL')],
  [/concentration/, 'CONCENTRATION_CURL'],
  [/preacher/, (n) => (/machine/.test(n) ? 'PREACHER_CURL_MACHINE' : 'EZ_BAR_PREACHER_CURL')],
  [/curl/, (n) => (/reverse.*cable|cable.*reverse/.test(n) ? 'REVERSE_CABLE_CURLS' : /over ?head/.test(n) ? 'CABLE_OVERHEAD_CURL' : /rope|ropr/.test(n) ? 'ROPE_CABLE_CURL' : /cable/.test(n) ? 'CABLE_BICEPS_CURL' : /incline.*dumbbell/.test(n) ? 'INCLINE_DUMBBELL_BICEPS_CURL' : /dumbbell/.test(n) ? 'STANDING_DUMBBELL_BICEPS_CURL' : /kettlebell/.test(n) ? 'KETTLEBELL_BICEPS_CURL' : /barbell/.test(n) ? 'BARBELL_BICEPS_CURL' : /machine/.test(n) ? 'MACHINE_BICEP_CURL' : 'CURL_GENERIC')],
  [/bicep/, 'CURL_GENERIC'],
  // Core, before the presses: a Pallof press is no bench press
  [/pall?off?/, 'PALLOF_PRESS'],
  [/hanging.*knee/, 'HANGING_KNEE_RAISE'],
  [/hanging.*leg/, 'HANGING_LEG_RAISE'],
  [/leg raise/, 'LEG_RAISE_GENERIC'],
  [/russian twist/, 'RUSSIAN_TWIST'],
  [/plank/, (n) => (/side/.test(n) ? 'SIDE_PLANK' : 'PLANK_GENERIC')],
  [/oblique/, 'OBLIQUE_CRUNCH'],
  [/crunch/, (n) => (/cable/.test(n) ? 'CABLE_CRUNCH' : /machine/.test(n) ? 'AB_CRUNCH_MACHINE' : 'CRUNCH')],
  [/abdominal/, 'AB_CRUNCH_MACHINE'],
  [/sit ?up/, 'SIT_UP_GENERIC'],
  [/torso|\babs?\b|abdo|\bcore\b|buik/, 'CORE_GENERIC'],
  // Chest
  [/push ?up/, (n) => (/diamond/.test(n) ? 'DIAMOND_PUSH_UP' : 'PUSH_UP_GENERIC')],
  [/fly|flies|pec deck|butterfly/, (n) => (/cable/.test(n) ? 'CABLE_CROSSOVER' : /incline.*dumbbell/.test(n) ? 'INCLINE_DUMBBELL_FLYE' : /dumbbell/.test(n) ? 'DUMBBELL_CHEST_FLY' : /machine|pec|butterfly/.test(n) ? 'MACHINE_CHEST_FLY' : 'FLYE_GENERIC')],
  [/floor press/, (n) => (/barbell/.test(n) ? 'BARBELL_FLOOR_PRESS' : 'DUMBBELL_FLOOR_PRESS')],
  [/bench|press|chest|borst/, (n) => {
    if (/smith/.test(n) && /incline/.test(n)) return 'SMITH_MACHINE_INCLINE_BENCH_PRESS';
    if (/dumbbell/.test(n)) return /incline/.test(n) ? 'INCLINE_DUMBBELL_BENCH_PRESS' : /decline/.test(n) ? 'DECLINE_DUMBBELL_BENCH_PRESS' : /single|one/.test(n) ? 'SINGLE_ARM_DUMBBELL_BENCH_PRESS' : 'DUMBBELL_BENCH_PRESS';
    if (/barbell/.test(n)) return /incline/.test(n) ? 'INCLINE_BARBELL_BENCH_PRESS' : 'BARBELL_BENCH_PRESS';
    if (/iso/.test(n)) return 'MACHINE_ISOLATERAL_CHEST_PRESS';
    if (/machine|converging|vertical|supine/.test(n)) return /incline/.test(n) ? 'MACHINE_INCLINE_CHEST_PRESS' : 'MACHINE_CHEST_PRESS';
    return /bench/.test(n) ? 'BENCH_PRESS_GENERIC' : 'CHEST_PRESS';
  }],
  [/clean/, 'CLEAN'], [/snatch/, 'BARBELL_SNATCH'], [/burpee/, 'BURPEE'], [/stair/, 'STAIRMASTER'],
];

/** The fallback for a name no rule knows: Strava refuses a set without a type. */
export const UNKNOWN_EXERCISE = 'TOTAL_BODY_GENERIC';

export function stravaExerciseType(name) {
  const plain = String(name || '').normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase()
    .replace(/[^a-z0-9]+/g, ' ').trim()
    .replace(/\bdu?m+b+e?l+e?s?\b|\bdb\b/g, 'dumbbell').replace(/\bdummble\b/g, 'dumbbell').replace(/\bbarbell?s?\b/g, 'barbell')
    .replace(/\bkb\b/g, 'kettlebell');
  const rule = RULES.find(([pattern]) => pattern.test(plain));
  if (!rule) return UNKNOWN_EXERCISE;
  return typeof rule[1] === 'function' ? rule[1](plain) : rule[1];
}

const LB_PER_KG = 2.2046226218;
const SIGNATURE = 'Logged with Progressa';

const reps = (set) => (Number(set.reps) > 0 ? Math.round(Number(set.reps)) : null);
const kilos = (set) => (Number(set.weightKg) > 0 ? Number(set.weightKg) : null);

/** Exercises with the sets that were really done, in the order of the workout. */
export function performedExercises(exercises) {
  return exercises.map((exercise) => ({ ...exercise, sets: exercise.sets.filter((set) => reps(set)) })).filter((exercise) => exercise.sets.length);
}

/** One line per exercise: `Bench Press: 80 kg × 8, 8, 6 · 82.5 kg × 5`. */
export function strengthDescription(exercises, { usesPounds = false } = {}) {
  const weight = (kg) => `${Number((usesPounds ? kg * LB_PER_KG : kg).toFixed(1))} ${usesPounds ? 'lb' : 'kg'}`;
  const lines = performedExercises(exercises).map(({ exerciseName, sets }) => {
    const groups = [];
    for (const set of sets) {
      const label = `${set.isWarmup ? 'warm-up ' : ''}${kilos(set) ? `${weight(kilos(set))} × ` : ''}`;
      const last = groups.at(-1);
      const count = `${reps(set)}${{ left: ' L', right: ' R' }[String(set.side || '').toLowerCase()] || ''}`;
      if (last?.label === label) last.counts.push(count); else groups.push({ label, counts: [count], bare: !kilos(set) });
    }
    return `${exerciseName}: ${groups.map((group) => `${group.label}${group.counts.join(', ')}${group.bare ? ' reps' : ''}`).join(' · ')}`;
  });
  return [...lines, '', SIGNATURE].join('\n');
}

/** The user's own text stays; what Progressa wrote before is replaced, so sharing twice changes nothing. */
export function mergedDescription(current, ours) {
  const text = String(current || '').trim();
  if (!text) return ours;
  const end = text.lastIndexOf(SIGNATURE);
  if (end < 0) return `${text}\n\n${ours}`;
  // Our part starts at the first of its exercise lines and runs to the signature.
  const names = new Set(ours.split('\n').map((line) => line.split(':')[0]).filter((name) => name && name !== SIGNATURE));
  const before = text.slice(0, end).trimEnd().split('\n');
  let start = before.length;
  while (start > 0 && names.has(before[start - 1].split(':')[0])) start -= 1;
  return [before.slice(0, start).join('\n').trim(), ours, text.slice(end + SIGNATURE.length).trim()].filter(Boolean).join('\n\n');
}

/** Heart rate as Strava wants it: whole seconds since the start, rising, inside the workout. */
function heartRateStreams(samples, elapsed) {
  const time = [];
  const heartrate = [];
  for (const sample of [...samples].sort((a, b) => a[0] - b[0])) {
    const second = Math.round(Number(sample[0]));
    const bpm = Math.round(Number(sample[1]));
    if (!(second >= 0 && second <= elapsed && bpm > 20 && bpm < 260) || second === time.at(-1)) continue;
    time.push(second);
    heartrate.push(bpm);
  }
  return time.length > 1 ? { time, heartrate } : null;
}

export function strengthFile({ start, end, utcOffset = 0, exercises, calories, heartRate = [] }) {
  const elapsed = Math.round((end - start) / 1000);
  const streams = heartRateStreams(heartRate, elapsed);
  return {
    version: '1.0',
    start_time: new Date(start).toISOString().replace(/\.\d{3}Z$/, 'Z'),
    utc_offset: utcOffset,
    elapsed_time: elapsed,
    ...(calories > 0 ? { total_calories: Math.round(calories) } : {}),
    creator: { name: 'Progressa' },
    ...(streams ? { streams } : {}),
    sets: performedExercises(exercises).flatMap(({ exerciseName, sets }) => sets.map((set) => ({
      exercise_type: stravaExerciseType(exerciseName),
      repetitions: reps(set),
      ...(kilos(set) ? { weight: kilos(set) } : {}),
    }))),
  };
}

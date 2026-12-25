// Muscle groups of a strength exercise. Progressa stores none for most exercises, so the group
// comes from the name. Used by the Mac dashboard and by the MCP tools.

export const MUSCLE_GROUPS = ['Chest', 'Back', 'Shoulders', 'Arms', 'Legs', 'Glutes', 'Core'];

/** A set counts whole for the main group of its exercise and this much for a secondary one. */
export const SECONDARY_SET_WEIGHT = 0.5;

// The Mac counts sets in these seven groups. The first rule that fits wins, so the order
// matters: "leg raise" is core before it is legs, "leg curl" is legs before it is arms.
const MUSCLE_RULES = [
  ['Core', /\babs?\b|abdominal|crunch|plank|oblique|leg raise|sit.?up|\bcore\b|torso|around the world/],
  ['Glutes', /glute|hip thrust|abduct/],
  ['Legs', /\bleg|quad|hamstring|cal(f|ves)|squat|lunge|deadlift|adduct/],
  ['Shoulders', /shoulder|delt|lat(eral)? raise|overhead press|military press|face pull/],
  ['Arms', /bicep|tricep|curl|forearm|pushdown|\bdips?\b|skull.?crusher|overhead ext|^arms?$/],
  ['Chest', /chest|\bpec|bench|\bfly|push.?up|floor press/],
  ['Back', /\brow|\blats?\b|pull|\bback\b|trap|rhomboid/],
];

function muscleFrom(text) {
  const value = String(text || '').toLowerCase();
  return value ? (MUSCLE_RULES.find(([, rule]) => rule.test(value))?.[0] ?? null) : null;
}

/**
 * The muscle group of an exercise: the one Progressa stores, and for an exercise without one
 * (every exercise the user added themselves) the one its name points to. Null when neither tells.
 */
export function muscleGroupFor(exercise) {
  return muscleFrom(exercise?.muscleGroup) ?? muscleFrom(exercise?.name);
}

// Groups that clearly work along in an exercise, by its name; the first rule that fits wins.
// Kept short on purpose: only helpers that do real work, so the weekly sets stay believable.
const SECONDARY_RULES = [
  [/deadlift/, ['Glutes', 'Back']],
  [/squat|lunge|leg press/, ['Glutes']],
  [/hip thrust/, ['Legs']],
  [/pull.?over/, ['Chest']],
  [/straight arm/, []],
  [/rear ?delt|reverse fly|face pull/, ['Back']],
  [/\bfly/, []],
  [/\brow|pull.?down|pull.?up|chin.?up|\bpull\b/, ['Arms']],
  [/\bdips?\b/, ['Chest', 'Shoulders']],
  [/shoulder press|overhead press|military press/, ['Arms']],
  [/chest|bench|floor press|push.?up/, ['Arms', 'Shoulders']],
];

/** The secondary muscle groups of an exercise, never its main group. Empty when none is known. */
export function secondaryMusclesFor(exercise) {
  const name = String(exercise?.name || '').toLowerCase();
  if (!name) return [];
  const main = muscleGroupFor(exercise);
  if (!main) return [];
  const groups = SECONDARY_RULES.find(([rule]) => rule.test(name))?.[1] || [];
  return groups.filter((group) => group !== main);
}

/**
 * Sets per muscle group for a list of exercises with sets: direct (main group), secondary, and
 * weighted (direct plus half of secondary). Warm-up sets and sets without reps do not count.
 */
export function setsByMuscleGroup(exercises = []) {
  const out = {};
  const row = (group) => (out[group] ||= { direct: 0, secondary: 0, weighted: 0 });
  for (const exercise of exercises || []) {
    const sets = (exercise?.sets || []).filter((set) => !set.isWarmup && Number(set.reps) > 0).length;
    const main = muscleGroupFor(exercise);
    if (!sets || !main) continue;
    row(main).direct += sets;
    for (const group of secondaryMusclesFor(exercise)) row(group).secondary += sets;
  }
  for (const value of Object.values(out)) value.weighted = value.direct + value.secondary * SECONDARY_SET_WEIGHT;
  return out;
}

// Extracted from server.js (Phase 5 of the Quantivita/Progressa shared-DB merge, see
// docs/progressa-integration.md §2.8) so shared-db.js can reuse the same normalization
// logic the existing HTTP bridge path already uses, without duplicating it or creating a
// circular import between server.js and shared-db.js. Behavior is unchanged from server.js.

export function normalizeProgressaWorkouts(payload) {
  const rows = Array.isArray(payload)
    ? payload
    : Array.isArray(payload?.workouts)
      ? payload.workouts
      : Array.isArray(payload?.data)
        ? payload.data
        : [];

  if (rows.some((row) => row?.workout_id || row?.exercise_id || row?.workouts)) {
    return normalizeProgressaSetRows(rows);
  }

  return rows.map(normalizeProgressaWorkout).filter(Boolean);
}

export function normalizeProgressaWorkout(row) {
  if (!row || typeof row !== 'object') return null;
  const id = String(row.id || row.workoutId || row.workout_id || '');
  if (!id) return null;
  const start = row.created_at || row.createdAt || row.startTime || row.start_time || '';
  const details = row.details || {};
  const exercises = Array.isArray(row.exercises) ? row.exercises.map(e => ({ ...e, sets: (e.sets || []).map(set => ({...set, ...setLoad(set)})) })) : Array.isArray(row.sets) ? groupSets(row.sets) : [];
  const hasVolumeData = exercisesHaveVolumeData(exercises);
  const totalVolumeKg = hasVolumeData ? totalVolumeForExercises(exercises) : 0;
  return {
    id: `progressa:${id}`,
    source: 'progressa',
    externalWorkoutId: id,
    title: progressaWorkoutTitle(row.title, exercises, start),
    startTime: start,
    durationMinutes: Number(row.durationMinutes || row.duration_minutes || details.durationMinutes || 0),
    energyKcal: Number(row.energyKcal || row.energy_kcal || 0),
    distanceMeters: Number(row.distanceMeters || row.distance_meters || 0),
    averageHeartRate: Number(row.averageHeartRate || row.average_heart_rate || 0),
    maxHeartRate: Number(row.maxHeartRate || row.max_heart_rate || 0),
    typeCode: Number(row.typeCode || row.type_code || 5),
    healthActivityLink: normalizeHealthActivityLink(row.healthActivity || row.health_activity || row.healthMetadata),
    appleHealthWorkoutId: row.appleHealthWorkoutId || row.apple_health_workout_id || null,
    stravaActivityId: row.stravaActivityId || row.strava_activity_id || null,
    progressaDetails: {
      exerciseCount: exercises.length,
      totalSets: exercises.reduce((sum, exercise) => sum + Number(exercise.sets?.length || 0), 0),
      totalVolumeKg,
      hasVolumeData,
      exercises,
    },
  };
}

export function normalizeProgressaSetRows(rows) {
  const workouts = new Map();
  for (const row of rows) {
    const workout = objectValue(row.workouts) || objectValue(row['workouts:workout_id']) || {};
    const workoutId = String(row.workout_id || workout.id || '');
    if (!workoutId) continue;
    const current = workouts.get(workoutId) || {
      id: `progressa:${workoutId}`,
      source: 'progressa',
      externalWorkoutId: workoutId,
      rawTitle: String(workout.title || ''),
      title: String(workout.title || 'Progressa workout'),
      startTime: workout.created_at || row.created_at || '',
      durationMinutes: 0,
      energyKcal: 0,
      distanceMeters: 0,
      averageHeartRate: 0,
      maxHeartRate: 0,
      typeCode: 5,
      healthActivityLink: normalizeHealthActivityLink(row.health_activity || row.healthActivity),
      appleHealthWorkoutId: workout.appleHealthWorkoutId || workout.apple_health_workout_id || null,
      stravaActivityId: workout.stravaActivityId || workout.strava_activity_id || null,
      progressaDetails: {
        exerciseCount: 0,
        totalSets: 0,
        totalVolumeKg: 0,
        exercises: [],
      },
    };
    if (!current.durationMinutes) current.durationMinutes = workoutDurationMinutes(workout);
    const exercise = objectValue(row.exercises) || objectValue(row['exercises:exercise_id']) || {};
    // A workout without sets arrives as one header-only row: keep it, but with no exercise.
    if (!row.exercise_id && !exercise.id) {
      workouts.set(workoutId, current);
      continue;
    }
    const exerciseId = String(row.exercise_id || exercise.id || 'unknown');
    let target = current.progressaDetails.exercises.find((item) => item.id === exerciseId);
    if (!target) {
      target = {
        id: exerciseId,
        name: String(exercise.name || 'Exercise'),
        muscleGroup: String(exercise.default_muscles || exercise.primary_muscle_name || exercise.muscleGroup || ''),
        sets: [],
      };
      current.progressaDetails.exercises.push(target);
    }
    target.sets.push({
      ...setLoad(row),
      reps: numericOrNull(row.reps),
      rir: numericOrNull(row.rir),
      side: row.side || null,
      isWarmup: row.is_warmup === true,
      createdAt: row.created_at || null,
    });
    workouts.set(workoutId, current);
  }

  return [...workouts.values()].map((workout) => {
    workout.progressaDetails.exerciseCount = workout.progressaDetails.exercises.length;
    workout.progressaDetails.totalSets = workout.progressaDetails.exercises.reduce(
      (sum, exercise) => sum + exercise.sets.length,
      0,
    );
    workout.progressaDetails.hasVolumeData = exercisesHaveVolumeData(workout.progressaDetails.exercises);
    workout.progressaDetails.totalVolumeKg = workout.progressaDetails.hasVolumeData
      ? totalVolumeForExercises(workout.progressaDetails.exercises)
      : 0;
    workout.title = progressaWorkoutTitle(
      workout.rawTitle,
      workout.progressaDetails.exercises,
      workout.startTime,
    );
    delete workout.rawTitle;
    return workout;
  });
}

// Minutes between start_time and end_time, rounded down; 0 while the workout is open.
function workoutDurationMinutes(workout) {
  const start = Date.parse(workout?.start_time || '');
  const end = Date.parse(workout?.end_time || '');
  if (!Number.isFinite(start) || !Number.isFinite(end) || end <= start) return 0;
  return Math.floor((end - start) / 60000);
}

export function normalizeHealthActivityLink(value) {
  const row = objectValue(value) || {};
  const healthStart = String(row.health_start || row.healthStart || '');
  const healthEnd = String(row.health_end || row.healthEnd || '');
  if (!healthStart || !healthEnd) return null;
  return {
    healthStart,
    healthEnd,
    activityType: String(row.activity_type || row.activityType || ''),
    durationSeconds: numericOrNull(row.duration_secs ?? row.durationSeconds),
  };
}

export function setLoad(set) {
  const total = numericOrNull(set.totalWeightKg ?? set.total_weight_kg ?? set.weightKg ?? set.weight_kg);
  const base = numericOrNull(set.baseWeightKg ?? set.base_weight_kg) ?? 0;
  return { weightKg: total, totalWeightKg: total, baseWeightKg: base, addedWeightKg: total == null ? null : total - base };
}

export function groupSets(sets) {
  const exercises = new Map();
  for (const set of sets) {
    const exerciseId = String(set.exerciseId || set.exercise_id || set.exercise?.id || 'unknown');
    const exercise = exercises.get(exerciseId) || {
      id: exerciseId,
      name: String(set.exerciseName || set.exercise?.name || 'Exercise'),
      muscleGroup: String(set.muscleGroup || set.exercise?.default_muscles || set.exercise?.primary_muscle_name || ''),
      sets: [],
    };
    exercise.sets.push({
      ...setLoad(set),
      reps: numericOrNull(set.reps),
      rir: numericOrNull(set.rir),
      side: set.side || null,
      isWarmup: set.isWarmup === true || set.is_warmup === true,
      createdAt: set.createdAt || set.created_at || null,
    });
    exercises.set(exerciseId, exercise);
  }
  return [...exercises.values()];
}

export function totalVolumeForExercises(exercises) {
  return exercises.reduce(
    (sum, exercise) =>
      sum +
      (exercise.sets || []).reduce((setSum, set) => {
        const weight = Number(set.weightKg || 0);
        const reps = Number(set.reps || 0);
        return setSum + weight * reps;
      }, 0),
    0,
  );
}

export function exercisesHaveVolumeData(exercises) {
  return exercises.some((exercise) =>
    (exercise.sets || []).some((set) => {
      const weight = Number(set.weightKg);
      const reps = Number(set.reps);
      return Number.isFinite(weight) && weight > 0 && Number.isFinite(reps) && reps > 0;
    }),
  );
}

export function progressaWorkoutTitle(rawTitle, exercises, startTime) {
  const title = String(rawTitle || '').trim();
  if (title && !/^(workout|progressa workout|strength)$/i.test(title)) {
    return title;
  }

  const namedExercises = exercises
    .map((exercise) => String(exercise.name || '').trim())
    .filter((name) => name && !/^exercise$/i.test(name));
  if (namedExercises.length > 0) {
    const suffix = namedExercises.length > 1 ? ` + ${namedExercises.length - 1} exercises` : '';
    return `${namedExercises[0]}${suffix}`;
  }

  const date = new Date(startTime);
  if (!Number.isNaN(date.getTime())) {
    return `Strength workout at ${String(date.getHours()).padStart(2, '0')}:${String(date.getMinutes()).padStart(2, '0')}`;
  }
  return 'Strength workout';
}

export function objectValue(value) {
  return value && typeof value === 'object' && !Array.isArray(value) ? value : null;
}

function numericOrNull(value) {
  if (value == null || value === '') return null;
  const number = Number(value);
  return Number.isFinite(number) ? number : null;
}

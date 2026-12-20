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

export function mergeByDate(current = [], incoming = []) {
  const rows = new Map(current.map((row) => [row.date, row]));
  for (const row of incoming) {
    if (row?.date) rows.set(row.date, { ...rows.get(row.date), ...row });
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

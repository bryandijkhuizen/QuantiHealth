// A stored hybrid plan from before plans became strength only: per week a mix of strength days,
// runs with targets and structure, and rides. In total 10 strength days, 10 runs and 4 rides.
const RUN = { distanceKm: 7, style: 'tempo', hrMax: 160, description: '2 km easy, 3×1.5 km', structure: [
  { kind: 'warmup', distanceKm: 2 },
  { kind: 'repeat', repeat: 3, segments: [{ kind: 'work', distanceKm: 1.5, paceMin: '6:20', paceMax: '6:30' }, { kind: 'recovery', durationMin: 2 }] },
] };
const RIDE = { style: 'endurance', durationMin: 60, powerWMin: 85, powerWMax: 110, indoor: true, platform: 'zwift' };
const WEEKS = [
  ['strength', 'running', 'strength', 'cycling', 'strength', 'running'],
  ['strength', 'running', 'strength', 'cycling', 'running', 'running'],
  ['strength', 'running', 'strength', 'cycling', 'strength', 'running'],
  ['strength', 'running', 'strength', 'cycling', 'running', 'running'],
];
const WEEKDAYS = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat'];

export function mixedPlan(extra = {}) {
  return {
    id: 'MIXED', name: 'Half marathon hybrid', type: 'hybrid', weeksCount: 4, sessionsPerWeek: 6, status: 'scheduled', source: 'mcp',
    sourceClient: 'Claude', revision: 3, createdAt: '2026-12-01T00:00:00Z', reviewedAt: '2026-12-02T00:00:00Z',
    days: WEEKS.flatMap((kinds, w) => kinds.map((kind, index) => ({
      id: `W${w + 1}D${index}`, week: w + 1, index, weekday: WEEKDAYS[index], kind,
      name: { strength: 'Push', running: 'Tempo', cycling: 'Zwift Z2' }[kind],
      ...(kind === 'strength' ? {} : { runTarget: structuredClone(kind === 'running' ? RUN : RIDE) }),
      exercises: kind === 'strength'
        ? [{ id: `W${w + 1}E${index}`, order: 0, exerciseName: 'Chest Press', targetSets: 3, repRangeLow: 8, repRangeHigh: 12 }] : [],
    }))),
    ...extra,
  };
}

/** One session per day, from `startMs` (a Monday). */
export function mixedSessions(startMs) {
  return mixedPlan().days.map((day) => ({
    id: `S-${day.id}`, date: new Date(startMs + ((day.week - 1) * 7 + day.index) * 86_400_000).toISOString().replace(/\.\d+Z$/, 'Z'),
    weekNumber: day.week, source: { plan: { planId: 'MIXED', dayId: day.id } },
  }));
}

export const enduranceDays = (plan) => plan.days.filter((day) => day.kind !== 'strength');

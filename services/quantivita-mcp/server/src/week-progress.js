// Weekly goals and the progress calendar (get_week_progress, GET /training-progress).
// Read-only over logged workouts: nothing here writes to the log or to plans.

export const DEFAULT_GOALS = Object.freeze({
  trackingStart: '2026-11-09',
  timeZone: 'Europe/Amsterdam',
  minStrengthSessions: 2,
  strengthMinMinutes: 20,
  strengthMinSets: 6,
  longRunKm: 10,
  shortRunKm: 5,
  shortRunsNeeded: 2,
});

const STRENGTH = new Set([5, 6]);
const RUN = 1;
const RIDE = 3;
const DAY_MS = 86_400_000;
const WEEKDAYS = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];

function localDate(iso, timeZone) {
  const date = new Date(iso);
  if (Number.isNaN(date.getTime())) return null;
  return new Intl.DateTimeFormat('en-CA', { timeZone, year: 'numeric', month: '2-digit', day: '2-digit' }).format(date);
}

const dayNumber = (ymd) => Math.floor(Date.parse(`${ymd}T00:00:00Z`) / DAY_MS);
const ymdOf = (n) => new Date(n * DAY_MS).toISOString().slice(0, 10);
/** Monday on or before the given date. */
function mondayOf(ymd) {
  const n = dayNumber(ymd);
  const weekday = (new Date(n * DAY_MS).getUTCDay() + 6) % 7;
  return n - weekday;
}

function typeOf(workout) {
  if (workout?.progressaDetails || workout?.source === 'progressa') return 5;
  return Math.round(Number(workout?.typeCode ?? workout?.workoutType ?? workout?.type ?? 0));
}

/**
 * Collapses duplicate copies of one activity (Health + Strava + Progressa) by sport and start
 * within 3 minutes, keeping the longest distance/duration and any Progressa detail.
 */
export function distinctActivities(workouts) {
  const sorted = [...(workouts || [])]
    .filter((w) => w && (w.startTime || w.date))
    .sort((a, b) => Date.parse(a.startTime || a.date) - Date.parse(b.startTime || b.date));
  const result = [];
  for (const workout of sorted) {
    const type = typeOf(workout);
    const start = Date.parse(workout.startTime || workout.date);
    const twin = result.find((r) => r.type === type && Math.abs(r.start - start) < 3 * 60_000);
    const distanceKm = Number(workout.distanceMeters || 0) / 1000 || Number(workout.distanceKm || 0);
    const minutes = Number(workout.durationMinutes || 0);
    const sets = Number(workout.progressaDetails?.totalSets || 0);
    if (twin) {
      twin.distanceKm = Math.max(twin.distanceKm, distanceKm);
      twin.minutes = Math.max(twin.minutes, minutes);
      twin.sets = Math.max(twin.sets, sets);
      continue;
    }
    result.push({ type, start, iso: workout.startTime || workout.date, distanceKm, minutes, sets });
  }
  return result;
}

export function weekProgress(workouts, { goals = {}, now = Date.now(), plannedByDate = new Map() } = {}) {
  const g = { ...DEFAULT_GOALS, ...goals };
  const activities = distinctActivities(workouts).map((a) => ({ ...a, day: localDate(a.iso, g.timeZone) })).filter((a) => a.day);
  const firstMonday = mondayOf(g.trackingStart);
  const today = localDate(new Date(now).toISOString(), g.timeZone);
  const todayN = dayNumber(today);
  const lastMonday = mondayOf(today);
  const weeks = [];
  for (let monday = firstMonday, index = 1; monday <= lastMonday; monday += 7, index += 1) {
    const inWeek = activities.filter((a) => dayNumber(a.day) >= monday && dayNumber(a.day) < monday + 7);
    const counts = (a) => (STRENGTH.has(a.type) ? a.minutes >= g.strengthMinMinutes || a.sets >= g.strengthMinSets : a.type === RUN || a.type === RIDE);
    const strengthDays = new Set(inWeek.filter((a) => STRENGTH.has(a.type) && counts(a)).map((a) => a.day));
    const runs = inWeek.filter((a) => a.type === RUN).map((a) => Math.round(a.distanceKm * 100) / 100);
    const rides = inWeek.filter((a) => a.type === RIDE);
    const longRun = runs.some((km) => km >= g.longRunKm);
    const shortRuns = runs.filter((km) => km >= g.shortRunKm).length;
    const days = WEEKDAYS.map((weekday, offset) => {
      const date = ymdOf(monday + offset);
      const trained = inWeek.some((a) => a.day === date && counts(a));
      const planned = plannedByDate.get(date) || null;
      const status = trained ? 'done' : dayNumber(date) > todayN ? (planned ? 'planned' : 'rest')
        : dayNumber(date) === todayN && planned ? 'planned' : planned ? 'missed' : 'rest';
      return { weekday, date, status, planned };
    });
    const strengthOk = strengthDays.size >= g.minStrengthSessions;
    const runOk = longRun || shortRuns >= g.shortRunsNeeded;
    const complete = monday + 6 < todayN;
    weeks.push({
      week: index, start: ymdOf(monday), current: !complete, days,
      strengthSessions: strengthDays.size, runs, rideCount: rides.length,
      rideMinutes: Math.round(rides.reduce((s, r) => s + r.minutes, 0)),
      strengthOk, runOk, weekOk: strengthOk && runOk,
    });
  }
  let strengthStreak = 0;
  for (const week of [...weeks].reverse()) {
    if (week.current && !week.strengthOk) continue;
    if (!week.strengthOk) break;
    strengthStreak += 1;
  }
  const completed = weeks.filter((w) => !w.current);
  return {
    goals: g,
    weeks,
    strengthStreak,
    weeksOk: completed.filter((w) => w.weekOk).length,
    weeksCompleted: completed.length,
  };
}

/** Upcoming planned sessions by local date, for the calendar's grey dots. */
export function plannedByDate(library, timeZone = DEFAULT_GOALS.timeZone) {
  const map = new Map();
  for (const session of library?.sessions || []) {
    const date = localDate(session.date, timeZone);
    if (!date) continue;
    let name = 'Gepland';
    const ref = session.source?.plan;
    if (ref) {
      const plan = (library.plans || []).find((p) => p.id === ref.planId && p.status !== 'archived');
      if (!plan) continue;
      name = plan.days.find((d) => d.id === ref.dayId)?.name || name;
    }
    map.set(date, name);
  }
  return map;
}

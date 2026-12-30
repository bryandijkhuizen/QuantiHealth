// Weekly goals and the progress calendar (get_week_progress, GET /training-progress).
// Read-only over logged workouts: nothing here writes to the log or to plans.

import { ACCOUNT_TIME_ZONE, localDateOf } from './local-date.js';

/** Shorter than this is noise (test recordings, stray HealthKit entries); get_workouts uses it too. */
export const DEFAULT_MIN_WORKOUT_MINUTES = 2;

export const DEFAULT_GOALS = Object.freeze({
  trackingStart: '2026-11-09',
  timeZone: ACCOUNT_TIME_ZONE,
  minStrengthSessions: 2,
  strengthMinMinutes: 20,
  strengthMinSets: 6,
  longRunKm: 10,
  shortRunKm: 5,
  shortRunsNeeded: 2,
  rideMinMinutes: DEFAULT_MIN_WORKOUT_MINUTES,
});

const STRENGTH = new Set([5, 6]);
const RUN = 1;
const RIDE = 3;
const DAY_MS = 86_400_000;
const WEEKDAYS = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];

const localDate = localDateOf;

const dayNumber = (ymd) => Math.floor(Date.parse(`${ymd}T00:00:00Z`) / DAY_MS);
const ymdOf = (n) => new Date(n * DAY_MS).toISOString().slice(0, 10);
/** Monday on or before the given date. */
function mondayOf(ymd) {
  const n = dayNumber(ymd);
  const weekday = (new Date(n * DAY_MS).getUTCDay() + 6) % 7;
  return n - weekday;
}

/** The sport the workout itself reports (0 when it has none). */
function ownTypeOf(workout) {
  return Math.round(Number(workout?.typeCode ?? workout?.workoutType ?? workout?.type ?? 0)) || 0;
}

/**
 * The workout's own sport. A Progressa log only decides the type when the workout is a Progressa
 * row or has no sport of its own: a ride with a (stray) log attached stays a ride.
 */
function typeOf(workout) {
  if (workout?.source === 'progressa') return 5;
  return ownTypeOf(workout) || (workout?.progressaDetails ? 5 : 0);
}

/**
 * A Progressa log without real training in it: no volume, and no set with reps or weight
 * above 0 (e.g. the placeholder "Exercise" set the app creates when a log is started and
 * left). Without per-set details only a log with 0 sets counts as empty.
 */
export function isEmptyProgressaLog(workout) {
  const details = workout?.progressaDetails;
  if (!details) return false;
  if (Number(details.totalVolumeKg || 0) > 0) return false;
  if (!Array.isArray(details.exercises)) return Number(details.totalSets || 0) === 0;
  return !details.exercises.some((exercise) => (exercise?.sets || []).some((set) =>
    Number(set?.reps) > 0 || Number(set?.weightKg ?? set?.totalWeightKg) > 0 || Number(set?.addedWeightKg) > 0));
}

/** Strength only because of an empty Progressa log: nothing was trained. */
function isEmptyLogOnly(workout) {
  return isEmptyProgressaLog(workout) && (workout.source === 'progressa' || !STRENGTH.has(ownTypeOf(workout)));
}

const DUPLICATE_START_MS = 3 * 60_000;
const UNTYPED_MATCH_MS = 60_000;

function startMs(workout) {
  return Date.parse(workout.startTime || workout.date);
}

function endMs(workout) {
  const end = Date.parse(workout.workoutEndTime || '');
  if (Number.isFinite(end)) return end;
  const minutes = Number(workout.elapsedDurationMinutes || workout.durationMinutes || 0);
  return startMs(workout) + minutes * 60_000;
}

/** A workout with no sport ("Workout", type 0/null) — e.g. a bare HealthKit copy of a strength session. */
export function isUntypedWorkout(workout) {
  return typeOf(workout) === 0;
}

/**
 * Groups copies of one activity (Health + Strava + Progressa, or a device writing it twice):
 * same sport and start within 3 minutes. An untyped workout joins a typed group whose start and
 * end both lie within a minute of its own. Groups keep chronological order.
 */
export function groupDuplicateWorkouts(workouts) {
  const sorted = [...(workouts || [])]
    .filter((w) => w && Number.isFinite(startMs(w)))
    .sort((a, b) => startMs(a) - startMs(b));
  const groups = [];
  for (const workout of sorted) {
    const type = typeOf(workout);
    const start = startMs(workout);
    let group = groups.find((g) => g.type === type && Math.abs(g.start - start) < DUPLICATE_START_MS);
    if (!group && type !== 0) {
      // A typed copy can still adopt an earlier untyped group that has the same span.
      group = groups.find((g) => g.type === 0 && g.members.every((m) => Math.abs(startMs(m) - start) <= UNTYPED_MATCH_MS
        && Math.abs(endMs(m) - endMs(workout)) <= UNTYPED_MATCH_MS));
      if (group) group.type = type;
    }
    if (!group && type === 0) {
      group = groups.find((g) => g.type !== 0 && g.members.some((m) => Math.abs(startMs(m) - start) <= UNTYPED_MATCH_MS
        && Math.abs(endMs(m) - endMs(workout)) <= UNTYPED_MATCH_MS));
    }
    if (group) group.members.push(workout);
    else groups.push({ type, start, members: [workout] });
  }
  return groups;
}

/**
 * Collapses duplicate copies of one activity (see groupDuplicateWorkouts), keeping the longest
 * distance/duration and any Progressa detail. emptyLog marks a strength activity that exists
 * only as an empty Progressa log.
 */
export function distinctActivities(workouts) {
  return groupDuplicateWorkouts(workouts).map(({ type, start, members }) => ({
    type,
    start,
    iso: members[0].startTime || members[0].date,
    distanceKm: Math.max(...members.map((w) => Number(w.distanceMeters || 0) / 1000 || Number(w.distanceKm || 0))),
    minutes: Math.max(...members.map((w) => Number(w.durationMinutes || 0))),
    sets: Math.max(...members.map((w) => (isEmptyProgressaLog(w) ? 0 : Number(w.progressaDetails?.totalSets || 0)))),
    emptyLog: STRENGTH.has(type) && members.every(isEmptyLogOnly),
  }));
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
    const isRide = (a) => a.type === RIDE && a.minutes >= g.rideMinMinutes;
    const counts = (a) => (STRENGTH.has(a.type)
      ? !a.emptyLog && (a.minutes >= g.strengthMinMinutes || a.sets >= g.strengthMinSets)
      : a.type === RUN || isRide(a));
    const strengthDays = new Set(inWeek.filter((a) => STRENGTH.has(a.type) && counts(a)).map((a) => a.day));
    const runs = inWeek.filter((a) => a.type === RUN).map((a) => Math.round(a.distanceKm * 100) / 100);
    const rides = inWeek.filter(isRide);
    const longRun = runs.some((km) => km >= g.longRunKm);
    const shortRuns = runs.filter((km) => km >= g.shortRunKm).length;
    const days = WEEKDAYS.map((weekday, offset) => {
      const date = ymdOf(monday + offset);
      const trained = inWeek.some((a) => a.day === date && counts(a));
      const planned = plannedByDate.get(date) || null;
      const status = trained ? 'done' : dayNumber(date) > todayN ? (planned ? 'planned' : 'rest')
        : dayNumber(date) === todayN && planned ? 'planned' : planned ? 'missed' : 'rest';
      return { weekday, date, status, planned, strengthDone: strengthDays.has(date) };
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

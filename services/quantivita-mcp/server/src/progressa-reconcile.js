// Phase 8 of the Quantivita/Progressa shared-DB merge (see docs/progressa-integration.md
// §5). Extracted from server.js for the same reason progressa-normalize.js was in Phase 5:
// a standalone, unit-testable module server.js imports, rather than an untested private
// function. Extends the existing reconciliation rather than replacing it — the time-overlap
// heuristic below is unchanged from server.js's original attachProgressaToHealthWorkouts,
// except it now runs only when no identifier match exists, and no longer silently picks a
// tied "closest" candidate.

import { groupDuplicateWorkouts } from './week-progress.js';

const TIME_MATCH_WINDOW_MS = 5_000;
const TIE_MARGIN_MS = 1_000;

// Quantivita's own HealthKit-sourced workouts use the HKWorkout UUID as their `id` (see
// HealthKitService.swift), so that's what a Progressa workout's `apple_health_workout_id`
// (§2.7's new column on the shared `workouts` table) is matched against. A Strava activity
// id, when present, travels in `externalWorkoutId` instead.
function findIdentifierMatch(healthWorkouts, progressaWorkout) {
  const appleId = progressaWorkout?.appleHealthWorkoutId;
  const stravaId = progressaWorkout?.stravaActivityId;
  if (!appleId && !stravaId) return null;
  const matches = healthWorkouts
    .map((workout, index) => ({ workout, index }))
    .filter(
      ({ workout }) => (appleId && workout.id === appleId) || (stravaId && workout.externalWorkoutId === stravaId),
    );
  return matches.length === 1 ? matches[0] : null;
}

// The pre-existing time-overlap heuristic (startTime/endTime/duration), used only as a
// fallback when no identifier is available. Per §5, an uncertain match (the best two
// candidates nearly tied) is left unmatched rather than guessed.
function findTimeOverlapMatch(healthWorkouts, progressaWorkout) {
  const link = progressaWorkout?.healthActivityLink;
  if (!link?.healthStart) return null;
  const linkStart = Date.parse(link.healthStart);
  const linkEnd = Date.parse(link.healthEnd);
  if (!Number.isFinite(linkStart)) return null;
  const candidates = healthWorkouts
    .map((workout, index) => {
      const start = Date.parse(workout.startTime || workout.date || '');
      const durationMs = Number(workout.durationMinutes || 0) * 60_000;
      const end = start + durationMs;
      const startDelta = Math.abs(start - linkStart);
      const endDelta = Number.isFinite(linkEnd) ? Math.abs(end - linkEnd) : 0;
      return { workout, index, startDelta, score: startDelta + endDelta };
    })
    .filter((candidate) => Number.isFinite(candidate.startDelta) && candidate.startDelta <= TIME_MATCH_WINDOW_MS)
    .sort((a, b) => a.score - b.score);
  if (!candidates.length) return null;
  if (candidates.length > 1 && candidates[1].score - candidates[0].score < TIE_MARGIN_MS) return null;
  return candidates[0];
}

function mergeProgressaIntoHealthWorkout(workout, progressaWorkout) {
  return {
    ...workout,
    externalWorkoutId: progressaWorkout.externalWorkoutId,
    progressaWorkoutTitle: progressaWorkout.title,
    progressaDetails: progressaWorkout.progressaDetails,
    progressaLink: progressaWorkout.healthActivityLink,
  };
}

const progressaIdOf = (workout) => String(workout?.externalWorkoutId || String(workout?.id || '').replace(/^progressa:/, ''));

// Attaches each fetched Progressa workout onto the Quantivita Health workout it belongs to.
// Identifier match is tried first; the time-overlap heuristic is the fallback. A log matching
// neither, or matching ambiguously, is never force-attached to a guess: it is kept as its own
// `source: 'progressa'` row (the shape the app uploads too), so a strength log without a Health
// workout — or whose Health workout has not synced yet — stays in the data.
//
// Nothing already stored is dropped because a fetch did not return it (a fetch can be limited
// or ranged). A stored Progressa row is replaced by its fresh copy, and removed only when this
// fetch attached that same log to a Health workout, which then carries it.
export function attachProgressaToHealthWorkouts(current = [], linkedProgressa = []) {
  const stored = (current || []).filter(Boolean);
  const healthWorkouts = stored
    .filter((workout) => workout.source !== 'progressa')
    .map((workout) => ({ ...workout }));
  const standalone = new Map(stored
    .filter((workout) => workout.source === 'progressa')
    .map((workout) => [progressaIdOf(workout) || workout.id, workout]));
  for (const progressaWorkout of linkedProgressa || []) {
    if (!progressaWorkout) continue;
    const key = progressaIdOf(progressaWorkout);
    const match = findIdentifierMatch(healthWorkouts, progressaWorkout) || findTimeOverlapMatch(healthWorkouts, progressaWorkout);
    if (match) {
      healthWorkouts[match.index] = mergeProgressaIntoHealthWorkout(match.workout, progressaWorkout);
      standalone.delete(key);
    } else if (key) {
      standalone.set(key, { ...standalone.get(key), ...progressaWorkout, source: 'progressa' });
    }
  }
  return [...healthWorkouts, ...standalone.values()]
    .sort((a, b) => String(b.startTime).localeCompare(String(a.startTime)));
}

/**
 * For reading: a standalone Progressa row that is the same session as a Health workout (the
 * duplicate grouping of get_workouts: both strength with starts within 3 minutes, or an untyped
 * Health workout with the same span) is shown on that Health workout instead of next to it, so
 * load, minutes and energy count once. When the Health workout already carries a log, the row
 * is left out. A Progressa row with no such Health workout stays its own workout. Nothing is
 * stored differently: the next fetch may still match the log properly.
 */
export function foldStandaloneProgressa(workouts = []) {
  const hidden = new Set();
  const carried = new Map();
  for (const { members } of groupDuplicateWorkouts(workouts)) {
    const logs = members.filter((workout) => workout.source === 'progressa');
    const health = members.filter((workout) => workout.source !== 'progressa');
    if (!logs.length || !health.length) continue;
    for (const log of logs) hidden.add(log);
    const target = health.find((workout) => !workout.progressaDetails);
    if (!target || health.some((workout) => workout.progressaDetails)) continue;
    const log = [...logs].sort((a, b) => Number(b.progressaDetails?.totalSets || 0) - Number(a.progressaDetails?.totalSets || 0))[0];
    carried.set(target, mergeProgressaIntoHealthWorkout(target, log));
  }
  if (!hidden.size) return workouts;
  return workouts.filter((workout) => !hidden.has(workout)).map((workout) => carried.get(workout) || workout);
}

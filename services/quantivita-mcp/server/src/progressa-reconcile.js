// Phase 8 of the Quantivita/Progressa shared-DB merge (see docs/progressa-integration.md
// §5). Extracted from server.js for the same reason progressa-normalize.js was in Phase 5:
// a standalone, unit-testable module server.js imports, rather than an untested private
// function. Extends the existing reconciliation rather than replacing it — the time-overlap
// heuristic below is unchanged from server.js's original attachProgressaToHealthWorkouts,
// except it now runs only when no identifier match exists, and no longer silently picks a
// tied "closest" candidate.

const TIME_MATCH_WINDOW_MS = 5_000;
const TIE_MARGIN_MS = 1_000;

// Quantivita's own HealthKit-sourced workouts use the HKWorkout UUID as their `id` (see
// HealthKitService.swift), so that's what a Progressa workout's `apple_health_workout_id`
// (§2.7's new column on the shared `workouts` table) is matched against. A Strava activity
// id, when present, travels in `externalWorkoutId` instead (strava-sync.js's convention).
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

// Attaches each linked Progressa workout onto the Quantivita Health workout it belongs to.
// Identifier match is tried first; the time-overlap heuristic is the fallback. A Progressa
// workout matching neither, or matching ambiguously, is left out of the merged list —
// exactly today's "no match" behavior — rather than force-attached to a guess (flagging for
// manual reconciliation, per §5, rather than inventing a new merge UI for this case).
export function attachProgressaToHealthWorkouts(current = [], linkedProgressa = []) {
  const healthWorkouts = current
    .filter((workout) => workout?.source !== 'progressa')
    .map((workout) => ({ ...workout }));
  for (const progressaWorkout of linkedProgressa) {
    const match = findIdentifierMatch(healthWorkouts, progressaWorkout) || findTimeOverlapMatch(healthWorkouts, progressaWorkout);
    if (!match) continue;
    healthWorkouts[match.index] = mergeProgressaIntoHealthWorkout(match.workout, progressaWorkout);
  }
  return healthWorkouts.sort((a, b) => String(b.startTime).localeCompare(String(a.startTime)));
}

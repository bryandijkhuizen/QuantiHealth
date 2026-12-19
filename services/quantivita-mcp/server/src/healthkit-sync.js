// Near real-time Apple Health sync: the app's HealthKit observer posts only what changed
// (new/updated workouts and deleted ids) the moment HealthKit reports it. The raw Health
// workout is stored first; Strava/Progressa enrichment runs afterwards and duplicates are
// still collapsed at read time by groupDuplicateWorkouts, exactly like a full ingest.
import { groupDuplicateWorkouts } from './week-progress.js';

const STRAVA_BUNDLE = 'com.strava.stravaride';
const STRENGTH_TYPES = new Set([5, 6]);
// How long a source counts as "still coming" before the status says it won't.
export const ENRICHMENT_PENDING_MS = 24 * 3_600_000;
const MAX_TOMBSTONES = 2000;
const STRAVA_RUN_MAX_ATTEMPTS = 6;

/** Ids HealthKit reported as deleted; a later full ingest must not bring them back. */
export function tombstonedIds(data) {
  return new Set((Array.isArray(data?.deletedWorkoutIds) ? data.deletedWorkoutIds : []).map((entry) => entry?.id).filter(Boolean));
}

export function withoutTombstoned(workouts, data) {
  const deleted = tombstonedIds(data);
  return deleted.size ? (workouts || []).filter((workout) => !deleted.has(workout?.id)) : (workouts || []);
}

/**
 * Applies one batch of HealthKit changes to the stored user data.
 * `mergeById` is the server's own merge so normalisation stays identical to /ingest.
 */
export function applyHealthKitChanges(current, change, { mergeById, now = new Date() }) {
  const receivedAt = now.toISOString();
  const deletedIds = [...new Set((Array.isArray(change?.deletedIds) ? change.deletedIds : []).map(String).filter(Boolean))];
  const deleted = new Set(deletedIds);
  const upserts = (Array.isArray(change?.upserts) ? change.upserts : [])
    .filter((workout) => workout && typeof workout === 'object' && workout.id && !deleted.has(String(workout.id)))
    .map((workout) => ({ ...workout, healthReceivedAt: receivedAt }));
  const tombstones = [
    ...(Array.isArray(current?.deletedWorkoutIds) ? current.deletedWorkoutIds : []).filter((entry) => !deleted.has(entry?.id)),
    ...deletedIds.map((id) => ({ id, deletedAt: receivedAt })),
  ].slice(-MAX_TOMBSTONES);
  const kept = (current?.workouts || []).filter((workout) => !deleted.has(String(workout?.id)));
  const next = {
    ...current,
    updatedAt: receivedAt,
    lastHealthSyncAt: receivedAt,
    workouts: withoutTombstoned(mergeById(kept, upserts), { deletedWorkoutIds: tombstones }),
    deletedWorkoutIds: tombstones,
  };
  return {
    next,
    upserted: upserts.map((workout) => workout.id),
    deleted: deletedIds.filter((id) => (current?.workouts || []).some((workout) => String(workout?.id) === id)),
  };
}

function isStravaCopy(workout, links) {
  return workout?.sourceBundleIdentifier === STRAVA_BUNDLE || workout?.source === 'strava'
    || Boolean(workout?.stravaEnrichment) || links?.[workout?.id]?.status === 'matched';
}

function isProgressaCopy(workout) {
  return workout?.source === 'progressa' || Boolean(workout?.progressaDetails) || Boolean(workout?.progressaLink);
}

/**
 * Per-workout "Health ✓ · Strava ⏳ · Progressa ⏳" status. Every Health-recorded workout
 * in the window gets an entry; Strava/Progressa state comes from the whole duplicate group,
 * so a later Strava or Progressa copy of the same session marks it linked instead of
 * showing up as a second workout.
 * Values: 'linked' | 'pending' | 'none' | null (source not connected / not applicable).
 */
export function workoutSyncStatus(workouts, {
  links = {}, stravaConnected = false, progressaConnected = false, now = Date.now(), days = 14,
} = {}) {
  const since = now - days * 86_400_000;
  const groups = groupDuplicateWorkouts((workouts || []).filter((workout) => Date.parse(workout?.startTime) >= since));
  const items = [];
  for (const { type, members } of groups) {
    const stravaLinked = members.some((workout) => isStravaCopy(workout, links));
    const progressaLinked = members.some(isProgressaCopy);
    for (const workout of members) {
      if (workout.source === 'progressa' || workout.sourceBundleIdentifier === STRAVA_BUNDLE) continue;
      const age = now - Date.parse(workout.startTime);
      const fresh = age < ENRICHMENT_PENDING_MS;
      const link = links?.[workout.id];
      const stravaGaveUp = link?.status === 'unmatched' && Number(link.attempts || 0) >= STRAVA_RUN_MAX_ATTEMPTS;
      items.push({
        id: workout.id,
        health: 'synced',
        healthReceivedAt: workout.healthReceivedAt ?? null,
        strava: stravaLinked ? 'linked' : !stravaConnected ? null : (fresh && !stravaGaveUp ? 'pending' : 'none'),
        progressa: progressaLinked ? 'linked'
          : !progressaConnected || !STRENGTH_TYPES.has(Number(type)) ? null
            : (fresh ? 'pending' : 'none'),
      });
    }
  }
  return items;
}

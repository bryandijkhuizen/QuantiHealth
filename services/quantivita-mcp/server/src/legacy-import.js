// Copies one Quantivita account's legacy JSON files into the Postgres store, additively:
// values already in Postgres win (another device's account may have filled this user
// first), and nothing on disk is written or removed. Used by the server on first access
// of a bound account and by scripts/migrate-to-postgres.js; both then mark the account
// migrated in accounts.json.
import { readFile } from 'node:fs/promises';
import path from 'node:path';
import { readEnrichmentCache } from './strava-enrichment.js';
import { mergeByDate, mergeById } from './workout-docs.js';
import { dayTotals } from './nutrition.js';
import { addLegacyLibrary } from './training-plans.js';

export function legacyFileKey(accountId) {
  return String(accountId).replace(/[^a-zA-Z0-9_-]/g, '_');
}

export async function readJsonFile(file, fallback) {
  try { return JSON.parse(await readFile(file, 'utf8')); }
  catch (error) { if (error.code === 'ENOENT') return fallback; throw error; }
}

/** All legacy JSON of one account, in the shapes the store reads and writes. */
export async function readLegacyAccount(dataDir, accountId) {
  const key = legacyFileKey(accountId);
  const file = (suffix) => path.join(dataDir, `${key}${suffix}`);
  return {
    data: await readJsonFile(file('.json'), null),
    merges: await readJsonFile(file('.merges.json'), []),
    settings: await readJsonFile(file('.settings.json'), null),
    plans: await readJsonFile(file('.plans.json'), null),
    nutrition: await readJsonFile(file('.nutrition.json'), null),
    enrichment: await readEnrichmentCache(dataDir, key),
  };
}

export async function importLegacyJson({ dataDir, accountId, userId, store }) {
  const legacy = await readLegacyAccount(dataDir, accountId);
  const { data, merges, settings, plans, nutrition, enrichment } = legacy;
  if (data) {
    const current = await store.readUserData(userId, accountId);
    const tombstones = new Map([...(data.deletedWorkoutIds || []), ...(current.deletedWorkoutIds || [])]
      .filter((entry) => entry?.id).map((entry) => [entry.id, entry]));
    const syncTimes = [current.lastHealthSyncAt, data.lastHealthSyncAt].filter(Boolean).sort();
    await store.writeUserData(userId, accountId, {
      ...current,
      profile: { ...(data.profile || {}), ...(current.profile || {}) },
      integrations: { ...(data.integrations || {}), ...(current.integrations || {}) },
      daily: mergeByDate(data.daily || [], current.daily || []),
      workouts: mergeById(data.workouts || [], current.workouts || []),
      ...(tombstones.size ? { deletedWorkoutIds: [...tombstones.values()] } : {}),
      ...(syncTimes.length ? { lastHealthSyncAt: syncTimes.at(-1) } : {}),
    });
  }
  if (merges.length) {
    const current = await store.readMerges(userId, accountId);
    const known = new Set(current.map((merge) => merge.id));
    await store.writeMerges(userId, [...current, ...merges.filter((merge) => !known.has(merge.id))]);
  }
  if (settings) await store.writeUserSettings(userId, { ...settings, ...(await store.readUserSettings(userId)) });
  if (plans) {
    // The user may already have plans of their own from Progressa: both stay.
    const current = await store.readPlanLibrary(userId);
    await store.writePlanLibrary(userId, current ? addLegacyLibrary(current, plans) : plans);
  }
  // Vitaplate: only into an account that has no nutrition in Postgres yet.
  if (nutrition && !(await store.readNutritionDoc(userId)) && !(await store.readFoodDays(userId)).length) {
    if (nutrition.doc) await store.writeNutritionDoc(userId, nutrition.doc);
    await store.writeFoodDays(userId, Object.entries(nutrition.days || {}).map(([date, day]) => ({
      date, entries: day.entries || [], totals: dayTotals(day.entries || []),
    })));
  }
  if (Object.keys(enrichment.links).length || Object.keys(enrichment.activities).length || enrichment.athlete) {
    const current = await store.readEnrichmentCache(userId);
    await store.writeEnrichmentCache(userId, {
      links: { ...enrichment.links, ...current.links },
      activities: { ...enrichment.activities, ...current.activities },
      athlete: current.athlete ?? enrichment.athlete,
    });
  }
  await store.markMigrated(accountId, userId);
  return legacy;
}

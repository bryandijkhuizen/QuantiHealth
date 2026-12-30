// Training statistics and weekly goals for the Progressa app. Every number comes from the code the
// Quantivita routes already use (week-progress.js, progress_index, readSharedWorkouts, the Strava
// enrichment); this file only decides whose data it is: the verified Progressa user's own.
import { attachProgressaToHealthWorkouts, foldStandaloneProgressa } from './progressa-reconcile.js';
import { readSharedProgressIndex, readSharedWorkouts } from './shared-db.js';
import { DEFAULT_GOALS, plannedByDate, weekProgress } from './week-progress.js';

const LOG_PAGE = 200;
/** Matching asks Strava once per workout and fetches each new activity, so a request stays small. */
const MAX_STRAVA_MATCHES = 10;
const STRAVA_PROFILE_WAIT_MS = 4000;
const RUN = 1;
const RIDE = 3;

/** All strength logs since `from`: readSharedWorkouts gives at most 200 per call, newest first. */
async function allLogsSince(userId, from) {
  const logs = new Map();
  let to;
  for (;;) {
    const page = (await readSharedWorkouts(userId, { from, to, limit: LOG_PAGE, linkedOnly: false })) || [];
    const known = logs.size;
    for (const log of page) logs.set(log.id, log);
    if (page.length < LOG_PAGE || logs.size === known) return [...logs.values()];
    to = page.map((log) => log.startTime).reduce((oldest, time) => (Date.parse(time) < Date.parse(oldest) ? time : oldest));
  }
}

/** The part of a Strava enrichment the power curve and efficiency use. */
function powerOf(link, activities) {
  if (link?.status !== 'matched') return { status: link?.status || 'unmatched' };
  const activity = activities[link.stravaActivityId];
  if (!activity) return null;
  return {
    status: 'matched',
    bestPowerWatts: activity.computed?.bestPowerWatts || null,
    normalizedPowerWatts: activity.computed?.normalizedPowerWatts ?? null,
    averageHeartRate: activity.detail?.averageHeartrate ?? null,
  };
}

function powerByWorkout(cache, ids = Object.keys(cache.links)) {
  // A matched activity without details yet is left out: the app then asks for it.
  return Object.fromEntries(ids.map((id) => [id, powerOf(cache.links[id], cache.activities)]).filter(([, power]) => power));
}

/** A run or ride combined on the server, without samples, route or sources. */
function mergedActivity(workout) {
  return {
    id: workout.id, title: workout.title, startTime: workout.startTime, typeCode: workout.typeCode,
    durationMinutes: workout.durationMinutes, distanceMeters: workout.distanceMeters, averageHeartRate: workout.averageHeartRate,
    avgPowerWatts: workout.avgPowerWatts ?? null, normalizedPowerWatts: workout.normalizedPowerWatts ?? null,
    kilometerSplits: workout.telemetry?.kilometerSplits || [],
  };
}

const connectedToStrava = (account) => Boolean(account.strava?.refreshToken || account.strava?.accessToken);

function dateFrom(value) {
  if (value == null || value === '') return undefined;
  const time = Date.parse(String(value));
  if (!Number.isFinite(time)) throw Object.assign(new Error('Invalid date'), { status: 400 });
  return new Date(time).toISOString();
}

export function registerProgressaAnalysisRoutes(app, deps) {
  const {
    progressaSession, readUserData, mergeState, readEnrichment, stravaAthlete, matchStravaWorkouts,
    validStravaAccessToken, fetchStravaDetailsOnce, goalsFromQuery, normalizeLibrary, emptyLibrary, onFailure = () => {},
  } = deps;
  const sendError = (response, error) => {
    const chosen = Number.isInteger(error?.status) && error.status >= 400 && error.status < 500;
    if (!chosen) onFailure(error);
    response.status(error?.status || 502).json({
      error: chosen ? error.message : 'Your training data could not be read. Try again later.',
      ...(error?.code && chosen ? { code: error.code } : {}),
    });
  };
  const forUser = progressaSession({
    unavailable: { error: 'Training statistics are not available on this server', code: 'analysis_disabled' }, onError: sendError,
  });

  // Strength progress: the same rows as /api/users/:accountId/training/workouts, without its cap of 200,
  // because Progressa Pro shows the whole history.
  app.get('/api/progressa/strength-history', forUser(async ({ user, request }) => ({
    workouts: await allLogsSince(user.id, dateFrom(request.query.from)),
  })));

  app.get('/api/progressa/progress-index', forUser(({ user, request }) => (
    readSharedProgressIndex(user.id, { from: request.query.from, to: request.query.to }))));

  // Weekly goals. The stored workouts only have a strength log once Quantivita has fetched it, so
  // the logs are read fresh; someone without a Quantivita account has only these.
  app.get('/api/progressa/training-progress', forUser(async ({ user, accounts, request, database }) => {
    const goals = goalsFromQuery(request.query);
    const from = new Date(Date.parse(`${goals.trackingStart || DEFAULT_GOALS.trackingStart}T00:00:00Z`) - 8 * 86_400_000).toISOString();
    const [data, library, logs] = await Promise.all([
      accounts.length ? readUserData(accounts[0].accountId) : { workouts: [] },
      database.readPlanLibrary(user.id),
      allLogsSince(user.id, from),
    ]);
    const workouts = foldStandaloneProgressa(attachProgressaToHealthWorkouts(data.workouts || [], logs));
    return weekProgress(workouts, { plannedByDate: plannedByDate(library ? normalizeLibrary(library) : emptyLibrary()), goals });
  }));

  // Performance: what the phone cannot read from Apple Health. Power bests and FTP come from
  // Strava; combined workouts from Quantivita's merges.
  app.get('/api/progressa/performance', forUser(async ({ accounts }) => {
    if (!accounts.length) return { stravaConnected: false, ftpWatts: null, power: {}, merged: [], hiddenWorkoutIds: [] };
    const strava = accounts.find(connectedToStrava);
    const accountId = (strava || accounts[0]).accountId;
    const [cache, merges, athlete] = await Promise.all([
      readEnrichment(accountId),
      mergeState(accountId),
      // Strava being slow or down must not keep the rest from showing.
      strava && Promise.race([
        stravaAthlete(accountId).catch(() => null),
        new Promise((resolve) => { setTimeout(resolve, STRAVA_PROFILE_WAIT_MS, null).unref(); }),
      ]),
    ]);
    return {
      stravaConnected: Boolean(strava),
      ftpWatts: athlete?.ftp ?? cache.athlete?.ftp ?? null,
      power: powerByWorkout(cache),
      merged: merges.workouts.filter((workout) => [RUN, RIDE].includes(Number(workout.typeCode))).map(mergedActivity),
      hiddenWorkoutIds: merges.hiddenWorkoutIds,
    };
  }));

  // Apple Health workouts written by Strava that were never matched, at most ten at a time.
  app.post('/api/progressa/performance/strava', forUser(async ({ accounts, request }) => {
    const strava = accounts.find(connectedToStrava);
    const accessToken = strava && await validStravaAccessToken(strava.accountId);
    if (!accessToken) throw Object.assign(new Error('Strava is not connected'), { status: 409, code: 'strava_not_connected' });
    const items = Array.isArray(request.body?.workouts) ? request.body.workouts : [];
    if (items.length > MAX_STRAVA_MATCHES) throw Object.assign(new Error(`At most ${MAX_STRAVA_MATCHES} workouts per request`), { status: 400 });
    const { results } = await matchStravaWorkouts(strava.accountId, accessToken, items);
    const known = (await readEnrichment(strava.accountId)).activities;
    for (const { status, stravaActivityId } of results) {
      if (status !== 'matched' || known[stravaActivityId]) continue;
      // One activity that fails is asked for again next time.
      await fetchStravaDetailsOnce(strava.accountId, accessToken, stravaActivityId).catch(() => {});
    }
    const ids = results.filter((result) => result.status !== 'error').map((result) => result.healthKitId);
    return { power: powerByWorkout(await readEnrichment(strava.accountId), ids) };
  }));
}

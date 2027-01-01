import express from 'express';
import { bodyMeasurements, BODY_MEASUREMENT_TYPES } from './body-measurements.js';
import { canonicalWorkouts, previewMerge, createMerge } from './workout-merges.js';
import {
  PlanError, emptyLibrary, normalizeLibrary, displayClientName, exerciseLibrary, planSummary, planDetail,
  requirePlan, createPlanInLibrary, updatePlanInLibrary, deletePlanInLibrary, mergeAppLibrary, mergeProgressaChanges, acceptProposal, dismissProposal,
  undoProposal, libraryForApp, CHANGE_OPS, buildPlanFromInput, planWeekOverview, unmappedExercises, eventsSince,
  WEEKDAYS, NOT_STRENGTH,
} from './training-plans.js';
import { weekProgress, plannedByDate, groupDuplicateWorkouts, isUntypedWorkout, isEmptyProgressaLog, DEFAULT_MIN_WORKOUT_MINUTES } from './week-progress.js';
import { ACCOUNT_TIME_ZONE, localDateOf } from './local-date.js';
import { estimateMaxHeartRate, normalizeHeartRateSettings, resolveHeartRateSettings, timeInZones } from './heart-rate-zones.js';
import { metricHistory, METRIC_HISTORY_METRICS, METRIC_HISTORY_AGGREGATES } from './metric-history.js';
import { sportMetricFields } from './sport-metrics.js';
import {
  analyzedSplits, runWalkSegments, walkSpeedThresholdMps, stopSpeedThresholdMps,
  DEFAULT_MIN_SEGMENT_SECONDS, DEFAULT_MIN_START_SEGMENT_SECONDS,
} from './run-analysis.js';
import { normalizeProgressaWorkouts } from './progressa-normalize.js';
import {
  backfillOnLink, isSharedDbConfigured, isProgressaLinked, writeIntegrationTokens, deleteIntegrationTokens,
  readSharedWorkouts, createProgressaWorkout, finishProgressaWorkout, deleteProgressaWorkout, searchProgressaExercises,
  createProgressaCustomExercise, addProgressaExercise, addProgressaSet, updateProgressaSet, deleteProgressaSet,
  updateProgressaWorkout, deleteProgressaExerciseBlock, reorderProgressaExerciseBlocks, replaceProgressaExercise,
  readProgressaWorkoutDetail, readSharedProgressIndex, readSharedMeasurements, linkProgressaWorkoutHealth, unlinkProgressaWorkoutHealth,
  getSharedDbClient,
} from './shared-db.js';
import { attachProgressaToHealthWorkouts, foldStandaloneProgressa } from './progressa-reconcile.js';
import { muscleGroupFor, secondaryMusclesFor, setsByMuscleGroup } from './muscle-groups.js';
import {
  readEnrichmentCache, writeEnrichmentCache, enrichmentCacheFile, findBestMatch, needsDeviceNameRefresh, findRunMatch, fetchAndBuildEnrichment,
  StravaRateLimiter, fetchStravaJson,
} from './strava-enrichment.js';
import crypto from 'node:crypto';
import cookieParser from 'cookie-parser';
import { createRemoteJWKSet, jwtVerify } from 'jose';
import { McpServer } from '@modelcontextprotocol/sdk/server/mcp.js';
import { StreamableHTTPServerTransport } from '@modelcontextprotocol/sdk/server/streamableHttp.js';
import { z } from 'zod';
import { mkdir, readFile, writeFile, rm, rename } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { createObservability, userHash } from './observability.js';
import { openapiDocument, swaggerHtml } from './openapi.js';
import { applyHealthKitChanges, withoutTombstoned, workoutSyncStatus } from './healthkit-sync.js';
import {
  accountIdForAppleSubject, bindingProblem, mergeProblem, verifySupabaseUser,
  bindAccountWithClient, userIsEmptyWithClient, mergeAppleUserWithClient, hasOnlyAppleIdentities,
} from './identity.js';
import { registerProgressaPlanRoutes } from './progressa-plans.js';
import { createProgressaSession } from './progressa-session.js';
import { registerProgressaAnalysisRoutes } from './progressa-analysis.js';
import { registerProgressaStravaRoutes } from './progressa-strava.js';
import { registerProgressaAccountRoutes } from './progressa-account.js';
import { apnsConfig, createApnsSender } from './apns.js';
import { startProgressaCleanup } from './progressa-cleanup.js';
import { startPushDelivery } from './progressa-push.js';
import { registerProgressaInviteRoute } from './progressa-invite.js';
import { createAppleVerifier } from './apple-signed-data.js';
import { registerProgressaSubscriptionRoutes } from './progressa-subscription.js';
import { createPostgresStore } from './postgres-store.js';
import {
  NutritionError, emptyNutrition, normalizeNutrition, nutritionForApp, setCurrentPlan, validateDays,
  acceptProposal as acceptNutritionProposal, dismissProposal as dismissNutritionProposal, dateRange,
  validatePlan as validateNutritionPlan, planPreview as nutritionPlanPreview, proposePlan as proposeNutritionPlan,
  openProposal as openNutritionProposal, dayTotals, maximumFor, KCAL_BOUNDS,
} from './nutrition.js';
import { importLegacyJson as importLegacyAccount } from './legacy-import.js';
import { registerVitaAppRoutes, vitaDirs, appForToken, appTokenMayAccess, parseAppBundles } from './vita-apps.js';
import { workoutDisplayTitle, normalizeWorkoutLog, mergeByDate, mergeById } from './workout-docs.js';
import {
  MAC_APP, macTokenMayAccess, registerMacRoutes, workoutDetail, dashboardWorkouts, dashboardDays, dashboardPlan, dashboardSources, dashboardNutrition,
  withSkating, readSkateSessions,
} from './mac-dashboard.js';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const app = express();
// Express 4 does not catch a rejected async handler: without this an error in one (such as an
// unreadable account file) is an unhandled rejection that stops the process.
for (const method of ['use', 'get', 'post', 'put', 'patch', 'delete']) {
  const register = app[method].bind(app);
  app[method] = (...args) => register(...args.map((arg) => (typeof arg === 'function' && arg.length < 4 && !arg.handle
    ? (request, response, next) => { Promise.resolve(arg(request, response, next)).catch(next); }
    : arg)));
}
const port = Number(process.env.PORT || 8080);
const dataDir = process.env.QUANTIVITA_DATA_DIR || path.join(__dirname, '..', 'data');
const appleClientId = process.env.APPLE_WEB_CLIENT_ID || '';
const publicBaseUrl = process.env.QUANTIVITA_PUBLIC_BASE_URL || `http://localhost:${port}`;
const sessionSecret = process.env.QUANTIVITA_SESSION_SECRET || 'dev-change-me';
if (process.env.NODE_ENV === 'production' && sessionSecret === 'dev-change-me') {
  throw new Error('QUANTIVITA_SESSION_SECRET must be configured in production');
}
// Hard link, phase D (docs/progressa-integration.md §10.9): where per-account data lives.
// 'json' (default) keeps today's files. 'postgres' stores accounts that are bound to a shared
// user (phase C) in the shared database; unbound accounts keep using their files.
const storageMode = (process.env.QUANTIVITA_STORAGE || 'json').toLowerCase();
if (!['json', 'postgres'].includes(storageMode)) {
  throw new Error(`QUANTIVITA_STORAGE must be "json" or "postgres", not "${storageMode}"`);
}
const progressaApiBaseUrl = process.env.PROGRESSA_API_BASE_URL || '';
const stravaClientId = process.env.STRAVA_CLIENT_ID || '';
const stravaClientSecret = process.env.STRAVA_CLIENT_SECRET || '';
const stravaRedirectUri = process.env.STRAVA_REDIRECT_URI || 'quantivita://quantivita.app/strava-auth';
const stravaApiBaseUrl = process.env.STRAVA_API_BASE_URL || 'https://www.strava.com';
const stravaRateLimiter = new StravaRateLimiter();
const ATHLETE_CACHE_TTL_MS = 6 * 60 * 60 * 1000;
// Scopes the session cookie beyond its default host-only (e.g. api.quantivita.bryandijkh.com)
// so a login on one Quantivita subdomain is recognized on another, such as the web dashboard.
// Unset by default: existing single-host deployments keep today's host-only cookie behavior.
const sessionCookieDomain = process.env.QUANTIVITA_SESSION_COOKIE_DOMAIN || '';
// Web origins the Apple sign-in flow is allowed to send the browser back to after login,
// beyond the default same-host redirect. Comma-separated full origins, e.g.
// "https://quantivita.bryandijkh.com". Prevents open-redirect via an arbitrary return_to.
const webReturnOrigins = (process.env.QUANTIVITA_WEB_ORIGINS || '')
  .split(',')
  .map((origin) => origin.trim())
  .filter(Boolean);
const mcpSessions = new Map();
const mcpSdkTransports = new Map();
const oauthClients = new Map();
const oauthCodes = new Map();
const MCP_HISTORY_DAYS = 365;
const appleJwks = createRemoteJWKSet(new URL(process.env.APPLE_JWKS_URL || 'https://appleid.apple.com/auth/keys'));
// The Vita apps that may sign in with Apple's identity token, each with its bundle id.
const vitaApps = parseAppBundles(process.env.VITA_APP_BUNDLE_IDS
  || 'vitaskate=com.bryandijkh.vitaskate,vitaplate=com.bryandijkh.vitaplate');
// Quantivita for Mac signs in like a Vita app; its token can only read (src/mac-dashboard.js).
vitaApps[MAC_APP] = process.env.QUANTIVITA_MAC_BUNDLE_ID || 'com.bryandijkh.quantivita.mac';
const appleStates = new Set();
const appleReturnTo = new Map();
const observability = createObservability({
  app: 'quantivita',
  service: 'api',
  environment: process.env.NODE_ENV || 'production',
});

app.use(express.json({ limit: '2mb' }));
app.use(express.urlencoded({ extended: false }));
app.use(cookieParser());
app.use(observability.requestMiddleware);
app.use(express.static(path.join(__dirname, '..', 'public')));

app.get('/openapi.json', (_request, response) => response.json(openapiDocument(publicBaseUrl)));
app.get('/docs', (_request, response) => response.type('html').send(swaggerHtml()));

app.get('/healthz', (_request, response) => {
  response.json({ ok: true, service: 'quantivita-server' });
});
app.get('/metrics', observability.metricsHandler);

app.all('/progressa/*', proxyProgressaRequest);
app.post('/mcp', handleMcpSdk);
app.get('/mcp', handleMcpSdk);
app.delete('/mcp', handleMcpSdk);
app.post('/mcp-v2', handleMcpSdk);
app.get('/mcp-v2', handleMcpSdk);
app.delete('/mcp-v2', handleMcpSdk);
app.get('/sse', handleMcpSse);
app.post('/mcp/message', handleMcpSseMessage);
app.get('/.well-known/oauth-authorization-server', oauthAuthorizationServerMetadata);
app.get('/.well-known/oauth-protected-resource', oauthProtectedResourceMetadata);
app.get('/.well-known/oauth-protected-resource/mcp', oauthProtectedResourceMetadata);
app.get('/.well-known/oauth-protected-resource/mcp-v2', oauthProtectedResourceMetadata);
app.post('/oauth/register', oauthRegisterClient);
app.get('/oauth/authorize', oauthAuthorizePage);
app.post('/oauth/authorize', oauthAuthorizeSubmit);
app.post('/oauth/token', oauthToken);

app.get('/api/auth/config', (_request, response) => {
  response.json({ appleEnabled: Boolean(appleClientId) });
});

app.get('/auth/apple/start', (request, response) => {
  if (!appleClientId) {
    response.redirect(`/login.html?error=${encodeURIComponent('Apple web login is not configured on the homeserver.')}`);
    return;
  }

  const state = crypto.randomBytes(16).toString('hex');
  response.cookie('qv_apple_state', state, sessionCookieOptions(10 * 60 * 1000));
  appleStates.add(state);
  setTimeout(() => appleStates.delete(state), 10 * 60 * 1000).unref();

  // Apple's callback is a cross-site POST, so SameSite=Lax cookies set here never come
  // back with it (same reason qv_apple_state above is also checked against appleStates).
  // Track return_to server-side, keyed by state, instead of relying on a cookie for it.
  const returnTo = safeWebReturnOrigin(request.query?.return_to);
  if (returnTo) {
    appleReturnTo.set(state, returnTo);
    setTimeout(() => appleReturnTo.delete(state), 10 * 60 * 1000).unref();
  }

  const url = new URL('https://appleid.apple.com/auth/authorize');
  url.searchParams.set('client_id', appleClientId);
  url.searchParams.set('redirect_uri', `${publicBaseUrl}/auth/apple/callback`);
  url.searchParams.set('response_type', 'code id_token');
  url.searchParams.set('response_mode', 'form_post');
  url.searchParams.set('scope', 'email');
  url.searchParams.set('state', state);
  response.redirect(url.toString());
});

app.post('/auth/apple/callback', async (request, response) => {
  try {
    const state = request.body?.state || '';
    const cookieState = request.cookies?.qv_apple_state;
    const stateIsValid = Boolean(state) && (state === cookieState || appleStates.has(state));
    appleStates.delete(state);
    if (!stateIsValid) {
      response.redirect(`/?error=${encodeURIComponent('Apple login state check failed. Please try again.')}`);
      return;
    }

    const idToken = request.body?.id_token;
    const { payload } = await jwtVerify(idToken, appleJwks, {
      issuer: 'https://appleid.apple.com',
      audience: appleClientId,
    });
    const accountId = accountIdForAppleSubject(payload.sub);
    const accounts = await readAccounts();
    if (!accounts[safeAccountId(accountId)]) {
      response.redirect(`/?error=${encodeURIComponent('No synced Quantivita data found for this Apple ID yet. Open the iPhone app and sync Quantivita API first.')}`);
      return;
    }

    clearSessionCookie(response, 'qv_apple_state');
    response.cookie('qv_session', signSession(accountId), sessionCookieOptions(30 * 24 * 60 * 60 * 1000));
    const returnTo = appleReturnTo.get(state) || '';
    appleReturnTo.delete(state);
    if (returnTo) {
      response.redirect(returnTo);
      return;
    }
    const afterLogin = String(request.cookies?.qv_after_login || '');
    clearSessionCookie(response, 'qv_after_login');
    response.redirect(safeAfterLoginPath(afterLogin) || '/');
  } catch (error) {
    response.redirect(`/?error=${encodeURIComponent(`Apple login failed: ${error.message}`)}`);
  }
});

app.get('/api/me/session', (request, response) => {
  const accountId = accountIdFromSession(request);
  response.json({ signedIn: Boolean(accountId), accountId });
});

app.get('/api/me/health', async (request, response) => {
  const accountId = accountIdFromSession(request);
  if (!accountId) {
    response.status(401).json({ error: 'Unauthorized' });
    return;
  }
  response.json(withCalibratedStrain(await readUserData(accountId)));
});

app.get('/api/me/progressa/workouts', async (request, response) => {
  const accountId = accountIdFromSession(request);
  if (!accountId) {
    response.status(401).json({ error: 'Unauthorized' });
    return;
  }
  await sendProgressaWorkouts(accountId, request, response);
});

app.get('/api/me/export.csv', async (request, response) => {
  const accountId = accountIdFromSession(request);
  if (!accountId) {
    response.status(401).json({ error: 'Unauthorized' });
    return;
  }
  const data = withCalibratedStrain(await readUserData(accountId));
  response.type('text/csv').send(csvFor(data));
});

app.get('/api/me/overview', async (request, response) => {
  const accountId = accountIdFromSession(request);
  if (!accountId) {
    response.status(401).json({ error: 'Unauthorized' });
    return;
  }
  response.json(overviewFor(withCalibratedStrain(await readUserData(accountId))));
});

app.post('/api/logout', (_request, response) => {
  clearSessionCookie(response, 'qv_session');
  response.json({ ok: true });
});

app.post('/api/accounts/register', async (request, response) => {
  const { accountId, syncToken, appleLinked } = request.body || {};
  if (!accountId || !syncToken) {
    response.status(400).json({ error: 'accountId and syncToken are required' });
    return;
  }

  const accounts = await readAccounts();
  const existing = accounts[safeAccountId(accountId)];
  const tokenHash = hashToken(syncToken);
  // An account that Vitaskate created has no sync token yet; Quantivita may then add its own.
  if (existing?.tokenHash && existing.tokenHash !== tokenHash) {
    response.status(409).json({ error: 'Account is already registered with a different sync token' });
    return;
  }
  accounts[safeAccountId(accountId)] = {
    ...(existing || {}),
    accountId,
    tokenHash,
    appleLinked: Boolean(appleLinked),
    updatedAt: new Date().toISOString(),
  };
  await writeAccounts(accounts);
  response.status(202).json({ ok: true, accountId, appleLinked: Boolean(appleLinked) });
});

app.post('/api/accounts/login', async (request, response) => {
  const { accountId, syncToken } = request.body || {};
  if (!(await isAuthorized(accountId, syncToken))) {
    response.status(401).json({ error: 'Invalid account id or sync token' });
    return;
  }
  response.cookie('qv_session', signSession(accountId), sessionCookieOptions(30 * 24 * 60 * 60 * 1000));
  response.json({ ok: true, accountId });
});

// Hard link, phase C (docs/progressa-integration.md §10.8). The app asks the server whether
// the shared Supabase sign-in is on, so it stays off until this service is configured.
const supabaseAnonKey = process.env.SUPABASE_ANON_KEY || '';
function identityClient() {
  return supabaseAnonKey ? getSharedDbClient() : null;
}

app.get('/api/auth/shared-signin', (_request, response) => {
  const enabled = Boolean(identityClient());
  // SUPABASE_PUBLIC_URL: the address the app can reach, when the server itself talks to
  // Supabase over an internal one (staging: http://kong:8000).
  const supabaseUrl = process.env.SUPABASE_PUBLIC_URL || process.env.NEXT_PUBLIC_SUPABASE_URL || process.env.SUPABASE_URL;
  response.json(enabled
    ? { enabled, supabaseUrl, supabaseAnonKey }
    : { enabled });
});

// Vitaplate (the food app) signs in through the shared Vita login (src/vita-apps.js); its token
// only opens /api/users/:accountId/vitaplate/* and the shared profile. What follows is its storage.
async function readNutritionFile(accountId) {
  try {
    const stored = JSON.parse(await readFile(path.join(dataDir, `${safeAccountId(accountId)}.nutrition.json`), 'utf8'));
    return { doc: stored.doc || null, days: stored.days || {} };
  } catch (error) { if (error.code === 'ENOENT') return { doc: null, days: {} }; throw error; }
}
async function writeNutritionFile(accountId, stored) {
  await mkdir(dataDir, { recursive: true });
  const file = path.join(dataDir, `${safeAccountId(accountId)}.nutrition.json`);
  await writeFile(`${file}.tmp`, JSON.stringify(stored));
  await rename(`${file}.tmp`, file);
}
async function readNutritionDoc(accountId) {
  const pg = await postgresUserFor(accountId);
  const doc = pg ? await pg.store.readNutritionDoc(pg.userId) : (await readNutritionFile(accountId)).doc;
  return doc ? normalizeNutrition(doc) : emptyNutrition();
}
async function writeNutritionDoc(accountId, doc) {
  const pg = await postgresUserFor(accountId);
  if (pg) return pg.store.writeNutritionDoc(pg.userId, doc);
  await writeNutritionFile(accountId, { ...(await readNutritionFile(accountId)), doc });
}
/** Logged days in a date range, oldest first: `[{ date, entries }]`. */
async function readFoodDays(accountId, { from, to }) {
  const pg = await postgresUserFor(accountId);
  if (pg) return pg.store.readFoodDays(pg.userId, { from, to });
  const { days } = await readNutritionFile(accountId);
  return Object.keys(days).filter((date) => date >= from && date <= to).sort()
    .map((date) => ({ date, entries: days[date].entries || [] }));
}
async function writeFoodDays(accountId, days) {
  const pg = await postgresUserFor(accountId);
  if (pg) return pg.store.writeFoodDays(pg.userId, days);
  const stored = await readNutritionFile(accountId);
  const updatedAt = new Date().toISOString();
  for (const day of days) {
    if (day.entries.length) stored.days[day.date] = { entries: day.entries, updatedAt };
    else delete stored.days[day.date];
  }
  await writeNutritionFile(accountId, stored);
}
/** Runs `change(doc)` under the account's nutrition lock and persists `result.library`. */
async function mutateNutrition(accountId, change) {
  return withPlanLock(`nutrition:${accountId}`, async () => {
    const result = await change(await readNutritionDoc(accountId));
    if (result?.library) await writeNutritionDoc(accountId, result.library);
    return result;
  });
}
function sendNutritionError(response, error) {
  if (error instanceof NutritionError) {
    response.status(error.status).json({ error: error.message, code: error.code, details: error.details });
    return;
  }
  response.status(500).json({ error: error.message });
}

app.use('/api/users/:accountId', async (request, response, next) => {
  const token = bearerToken(request);
  if (await isAuthorized(request.params.accountId, token)) {
    next();
    return;
  }
  // A Vita app's token only opens the shared profile and that app's own routes.
  const tokenApp = await appOfToken(request.params.accountId, token);
  if (tokenApp === MAC_APP ? macTokenMayAccess(request.method, request.path) : tokenApp && appTokenMayAccess(tokenApp, request.path)) {
    next();
    return;
  }
  response.status(401).json({ error: 'Unauthorized' });
});

const vitaLive = registerVitaAppRoutes(app, {
  dataDir, apps: vitaApps, readAccounts, writeAccounts, safeAccountId, hashToken, bearerToken, accountIdForAppleSubject,
  verifyAppleIdentityToken: async (identityToken, audience) => (await jwtVerify(identityToken, appleJwks, {
    issuer: 'https://appleid.apple.com',
    audience,
    // The app sends the token right after Apple hands it over; an old one is refused.
    maxTokenAge: '10m',
  })).payload,
  // What Quantivita already knows about the body, so a Vita app does not ask again.
  quantivitaProfile: async (accountId) => {
    const accounts = await readAccounts();
    if (!accounts[safeAccountId(accountId)]?.tokenHash) return null;
    const data = await readUserData(accountId);
    const { weightKg, weightMeasuredAt, heightCm, birthYear, biologicalSex } = profileSummaryForMcp(data, {});
    return { weightKg, weightMeasuredAt, heightCm, birthYear, biologicalSex };
  },
  appDataDeleters: { vitaplate: deleteVitaplateData },
  // A skating session came in or was removed: an open Mac fetches the dashboard again.
  onSkateSessionChange: (accountId) => macLive.notify(accountId, 'health'),
});

// What Quantivita for Mac shows: read-only, one row per activity.
const macLive = registerMacRoutes(app, {
  safeAccountId,
  readWorkoutDetail: async (accountId, workoutId) => {
    const [data, enrichment] = await Promise.all([mcpData(accountId), readEnrichment(accountId)]);
    return workoutDetail(data.workouts, workoutId, (id) => {
      const link = enrichment.links[id];
      return link?.status === 'matched' ? enrichment.activities[link.stravaActivityId] || null : null;
    });
  },
  readDashboard: async (accountId, { onlyVita = false } = {}) => {
    // Food is extra: the dashboard still loads when it cannot be read.
    const [nutritionDoc, foodDays] = await Promise.all([
      readNutritionDoc(accountId), readFoodDays(accountId, dateRange({}, { defaultDays: 399 })),
    ]).catch(() => [null, []]);
    const skating = await readSkateSessions(path.join(dataDir, `${safeAccountId(accountId)}.vitaskate`));
    if (onlyVita) {
      return { timeZone: ACCOUNT_TIME_ZONE, workouts: withSkating([], skating), nutrition: dashboardNutrition(await readUserData(accountId), nutritionDoc, foodDays) };
    }
    const [stored, library, accounts, enrichment] = await Promise.all([
      mcpData(accountId), readPlanLibrary(accountId), readAccounts(), readEnrichment(accountId),
    ]);
    const data = await withFreshProgressaLogs(accountId, stored);
    const heartRate = await heartRateSettingsFor(accountId, data);
    return {
      timeZone: ACCOUNT_TIME_ZONE,
      workouts: withSkating(dashboardWorkouts(data, { heartRate, library }), skating),
      days: dashboardDays(data),
      nutrition: dashboardNutrition(data, nutritionDoc, foodDays),
      plan: dashboardPlan(library),
      zones: (heartRate.zones || []).map(({ zone, minBpm, maxBpm }) => ({ zone, minBpm, maxBpm })),
      sources: dashboardSources(data, { account: accounts[safeAccountId(accountId)] || {}, enrichment, foodDays, nutritionDoc, skating }),
    };
  },
});

// Vitaplate's own data. Registered after the /api/users/:accountId check above.
/** Removes the plan state, proposals and logged food Vitaplate keeps here. */
async function deleteVitaplateData(accountId) {
  await withPlanLock(`nutrition:${accountId}`, async () => {
    const pg = await postgresUserFor(accountId);
    if (pg) await pg.store.deleteNutrition(pg.userId);
    await rm(path.join(dataDir, `${safeAccountId(accountId)}.nutrition.json`), { force: true });
  });
}
app.get('/api/users/:accountId/vitaplate/nutrition', async (req, res) => {
  try { res.json(nutritionForApp(await readNutritionDoc(req.params.accountId))); }
  catch (error) { sendNutritionError(res, error); }
});
app.put('/api/users/:accountId/vitaplate/nutrition/plan', async (req, res) => {
  try {
    const { library } = await mutateNutrition(req.params.accountId, (doc) => setCurrentPlan(doc, req.body || {}));
    res.json(nutritionForApp(library));
  } catch (error) { sendNutritionError(res, error); }
});
app.put('/api/users/:accountId/vitaplate/nutrition/days', async (req, res) => {
  try {
    const days = validateDays(req.body?.days);
    await withPlanLock(`nutrition:${req.params.accountId}`, () => writeFoodDays(req.params.accountId, days));
    res.json({ saved: days.map((day) => ({ date: day.date, entries: day.entries.length, totals: day.totals })) });
  } catch (error) { sendNutritionError(res, error); }
});
app.get('/api/users/:accountId/vitaplate/nutrition/days', async (req, res) => {
  try { res.json({ days: await readFoodDays(req.params.accountId, dateRange(req.query)) }); }
  catch (error) { sendNutritionError(res, error); }
});
for (const [action, apply] of [['accept', acceptNutritionProposal], ['dismiss', dismissNutritionProposal]]) {
  app.post(`/api/users/:accountId/vitaplate/nutrition/proposals/:proposalId/${action}`, async (req, res) => {
    try {
      const { library } = await mutateNutrition(req.params.accountId, (doc) => apply(doc, req.params.proposalId));
      // Another iPhone of the same person drops the proposal too.
      vitaLive.notify(req.params.accountId, 'vitaplate');
      res.json(nutritionForApp(library));
    } catch (error) { sendNutritionError(res, error); }
  });
}

/** Everything the server keeps in files about one account. */
async function removeAccountFiles(accountId) {
  await rm(path.join(dataDir, `${safeAccountId(accountId)}.json`), { force: true });
  await rm(path.join(dataDir, `${safeAccountId(accountId)}.merges.json`), { force: true });
  await rm(path.join(dataDir, `${safeAccountId(accountId)}.plans.json`), { force: true });
  await rm(path.join(dataDir, `${safeAccountId(accountId)}.nutrition.json`), { force: true });
  await rm(path.join(dataDir, `${safeAccountId(accountId)}.settings.json`), { force: true });
  await rm(path.join(dataDir, `${safeAccountId(accountId)}.strava-uploads.json`), { force: true });
  await rm(enrichmentCacheFile(dataDir, safeAccountId(accountId)), { force: true });
  for (const dir of vitaDirs(dataDir, safeAccountId(accountId), Object.keys(vitaApps))) await rm(dir, { recursive: true, force: true });
}

app.delete('/api/users/:accountId', async (request, response) => {
  const { accountId } = request.params;
  const accounts = await readAccounts();
  const boundUserId = accounts[safeAccountId(accountId)]?.userId;
  if (storageMode === 'postgres' && boundUserId) await postgresStore().deleteQuantivitaData(boundUserId);
  delete accounts[safeAccountId(accountId)];
  await writeAccounts(accounts);
  await removeAccountFiles(accountId);
  response.status(204).end();
});

app.get('/api/users/:accountId/identity', async (request, response) => {
  const accounts = await readAccounts();
  response.json({ userId: accounts[safeAccountId(request.params.accountId)]?.userId || null });
});

app.post('/api/users/:accountId/identity', async (request, response) => {
  const client = identityClient();
  if (!client) {
    response.status(503).json({ error: 'Shared sign-in is not enabled on this server', code: 'identity_disabled' });
    return;
  }
  const { accountId } = request.params;
  try {
    const user = await verifySupabaseUser(client, request.body?.accessToken);
    const accounts = await readAccounts();
    const key = safeAccountId(accountId);
    const problem = bindingProblem({ accountId, account: accounts[key], user });
    if (problem) {
      response.status(problem.status).json({ error: problem.error, code: problem.code });
      return;
    }
    // Emptiness is checked before binding so the app can offer the merge screen.
    const mergeable = hasOnlyAppleIdentities(user) && await userIsEmptyWithClient(client, user.id);
    await bindAccountWithClient(client, {
      accountId, userId: user.id, appleLinked: accounts[key].appleLinked, tokenHash: accounts[key].tokenHash,
    });
    const latest = await readAccounts();
    latest[key] = { ...latest[key], userId: user.id, boundAt: new Date().toISOString() };
    await writeAccounts(latest);
    response.json({ userId: user.id, canMergeIntoExistingAccount: mergeable });
  } catch (error) {
    console.warn(`Identity bind failed for ${userHash(accountId)}: ${error.message}`);
    response.status(502).json({ error: 'Could not link your sign-in right now. Try again later.' });
  }
});

app.post('/api/users/:accountId/identity/merge', async (request, response) => {
  const client = identityClient();
  if (!client) {
    response.status(503).json({ error: 'Shared sign-in is not enabled on this server', code: 'identity_disabled' });
    return;
  }
  const { accountId } = request.params;
  try {
    const [currentUser, targetUser] = await Promise.all([
      verifySupabaseUser(client, request.body?.accessToken),
      verifySupabaseUser(client, request.body?.targetAccessToken),
    ]);
    const accounts = await readAccounts();
    const key = safeAccountId(accountId);
    const problem = mergeProblem({ account: accounts[key], currentUser, targetUser });
    if (problem) {
      response.status(problem.status).json({ error: problem.error, code: problem.code });
      return;
    }
    await mergeAppleUserWithClient(client, currentUser.id, targetUser.id);
    // Quantivita's rows moved from the fresh user to the target inside the merge.
    if (postgresStoreInstance) { postgresStoreInstance.forget(currentUser.id); postgresStoreInstance.forget(targetUser.id); }
    const latest = await readAccounts();
    latest[key] = { ...latest[key], userId: targetUser.id, boundAt: new Date().toISOString() };
    await writeAccounts(latest);
    response.json({ userId: targetUser.id });
  } catch (error) {
    console.warn(`Identity merge failed for ${userHash(accountId)}: ${error.message}`);
    response.status(409).json({ error: 'These accounts could not be merged. Nothing was changed.', code: 'merge_failed' });
  }
});

const mergeLocks = new Map();
async function withMergeLock(accountId, operation) {
  const previous = mergeLocks.get(accountId) || Promise.resolve();
  const pending = previous.catch(() => {}).then(operation);
  mergeLocks.set(accountId, pending);
  try { return await pending; }
  finally { if (mergeLocks.get(accountId) === pending) mergeLocks.delete(accountId); }
}
async function readMerges(accountId) {
  const pg = await postgresUserFor(accountId);
  if (pg) return pg.store.readMerges(pg.userId, accountId);
  try { return JSON.parse(await readFile(path.join(dataDir, `${safeAccountId(accountId)}.merges.json`), 'utf8')); }
  catch (error) { if (error.code === 'ENOENT') return []; throw error; }
}
async function writeMerges(accountId, merges) {
  const pg = await postgresUserFor(accountId);
  if (pg) return pg.store.writeMerges(pg.userId, merges);
  await mkdir(dataDir, { recursive: true });
  const file = path.join(dataDir, `${safeAccountId(accountId)}.merges.json`);
  await writeFile(`${file}.tmp`, JSON.stringify(merges));
  await rename(`${file}.tmp`, file);
}
let postgresStoreInstance = null;
function postgresStore() {
  if (!postgresStoreInstance) {
    const client = getSharedDbClient();
    if (!client) throw new Error('QUANTIVITA_STORAGE=postgres needs SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY');
    postgresStoreInstance = createPostgresStore(client);
  }
  return postgresStoreInstance;
}
if (storageMode === 'postgres') postgresStore();

const legacyImports = new Map();
/** `{ store, userId }` when this account's data lives in Postgres, otherwise null (JSON files). */
async function postgresUserFor(accountId) {
  if (storageMode !== 'postgres' || !accountId) return null;
  const key = safeAccountId(accountId);
  const account = (await readAccounts())[key];
  if (!account?.userId) return null;
  const store = postgresStore();
  if (!account.migratedAt) {
    if (!legacyImports.has(key)) {
      legacyImports.set(key, importLegacyJson(accountId, account.userId, store).finally(() => legacyImports.delete(key)));
    }
    await legacyImports.get(key);
  }
  return { store, userId: account.userId };
}

// First Postgres access of a bound account: copy its JSON files in (src/legacy-import.js),
// then mark it migrated. The files stay on disk untouched as the rollback path.
async function importLegacyJson(accountId, userId, store) {
  await importLegacyAccount({ dataDir, accountId, userId, store });
  const key = safeAccountId(accountId);
  const accounts = await readAccounts();
  if (accounts[key]) {
    accounts[key] = { ...accounts[key], migratedAt: new Date().toISOString() };
    await writeAccounts(accounts);
  }
}

async function readEnrichment(accountId) {
  const pg = await postgresUserFor(accountId);
  return pg ? pg.store.readEnrichmentCache(pg.userId) : readEnrichmentCache(dataDir, safeAccountId(accountId));
}

async function writeEnrichment(accountId, cache) {
  const pg = await postgresUserFor(accountId);
  await (pg ? pg.store.writeEnrichmentCache(pg.userId, cache) : writeEnrichmentCache(dataDir, safeAccountId(accountId), cache));
  macLive.notify(accountId, 'strava');
}

/**
 * The stored workouts with the strength logs of the last weeks read fresh from the shared
 * database, for reading only. The stored rows get a log when the iPhone asks for it; the Mac
 * should not wait for that. When the logs cannot be read, the stored data is used as it is.
 */
async function withFreshProgressaLogs(accountId, data, { days = 45 } = {}) {
  try {
    const shared = await sharedProgressaAccount(accountId);
    if (!shared) return data;
    const from = new Date(Date.now() - days * 86_400_000).toISOString();
    const logs = await readSharedWorkouts(shared.userId, { from, limit: 200, linkedOnly: false });
    if (!logs?.length) return data;
    return { ...data, workouts: foldStandaloneProgressa(attachProgressaToHealthWorkouts(data.workouts || [], logs)) };
  } catch {
    return data;
  }
}

async function readUserData(accountId) {
  const data = await readRawUserData(accountId);
  // Read-time only: the stored rows stay as they are (see foldStandaloneProgressa).
  return { ...data, workouts: foldStandaloneProgressa(canonicalWorkouts(data.workouts || [], await readMerges(accountId))) };
}
async function mergeState(accountId) {
  const data = await readUserData(accountId);
  const historicParts = new Set((await readMerges(accountId)).flatMap(m => m.sourceWorkoutIds));
  const workouts = data.workouts.filter(w => w.merge || w.duplicateSources?.length > 1 || historicParts.has(w.id));
  return { workouts, hiddenWorkoutIds: workouts.flatMap(w => w.merge?.sourceWorkoutIds || w.duplicateSources.map(s => s.id)) };
}
app.get('/api/users/:accountId/workout-merges', async (req, res) => {
  try { res.json(await mergeState(req.params.accountId)); }
  catch (error) { res.status(500).json({ error: error.message }); }
});
app.post('/api/users/:accountId/workout-merges/preview', async (req, res) => {
  try {
    const data = await readUserData(req.params.accountId);
    res.json(previewMerge(data.workouts, req.body.workoutIds, req.body.strategy));
  } catch (error) { res.status(400).json({ error: error.message }); }
});
app.post('/api/users/:accountId/workout-merges', async (req, res) => {
  try {
    await withMergeLock(req.params.accountId, async () => {
      const data = await readRawUserData(req.params.accountId);
      const merges = await readMerges(req.params.accountId);
      const merge = createMerge(data.workouts, merges, req.body.workoutIds, req.body.strategy || 'concatenate', req.params.accountId);
      if (!merges.some(m => m.id === merge.id)) await writeMerges(req.params.accountId, [...merges, merge]);
    });
    res.json(await mergeState(req.params.accountId));
  } catch (error) { res.status(400).json({ error: error.message }); }
});
app.post('/api/users/:accountId/workout-merges/:mergeId/undo', async (req, res) => {
  try {
    await withMergeLock(req.params.accountId, async () => {
      const merges = await readMerges(req.params.accountId);
      const merge = merges.find(m => m.id === req.params.mergeId);
      if (!merge) throw new Error('Combination not found.');
      if (!merge.undoneAt) { merge.undoneAt = new Date().toISOString(); await writeMerges(req.params.accountId, merges); }
    });
    res.json(await mergeState(req.params.accountId));
  } catch (error) { res.status(400).json({ error: error.message }); }
});

// Training plans: the server is the source of truth so MCP clients (Claude, ChatGPT) can create
// and edit plans. Progressa shows them (src/progressa-plans.js); Quantivita versions that still
// have Training use the /api/users/:accountId/training-plans routes below on the same library.
const planLocks = new Map();
async function withPlanLock(accountId, operation) {
  const previous = planLocks.get(accountId) || Promise.resolve();
  const pending = previous.catch(() => {}).then(operation);
  planLocks.set(accountId, pending);
  try { return await pending; }
  finally { if (planLocks.get(accountId) === pending) planLocks.delete(accountId); }
}
// Per-account user settings (heart-rate zones). Separate file: ingest rewrites the data file.
async function readUserSettings(accountId) {
  const pg = await postgresUserFor(accountId);
  if (pg) return pg.store.readUserSettings(pg.userId);
  try { return JSON.parse(await readFile(path.join(dataDir, `${safeAccountId(accountId)}.settings.json`), 'utf8')); }
  catch (error) { if (error.code === 'ENOENT') return {}; throw error; }
}
async function writeUserSettings(accountId, settings) {
  const pg = await postgresUserFor(accountId);
  if (pg) return pg.store.writeUserSettings(pg.userId, settings);
  await mkdir(dataDir, { recursive: true });
  const file = path.join(dataDir, `${safeAccountId(accountId)}.settings.json`);
  await writeFile(`${file}.tmp`, JSON.stringify(settings, null, 2));
  await rename(`${file}.tmp`, file);
}
async function heartRateSettingsFor(accountId, data) {
  const stored = (await readUserSettings(accountId)).heartRate || {};
  const observed = estimateMaxHeartRate(data?.workouts || [], { birthYear: data?.profile?.birthYear });
  return resolveHeartRateSettings(stored, { observed });
}

async function readPlanLibrary(accountId) {
  const pg = await postgresUserFor(accountId);
  if (pg) {
    const library = await pg.store.readPlanLibrary(pg.userId);
    return library ? normalizeLibrary(library) : emptyLibrary();
  }
  try { return normalizeLibrary(JSON.parse(await readFile(path.join(dataDir, `${safeAccountId(accountId)}.plans.json`), 'utf8'))); }
  catch (error) { if (error.code === 'ENOENT') return emptyLibrary(); throw error; }
}
async function writePlanLibrary(accountId, library) {
  const pg = await postgresUserFor(accountId);
  if (pg) await pg.store.writePlanLibrary(pg.userId, library);
  else {
    await mkdir(dataDir, { recursive: true });
    const file = path.join(dataDir, `${safeAccountId(accountId)}.plans.json`);
    await writeFile(`${file}.tmp`, JSON.stringify(library));
    await rename(`${file}.tmp`, file);
  }
  macLive.notify(accountId, 'plan');
}
/** Runs `change(library)` under the account's plan lock and persists `result.library`. */
async function mutatePlanLibrary(accountId, change) {
  // Several accounts can share one user, and Progressa writes by user: they all wait for each other.
  const pg = await postgresUserFor(accountId);
  return withPlanLock(pg ? `user:${pg.userId}` : accountId, async () => {
    const result = change(await readPlanLibrary(accountId));
    if (result.library) await writePlanLibrary(accountId, result.library);
    return result;
  });
}
function sendPlanError(response, error) {
  if (error instanceof PlanError) {
    response.status(error.status).json({ error: error.message, code: error.code, details: error.details });
    return;
  }
  response.status(500).json({ error: error.message });
}
app.get('/api/users/:accountId/training-plans', async (req, res) => {
  try { res.json(libraryForApp(await readPlanLibrary(req.params.accountId))); }
  catch (error) { sendPlanError(res, error); }
});
app.put('/api/users/:accountId/training-plans', async (req, res) => {
  try {
    const { library, conflicts } = await mutatePlanLibrary(req.params.accountId, (current) => mergeAppLibrary(current, req.body || {}));
    res.json({ ...libraryForApp(library), conflicts });
  } catch (error) { sendPlanError(res, error); }
});
app.get('/api/users/:accountId/training-progress', async (req, res) => {
  try {
    const [data, library] = await Promise.all([readUserData(req.params.accountId), readPlanLibrary(req.params.accountId)]);
    res.json(weekProgress(data.workouts || [], { plannedByDate: plannedByDate(library), goals: goalsFromQuery(req.query) }));
  } catch (error) { sendPlanError(res, error); }
});
function goalsFromQuery(query = {}) {
  const goals = {};
  if (/^\d{4}-\d{2}-\d{2}$/.test(String(query.trackingStart || ''))) goals.trackingStart = String(query.trackingStart);
  return goals;
}
for (const [action, apply] of [['accept', acceptProposal], ['dismiss', dismissProposal], ['undo', undoProposal]]) {
  app.post(`/api/users/:accountId/training-plans/proposals/:proposalId/${action}`, async (req, res) => {
    try {
      const { library } = await mutatePlanLibrary(req.params.accountId, (current) => apply(current, req.params.proposalId, {
        changeIndexes: req.body?.changeIndexes,
      }));
      res.json(libraryForApp(library));
    } catch (error) { sendPlanError(res, error); }
  });
}

const progressaSession = createProgressaSession({
  client: identityClient, bearerToken, readAccounts, writeAccounts,
  store: () => (storageMode === 'postgres' ? postgresStore() : null),
  // First use of a bound account copies its files into the shared database.
  importAccount: postgresUserFor,
});
registerProgressaPlanRoutes(app, {
  progressaSession, sendPlanError, libraryForApp, normalizeLibrary, emptyLibrary,
  mergeProgressaChanges, proposalActions: { accept: acceptProposal, dismiss: dismissProposal, undo: undoProposal },
  withPlanLock,
  onChange: (accountId) => macLive.notify(accountId, 'plan'),
});
registerProgressaInviteRoute(app);
registerProgressaAccountRoutes(app, {
  progressaSession, client: identityClient, readAccounts, writeAccounts, removeAccountFiles, withPlanLock,
  onFailure: (error) => observability.log('error', 'progressa_account_delete_failed', 'A Progressa account could not be deleted', {
    error_code: 'PROG-ACCOUNT-001', metadata: { cause: error?.message },
  }),
});
const apns = apnsConfig();
if (apns && isSharedDbConfigured()) {
  startPushDelivery({
    client: identityClient, sender: createApnsSender(apns),
    onResult: (result) => observability.log('warn', 'progressa_push_undelivered', 'Apple did not take some push messages', {
      error_code: 'PROG-PUSH-002', metadata: result,
    }),
    onFailure: (error) => observability.log('error', 'progressa_push_failed', 'Push messages for Progressa could not be read', {
      error_code: 'PROG-PUSH-001', metadata: { cause: error?.code || error?.message },
    }),
  });
}
if (isSharedDbConfigured()) {
  startProgressaCleanup({
    client: identityClient,
    onFailure: (error) => observability.log('error', 'progressa_cleanup_failed', 'Unused photos and old reports of Progressa could not be deleted', {
      error_code: 'PROG-CLEANUP-001', metadata: { cause: error?.code || error?.message },
    }),
  });
}
registerProgressaSubscriptionRoutes(app, {
  progressaSession, client: identityClient, verifier: createAppleVerifier(),
  onFailure: (error) => observability.log('error', 'progressa_subscription_failed', 'A Progressa subscription could not be read or stored', {
    error_code: 'PROG-SUBSCRIPTION-001', metadata: { cause: error?.message },
  }),
});
registerProgressaAnalysisRoutes(app, {
  progressaSession, readUserData, mergeState, readEnrichment, stravaAthlete, matchStravaWorkouts,
  validStravaAccessToken, fetchStravaDetailsOnce, goalsFromQuery, normalizeLibrary, emptyLibrary,
  onFailure: (error) => observability.log('warn', 'progressa_analysis_failed', 'Training statistics for Progressa could not be read', {
    error_code: 'PROG-ANALYSIS-001', metadata: { cause: error?.message },
  }),
});
registerProgressaStravaRoutes(app, {
  progressaSession, client: identityClient, readAccounts, writeAccounts, validStravaAccessToken, encryptSecret, decryptSecret, fetchWithTimeout,
  normalizeScopes: normalizeStravaScopes,
  config: {
    clientId: stravaClientId, clientSecret: stravaClientSecret, apiBaseUrl: stravaApiBaseUrl,
    // The same callback domain as Quantivita, so Strava needs no other setting.
    redirectUri: stravaRedirectUri.replace(/^[a-z][a-z0-9+.-]*:/i, 'progressa:'),
    openToAll: process.env.PROGRESSA_STRAVA_OPEN === 'true',
  },
  onFailure: (error) => observability.log('error', 'progressa_strava_failed', 'A Progressa workout could not be shared to Strava', {
    error_code: 'PROG-STRAVA-001', metadata: { cause: error?.message },
  }),
});

app.get('/api/users/:accountId/health', async (request, response) => {
  response.json(withCalibratedStrain(await readUserData(request.params.accountId)));
});

app.get('/api/users/:accountId/summary', async (request, response) => {
  const data = withCalibratedStrain(await readUserData(request.params.accountId));
  response.json(summaryFor(data));
});

app.get('/api/users/:accountId/health/debug/daily', async (request, response) => {
  const data = withCalibratedStrain(await readUserData(request.params.accountId));
  const date = request.query.date || [...(data.daily || [])].at(-1)?.date;
  response.json(debugDailyFor(data, date));
});

app.get('/api/users/:accountId/workouts', async (request, response) => {
  const data = await readUserData(request.params.accountId);
  response.json(workoutsInRange(data.workouts || [], request.query));
});

app.post('/api/users/:accountId/integrations/progressa/connect', async (request, response) => {
  const { progressaUserId, accessToken, refreshToken } = request.body || {};
  if (!progressaUserId || !accessToken) {
    response.status(400).json({ error: 'progressaUserId and accessToken are required' });
    return;
  }

  const result = await saveProgressaConnection(request.params.accountId, {
    progressaUserId,
    accessToken,
    refreshToken,
  });
  if (!result.ok) {
    response.status(result.status).json({ error: result.error });
    return;
  }

  response.status(202).json({ ok: true, progressa: result.progressa });
});

app.post('/api/users/:accountId/integrations/progressa/exchange', async (request, response) => {
  const { code } = request.body || {};
  if (!code) {
    response.status(400).json({ error: 'code is required' });
    return;
  }
  if (!progressaApiBaseUrl) {
    response.status(503).json({
      error: 'PROGRESSA_API_BASE_URL is not configured on the Quantivita homeserver',
    });
    return;
  }

  try {
    const remoteResponse = await fetch(new URL('/api/quantivita/exchange-code', progressaApiBaseUrl), {
      method: 'POST',
      headers: {
        'content-type': 'application/json',
        accept: 'application/json',
      },
      body: JSON.stringify({ code }),
    });
    const body = await remoteResponse.json().catch(() => ({}));
    if (!remoteResponse.ok || !body.progressaUserId || !body.accessToken) {
      response.status(remoteResponse.status || 400).json({
        error: body.error || 'Progressa code exchange failed',
      });
      return;
    }

    const result = await saveProgressaConnection(request.params.accountId, {
      progressaUserId: body.progressaUserId,
      accessToken: body.accessToken,
      refreshToken: body.refreshToken,
    });
    if (!result.ok) {
      response.status(result.status).json({ error: result.error });
      return;
    }

    response.status(202).json({ ok: true, progressa: result.progressa });
  } catch (error) {
    response.status(502).json({ error: `Progressa code exchange failed: ${error.message}` });
  }
});

app.get('/api/users/:accountId/integrations/progressa', async (request, response) => {
  const accounts = await readAccounts();
  const shared = await sharedProgressaAccount(request.params.accountId);
  if (shared) {
    response.json(sharedProgressaIntegration(shared));
    return;
  }
  const progressa = accounts[safeAccountId(request.params.accountId)]?.progressa;
  if (!progressa?.accessToken || !progressa?.userId) {
    response.json({ connected: false });
    return;
  }

  const data = await readUserData(request.params.accountId);
  response.json({
    ...publicProgressaIntegration(progressa),
    ...(data.integrations?.progressa || {}),
  });
});

app.delete('/api/users/:accountId/integrations/progressa', async (request, response) => {
  if (await sharedProgressaAccount(request.params.accountId)) {
    response.status(409).json({ error: 'Progressa is part of your account and cannot be disconnected.', shared: true });
    return;
  }
  const accounts = await readAccounts();
  const key = safeAccountId(request.params.accountId);
  const account = accounts[key];
  if (account?.progressa) {
    const { progressa: _progressa, ...rest } = account;
    accounts[key] = { ...rest, updatedAt: new Date().toISOString() };
    await writeAccounts(accounts);
  }

  const data = await readRawUserData(request.params.accountId);
  const integrations = { ...(data.integrations || {}) };
  delete integrations.progressa;
  await writeUserData(request.params.accountId, {
    ...data,
    updatedAt: new Date().toISOString(),
    integrations,
  });
  response.json({ ok: true });
});

// The same list for the apps; the Mac reads it with its read-only token under /mac/.
app.get(['/api/users/:accountId/body-measurements', '/api/users/:accountId/mac/body-measurements'], async (request, response) => {
  try {
    const { range, from, to } = request.query;
    response.json(await bodyMeasurementsForMcp(request.params.accountId, { range, from, to }, await readUserData(request.params.accountId)));
  } catch (error) { response.status(error.status || 502).json({ error: 'Body measurements could not be read' }); }
});

app.get('/api/users/:accountId/integrations/progressa/progress-index', async (request, response) => {
  try { response.json(await progressIndex(request.params.accountId, request.query)); }
  catch (error) { response.status(error.status || 502).json({error: error.message}); }
});

app.get('/api/users/:accountId/integrations/progressa/workouts', async (request, response) => {
  await sendProgressaWorkouts(request.params.accountId, request, response);
});

// --- Training tab write parity (§2.10) ---
// Unlike the /integrations/progressa/* routes above (which proxy to Progressa's own HTTP
// API), every route below reads and writes Progressa's shared Postgres tables DIRECTLY via
// shared-db.js, so the Training tab in QuantivitaNative gets real parity with
// ProgressaNative on the same rows, not a synced/mirrored copy. Requires both: the shared
// database configured (SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY set for this service) and
// the account linked to Progressa; otherwise every route below returns 503 so the client can
// show a clear "not available yet" state instead of silently failing.
async function requireLinkedProgressaUserId(accountId, response) {
  const accounts = await readAccounts();
  const progressaUserId = accounts[safeAccountId(accountId)]?.userId || accounts[safeAccountId(accountId)]?.progressa?.userId;
  if (!isSharedDbConfigured()) {
    response.status(503).json({ error: 'Training write features require the shared database to be configured for this service' });
    return null;
  }
  if (!isProgressaLinked(progressaUserId)) {
    response.status(409).json({ error: 'Progressa is not connected for this Quantivita account' });
    return null;
  }
  return progressaUserId;
}

function handleTrainingError(error, response) {
  const body = { error: safeTrainingErrorMessage(error) };
  if (error.code) body.code = error.code;
  if (error.activeWorkout) body.activeWorkout = error.activeWorkout;
  response.status(error.status || 502).json(body);
}

function safeTrainingErrorMessage(error) {
  return error?.message || 'Training request failed';
}

app.get('/api/users/:accountId/training/workouts', async (request, response) => {
  const progressaUserId = await requireLinkedProgressaUserId(request.params.accountId, response);
  if (!progressaUserId) return;
  try {
    const workouts = await readSharedWorkouts(progressaUserId, { ...request.query, linkedOnly: false });
    response.json({ workouts });
  } catch (error) { handleTrainingError(error, response); }
});

app.post('/api/users/:accountId/training/workouts', async (request, response) => {
  const progressaUserId = await requireLinkedProgressaUserId(request.params.accountId, response);
  if (!progressaUserId) return;
  try {
    const workout = await createProgressaWorkout(progressaUserId, request.body || {});
    response.status(201).json({ workout });
  } catch (error) { handleTrainingError(error, response); }
});

app.delete('/api/users/:accountId/training/workouts/:workoutId', async (request, response) => {
  const progressaUserId = await requireLinkedProgressaUserId(request.params.accountId, response);
  if (!progressaUserId) return;
  try {
    await deleteProgressaWorkout(progressaUserId, request.params.workoutId);
    response.json({ ok: true });
  } catch (error) { handleTrainingError(error, response); }
});

// dec11 handoff part 2: editing an already-saved workout (rename, move start/end time).
app.patch('/api/users/:accountId/training/workouts/:workoutId', async (request, response) => {
  const progressaUserId = await requireLinkedProgressaUserId(request.params.accountId, response);
  if (!progressaUserId) return;
  try {
    const workout = await updateProgressaWorkout(progressaUserId, request.params.workoutId, request.body || {});
    response.json({ workout });
  } catch (error) { handleTrainingError(error, response); }
});

app.delete('/api/users/:accountId/training/workouts/:workoutId/exercises/:blockId', async (request, response) => {
  const progressaUserId = await requireLinkedProgressaUserId(request.params.accountId, response);
  if (!progressaUserId) return;
  try {
    await deleteProgressaExerciseBlock(progressaUserId, request.params.workoutId, request.params.blockId);
    response.json({ ok: true });
  } catch (error) { handleTrainingError(error, response); }
});

app.patch('/api/users/:accountId/training/workouts/:workoutId/exercises/order', async (request, response) => {
  const progressaUserId = await requireLinkedProgressaUserId(request.params.accountId, response);
  if (!progressaUserId) return;
  try {
    const result = await reorderProgressaExerciseBlocks(progressaUserId, request.params.workoutId, request.body?.blockIds || []);
    response.json(result);
  } catch (error) { handleTrainingError(error, response); }
});

app.patch('/api/users/:accountId/training/workouts/:workoutId/exercises/:blockId', async (request, response) => {
  const progressaUserId = await requireLinkedProgressaUserId(request.params.accountId, response);
  if (!progressaUserId) return;
  try {
    const block = await replaceProgressaExercise(progressaUserId, request.params.workoutId, request.params.blockId, request.body?.exerciseId);
    response.json({ block });
  } catch (error) { handleTrainingError(error, response); }
});

app.post('/api/users/:accountId/training/workouts/:workoutId/finish', async (request, response) => {
  const progressaUserId = await requireLinkedProgressaUserId(request.params.accountId, response);
  if (!progressaUserId) return;
  try {
    const workout = await finishProgressaWorkout(progressaUserId, request.params.workoutId, request.body || {});
    response.json({ workout });
  } catch (error) { handleTrainingError(error, response); }
});

// Links a training workout to a Health workout the user recorded themselves (body: the Health
// workout's startTime, endTime, typeCode and optional metrics); DELETE removes the link.
app.put('/api/users/:accountId/training/workouts/:workoutId/health-link', async (request, response) => {
  const progressaUserId = await requireLinkedProgressaUserId(request.params.accountId, response);
  if (!progressaUserId) return;
  try {
    const link = await linkProgressaWorkoutHealth(progressaUserId, request.params.workoutId, request.body || {});
    response.json({ link });
  } catch (error) { handleTrainingError(error, response); }
});

app.delete('/api/users/:accountId/training/workouts/:workoutId/health-link', async (request, response) => {
  const progressaUserId = await requireLinkedProgressaUserId(request.params.accountId, response);
  if (!progressaUserId) return;
  try {
    await unlinkProgressaWorkoutHealth(progressaUserId, request.params.workoutId);
    response.json({ ok: true });
  } catch (error) { handleTrainingError(error, response); }
});

// dec11 handoff part 2: the editable shape (real set/exercise-block ids), for the edit screen only.
app.get('/api/users/:accountId/training/workouts/:workoutId/detail', async (request, response) => {
  const progressaUserId = await requireLinkedProgressaUserId(request.params.accountId, response);
  if (!progressaUserId) return;
  try {
    const detail = await readProgressaWorkoutDetail(progressaUserId, request.params.workoutId);
    response.json(detail);
  } catch (error) { handleTrainingError(error, response); }
});

app.get('/api/users/:accountId/training/exercises', async (request, response) => {
  const progressaUserId = await requireLinkedProgressaUserId(request.params.accountId, response);
  if (!progressaUserId) return;
  try {
    const exercises = await searchProgressaExercises(progressaUserId, String(request.query.q || ''));
    response.json({ exercises });
  } catch (error) { handleTrainingError(error, response); }
});

app.post('/api/users/:accountId/training/exercises', async (request, response) => {
  const progressaUserId = await requireLinkedProgressaUserId(request.params.accountId, response);
  if (!progressaUserId) return;
  try {
    const exercise = await createProgressaCustomExercise(progressaUserId, request.body || {});
    response.status(201).json({ exercise });
  } catch (error) { handleTrainingError(error, response); }
});

app.post('/api/users/:accountId/training/workouts/:workoutId/exercises', async (request, response) => {
  const progressaUserId = await requireLinkedProgressaUserId(request.params.accountId, response);
  if (!progressaUserId) return;
  try {
    const result = await addProgressaExercise(progressaUserId, { ...request.body, workoutId: request.params.workoutId });
    response.status(201).json(result);
  } catch (error) { handleTrainingError(error, response); }
});

app.post('/api/users/:accountId/training/sets', async (request, response) => {
  const progressaUserId = await requireLinkedProgressaUserId(request.params.accountId, response);
  if (!progressaUserId) return;
  try {
    const set = await addProgressaSet(progressaUserId, request.body || {});
    response.status(201).json({ set });
  } catch (error) { handleTrainingError(error, response); }
});

app.patch('/api/users/:accountId/training/sets/:setId', async (request, response) => {
  const progressaUserId = await requireLinkedProgressaUserId(request.params.accountId, response);
  if (!progressaUserId) return;
  try {
    const set = await updateProgressaSet(progressaUserId, request.params.setId, request.body?.set || request.body || {});
    response.json({ set });
  } catch (error) { handleTrainingError(error, response); }
});

app.delete('/api/users/:accountId/training/sets/:setId', async (request, response) => {
  const progressaUserId = await requireLinkedProgressaUserId(request.params.accountId, response);
  if (!progressaUserId) return;
  try {
    await deleteProgressaSet(progressaUserId, request.params.setId);
    response.json({ ok: true });
  } catch (error) { handleTrainingError(error, response); }
});

app.get('/api/users/:accountId/integrations/strava', async (request, response) => {
  const accounts = await readAccounts();
  const strava = accounts[safeAccountId(request.params.accountId)]?.strava;
  if (!strava?.refreshToken && !strava?.accessToken) {
    response.json({ connected: false, needsReauthorization: false });
    return;
  }
  const scopes = normalizeStravaScopes(strava.scopes);
  try {
    const tokenValid = Boolean(await validStravaAccessToken(request.params.accountId));
    const missingScope = !scopes.includes('activity:read_all') || !scopes.includes('profile:read_all');
    response.json({ connected: tokenValid, needsReauthorization: tokenValid && missingScope, scopes });
  } catch {
    response.json({ connected: false, needsReauthorization: true, scopes });
  }
});

app.get('/api/users/:accountId/integrations/strava/authorize-url', (request, response) => {
  if (!stravaClientId || !stravaClientSecret) {
    response.status(503).json({ error: 'Strava is not configured' });
    return;
  }
  const state = String(request.query.state || '');
  if (!state) {
    response.status(400).json({ error: 'OAuth state is required' });
    return;
  }
  const url = new URL('/oauth/authorize', stravaApiBaseUrl);
  url.searchParams.set('client_id', stravaClientId);
  url.searchParams.set('redirect_uri', stravaRedirectUri);
  url.searchParams.set('response_type', 'code');
  url.searchParams.set('approval_prompt', 'force');
  url.searchParams.set('scope', 'read,activity:read_all,profile:read_all');
  url.searchParams.set('state', state);
  response.json({ url: url.toString() });
});

app.post('/api/users/:accountId/integrations/strava/exchange', async (request, response) => {
  if (!stravaClientId || !stravaClientSecret || !request.body?.code) {
    response.status(400).json({ error: 'Strava exchange is not configured or code is missing' });
    return;
  }
  const scopes = normalizeStravaScopes(request.body?.scope);
  if (!scopes.includes('activity:read_all')) {
    response.status(403).json({ error: 'Strava activity read permission was not granted. Reconnect and allow activity access.' });
    return;
  }
  const remote = await fetchWithTimeout(new URL('/oauth/token', stravaApiBaseUrl), {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({
      client_id: stravaClientId,
      client_secret: stravaClientSecret,
      code: String(request.body.code),
      grant_type: 'authorization_code',
    }),
  });
  const body = await remote.json().catch(() => ({}));
  if (!remote.ok || !body.access_token) {
    response.status(remote.status || 502).json({ error: body.message || 'Strava exchange failed' });
    return;
  }
  const accounts = await readAccounts();
  const key = safeAccountId(request.params.accountId);
  const strava = {
    accessToken: encryptSecret(body.access_token),
    refreshToken: encryptSecret(body.refresh_token || ''),
    expiresAt: Number(body.expires_at || 0),
    athleteId: body.athlete?.id || null,
    scopes,
    connectedAt: new Date().toISOString(),
  };
  accounts[key] = { ...accounts[key], strava, updatedAt: new Date().toISOString() };
  await writeAccounts(accounts);

  // Best-effort shared-DB mirror (Phase 9, §2.7/§5) — never blocks or fails the exchange
  // itself. A no-op today, same as Phase 5's backfillOnLink: isSharedDbConfigured() is
  // false until SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY are configured for this service.
  const progressaUserId = accounts[key]?.userId || accounts[key]?.progressa?.userId;
  if (isSharedDbConfigured() && isProgressaLinked(progressaUserId)) {
    try {
      await writeIntegrationTokens(request.params.accountId, progressaUserId, 'strava', strava);
    } catch (error) {
      observability.log('warn', 'shared_db_integration_write_failed', 'Shared-DB Strava token mirror failed', {
        error_code: 'PROG-INTEGRATION-001',
        user_id_hash: userHash(request.params.accountId),
        metadata: { cause: error.message },
      });
    }
  }
  response.status(202).json({ connected: true });
});

app.delete('/api/users/:accountId/integrations/strava', async (request, response) => {
  const key = safeAccountId(request.params.accountId);
  let remotelyRevoked = true;
  try {
    const accessToken = await validStravaAccessToken(key);
    if (accessToken) {
      const remote = await fetchWithTimeout(new URL('/oauth/deauthorize', stravaApiBaseUrl), {
        method: 'POST',
        headers: { authorization: `Bearer ${accessToken}` },
      });
      remotelyRevoked = remote.ok;
    }
  } catch {
    remotelyRevoked = false;
  }
  const accounts = await readAccounts();
  if (accounts[key]) {
    const progressaUserId = accounts[key]?.userId || accounts[key]?.progressa?.userId;
    const { strava: _strava, ...account } = accounts[key];
    accounts[key] = { ...account, updatedAt: new Date().toISOString() };
    await writeAccounts(accounts);

    if (isSharedDbConfigured() && isProgressaLinked(progressaUserId)) {
      try {
        await deleteIntegrationTokens(request.params.accountId, progressaUserId, 'strava');
      } catch (error) {
        observability.log('warn', 'shared_db_integration_delete_failed', 'Shared-DB Strava token mirror delete failed', {
          error_code: 'PROG-INTEGRATION-002',
          user_id_hash: userHash(request.params.accountId),
          metadata: { cause: error.message },
        });
      }
    }
  }
  response.json({ ok: true, remotelyRevoked });
});

// Read-only enrichment of HealthKit workouts that came from Strava (scopes: read,
// activity:read_all, profile:read_all) — matching, raw activity/stream/zone caching and
// derived metrics (NP, best powers, decoupling). No write-scope request, no upload, and
// it never touches the Merge Center.
// Every writer of the Strava enrichment cache goes through this per-account lock and re-reads
// the file inside it. Before, the app's /strava/enrich call and the post-sync run linker each
// wrote back their own stale copy, so whichever finished last silently dropped the other's
// links and fetched activities.
const enrichmentCacheLocks = new Map();
async function mutateEnrichmentCache(accountId, change) {
  const key = safeAccountId(accountId);
  const previous = enrichmentCacheLocks.get(key) || Promise.resolve();
  const pending = previous.catch(() => {}).then(async () => {
    const cache = await readEnrichment(accountId);
    const result = change(cache);
    await writeEnrichment(accountId, cache);
    return result;
  });
  enrichmentCacheLocks.set(key, pending);
  try { return await pending; }
  finally { if (enrichmentCacheLocks.get(key) === pending) enrichmentCacheLocks.delete(key); }
}

app.post('/api/users/:accountId/integrations/strava/enrich', async (request, response) => {
  const accountId = request.params.accountId;
  const accessToken = await validStravaAccessToken(accountId);
  if (!accessToken) {
    response.status(409).json({ error: 'Strava is not connected' });
    return;
  }
  const items = Array.isArray(request.body?.workouts) ? request.body.workouts : [];
  const { results, updates } = await matchStravaWorkouts(accountId, accessToken, items);
  response.json({ results });
  // New links: fetch their details server-side too, so MCP has them even if the app never asks.
  if (Object.values(updates).some((link) => link.status === 'matched')) {
    scheduleStravaSync(accountId, { force: true });
  }
});

/** Links HealthKit workouts to their Strava activity; known links are answered from the cache. */
async function matchStravaWorkouts(accountId, accessToken, items) {
  const cache = await readEnrichment(accountId);
  const results = [];
  const updates = {};
  for (const item of items) {
    const healthKitId = String(item?.healthKitId || '');
    const startEpoch = Math.floor(Date.parse(item?.startTime) / 1000);
    if (!healthKitId || !Number.isFinite(startEpoch)) continue;
    const existing = cache.links[healthKitId];
    if (existing) {
      results.push({ healthKitId, status: existing.status, stravaActivityId: existing.stravaActivityId || null });
      continue;
    }
    const elapsedSeconds = Math.max(0, Number(item?.elapsedSeconds) || 0);
    try {
      const after = startEpoch - 7200;
      const before = startEpoch + elapsedSeconds + 7200;
      const url = new URL('/api/v3/athlete/activities', stravaApiBaseUrl);
      url.searchParams.set('after', String(after));
      url.searchParams.set('before', String(before));
      url.searchParams.set('per_page', '50');
      const activities = await fetchStravaJson(stravaRateLimiter, fetch, url, { headers: { authorization: `Bearer ${accessToken}` } });
      const match = findBestMatch(activities, startEpoch, elapsedSeconds);
      if (match) {
        updates[healthKitId] = { stravaActivityId: String(match.id), status: 'matched', lastAttemptAt: new Date().toISOString() };
        results.push({ healthKitId, status: 'matched', stravaActivityId: String(match.id) });
      } else {
        updates[healthKitId] = { status: 'unmatched', lastAttemptAt: new Date().toISOString() };
        results.push({ healthKitId, status: 'unmatched' });
        observability.log('info', 'strava_enrichment_no_match', 'No Strava activity matched a HealthKit workout', {
          user_id_hash: userHash(accountId), metadata: { healthKitId },
        });
      }
    } catch (error) {
      results.push({ healthKitId, status: 'error', error: error.message });
      observability.log('warn', 'strava_enrichment_match_failed', 'Strava activity matching failed', {
        error_code: 'STRAVA-ENRICH-001', user_id_hash: userHash(accountId), metadata: { healthKitId, cause: error.message },
      });
    }
  }
  await mutateEnrichmentCache(accountId, (latest) => {
    for (const [id, link] of Object.entries(updates)) {
      if (latest.links[id]?.status !== 'matched') latest.links[id] = link;
    }
  });
  return { results, updates };
}

app.get('/api/users/:accountId/integrations/strava/enrichment/:healthKitId', async (request, response) => {
  const accountId = request.params.accountId;
  const key = safeAccountId(accountId);
  const cache = await readEnrichment(accountId);
  const link = cache.links[request.params.healthKitId];
  if (!link || link.status !== 'matched') {
    response.json({ status: link?.status || 'unmatched' });
    return;
  }
  let record = cache.activities[link.stravaActivityId];
  if (!record || needsDeviceNameRefresh(record)) {
    const accessToken = await validStravaAccessToken(accountId);
    if (!accessToken) {
      if (record) response.json({ status: 'matched', stravaActivityId: link.stravaActivityId, ...record });
      else response.status(409).json({ error: 'Strava is not connected' });
      return;
    }
    try {
      record = await fetchStravaDetailsOnce(accountId, accessToken, link.stravaActivityId);
    } catch (error) {
      if (record) { response.json({ status: 'matched', stravaActivityId: link.stravaActivityId, ...record }); return; }
      observability.log('warn', 'strava_enrichment_fetch_failed', 'Fetching Strava activity enrichment failed', {
        error_code: 'STRAVA-ENRICH-002', user_id_hash: userHash(accountId), metadata: { cause: error.message },
      });
      response.status(502).json({ error: error.message });
      return;
    }
  }
  response.json({ status: 'matched', stravaActivityId: link.stravaActivityId, ...record });
});

app.get('/api/users/:accountId/integrations/strava/athlete', async (request, response) => {
  const accountId = request.params.accountId;
  try {
    const athlete = await stravaAthlete(accountId);
    if (athlete) response.json(athlete);
    else response.status(409).json({ error: 'Strava is not connected' });
  } catch (error) {
    observability.log('warn', 'strava_athlete_fetch_failed', 'Fetching Strava athlete profile failed', {
      error_code: 'STRAVA-ENRICH-003', user_id_hash: userHash(accountId), metadata: { cause: error.message },
    });
    response.status(502).json({ error: error.message });
  }
});

/** FTP, weight and zones from Strava, cached for six hours; null when Strava is not connected. */
async function stravaAthlete(accountId) {
  const cache = await readEnrichment(accountId);
  if (cache.athlete && Date.now() - Date.parse(cache.athlete.fetchedAt) < ATHLETE_CACHE_TTL_MS) return cache.athlete;
  const accessToken = await validStravaAccessToken(accountId);
  if (!accessToken) return null;
  const authHeaders = { headers: { authorization: `Bearer ${accessToken}` } };
  const athlete = await fetchStravaJson(stravaRateLimiter, fetch, new URL('/api/v3/athlete', stravaApiBaseUrl), authHeaders);
  const zones = await fetchStravaJson(stravaRateLimiter, fetch, new URL('/api/v3/athlete/zones', stravaApiBaseUrl), authHeaders).catch(() => null);
  const result = {
    ftp: athlete?.ftp ?? null,
    weightKg: athlete?.weight ?? null,
    heartRateZones: zones?.heart_rate?.zones ?? null,
    powerZones: zones?.power?.zones ?? null,
    fetchedAt: new Date().toISOString(),
  };
  await mutateEnrichmentCache(accountId, (latest) => { latest.athlete = result; });
  return result;
}

app.get('/api/users/:accountId/settings/heart-rate', async (request, response) => {
  const data = await readUserData(request.params.accountId);
  response.json(await heartRateSettingsFor(request.params.accountId, data));
});

app.put('/api/users/:accountId/settings/heart-rate', async (request, response) => {
  const accountId = request.params.accountId;
  try {
    const settings = await readUserSettings(accountId);
    settings.heartRate = normalizeHeartRateSettings(request.body || {}, settings.heartRate || {});
    await writeUserSettings(accountId, settings);
    response.json(await heartRateSettingsFor(accountId, await readUserData(accountId)));
  } catch (error) {
    response.status(400).json({ error: error.message });
  }
});

app.get('/api/users/:accountId/export.csv', async (request, response) => {
  const data = withCalibratedStrain(await readUserData(request.params.accountId));
  response.type('text/csv').send(csvFor(data));
});

// Every read-modify-write of <account>.json goes through this per-account lock. The app now
// posts HealthKit changes from its background observer while a foreground full ingest or a
// Progressa fetch may be running; without the lock the last writer drops the other's rows.
const userDataLocks = new Map();
async function withUserDataLock(accountId, change) {
  const key = safeAccountId(accountId);
  const previous = userDataLocks.get(key) || Promise.resolve();
  const pending = previous.catch(() => {}).then(change);
  userDataLocks.set(key, pending);
  try { return await pending; }
  finally { if (userDataLocks.get(key) === pending) userDataLocks.delete(key); }
}

app.post('/api/users/:accountId/ingest', async (request, response) => {
  const started = performance.now();
  const incoming = normalizePayload(request.body);
  await withUserDataLock(request.params.accountId, async () => {
    const current = await readRawUserData(request.params.accountId);
    const now = new Date().toISOString();
    const next = {
      ...current,
      accountId: request.params.accountId,
      updatedAt: now,
      profile: { ...current.profile, ...incoming.profile },
      daily: mergeByDate(current.daily, incoming.daily),
      // A workout HealthKit reported deleted never comes back through a (stale) full sync.
      workouts: mergeById(current.workouts, withoutTombstoned(incoming.workouts, current)),
      integrations: { ...current.integrations, ...incoming.integrations },
      ...(incoming.workouts.some((workout) => workout?.source !== 'progressa') ? { lastHealthSyncAt: now } : {}),
    };
    await writeUserData(request.params.accountId, next);
    // The Vita apps read the body from here: tell them at once when it changed.
    const body = (data) => {
      const { weightKg, weightMeasuredAt, heightCm, birthYear, biologicalSex } = profileSummaryForMcp(data, {});
      return JSON.stringify([weightKg, weightMeasuredAt, heightCm, birthYear, biologicalSex]);
    };
    if (body(current) !== body(next)) vitaLive.notify(request.params.accountId, 'quantivita');
  });
  observability.log('info', 'sync_job_completed', 'Quantivita ingest completed', {
    correlation_id: request.correlationId,
    error_code: null,
    user_id_hash: userHash(request.params.accountId),
    duration_ms: performance.now() - started,
    metadata: {
      daily_count: incoming.daily.length,
      workout_count: incoming.workouts.length,
      progressa_workout_count: incoming.workouts.filter((workout) => workout.source === 'progressa').length,
    },
  });
  response.status(202).json({ ok: true, summary: summaryFor(await readUserData(request.params.accountId)) });
  // After responding: link new Watch runs and fetch missing Strava details (best effort, rate-limited).
  scheduleStravaSync(request.params.accountId, { force: true });
});

// Incremental HealthKit changes from the app's background observer (HKAnchoredObjectQuery):
// only new/updated workouts and deleted ids. Stores the raw Health workout and answers right
// away; Strava linking/details run after the response, Progressa and duplicate collapse
// apply at read time, so enrichment never delays the first insert.
app.post('/api/users/:accountId/healthkit/workouts', async (request, response) => {
  const accountId = request.params.accountId;
  const started = performance.now();
  const body = request.body || {};
  const upserts = (Array.isArray(body.upserts) ? body.upserts : []).map(normalizeWorkoutLog);
  const deletedIds = Array.isArray(body.deletedIds) ? body.deletedIds : [];
  if (upserts.length > 500 || deletedIds.length > 5000) {
    response.status(413).json({ error: 'Too many changes in one request; send them in batches.' });
    return;
  }
  const result = await withUserDataLock(accountId, async () => {
    const applied = applyHealthKitChanges(await readRawUserData(accountId), { upserts, deletedIds }, { mergeById });
    await writeUserData(accountId, applied.next);
    return applied;
  });
  const receivedMs = Date.now();
  const workoutEnds = upserts
    .map((workout) => Date.parse(workout.startTime) + 60_000 * Number(workout.elapsedDurationMinutes || workout.durationMinutes || 0))
    .filter(Number.isFinite);
  const observedAt = Date.parse(body.observedAt);
  observability.log('info', 'healthkit_changes_received', 'HealthKit workout changes stored', {
    correlation_id: request.correlationId,
    error_code: null,
    user_id_hash: userHash(accountId),
    duration_ms: performance.now() - started,
    metadata: {
      trigger: String(body.trigger || 'unknown').slice(0, 40),
      upsert_count: result.upserted.length,
      delete_count: result.deleted.length,
      observer_to_server_ms: Number.isFinite(observedAt) ? receivedMs - observedAt : null,
      workout_end_to_server_ms: workoutEnds.length ? receivedMs - Math.max(...workoutEnds) : null,
    },
  });
  response.status(202).json({ ok: true, upserted: result.upserted, deleted: result.deleted, receivedAt: result.next.lastHealthSyncAt });
  if (result.upserted.length) scheduleStravaSync(accountId, { force: true });
});

app.get('/api/users/:accountId/healthkit/sync-status', async (request, response) => {
  const accountId = request.params.accountId;
  const days = Math.min(90, Math.max(1, Number(request.query.days) || 14));
  const [data, accounts, cache] = await Promise.all([
    readRawUserData(accountId), readAccounts(), readEnrichment(accountId),
  ]);
  const account = accounts[safeAccountId(accountId)] || {};
  response.json({
    lastHealthSyncAt: data.lastHealthSyncAt ?? null,
    workouts: workoutSyncStatus(data.workouts, {
      links: cache.links, stravaConnected: Boolean(account.strava), progressaConnected: Boolean(account.progressa), days,
    }),
  });
});

const STRAVA_RUN_LINK_DAYS = 60;
const STRAVA_RUN_RETRY_MS = 3_600_000;
const STRAVA_RUN_MAX_ATTEMPTS = 6;
const STRAVA_SYNC_INTERVAL_MS = 10 * 60_000;
const STRAVA_DETAILS_PER_PASS = 10;
const stravaRunLinksInFlight = new Set();
const stravaSyncs = new Map();

/**
 * Server-side Strava upkeep: link Watch runs, then fetch the details of matched activities
 * the cache lacks. Runs after each sync and, at most every 10 minutes, on MCP reads, so
 * links and details also get backfilled when the app hasn't asked for them.
 */
function scheduleStravaSync(accountId, { force = false } = {}) {
  if (!accountId) return Promise.resolve();
  const key = safeAccountId(accountId);
  const previous = stravaSyncs.get(key);
  if (previous?.running) {
    // A forced request during a pass (e.g. new links from the app) gets one more pass after it.
    if (force) previous.again = true;
    return previous.promise;
  }
  if (!force && previous && Date.now() - previous.startedAt < STRAVA_SYNC_INTERVAL_MS) return Promise.resolve();
  const entry = { startedAt: Date.now(), running: true, again: false };
  entry.promise = (async () => {
    try {
      do {
        entry.again = false;
        try {
          await linkStravaRuns(accountId);
          await fetchMissingStravaDetails(accountId);
        } catch (error) {
          observability.log('warn', 'strava_run_link_failed', 'Strava sync for runs/details failed', {
            error_code: 'STRAVA-ENRICH-004', user_id_hash: userHash(accountId), metadata: { cause: error.message },
          });
        }
      } while (entry.again);
    } finally {
      entry.running = false;
    }
  })();
  stravaSyncs.set(key, entry);
  return entry.promise;
}

// One fetch per activity at a time, shared by the app's request and the background backfill.
const stravaDetailFetches = new Map();
function fetchStravaDetailsOnce(accountId, accessToken, activityId) {
  const key = `${safeAccountId(accountId)}:${activityId}`;
  if (stravaDetailFetches.has(key)) return stravaDetailFetches.get(key);
  const pending = (async () => {
    const existing = (await readEnrichment(accountId)).activities[activityId];
    if (existing && !needsDeviceNameRefresh(existing)) return existing;
    const record = await fetchAndBuildEnrichment(stravaRateLimiter, fetch, stravaApiBaseUrl, accessToken, activityId);
    await mutateEnrichmentCache(accountId, (latest) => { latest.activities[activityId] = record; });
    return record;
  })().finally(() => stravaDetailFetches.delete(key));
  stravaDetailFetches.set(key, pending);
  return pending;
}

async function fetchMissingStravaDetails(accountId) {
  const cache = await readEnrichment(accountId);
  const missing = [...new Set(Object.values(cache.links)
    .filter((link) => link?.status === 'matched' && link.stravaActivityId
      && (!cache.activities[link.stravaActivityId] || needsDeviceNameRefresh(cache.activities[link.stravaActivityId])))
    .sort((a, b) => String(b.lastAttemptAt || '').localeCompare(String(a.lastAttemptAt || '')))
    .map((link) => String(link.stravaActivityId)))].slice(0, STRAVA_DETAILS_PER_PASS);
  if (!missing.length) return;
  const accessToken = await validStravaAccessToken(accountId);
  if (!accessToken) return;
  for (const activityId of missing) {
    try {
      await fetchStravaDetailsOnce(accountId, accessToken, activityId);
    } catch (error) {
      observability.log('warn', 'strava_enrichment_fetch_failed', 'Fetching Strava activity enrichment failed', {
        error_code: 'STRAVA-ENRICH-002', user_id_hash: userHash(accountId), metadata: { cause: error.message },
      });
    }
  }
}

/**
 * Links runs that Strava did not write (e.g. Apple Watch runs) to the Strava activity with the
 * same start (±2 min) and distance (±3%). Writes only link entries in the enrichment cache;
 * health data is untouched. One activities list call covers all pending runs.
 */
async function linkStravaRuns(accountId) {
  const key = safeAccountId(accountId);
  if (stravaRunLinksInFlight.has(key)) return;
  stravaRunLinksInFlight.add(key);
  try {
    const accessToken = await validStravaAccessToken(accountId);
    if (!accessToken) return;
    const data = await readRawUserData(accountId);
    const cache = await readEnrichment(accountId);
    const since = Date.now() - STRAVA_RUN_LINK_DAYS * 86_400_000;
    const pending = (data.workouts || []).filter((workout) => {
      if (Number(workout?.typeCode) !== 1 || !(Number(workout.distanceMeters) > 0)) return false;
      if (workout.sourceBundleIdentifier === 'com.strava.stravaride') return false;
      const start = Date.parse(workout.startTime);
      if (!Number.isFinite(start) || start < since) return false;
      const link = cache.links[workout.id];
      if (!link) return true;
      return link.status === 'unmatched' && link.matchedBy === 'run-sync'
        && Number(link.attempts || 0) < STRAVA_RUN_MAX_ATTEMPTS
        && Date.now() - Date.parse(link.lastAttemptAt || 0) > STRAVA_RUN_RETRY_MS;
    });
    if (!pending.length) return;
    const starts = pending.map((workout) => Math.floor(Date.parse(workout.startTime) / 1000));
    const activities = [];
    for (let page = 1; page <= 3; page += 1) {
      const url = new URL('/api/v3/athlete/activities', stravaApiBaseUrl);
      url.searchParams.set('after', String(Math.min(...starts) - 7200));
      url.searchParams.set('before', String(Math.max(...starts) + 4 * 3600));
      url.searchParams.set('per_page', '100');
      url.searchParams.set('page', String(page));
      const batch = await fetchStravaJson(stravaRateLimiter, fetch, url, { headers: { authorization: `Bearer ${accessToken}` } });
      if (!Array.isArray(batch)) throw new Error('Strava activities list was not an array');
      if (!batch.length) break;
      activities.push(...batch);
      if (batch.length < 100) break;
    }
    const now = new Date().toISOString();
    const updates = {};
    for (const workout of pending) {
      const match = findRunMatch(activities, Math.floor(Date.parse(workout.startTime) / 1000), Number(workout.distanceMeters));
      updates[workout.id] = match
        ? { stravaActivityId: String(match.id), status: 'matched', matchedBy: 'run-sync', lastAttemptAt: now }
        : { status: 'unmatched', matchedBy: 'run-sync', attempts: Number(cache.links[workout.id]?.attempts || 0) + 1, lastAttemptAt: now };
    }
    await mutateEnrichmentCache(accountId, (latest) => {
      for (const [id, link] of Object.entries(updates)) {
        if (latest.links[id]?.status !== 'matched') latest.links[id] = link;
      }
    });
  } finally {
    stravaRunLinksInFlight.delete(key);
  }
}

app.post('/api/users/:accountId/observability/logs', (request, response) => {
  request.body = {
    ...(request.body || {}),
    user_id_hash: userHash(request.params.accountId),
  };
  observability.frontendLogHandler(request, response);
});

app.use((error, request, response, next) => {
  if (response.headersSent) { next(error); return; }
  // The detail goes to the log. Only an error that chose its own status has a message meant
  // for the client; anything unexpected is answered in general terms.
  const detail = error?.cause?.message ? `${error.message}: ${error.cause.message}` : error?.message;
  observability.log('error', 'request_failed', detail || 'Request failed', {
    error_code: error?.code || null,
    metadata: { path: request.path },
  });
  const status = Number.isInteger(error?.status) && error.status >= 400 && error.status < 600 ? error.status : null;
  response.status(status || 500).json({ error: status ? error.message : 'Internal server error' });
});

app.listen(port, '0.0.0.0', () => {
  observability.log('info', 'service_started', `Quantivita server listening on ${port}`, {
    error_code: null,
    metadata: { port },
  });
});

async function handleMcpSdk(request, response) {
  if (!originAllowed(request)) {
    response.status(403).json({ error: 'Origin is not allowed' });
    return;
  }

  const sessionId = request.get('mcp-session-id') || '';
  let transport = sessionId ? mcpSdkTransports.get(sessionId) : null;
  const message = request.body || {};
  if (!transport && message.method && message.method !== 'initialize') {
    const auth = await authForMcpMessage(request, message);
    if (!auth.ok && mcpMethodRequiresAuth(message.method)) {
      mcpAuthError(response, auth);
      return;
    }
    const result = await handleMcpMessage(message, auth.accountId);
    if (result.sessionId) response.set('Mcp-Session-Id', result.sessionId);
    response
      .type('text/event-stream')
      .send(`event: message\ndata: ${JSON.stringify(result.body)}\n\n`);
    return;
  }
  if (!transport) {
    const auth = await mcpAuthContext(request);
    const server = createQuantivitaMcpServer(auth.ok ? auth.accountId : '');
    transport = new StreamableHTTPServerTransport({
      sessionIdGenerator: () => crypto.randomUUID(),
      onsessioninitialized: (newSessionId) => {
        mcpSdkTransports.set(newSessionId, transport);
      },
    });
    transport.onclose = () => {
      if (transport.sessionId) mcpSdkTransports.delete(transport.sessionId);
    };
    await server.connect(transport);
  }

  await transport.handleRequest(request, response, request.body);
}

function createQuantivitaMcpServer(accountId) {
  const server = new McpServer(
    { name: 'quantivita-healthdata', version: '0.2.0' },
    {
      capabilities: { tools: {} },
      instructions: 'Health and workout data is read-only. Training plans are strength only (no runs, rides or hybrid plans): call get_plan_schema, then validate_plan (dry run) and show its preview; '
        + 'create drafts with create_plan or replace_plan (template form preferred) and edit with update_plan; edits to plans the user owns or reviewed '
        + 'become proposals they accept in the Progressa app. get_plan_events reports what the user did; get_week_progress gives the weekly goals calendar. '
        + 'delete_plan only removes an unreviewed draft this assistant created; archive any other plan instead (update_plan, op: archive_plan). '
        + 'update_plan, op: schedule_plan schedules the plan\'s sessions (startDate must be a Monday); it only applies directly once the plan is '
        + 'reviewed and the user turned on "assistant may schedule reviewed plans" in Progressa, otherwise it becomes a proposal. '
        + 'op: unschedule_plan removes its future sessions and puts it back to draft. '
        + 'Nutrition (Vitaplate): get_nutrition_plan and get_food_log read what the app uploaded; validate_nutrition_plan is a dry run and '
        + 'propose_nutrition_plan leaves a proposal the user accepts in Vitaplate. Nutrition numbers are an estimate, not medical advice.',
    },
  );

  server.registerTool(
    'search',
    {
      title: 'Search Quantivita healthdata',
      description:
        'Search Quantivita health documents by keyword, metric, date, workout, sleep, strain, readiness, recovery, or Progressa exercise details.',
      inputSchema: { query: z.string() },
      outputSchema: searchOutputZodSchema(),
      annotations: { readOnlyHint: true, destructiveHint: false, openWorldHint: false },
    },
    async ({ query }) => {
      if (!accountId) return mcpAuthRequiredToolResult();
      return mcpToolOutput(normalizeSearchResult(searchHealthDocuments(
        await mcpData(accountId),
        { query },
      )));
    },
  );

  server.registerTool(
    'fetch',
    {
      title: 'Fetch Quantivita health document',
      description: 'Fetch a full Quantivita health document by id returned from search. daily:YYYY-MM-DD is one day; '
        + 'summary:latest is very large (a year of rows, several MB): for a metric trend use get_metric_history instead.',
      inputSchema: { id: z.string() },
      outputSchema: fetchOutputZodSchema(),
      annotations: { readOnlyHint: true, destructiveHint: false, openWorldHint: false },
    },
    async ({ id }) => {
      if (!accountId) return mcpAuthRequiredToolResult();
      return mcpToolOutput(normalizeFetchDocument(fetchHealthDocument(
        await mcpData(accountId),
        id,
      )));
    },
  );

  server.registerTool(
    'get_workouts',
    {
      title: 'Get workouts',
      description: 'Workout list (id, title, metadata incl. type, duration, energy, average HR, power). Default: last 30 days; set all=true or from/to for older history. '
        + 'Copies of the same activity (Apple Health, Strava, Zwift, Progressa: same sport, start within 3 min; untyped "Workout" rows with the same span as a typed one) '
        + 'are collapsed into one item whose duplicateSources lists the other ids. Workouts shorter than minDurationMinutes (default 2) are left out as noise, except Progressa logs with at least one set: those stay, marked belowMinDuration. Any Progressa log without real sets (0 kg volume and no set with reps or weight) is marked emptyLog: true with a logNote, whatever its duration; the Quantivita app does not list such logs. '
        + 'Runs carry metadata.running (speed, cadence, power, stride length, ground contact time, vertical oscillation) and swims metadata.swimming (distance, strokes, pool length, lengths, pace per 100 m, SWOLF), both from Apple Health; a value the watch did not record is null. '
        + 'Use get_workout_details with an id for splits, heart rate and segments.',
      inputSchema: {
        from: z.string().optional(),
        to: z.string().optional(),
        all: z.boolean().optional(),
        limit: z.number().int().positive().optional(),
        minDurationMinutes: z.number().min(0).optional().describe('Leave out workouts shorter than this (default 2; 0 keeps all). Progressa logs without a duration are kept.'),
        includeDuplicates: z.boolean().optional().describe('Debugging: list every stored copy instead of collapsing duplicates (default false).'),
      },
      outputSchema: {
        workouts: z.array(z.record(z.string(), z.unknown())),
        filtered: z.record(z.string(), z.unknown()).optional(),
      },
      annotations: { readOnlyHint: true, destructiveHint: false, openWorldHint: false },
    },
    async (args) => {
      if (!accountId) return mcpAuthRequiredToolResult();
      return mcpToolOutput(workoutsForMcp(await mcpData(accountId), args, await stravaLinksFor(accountId)));
    },
  );

  server.registerTool('get_progress_index', {
    title: 'Progress Index',
    description: 'Compare the best estimated 1RM on the first and last logged days per exercise. Dates are inclusive UTC workout dates.',
    inputSchema: { from: z.string().optional(), to: z.string().optional() },
    annotations: { readOnlyHint: true, destructiveHint: false },
  }, async args => accountId ? mcpToolOutput(await progressIndex(accountId, args)) : mcpAuthRequiredToolResult());

  server.registerTool(
    'get_workout_details',
    {
      title: 'Get workout details',
      description:
        'Get one complete workout by id (from get_workouts). Strength: exercises, sets, reps, weight, RIR, side, warm-up status, volume; in quantivitaDerived.progressaStrength each exercise has muscleGroup and secondaryMuscleGroups (from its name), and setsByMuscleGroup gives per group the direct sets, secondary sets and weighted sets (direct plus half of secondary). '
        + 'Runs/walks: quantivitaDerived.kilometerSplits.splits has pace (min/km and m:ss), avgHeartRate, maxHeartRate, walkSeconds and stopSeconds per km; '
        + 'the distance after the last full km is a final split with partial: true. '
        + 'quantivitaDerived.segments lists contiguous run, walk (below 1.9 m/s) and stop (below 0.8 m/s) stretches with distance, speed and heart rate. '
        + 'quantivitaDerived.running (runs): distance, average/max speed, cadence (steps/min), average/max running power, stride length, ground contact time and vertical oscillation from Apple Health. '
        + 'quantivitaDerived.swimming (swims): distance, stroke count, pool or open water, pool length, pace per 100 m, strokes per length, stroke rate, average SWOLF (seconds + strokes per length, pool only) and laps, one row per length with stroke style, strokes and SWOLF. Fields the watch did not record are null, never estimated. '
        + 'duplicateSources lists the other recordings of the same session, never the workout itself. '
        + 'Top-level fields are the raw synced recording (e.g. avgPowerWatts stays null when the device recorded none); quantivitaDerived is leading and fills HR/power/cadence from Strava where available (metricsSource says which). '
        + 'Raw per-sample arrays (top-level heartRateSamples/speedSamples/powerSamples/cadenceSamples/runningPowerSamples/swimLaps and stravaEnrichment.streams) are left out by default (streamsOmitted lists them); pass includeStreams: true to get them. '
        + 'Heart-rate zones: timeInZonesSeconds and heartRateSamples.zoneMinutes use the same zones (get_heart_rate_zones) and samples; heartRateZoneContext names them; Strava\'s own HR zones are in heartRateSamples.stravaZoneMinutes. '
        + "powerSamples.zoneMinutes is Strava's own power distribution (its buckets, from the FTP set in Strava), not a Quantivita model. "
        + 'A final partial split shorter than 50 m has pace null and a note (too short for a meaningful pace); a split without heart-rate samples has a note. '
        + 'Use this for analysing a single session; use get_metric_history for trends across days.',
      inputSchema: {
        workoutId: z.string(),
        includeStreams: z.boolean().optional().describe('Also return raw per-sample arrays (heartRateSamples, speedSamples, Strava streams). Default false: large.'),
      },
      outputSchema: { workout: z.record(z.string(), z.unknown()) },
      annotations: { readOnlyHint: true, destructiveHint: false, openWorldHint: false },
    },
    async ({ workoutId, includeStreams }) => {
      if (!accountId) return mcpAuthRequiredToolResult();
      return mcpToolOutput(await workoutDetailsForMcp(
        await mcpData(accountId),
        workoutId,
        accountId,
        { includeStreams: includeStreams === true },
      ));
    },
  );

  server.registerTool(
    'get_profile',
    {
      title: 'Get profile',
      description: 'Profile basics with the source of each field: weightKg and weightMeasuredAt (latest weight-history entry, profile value as fallback), '
        + 'heightCm, birthYear, age, biologicalSex, bmi, and maxHeartRate with maxHeartRateSource/maxHeartRateWorkoutId/maxHeartRateDate (same values as get_heart_rate_zones). '
        + "Use this instead of fetch('summary:latest') for weight, height, age or max heart rate.",
      inputSchema: {},
      annotations: { readOnlyHint: true, destructiveHint: false, openWorldHint: false },
    },
    async () => {
      if (!accountId) return mcpAuthRequiredToolResult();
      const data = await mcpData(accountId);
      return mcpToolOutput(profileSummaryForMcp(data, await heartRateSettingsFor(accountId, data)));
    },
  );

  server.registerTool(
    'get_heart_rate_zones',
    {
      title: 'Get heart-rate zones',
      description: 'Heart-rate zones (5 zones), max heart rate, lactate threshold HR and easy ceiling (default 150 bpm). '
        + 'Use with get_workout_details, whose timeInZonesSeconds and timeAboveEasyCeilingSeconds use these zones. '
        + 'maxHeartRateSource says whether max HR was set by the user or estimated (highest heart rate held 15 s in a cardio workout of the last year; maxHeartRateWorkoutId/maxHeartRateDate name that workout).',
      inputSchema: {},
      annotations: { readOnlyHint: true, destructiveHint: false, openWorldHint: false },
    },
    async () => {
      if (!accountId) return mcpAuthRequiredToolResult();
      return mcpToolOutput(await heartRateSettingsFor(accountId, await readUserData(accountId)));
    },
  );

  server.registerTool(
    'get_metric_history',
    {
      title: 'Get metric history',
      description: "Trend of one daily health metric (VO2max, resting HR, HRV, body mass, sleep, recovery, strain) over a date range. The running* and swimming* metrics come from that day's synced Apple Health workouts (distance and stroke count are day totals, the rest duration-weighted means; only days with such a session have a value). Use this for any question about how a metric changed over time instead of fetch('summary:latest'), which is several MB. Default range: the last 90 days. aggregate=week (ISO weeks, Monday start) or month returns mean/min/max/count per period (periodStart/periodEnd are calendar bounds; a period cut by from/to has partial: true and coveredFrom/coveredTo); days without a measurement are skipped, never zero-filled. Values are rounded to 2 decimals.",
      inputSchema: {
        metric: z.enum(Object.keys(METRIC_HISTORY_METRICS)),
        from: z.string().optional().describe('Inclusive start date, YYYY-MM-DD. Default: 90 days before to.'),
        to: z.string().optional().describe('Inclusive end date, YYYY-MM-DD. Default: today.'),
        aggregate: z.enum(METRIC_HISTORY_AGGREGATES).optional().describe('none (daily values, default), week or month.'),
      },
      annotations: { readOnlyHint: true, destructiveHint: false, openWorldHint: false },
    },
    async (args) => {
      if (!accountId) return mcpAuthRequiredToolResult();
      const data = await mcpData(accountId);
      return mcpToolOutput(metricHistory(data.daily, args, Date.now(), data.workouts));
    },
  );

  server.registerTool(
    'get_weight_history',
    {
      title: 'Get weight history',
      description:
        'Get body weight (kg) history entries by date. Set range to 7d/30d/90d/180d/365d, or provide from/to. Returns all history by default.',
      inputSchema: {
        from: z.string().optional(),
        to: z.string().optional(),
        range: z.enum(['7d', '30d', '90d', '180d', '365d']).optional(),
        limit: z.number().int().positive().optional(),
      },
      outputSchema: weightHistoryOutputZodSchema(),
      annotations: { readOnlyHint: true, destructiveHint: false, openWorldHint: false },
    },
    async (args) => {
      if (!accountId) return mcpAuthRequiredToolResult();
      return mcpToolOutput(weightHistoryForMcp(await mcpData(accountId), args));
    },
  );
  server.registerTool(
    'get_body_measurements',
    {
      title: 'Get body measurements',
      description: 'All body measurements by date: weight (kg) and height (cm) from Apple Health, plus weight, body fat (%) and chest, waist, hips, neck, arm and thigh circumferences (cm) logged in Progressa. `latest` has the newest value per type. Filter with types, range (7d/30d/90d/180d/365d) or from/to.',
      inputSchema: {
        types: z.array(z.enum(BODY_MEASUREMENT_TYPES)).optional(),
        from: z.string().optional(),
        to: z.string().optional(),
        range: z.enum(['7d', '30d', '90d', '180d', '365d']).optional(),
        limit: z.number().int().positive().optional(),
      },
      annotations: { readOnlyHint: true, destructiveHint: false, openWorldHint: false },
    },
    async (args) => {
      if (!accountId) return mcpAuthRequiredToolResult();
      return mcpToolOutput(await bodyMeasurementsForMcp(accountId, args));
    },
  );

  registerTrainingPlanTools(server, accountId);

  return server;
}

// --- Training plan MCP tools (docs/design/plans/PLANS_HANDOFF.md) -------------------------------
// Claude may create drafts and edit or delete its own unreviewed drafts directly. Every other plan
// change becomes a proposal the user accepts in the app, and every other plan can only be archived
// (update_plan, op: archive_plan) over MCP — never deleted outright. schedule_plan is a further
// exception on top of that: it only ever applies directly once a plan has been reviewed AND the
// user turned on "assistant may schedule reviewed plans" — never on a plan that was never
// reviewed, even Claude's own draft. No tool writes to the log.

const PLAN_CREATE_GUIDANCE =
  'Plans are strength only: runs, rides and hybrid plans are refused. '
  + 'Before calling, show the plan to the user in the conversation and ask whether to put it in Progressa. '
  + 'Use list_exercises first and reuse the user\'s exercise names. The plan arrives as a draft the user reviews in the app; '
  + 'it is never scheduled or logged by this tool.';

const planExerciseJson = {
  type: 'object',
  properties: {
    exercise: { type: 'string', description: 'Exercise name; reuse a name from list_exercises when possible.' },
    sets: { type: 'integer', minimum: 1, maximum: 10 },
    repMin: { type: 'integer', minimum: 1, maximum: 50 },
    repMax: { type: 'integer', minimum: 1, maximum: 50 },
    targetRIR: { type: 'integer', minimum: 0, maximum: 5 },
    notes: { type: 'string', maxLength: 500 },
  },
  required: ['exercise', 'sets', 'repMin'],
};
const planDayJson = {
  type: 'object',
  properties: {
    week: { type: 'integer', minimum: 1, maximum: 24 },
    weekday: { type: 'string', enum: WEEKDAYS, description: 'Training day; scheduling uses it.' },
    name: { type: 'string', maxLength: 60 },
    kind: { type: 'string', enum: ['strength'] },
    notes: { type: 'string', maxLength: 500 },
    exercises: { type: 'array', items: planExerciseJson, maxItems: 15 },
  },
  required: ['week', 'name'],
};
const planTemplateFormJson = {
  templates: { type: 'object', description: 'Template form: named sessions { key: { name, exercises, notes? } }.', additionalProperties: true },
  pattern: { type: 'array', description: 'Template form: [{ weekday, template, weeks?: "1-4" | [4,8] | "all", set?: { name, notes, exercises } }].', items: { type: 'object' } },
  rules: {
    type: 'array', items: { type: 'object' },
    description: 'Template form: { kind: deload, weeks, setDelta: -1 } | { kind: capSets, template, weeks, max } | '
      + '{ kind: series, template, field: name|notes, values: [per week from week 1] } | '
      + '{ kind: set, template?, weeks, set } | { kind: skip, template, weeks }.',
  },
  overrides: { type: 'array', items: { type: 'object' }, description: 'Template form: [{ week, weekday, replace: templateKey | session } | { week, weekday, remove: true } | { week, weekday, set }].' },
  startDate: { type: 'string', format: 'date', description: 'Monday the plan should start (YYYY-MM-DD); shown when scheduling.' },
};

const PLAN_SCHEMA_EXAMPLE = {
  name: 'Push / Pull / Legs', type: 'strength', weeks: 4, startDate: '2027-01-04',
  templates: {
    push: { name: 'Push', exercises: [{ exercise: 'Chest Press', sets: 3, repMin: 8, repMax: 12, targetRIR: 2 }] },
    pull: { name: 'Pull', exercises: [{ exercise: 'Lat Pulldown', sets: 3, repMin: 8, repMax: 12, targetRIR: 2 }] },
    legs: { name: 'Legs', exercises: [{ exercise: 'Leg Press', sets: 4, repMin: 8, repMax: 12, targetRIR: 2 }] },
  },
  pattern: [{ weekday: 'mon', template: 'push' }, { weekday: 'wed', template: 'pull' }, { weekday: 'fri', template: 'legs' }],
  rules: [{ kind: 'series', template: 'legs', field: 'notes', values: ['Start light', 'Add 2.5 kg', 'Add 2.5 kg'] }, { kind: 'deload', weeks: [4], setDelta: -1 }],
};
const planChangeJson = {
  type: 'object',
  description:
    'One edit. op is one of: rename_plan {name}; set_progression_note {note}; archive_plan; '
    + 'schedule_plan {startDate?: YYYY-MM-DD (must be a Monday; defaults to the plan\'s own startDate, else the next Monday), replacesPlanIds?: [planId] (defaults to the plan\'s own replacesPlanIds)}; '
    + 'unschedule_plan; '
    + 'update_day {target, name?, notes?, weekday?, kind?: "strength"}; add_day {weeks?, day}; remove_day {target}; '
    + 'add_exercise {target, exercise, position?}; remove_exercise {target, exercise}; '
    + 'update_exercise {target, exercise, sets?, repMin?, repMax?, targetRIR?, notes?}; '
    + 'replace_exercise {target, exercise, with, sets?, repMin?, repMax?, targetRIR?}; '
    + 'reorder_exercises {target, order: [names]}; move_session {sessionId, date: YYYY-MM-DD}. '
    + 'Only strength can be added. Older plans may still have running, cycling or hybrid days: rename, reschedule or remove those, or turn one '
    + 'into a strength day with update_day {kind: "strength"} (drops its running or cycling target) and add_exercise. '
    + 'target = dayId, or dayName with optional weeks: [3,4,5] (default all weeks). '
    + 'schedule_plan must be the only change in the call, and only applies directly (mode=applied) when the plan has '
    + 'already been reviewed AND the user turned on "assistant may schedule reviewed plans" in Progressa — unlike every '
    + 'other op, it is never applied directly on a plan that was never reviewed, even one this assistant created.',
  properties: { op: { type: 'string', enum: CHANGE_OPS } },
  required: ['op'],
  additionalProperties: true,
};

function planToolDefinitions() {
  const readOnly = { readOnlyHint: true, destructiveHint: false, openWorldHint: false };
  const write = { readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: false };
  return [
    {
      name: 'list_plans', title: 'List training plans', annotations: readOnly,
      description: 'List the user\'s training plans (shown in the Progressa app) with status, schedule range, progress and whether edits apply directly or as a proposal.',
      inputSchema: { type: 'object', properties: { status: { type: 'string', enum: ['draft', 'scheduled', 'archived'] } }, additionalProperties: false },
      zod: { status: z.enum(['draft', 'scheduled', 'archived']).optional() },
    },
    {
      name: 'get_plan', title: 'Get training plan', annotations: readOnly,
      description: 'Get one training plan: its revision (needed for update_plan) and latest proposal status. view=summary gives per-week totals only; '
        + 'view=full (default) every day, exercise and scheduled session; week limits full to one week.',
      inputSchema: { type: 'object', properties: { planId: { type: 'string' }, view: { type: 'string', enum: ['summary', 'full'] }, week: { type: 'integer', minimum: 1 } }, required: ['planId'], additionalProperties: false },
      zod: { planId: z.string(), view: z.enum(['summary', 'full']).optional(), week: z.number().int().min(1).optional() },
    },
    {
      name: 'list_exercises', title: 'List exercises', annotations: readOnly,
      description: 'The user\'s exercise library (exercises they logged or already use in plans), most logged first. Use these names in plans so progress stays linked. Each has muscleGroup (Chest, Back, Shoulders, Arms, Legs, Glutes or Core; null when the name does not tell) and secondaryMuscleGroups, both derived from the exercise name.',
      inputSchema: { type: 'object', properties: { query: { type: 'string' }, limit: { type: 'integer', minimum: 1, maximum: 200 } }, additionalProperties: false },
      zod: { query: z.string().optional(), limit: z.number().int().min(1).max(200).optional() },
    },
    {
      name: 'create_plan', title: 'Create training plan', annotations: write,
      description: `Create a training plan in Progressa as a draft for the user to review. ${PLAN_CREATE_GUIDANCE} `
        + 'Call get_plan_schema once and validate_plan first. Prefer the template form (templates + pattern + rules + overrides): '
        + 'the server expands it into every week. The explicit form (days with week + weekday) also works.',
      inputSchema: planInputSchema(),
      zod: planInputZod(),
    },
    {
      name: 'validate_plan', title: 'Validate training plan (dry run)', annotations: readOnly,
      description: 'Dry run of create_plan: same input, nothing is saved. Returns the expanded weeks (sessions, strength count), '
        + 'warnings, unmapped exercise names and every validation error at once. Show this preview to the user before create_plan.',
      inputSchema: planInputSchema(),
      zod: planInputZod(),
    },
    {
      name: 'get_plan_schema', title: 'Training plan schema', annotations: readOnly,
      description: 'Plans are strength only. JSON Schema, allowed values (kinds, weekdays, rules) and a complete template-form example for create_plan / validate_plan.',
      inputSchema: { type: 'object', properties: {}, additionalProperties: false },
      zod: {},
    },
    {
      name: 'replace_plan', title: 'Replace training plans', annotations: write,
      description: `Create a new draft that replaces existing plans. ${PLAN_CREATE_GUIDANCE} `
        + 'Same input as create_plan plus replacesPlanIds. Nothing is archived yet: when the user keeps or schedules the new plan in Progressa, '
        + 'the replaced plans are archived (their upcoming sessions removed). If the user deletes the new draft, nothing changes.',
      inputSchema: planInputSchema({ replacesPlanIds: { type: 'array', items: { type: 'string' }, minItems: 1, maxItems: 10 } }, ['replacesPlanIds']),
      zod: { ...planInputZod(), replacesPlanIds: z.array(z.string()).min(1) },
    },
    {
      name: 'get_plan_events', title: 'Training plan events', annotations: readOnly,
      description: 'What happened to plans since a time: created, updated, proposals accepted or dismissed, kept, edited, scheduled or deleted by the user in the app, archived by a replacement. Newest last.',
      inputSchema: { type: 'object', properties: { since: { type: 'string', description: 'ISO time; omit for the latest events' }, planId: { type: 'string' }, limit: { type: 'integer', minimum: 1, maximum: 200 } }, additionalProperties: false },
      zod: { since: z.string().optional(), planId: z.string().optional(), limit: z.number().int().min(1).max(200).optional() },
    },
    {
      name: 'get_week_progress', title: 'Weekly training progress', annotations: readOnly,
      description: 'Progress calendar per training week since trackingStart: seven day statuses (done, planned, rest, missed; strengthDone says whether strength was trained), strength sessions, runs (km), rides, '
        + 'strengthOk (>= 2 strength), runOk (1 run >= 10 km or 2 runs >= 5 km), weekOk, and the strength streak. Duplicate copies of one activity count once.',
      inputSchema: { type: 'object', properties: { trackingStart: { type: 'string', format: 'date' } }, additionalProperties: false },
      zod: { trackingStart: z.string().optional() },
    },
    {
      name: 'update_plan', title: 'Edit training plan', annotations: write,
      description:
        'Edit any training plan with small operations. Only strength days can be added. On a draft this assistant created that the user has not reviewed or edited, '
        + 'changes apply directly (mode=applied). On every other plan nothing changes yet: a proposal is created that the user accepts '
        + 'or dismisses in the app (mode=proposed); a newer proposal replaces an open one. Days that already happened are never changed. '
        + 'schedule_plan is the exception: it only applies directly once the plan is reviewed and the user turned on '
        + '"assistant may schedule reviewed plans" in Progressa — never on a plan that was never reviewed, even one this assistant created. '
        + 'Pass baseRevision from get_plan. Confirm the edits with the user in the conversation first.',
      inputSchema: {
        type: 'object',
        properties: {
          planId: { type: 'string' },
          baseRevision: { type: 'integer' },
          changes: { type: 'array', items: planChangeJson, minItems: 1, maxItems: 50 },
          summary: { type: 'string', maxLength: 200, description: 'One sentence for the user explaining why, shown in the app.' },
        },
        required: ['planId', 'baseRevision', 'changes'],
        additionalProperties: false,
      },
      zod: {
        planId: z.string(), baseRevision: z.number().int(),
        changes: z.array(z.object({ op: z.string() }).passthrough()), summary: z.string().optional(),
      },
    },
    {
      name: 'delete_plan', title: 'Delete training plan', annotations: { ...write, destructiveHint: true },
      description: 'Permanently delete a training plan. Only works on a draft this assistant created that the user has not reviewed or '
        + 'edited yet — every other plan must be archived instead (update_plan, op: archive_plan) or deleted by the user in Progressa. '
        + 'Pass baseRevision from get_plan. Confirm with the user first.',
      inputSchema: {
        type: 'object',
        properties: { planId: { type: 'string' }, baseRevision: { type: 'integer' } },
        required: ['planId', 'baseRevision'],
        additionalProperties: false,
      },
      zod: { planId: z.string(), baseRevision: z.number().int() },
    },
    {
      name: 'reschedule_sessions', title: 'Move planned sessions', annotations: write,
      description: 'Propose moving upcoming scheduled sessions of a plan to other dates. Always a proposal the user accepts in the app.',
      inputSchema: {
        type: 'object',
        properties: {
          planId: { type: 'string' },
          baseRevision: { type: 'integer' },
          moves: { type: 'array', items: { type: 'object', properties: { sessionId: { type: 'string' }, date: { type: 'string', format: 'date' } }, required: ['sessionId', 'date'] }, minItems: 1 },
          summary: { type: 'string', maxLength: 200 },
        },
        required: ['planId', 'baseRevision', 'moves'],
        additionalProperties: false,
      },
      zod: {
        planId: z.string(), baseRevision: z.number().int(),
        moves: z.array(z.object({ sessionId: z.string(), date: z.string() })), summary: z.string().optional(),
      },
    },
    ...nutritionToolDefinitions({ readOnly, write }),
  ];
}

const NUTRITION_GUIDANCE = 'The numbers are an estimate, not medical advice. Never go below the floor get_nutrition_plan reports '
  + '(the person\'s resting energy as Vitaplate calculated it).';

function nutritionPlanSchema(extra = {}) {
  return {
    type: 'object',
    properties: {
      restDayMaximum: { type: 'number', description: `Maximum kcal on a rest day (${KCAL_BOUNDS.min}-${KCAL_BOUNDS.max}, and not below the floor).` },
      trainingExtra: { type: 'number', description: 'Extra kcal on a training day (0-2000). Default 0.' },
      trainingWeekdays: { type: 'array', items: { type: 'integer', minimum: 1, maximum: 7 }, description: 'ISO weekdays that are training days: 1 is Monday, 7 is Sunday.' },
      proteinGrams: { type: 'number', description: 'Protein per day in grams.' },
      fatGrams: { type: 'number', description: 'Fat per day in grams. Carbs are what is left of the maximum.' },
      ...extra,
    },
    required: ['restDayMaximum', 'proteinGrams', 'fatGrams'],
    additionalProperties: false,
  };
}
function nutritionPlanZod(extra = {}) {
  return {
    restDayMaximum: z.number(), trainingExtra: z.number().optional(), trainingWeekdays: z.array(z.number().int()).optional(),
    proteinGrams: z.number(), fatGrams: z.number(), ...extra,
  };
}

// Vitaplate (the food app). The app is the source of truth: these tools read what it
// uploaded and can only leave a proposal for the person to answer there.
function nutritionToolDefinitions({ readOnly, write }) {
  return [
    {
      name: 'get_nutrition_plan', title: 'Nutrition plan (Vitaplate)', annotations: readOnly,
      description: 'The person\'s Vitaplate nutrition plan as the app last reported it: kcal maximum on rest and training days, training weekdays, '
        + 'protein, fat and carbs in grams, the floor a plan may not go below, and the plan proposal that is waiting for an answer, if any. '
        + 'connected is false when Vitaplate has not been linked to this account yet.',
      inputSchema: { type: 'object', properties: {}, additionalProperties: false },
      zod: {},
    },
    {
      name: 'validate_nutrition_plan', title: 'Validate nutrition plan (dry run)', annotations: readOnly,
      description: `Dry run of propose_nutrition_plan: same numbers, nothing is saved. Returns what the plan means on a rest day and on a training day, or every problem at once. Show this preview to the user first. ${NUTRITION_GUIDANCE}`,
      inputSchema: nutritionPlanSchema(),
      zod: nutritionPlanZod(),
    },
    {
      name: 'propose_nutrition_plan', title: 'Propose nutrition plan', annotations: write,
      description: 'Leave a nutrition plan proposal for the person to accept or dismiss in Vitaplate. It never changes their plan by itself, and it replaces '
        + `an earlier proposal that is still open. Call validate_nutrition_plan first and show its preview. ${NUTRITION_GUIDANCE}`,
      inputSchema: nutritionPlanSchema({ reason: { type: 'string', maxLength: 600, description: 'One or two sentences for the person: why this plan. Shown in Vitaplate.' } }),
      zod: nutritionPlanZod({ reason: z.string().optional() }),
    },
    {
      name: 'get_food_log', title: 'Logged food (Vitaplate)', annotations: readOnly,
      description: 'What the person logged in Vitaplate per day: totals (kcal, protein, carbs, fat in grams) next to that day\'s maximum, and averages over the days that have a log. '
        + 'Defaults to the last 14 days; at most 400 days. detail "entries" adds every logged item with its meal. A day that is missing has no log, which is not the same as eating nothing.',
      inputSchema: {
        type: 'object',
        properties: { from: { type: 'string', format: 'date' }, to: { type: 'string', format: 'date' }, detail: { type: 'string', enum: ['totals', 'entries'] } },
        additionalProperties: false,
      },
      zod: { from: z.string().optional(), to: z.string().optional(), detail: z.enum(['totals', 'entries']).optional() },
    },
  ];
}

/** True when a Vitaplate app is signed in on this account. */
async function vitaplateLinked(accountId) {
  return Boolean((await readAccounts())[safeAccountId(accountId)]?.appTokens?.vitaplate?.length);
}

async function callNutritionTool(accountId, name, args, sourceClient) {
  switch (name) {
    case 'get_nutrition_plan': {
      const doc = await readNutritionDoc(accountId);
      const plan = doc.current?.plan || null;
      const proposal = openNutritionProposal(doc);
      return {
        connected: await vitaplateLinked(accountId),
        plan,
        days: plan ? nutritionPlanPreview(plan) : null,
        floorKcal: doc.current?.floorKcal ?? null,
        reportedAt: doc.current?.updatedAt ?? null,
        openProposal: proposal ? { ...proposal, days: nutritionPlanPreview(proposal.plan) } : null,
        recentProposals: doc.proposals.filter((item) => item.status !== 'open').slice(-5)
          .map(({ id, status, plan: proposed, reason, createdAt, resolvedAt }) => ({ id, status, plan: proposed, reason, createdAt, resolvedAt })),
        note: 'An estimate, not medical advice.',
      };
    }
    case 'validate_nutrition_plan': {
      const doc = await readNutritionDoc(accountId);
      const plan = validateNutritionPlan(args, { floorKcal: doc.current?.floorKcal });
      return {
        valid: true, saved: false, plan, days: nutritionPlanPreview(plan), floorKcal: doc.current?.floorKcal ?? null, currentPlan: doc.current?.plan || null,
        message: 'Nothing was saved. Show this preview to the user; call propose_nutrition_plan with the same numbers after they agree.',
      };
    }
    case 'propose_nutrition_plan': {
      const { proposal } = await mutateNutrition(accountId, (doc) => {
        const result = proposeNutritionPlan(doc, args);
        result.proposal.createdBy = sourceClient || null;
        return result;
      });
      // Vitaplate hears at once that a proposal is waiting.
      vitaLive.notify(accountId, 'vitaplate');
      return {
        proposalId: proposal.id, status: proposal.status, plan: proposal.plan, days: nutritionPlanPreview(proposal.plan),
        message: await vitaplateLinked(accountId)
          ? 'The proposal is waiting in Vitaplate. The plan changes only when the person accepts it there.'
          : 'The proposal is saved, but Vitaplate is not linked to this account yet. The person sees it after they connect Vitaplate under Plan.',
      };
    }
    case 'get_food_log': {
      const range = dateRange(args);
      const [doc, days] = await Promise.all([readNutritionDoc(accountId), readFoodDays(accountId, range)]);
      const plan = doc.current?.plan || null;
      const rows = days.map((day) => ({
        date: day.date, ...dayTotals(day.entries), maximumKcal: maximumFor(plan, day.date), entryCount: day.entries.length,
        ...(args.detail === 'entries' ? { entries: day.entries } : {}),
      }));
      const average = {};
      for (const key of ['kcal', 'protein', 'carbs', 'fat']) {
        average[key] = rows.length ? Math.round(rows.reduce((sum, row) => sum + row[key], 0) / rows.length * 10) / 10 : null;
      }
      return {
        ...range, daysWithLog: rows.length, average, days: rows,
        note: 'Only days with a log are listed and averaged. The maximum is the one of the current plan, also for older days.',
      };
    }
    default:
      throw new Error(`Unknown MCP tool: ${name}`);
  }
}
const NUTRITION_TOOL_NAMES = new Set(['get_nutrition_plan', 'validate_nutrition_plan', 'propose_nutrition_plan', 'get_food_log']);

const PLAN_TOOL_NAMES = new Set(planToolDefinitions().map((tool) => tool.name));

function planInputSchema(extraProps = {}, extraRequired = []) {
  return {
    type: 'object',
    properties: {
      name: { type: 'string', maxLength: 60 },
      type: { type: 'string', enum: ['strength'], description: 'Always strength: runs, rides and hybrid plans are refused.' },
      weeks: { type: 'integer', minimum: 1, maximum: 24 },
      sessionsPerWeek: { type: 'integer', minimum: 1, maximum: 7, description: 'Optional; computed from the days when omitted.' },
      progressionNote: { type: 'string', maxLength: 500 },
      days: { type: 'array', items: planDayJson, description: 'Explicit form: every day of every week.' },
      ...planTemplateFormJson,
      idempotencyKey: { type: 'string', description: 'Any unique string; retries with the same key do not create a second plan.' },
      ...extraProps,
    },
    required: ['name', 'type', 'weeks', ...extraRequired],
    additionalProperties: false,
  };
}

function planInputZod() {
  const loose = z.record(z.string(), z.unknown());
  return {
    name: z.string(), type: z.enum(['strength'], { error: NOT_STRENGTH }), weeks: z.number().int(),
    sessionsPerWeek: z.number().int().optional(), progressionNote: z.string().optional(),
    days: z.array(loose).optional(), templates: loose.optional(), pattern: z.array(loose).optional(),
    rules: z.array(loose).optional(), overrides: z.array(loose).optional(), startDate: z.string().optional(),
    idempotencyKey: z.string().optional(),
  };
}

function planSchemaDocument() {
  return {
    schema: planInputSchema(),
    allowed: {
      kinds: ['strength'], weekdays: WEEKDAYS,
      rules: ['deload', 'capSets', 'series', 'set', 'skip'],
    },
    notes: [
      'Template form: templates + pattern (+ rules, overrides) is expanded into every week; prefer it over listing days.',
      'Plans are strength only. Runs, rides and hybrid plans or days are refused, and so are distance, duration, pace, heart-rate and power targets.',
      'Weeks: "all", 7, "5-15", "1-4,6" or [4, 8, 12].',
      'Always call validate_plan first and show its weeksOverview to the user.',
      'update_plan, op: schedule_plan {startDate?, replacesPlanIds?} puts the plan\'s sessions on the calendar (startDate must be a Monday, '
        + 'defaults to the plan\'s own startDate, else the next one); op: unschedule_plan takes them off and returns the plan to draft. schedule_plan only applies directly once '
        + 'the plan is reviewed and the user turned on "assistant may schedule reviewed plans" in Progressa — otherwise, like every other edit '
        + 'to a reviewed plan, it becomes a proposal the user accepts in the app.',
    ],
    example: PLAN_SCHEMA_EXAMPLE,
  };
}

function planAppUrl(planId) {
  return `progressa://plans/${encodeURIComponent(planId)}`;
}

async function callPlanTool(accountId, name, args = {}, clientInfo = null) {
  const sourceClient = displayClientName(clientInfo);
  if (NUTRITION_TOOL_NAMES.has(name)) return callNutritionTool(accountId, name, args, sourceClient);
  switch (name) {
    case 'list_plans': {
      const library = await readPlanLibrary(accountId);
      const plans = library.plans.filter((plan) => !args.status || plan.status === args.status);
      return { plans: plans.map((plan) => planSummary(library, plan)), assistantMaySchedule: library.assistantMaySchedule === true };
    }
    case 'get_plan': {
      const library = await readPlanLibrary(accountId);
      return { plan: planDetail(library, requirePlan(library, String(args.planId || '')), { view: args.view, week: args.week }) };
    }
    case 'get_plan_schema':
      return planSchemaDocument();
    case 'validate_plan': {
      const exercises = exerciseLibrary(await readUserData(accountId), await readPlanLibrary(accountId));
      const { plan, warnings } = buildPlanFromInput(args, { sourceClient });
      return {
        valid: true, saved: false, name: plan.name, weeks: plan.weeksCount, totalSessions: plan.days.length,
        sessionsPerWeek: plan.sessionsPerWeek, weeksOverview: planWeekOverview(plan),
        unmappedExercises: unmappedExercises(plan, exercises), warnings,
        message: 'Nothing was saved. Show this preview to the user; call create_plan (or replace_plan) with the same input after they agree.',
      };
    }
    case 'get_plan_events': {
      const library = await readPlanLibrary(accountId);
      return { events: eventsSince(library, { since: args.since, planId: args.planId, limit: args.limit }) };
    }
    case 'get_week_progress': {
      const [data, library] = await Promise.all([readUserData(accountId), readPlanLibrary(accountId)]);
      const progress = weekProgress(data.workouts || [], { plannedByDate: plannedByDate(library), goals: goalsFromQuery(args) });
      return { ...progress, goals: undefined, rules: { strength: '>= 2 sessions', run: '1 run >= 10 km or 2 runs >= 5 km' }, trackingStart: progress.goals.trackingStart };
    }
    case 'list_exercises': {
      const exercises = exerciseLibrary(await readUserData(accountId), await readPlanLibrary(accountId));
      const query = String(args.query || '').trim().toLowerCase();
      const matches = query ? exercises.filter((e) => e.name.toLowerCase().includes(query)) : exercises;
      return { exercises: matches.slice(0, Math.min(Number(args.limit) || 100, 200)), total: matches.length };
    }
    case 'create_plan':
    case 'replace_plan': {
      if (name === 'replace_plan' && !(Array.isArray(args.replacesPlanIds) && args.replacesPlanIds.length)) {
        throw new PlanError('replace_plan needs replacesPlanIds', { code: 'validation_failed', details: [{ field: 'replacesPlanIds', message: 'is required' }] });
      }
      const input = name === 'create_plan' ? { ...args, replacesPlanIds: undefined } : args;
      const exercises = exerciseLibrary(await readUserData(accountId), await readPlanLibrary(accountId));
      const result = await mutatePlanLibrary(accountId, (library) => {
        const created = createPlanInLibrary(library, input, { sourceClient, exercises });
        return created.duplicate ? { ...created, library: null } : created;
      });
      return {
        planId: result.plan.id, status: result.plan.status, revision: result.plan.revision, appUrl: planAppUrl(result.plan.id),
        unmappedExercises: result.plan.unmappedExercises || [], warnings: result.warnings,
        totalSessions: result.plan.days.length, weeksOverview: planWeekOverview(result.plan).map((w) => ({ week: w.week, sessions: w.sessions.length, strength: w.strengthSessions, runKm: w.runKm, rideMin: w.rideMin })),
        replacesPlanIds: result.plan.replacesPlanIds || [],
        message: 'Saved as a draft in Progressa → Workouts → Plans. The user reviews it there before scheduling.',
      };
    }
    case 'delete_plan': {
      await mutatePlanLibrary(accountId, (library) => deletePlanInLibrary(library, String(args.planId || ''), Number(args.baseRevision)));
      return { planId: String(args.planId || ''), message: 'Plan deleted.' };
    }
    case 'update_plan':
    case 'reschedule_sessions': {
      const changes = name === 'reschedule_sessions'
        ? (Array.isArray(args.moves) ? args.moves : []).map((move) => ({ op: 'move_session', ...move }))
        : args.changes;
      const exercises = exerciseLibrary(await readUserData(accountId), await readPlanLibrary(accountId));
      const result = await mutatePlanLibrary(accountId, (library) => {
        const planId = String(args.planId || '');
        if (name === 'reschedule_sessions') {
          // Moving sessions always needs the user's OK, even on Claude's own draft.
          return updatePlanInLibrary(library, planId, args.baseRevision, changes, {
            sourceClient, summary: args.summary, exercises, forceProposal: true,
          });
        }
        return updatePlanInLibrary(library, planId, args.baseRevision, changes, { sourceClient, summary: args.summary, exercises });
      });
      return {
        mode: result.mode, planId: result.plan.id, status: result.plan.status,
        revision: result.plan.revision ?? 0,
        proposalId: result.proposal?.id ?? null, changes: result.descriptions, warnings: result.warnings,
        unmappedExercises: result.unmapped || [], appUrl: planAppUrl(result.plan.id),
        ...(result.scheduleInfo
          ? {
            sessionsScheduled: result.scheduleInfo.sessionsScheduled,
            scheduledFrom: result.scheduleInfo.scheduledFrom,
            scheduledTo: result.scheduleInfo.scheduledTo,
            archivedPlanIds: result.archivedPlanIds || [],
          }
          : {}),
        message: result.mode === 'applied'
          ? 'Draft updated in Progressa.'
          : 'Proposal sent to Progressa. Nothing changes until the user accepts it in the app.',
      };
    }
    default:
      throw new Error(`Unknown MCP tool: ${name}`);
  }
}

async function planToolResult(accountId, name, args, clientInfo) {
  if (!accountId) return mcpAuthRequiredToolResult();
  try {
    return mcpToolOutput(await callPlanTool(accountId, name, args, clientInfo));
  } catch (error) {
    if (!(error instanceof PlanError) && !(error instanceof NutritionError)) throw error;
    return {
      content: [{ type: 'text', text: JSON.stringify({ error: error.message, code: error.code, details: error.details }) }],
      isError: true,
    };
  }
}

function registerTrainingPlanTools(server, accountId) {
  for (const tool of planToolDefinitions()) {
    server.registerTool(tool.name, {
      title: tool.title, description: tool.description, inputSchema: tool.zod, annotations: tool.annotations,
    }, async (args) => planToolResult(accountId, tool.name, args, server.server.getClientVersion?.()));
  }
}

function mcpAuthRequiredToolResult() {
  return {
    content: [{ type: 'text', text: 'Authentication required.' }],
    _meta: {
      'mcp/www_authenticate': `Bearer realm="Quantivita MCP", resource_metadata="${publicBaseUrl}/.well-known/oauth-protected-resource/mcp"`,
    },
    isError: true,
  };
}

function searchOutputZodSchema() {
  return {
    results: z.array(z.object({
      id: z.string(),
      title: z.string(),
      url: z.string(),
    })),
  };
}

function fetchOutputZodSchema() {
  return {
    id: z.string(),
    title: z.string(),
    text: z.string(),
    url: z.string(),
    metadata: z.record(z.string(), z.string()).optional(),
  };
}

function weightHistoryOutputZodSchema() {
  return {
    entries: z.array(z.object({ date: z.string(), bodyMassKg: z.number() })),
    unit: z.string(),
    count: z.number(),
    latestKg: z.number().nullable(),
    changeKg: z.number().nullable(),
  };
}

async function handleMcpPost(request, response) {
  if (!originAllowed(request)) {
    response.status(403).json({ error: 'Origin is not allowed' });
    return;
  }
  const message = request.body || {};
  if (!message.id && message.method) {
    response.sendStatus(202);
    return;
  }
  const auth = await authForMcpMessage(request, message);
  if (!auth.ok && mcpMethodRequiresAuth(message.method)) {
    mcpAuthError(response, auth);
    return;
  }
  const result = await handleMcpMessage(message, auth.accountId);
  if (result.sessionId) response.set('Mcp-Session-Id', result.sessionId);
  response.type('application/json').json(result.body);
}

async function handleMcpSse(request, response) {
  if (!originAllowed(request)) {
    response.sendStatus(403);
    return;
  }
  const auth = await mcpAuthContext(request);

  const sessionId = crypto.randomUUID();
  response.writeHead(200, {
    'content-type': 'text/event-stream',
    'cache-control': 'no-cache, no-transform',
    connection: 'keep-alive',
  });
  const endpoint = `${publicBaseUrl}/mcp/message?sessionId=${encodeURIComponent(sessionId)}`;
  response.write(`event: endpoint\ndata: ${endpoint}\n\n`);
  mcpSessions.set(sessionId, {
    accountId: auth.ok ? auth.accountId : '',
    response,
    createdAt: Date.now(),
  });
  request.on('close', () => mcpSessions.delete(sessionId));
}

async function handleMcpSseMessage(request, response) {
  const session = mcpSessions.get(String(request.query.sessionId || ''));
  if (!session) {
    response.status(404).json({ error: 'Unknown MCP session' });
    return;
  }
  const auth = await mcpAuthContext(request);
  if (auth.ok && session.accountId && auth.accountId !== session.accountId) {
    mcpAuthError(response, { status: 403, error: 'Forbidden' });
    return;
  }
  if (!auth.ok && bearerToken(request)) {
    mcpAuthError(response, auth);
    return;
  }
  const message = request.body || {};
  if (mcpMethodRequiresAuth(message.method) && !auth.ok && !session.accountId) {
    session.response.write(`event: message\ndata: ${JSON.stringify(mcpError(message.id ?? null, -32001, 'Authentication required'))}\n\n`);
    response.sendStatus(202);
    return;
  }
  if (auth.ok && !session.accountId) session.accountId = auth.accountId;
  if (message.id && message.method) {
    const result = await handleMcpMessage(message, auth.ok ? auth.accountId : session.accountId);
    session.response.write(`event: message\ndata: ${JSON.stringify(result.body)}\n\n`);
  }
  response.sendStatus(202);
}

async function handleMcpMessage(message, accountId) {
  const id = message.id ?? null;
  try {
    if (message.jsonrpc !== '2.0' || !message.method) {
      return { body: mcpError(id, -32600, 'Invalid JSON-RPC request') };
    }

    switch (message.method) {
      case 'initialize': {
        const sessionId = crypto.randomUUID();
        return {
          sessionId,
          body: mcpResult(id, {
            protocolVersion: message.params?.protocolVersion || '2024-11-05',
            capabilities: {
              tools: {},
            },
            serverInfo: {
              name: 'quantivita-healthdata',
              version: '0.2.0',
            },
            instructions:
              'Quantivita healthdata MCP. Health and workout data is read-only: use search to find relevant days or workouts, then fetch by id for full detail. '
              + 'Training plans are strength only (no runs, rides or hybrid plans); they can be created (create_plan, as a draft) and edited (update_plan); edits to plans the user owns become proposals they accept in the Progressa app. '
              + 'delete_plan only removes an unreviewed draft this assistant created; archive any other plan instead (update_plan, op: archive_plan). update_plan, op: schedule_plan schedules the plan\'s sessions (startDate must be a Monday); it only applies directly once the plan is reviewed and the user turned on "assistant may schedule reviewed plans" in Progressa, otherwise it becomes a proposal. op: unschedule_plan removes its future sessions and puts it back to draft. Nutrition (Vitaplate): get_nutrition_plan, get_food_log, validate_nutrition_plan (dry run), propose_nutrition_plan (a proposal the user accepts in Vitaplate); an estimate, not medical advice.',
          }),
        };
      }
      case 'ping':
        return { body: mcpResult(id, {}) };
      case 'tools/list':
        return { body: mcpResult(id, { tools: mcpTools() }) };
      case 'tools/call':
        return { body: mcpResult(id, await callMcpTool(accountId, message.params || {})) };
      case 'resources/list':
        return { body: mcpResult(id, { resources: await mcpResources(accountId) }) };
      case 'resources/read':
        return {
          body: mcpResult(id, {
            contents: [await readMcpResource(accountId, String(message.params?.uri || ''))],
          }),
        };
      case 'prompts/list':
        return { body: mcpResult(id, { prompts: [] }) };
      default:
        return { body: mcpError(id, -32601, `Unsupported MCP method: ${message.method}`) };
    }
  } catch (error) {
    return { body: mcpError(id, -32000, error.message || 'MCP server error') };
  }
}

async function callMcpTool(accountId, params) {
  const name = String(params.name || '');
  const args = params.arguments || {};
  if (['search', 'quantivita_search', 'search_healthdata'].includes(name)) {
    return mcpToolOutput(normalizeSearchResult(searchHealthDocuments(await mcpData(accountId), args)));
  }
  if (['fetch', 'quantivita_fetch', 'fetch_healthdata'].includes(name)) {
    return mcpToolOutput(normalizeFetchDocument(fetchHealthDocument(
      await mcpData(accountId),
      String(args.id || ''),
    )));
  }
  if (name === 'get_latest_summary') {
    const data = await mcpData(accountId);
    return mcpToolOutput(normalizeFetchDocument(healthSummaryDocument(data)));
  }
  if (name === 'get_daily_health') {
    const data = await mcpData(accountId);
    return mcpToolOutput(normalizeFetchDocument(fetchHealthDocument(data, `daily:${String(args.date || '').slice(0, 10)}`)));
  }
  if (name === 'get_workouts') {
    const data = await mcpData(accountId);
    return mcpToolOutput(workoutsForMcp(data, args, await stravaLinksFor(accountId)));
  }
  if (name === 'get_progress_index') return mcpToolOutput(await progressIndex(accountId, args));
  if (name === 'get_workout_details') {
    const data = await mcpData(accountId);
    return mcpToolOutput(await workoutDetailsForMcp(data, String(args.workoutId || ''), accountId, { includeStreams: args.includeStreams === true }));
  }
  if (name === 'get_profile') {
    const data = await mcpData(accountId);
    return mcpToolOutput(profileSummaryForMcp(data, await heartRateSettingsFor(accountId, data)));
  }
  if (name === 'get_heart_rate_zones') {
    return mcpToolOutput(await heartRateSettingsFor(accountId, await readUserData(accountId)));
  }
  if (name === 'get_metric_history') {
    const data = await mcpData(accountId);
      return mcpToolOutput(metricHistory(data.daily, args, Date.now(), data.workouts));
  }
  if (name === 'get_body_measurements') return mcpToolOutput(await bodyMeasurementsForMcp(accountId, args));
  if (name === 'get_weight_history') {
    const data = await mcpData(accountId);
    return mcpToolOutput(weightHistoryForMcp(data, args));
  }
  if (PLAN_TOOL_NAMES.has(name)) return planToolResult(accountId, name, args, null);
  throw new Error(`Unknown MCP tool: ${name}`);
}

function mcpTools() {
  return [
    ...planToolDefinitions().map(({ zod, ...tool }) => tool),
    {
      name: 'search',
      title: 'Search Quantivita healthdata',
      description:
        'Search Quantivita health documents by keyword, metric, date, workout, sleep, strain, readiness, recovery, or Progressa exercise details.',
      inputSchema: {
        type: 'object',
        properties: {
          query: { type: 'string', description: 'Natural language search query.' },
        },
        required: ['query'],
        additionalProperties: false,
      },
      outputSchema: searchOutputSchema(),
      annotations: { readOnlyHint: true, destructiveHint: false, openWorldHint: false },
    },
    {
      name: 'fetch',
      title: 'Fetch Quantivita health document',
      description: 'Fetch a full Quantivita health document by id returned from search. daily:YYYY-MM-DD is one day; '
        + 'summary:latest is very large (a year of rows, several MB): for a metric trend use get_metric_history instead.',
      inputSchema: {
        type: 'object',
        properties: {
          id: { type: 'string', description: 'Document id, such as summary:latest, daily:2026-06-05, or workout:<id>.' },
        },
        required: ['id'],
        additionalProperties: false,
      },
      outputSchema: fetchOutputSchema(),
      annotations: { readOnlyHint: true, destructiveHint: false, openWorldHint: false },
    },
    {
      name: 'get_workouts',
      title: 'Get workouts',
      description: 'Workout list (id, title, metadata incl. type, duration, energy, average HR, power). Default: last 30 days; set all=true or from/to for older history. '
        + 'Copies of the same activity (Apple Health, Strava, Zwift, Progressa: same sport, start within 3 min; untyped "Workout" rows with the same span as a typed one) '
        + 'are collapsed into one item whose duplicateSources lists the other ids. Workouts shorter than minDurationMinutes (default 2) are left out as noise, except Progressa logs with at least one set: those stay, marked belowMinDuration. Any Progressa log without real sets (0 kg volume and no set with reps or weight) is marked emptyLog: true with a logNote, whatever its duration; the Quantivita app does not list such logs. '
        + 'Runs carry metadata.running (speed, cadence, power, stride length, ground contact time, vertical oscillation) and swims metadata.swimming (distance, strokes, pool length, lengths, pace per 100 m, SWOLF), both from Apple Health; a value the watch did not record is null. '
        + 'Use get_workout_details with an id for splits, heart rate and segments.',
      inputSchema: {
        type: 'object',
        properties: {
          from: { type: 'string', format: 'date-time' },
          to: { type: 'string', format: 'date-time' },
          all: { type: 'boolean', description: 'Return all stored workouts, regardless of age.' },
          limit: { type: 'integer', minimum: 1 },
          minDurationMinutes: { type: 'number', minimum: 0, description: 'Leave out workouts shorter than this (default 2; 0 keeps all). Progressa logs without a duration are kept.' },
          includeDuplicates: { type: 'boolean', description: 'Debugging: list every stored copy instead of collapsing duplicates (default false).' },
        },
        additionalProperties: false,
      },
      outputSchema: {
        type: 'object',
        properties: {
          workouts: { type: 'array', items: { type: 'object', additionalProperties: true } },
          filtered: { type: 'object', additionalProperties: true },
        },
        required: ['workouts'],
        additionalProperties: false,
      },
      annotations: { readOnlyHint: true, destructiveHint: false, openWorldHint: false },
    },
    {
      name: 'get_progress_index', title: 'Progress Index',
      description: 'Compare estimated strength by exercise over an inclusive logged date range.',
      inputSchema: {type: 'object', properties: {from: {type: 'string', format: 'date'}, to: {type: 'string', format: 'date'}}, additionalProperties: false},
      annotations: {readOnlyHint: true, destructiveHint: false},
    },
    {
      name: 'get_workout_details',
      title: 'Get workout details',
      description:
        'Get one complete workout by id (from get_workouts). Strength: exercises, sets, reps, weight, RIR, side, warm-up status, volume; in quantivitaDerived.progressaStrength each exercise has muscleGroup and secondaryMuscleGroups (from its name), and setsByMuscleGroup gives per group the direct sets, secondary sets and weighted sets (direct plus half of secondary). '
        + 'Runs/walks: quantivitaDerived.kilometerSplits.splits has pace (min/km and m:ss), avgHeartRate, maxHeartRate, walkSeconds and stopSeconds per km; '
        + 'the distance after the last full km is a final split with partial: true. '
        + 'quantivitaDerived.segments lists contiguous run, walk (below 1.9 m/s) and stop (below 0.8 m/s) stretches with distance, speed and heart rate. '
        + 'quantivitaDerived.running (runs): distance, average/max speed, cadence (steps/min), average/max running power, stride length, ground contact time and vertical oscillation from Apple Health. '
        + 'quantivitaDerived.swimming (swims): distance, stroke count, pool or open water, pool length, pace per 100 m, strokes per length, stroke rate, average SWOLF (seconds + strokes per length, pool only) and laps, one row per length with stroke style, strokes and SWOLF. Fields the watch did not record are null, never estimated. '
        + 'duplicateSources lists the other recordings of the same session, never the workout itself. '
        + 'Top-level fields are the raw synced recording (e.g. avgPowerWatts stays null when the device recorded none); quantivitaDerived is leading and fills HR/power/cadence from Strava where available (metricsSource says which). '
        + 'Raw per-sample arrays (top-level heartRateSamples/speedSamples/powerSamples/cadenceSamples/runningPowerSamples/swimLaps and stravaEnrichment.streams) are left out by default (streamsOmitted lists them); pass includeStreams: true to get them. '
        + 'Heart-rate zones: timeInZonesSeconds and heartRateSamples.zoneMinutes use the same zones (get_heart_rate_zones) and samples; heartRateZoneContext names them; Strava\'s own HR zones are in heartRateSamples.stravaZoneMinutes. '
        + "powerSamples.zoneMinutes is Strava's own power distribution (its buckets, from the FTP set in Strava), not a Quantivita model. "
        + 'A final partial split shorter than 50 m has pace null and a note (too short for a meaningful pace); a split without heart-rate samples has a note. '
        + 'Use this for analysing a single session; use get_metric_history for trends across days.',
      inputSchema: {
        type: 'object',
        properties: {
          workoutId: {
            type: 'string',
            description: 'Workout id, external Progressa id, or document id such as workout:progressa:<id>.',
          },
          includeStreams: { type: 'boolean', description: 'Also return raw per-sample arrays (heartRateSamples, speedSamples, Strava streams). Default false: large.' },
        },
        required: ['workoutId'],
        additionalProperties: false,
      },
      outputSchema: {
        type: 'object',
        properties: { workout: { type: 'object', additionalProperties: true } },
        required: ['workout'],
        additionalProperties: false,
      },
      annotations: { readOnlyHint: true, destructiveHint: false, openWorldHint: false },
    },
    {
      name: 'get_profile',
      title: 'Get profile',
      description: 'Profile basics with the source of each field: weightKg and weightMeasuredAt (latest weight-history entry, profile value as fallback), '
        + 'heightCm, birthYear, age, biologicalSex, bmi, and maxHeartRate with maxHeartRateSource/maxHeartRateWorkoutId/maxHeartRateDate (same values as get_heart_rate_zones). '
        + "Use this instead of fetch('summary:latest') for weight, height, age or max heart rate.",
      inputSchema: { type: 'object', properties: {}, additionalProperties: false },
      annotations: { readOnlyHint: true, destructiveHint: false, openWorldHint: false },
    },
    {
      name: 'get_heart_rate_zones',
      title: 'Get heart-rate zones',
      description: 'Heart-rate zones (5 zones), max heart rate, lactate threshold HR and easy ceiling (default 150 bpm). '
        + 'Use with get_workout_details, whose timeInZonesSeconds and timeAboveEasyCeilingSeconds use these zones. '
        + 'maxHeartRateSource says whether max HR was set by the user or estimated (highest heart rate held 15 s in a cardio workout of the last year; maxHeartRateWorkoutId/maxHeartRateDate name that workout).',
      inputSchema: { type: 'object', properties: {}, additionalProperties: false },
      annotations: { readOnlyHint: true, destructiveHint: false, openWorldHint: false },
    },
    {
      name: 'get_metric_history',
      title: 'Get metric history',
      description: "Trend of one daily health metric (VO2max, resting HR, HRV, body mass, sleep, recovery, strain) over a date range. The running* and swimming* metrics come from that day's synced Apple Health workouts (distance and stroke count are day totals, the rest duration-weighted means; only days with such a session have a value). Use this for any question about how a metric changed over time instead of fetch('summary:latest'), which is several MB. Default range: the last 90 days. aggregate=week (ISO weeks, Monday start) or month returns mean/min/max/count per period (periodStart/periodEnd are calendar bounds; a period cut by from/to has partial: true and coveredFrom/coveredTo); days without a measurement are skipped, never zero-filled. Values are rounded to 2 decimals.",
      inputSchema: {
        type: 'object',
        properties: {
          metric: { type: 'string', enum: Object.keys(METRIC_HISTORY_METRICS) },
          from: { type: 'string', format: 'date', description: 'Inclusive start date. Default: 90 days before to.' },
          to: { type: 'string', format: 'date', description: 'Inclusive end date. Default: today.' },
          aggregate: { type: 'string', enum: [...METRIC_HISTORY_AGGREGATES], description: 'none (default), week or month.' },
        },
        required: ['metric'],
        additionalProperties: false,
      },
      annotations: { readOnlyHint: true, destructiveHint: false, openWorldHint: false },
    },
    {
      name: 'get_body_measurements',
      title: 'Get body measurements',
      description: 'All body measurements by date: weight (kg) and height (cm) from Apple Health, plus weight, body fat (%) and chest, waist, hips, neck, arm and thigh circumferences (cm) logged in Progressa. `latest` has the newest value per type. Filter with types, range (7d/30d/90d/180d/365d) or from/to.',
      inputSchema: {
        type: 'object',
        properties: {
          types: { type: 'array', items: { type: 'string', enum: BODY_MEASUREMENT_TYPES } },
          from: { type: 'string' },
          to: { type: 'string' },
          range: { type: 'string', enum: ['7d', '30d', '90d', '180d', '365d'] },
          limit: { type: 'integer', minimum: 1 },
        },
        additionalProperties: false,
      },
      annotations: { readOnlyHint: true, destructiveHint: false, openWorldHint: false },
    },
    {
      name: 'get_weight_history',
      title: 'Get weight history',
      description:
        'Get body weight (kg) history entries by date. Set range to 7d/30d/90d/180d/365d, or provide from/to. Returns all history by default.',
      inputSchema: {
        type: 'object',
        properties: {
          from: { type: 'string', format: 'date-time' },
          to: { type: 'string', format: 'date-time' },
          range: { type: 'string', enum: ['7d', '30d', '90d', '180d', '365d'] },
          limit: { type: 'integer', minimum: 1 },
        },
        additionalProperties: false,
      },
      outputSchema: {
        type: 'object',
        properties: {
          entries: {
            type: 'array',
            items: {
              type: 'object',
              properties: { date: { type: 'string' }, bodyMassKg: { type: 'number' } },
              required: ['date', 'bodyMassKg'],
              additionalProperties: false,
            },
          },
          unit: { type: 'string' },
          count: { type: 'number' },
          latestKg: { type: ['number', 'null'] },
          changeKg: { type: ['number', 'null'] },
        },
        required: ['entries', 'unit', 'count', 'latestKg', 'changeKg'],
        additionalProperties: false,
      },
      annotations: { readOnlyHint: true, destructiveHint: false, openWorldHint: false },
    },
  ];
}

async function mcpResources(accountId) {
  const data = await mcpData(accountId);
  const latestDate = latestDaily(data)?.date;
  return [
    {
      uri: 'healthdata://summary/latest',
      name: 'Latest Quantivita summary',
      description: 'Latest readiness, sleep, strain, activity, and workout summary.',
      mimeType: 'application/json',
    },
    ...(latestDate
      ? [{
          uri: `healthdata://daily/${latestDate}`,
          name: `Quantivita daily health ${latestDate}`,
          description: 'Latest daily health metrics.',
          mimeType: 'application/json',
        }]
      : []),
  ];
}

async function readMcpResource(accountId, uri) {
  const data = await mcpData(accountId);
  if (uri === 'healthdata://summary/latest') {
    return {
      uri,
      mimeType: 'application/json',
      text: JSON.stringify(healthSummaryDocument(data), null, 2),
    };
  }
  const dailyMatch = uri.match(/^healthdata:\/\/daily\/(\d{4}-\d{2}-\d{2})$/);
  if (dailyMatch) {
    return {
      uri,
      mimeType: 'application/json',
      text: JSON.stringify(fetchHealthDocument(data, `daily:${dailyMatch[1]}`), null, 2),
    };
  }
  throw new Error(`Unknown resource: ${uri}`);
}

function searchHealthDocuments(data, args) {
  const query = String(args.query || '').trim().toLowerCase();
  const limit = clampNumber(Number(args.limit || 10), 1, 25);
  const docs = [
    healthSummaryDocument(data),
    ...dailyDocuments(data),
    ...workoutDocuments(data, {}),
  ];
  const terms = query.split(/\s+/).filter(Boolean);
  const scored = docs
    .map((doc) => ({ doc, score: scoreHealthDocument(doc, terms, query) }))
    .filter((item) => item.score > 0 || !terms.length)
    .sort((a, b) => b.score - a.score || String(b.doc.metadata?.date || '').localeCompare(String(a.doc.metadata?.date || '')))
    .slice(0, limit)
    .map(({ doc }) => ({ id: doc.id, title: doc.title, url: doc.url }));
  return { results: scored };
}

function fetchHealthDocument(data, id) {
  const docs = [
    healthSummaryDocument(data),
    ...dailyDocuments(data),
    ...workoutDocuments(data, {}),
  ];
  const doc = docs.find((item) => item.id === id);
  const missingDailyMatch = String(id || '').match(/^daily:(\d{4}-\d{2}-\d{2})$/);
  if (!doc && missingDailyMatch) return missingDailyDocument(data, missingDailyMatch[1]);
  if (!doc) throw new Error(`Health document not found: ${id}`);
  return doc;
}

function normalizeSearchResult(result) {
  return {
    results: (result.results || []).map((item) => ({
      id: String(item.id || ''),
      title: String(item.title || ''),
      url: String(item.url || publicBaseUrl),
    })),
  };
}

function normalizeFetchDocument(doc) {
  return {
    id: String(doc.id || ''),
    title: String(doc.title || ''),
    text: String(doc.text || ''),
    url: String(doc.url || publicBaseUrl),
    metadata: stringifyMetadata(doc.metadata || {}),
  };
}

function stringifyMetadata(metadata) {
  return Object.fromEntries(Object.entries(metadata)
    .filter(([key, value]) => key && value !== undefined && value !== null)
    .map(([key, value]) => [String(key), typeof value === 'string' ? value : JSON.stringify(value)]));
}

function healthSummaryDocument(data) {
  const daily = latestDaily(data);
  const recentDaily = [...(data.daily || [])]
    .filter((day) => day?.date)
    .sort((a, b) => b.date.localeCompare(a.date))
    .slice(0, MCP_HISTORY_DAYS);
  const workouts = [...(data.workouts || [])]
    .sort((a, b) => numericTime(b.startTime || b.date) - numericTime(a.startTime || a.date))
    .slice(0, MCP_HISTORY_DAYS);
  return {
    id: 'summary:latest',
    title: 'Latest Quantivita health summary',
    text: JSON.stringify({
      updatedAt: data.updatedAt,
      profile: profileForMcp(data),
      latestDaily: daily || null,
      recentDaily,
      quantivitaCoverage: quantivitaCoverageFor(data, daily),
      aggregates: healthAggregates(data),
      recentWorkouts: workouts.map(enrichedWorkoutForMcp),
      integrations: data.integrations || {},
    }, null, 2),
    url: `${publicBaseUrl}/mcp/docs/summary/latest`,
    metadata: {
      source: 'quantivita',
      type: 'summary',
      historyDays: MCP_HISTORY_DAYS,
      updatedAt: data.updatedAt || null,
      latestDate: daily?.date || null,
      workoutCount: Array.isArray(data.workouts) ? data.workouts.length : 0,
    },
  };
}

// The ingest merges profile objects, so a key an older app version sent (e.g. weightKg) can
// linger. Add the latest measured body mass and when it was measured; existing keys stay.
function profileForMcp(data) {
  const profile = data.profile || {};
  const latest = [...(data.daily || [])]
    .filter((day) => day?.date && Number(day.bodyMassKg) > 0)
    .sort((a, b) => b.date.localeCompare(a.date))[0];
  if (!latest) return profile;
  const latestKg = Math.round(Number(latest.bodyMassKg) * 10) / 10;
  const stale = ['weightKg', 'bodyMassKg']
    .filter((key) => Number(profile[key]) > 0 && Math.abs(Number(profile[key]) - latestKg) >= 0.1);
  return {
    ...profile,
    latestBodyMassKg: latestKg,
    weightMeasuredAt: latest.bodyMassMeasuredAt || latest.date,
    weightNote: stale.length
      ? `${stale.join(', ')} differs from the latest measurement; use latestBodyMassKg (measured ${latest.date}).`
      : null,
  };
}

// get_profile: body and heart-rate basics in one small response, each with its source, so a
// client never needs fetch('summary:latest') for them. Weight prefers the latest weight-history
// entry (daily bodyMassKg) over the profile value, which an older app version may have left.
function profileSummaryForMcp(data, heartRate, now = new Date()) {
  const profile = data.profile || {};
  const latest = [...(data.daily || [])]
    .filter((day) => day?.date && Number(day.bodyMassKg) > 0)
    .sort((a, b) => b.date.localeCompare(a.date))[0];
  const profileKg = [profile.bodyMassKg, profile.weightKg].map(Number).find((value) => value > 0);
  const weightKg = latest ? roundToOneDecimal(Number(latest.bodyMassKg)) : profileKg ? roundToOneDecimal(profileKg) : null;
  const heightCm = Number(profile.heightCm) > 0 ? Math.round(Number(profile.heightCm)) : null;
  const birthYear = Number.isInteger(Number(profile.birthYear)) && Number(profile.birthYear) > 1900 ? Number(profile.birthYear) : null;
  let age = null;
  if (birthYear) {
    age = now.getUTCFullYear() - birthYear;
    const month = Number(profile.birthMonth);
    const day = Number(profile.birthDay) || 1;
    if (month >= 1 && month <= 12) {
      const beforeBirthday = now.getUTCMonth() + 1 < month || (now.getUTCMonth() + 1 === month && now.getUTCDate() < day);
      if (beforeBirthday) age -= 1;
    }
  }
  const sex = typeof profile.biologicalSex === 'string' && profile.biologicalSex ? profile.biologicalSex : null;
  return {
    weightKg,
    weightMeasuredAt: latest ? (latest.bodyMassMeasuredAt || latest.date) : null,
    weightSource: latest ? 'weight-history' : weightKg ? 'profile' : null,
    heightCm,
    heightSource: heightCm ? 'profile' : null,
    birthYear,
    age,
    ageSource: age === null ? null : (Number(profile.birthMonth) >= 1 ? 'profile-birth-date' : 'profile-birth-year'),
    biologicalSex: sex,
    bmi: weightKg && heightCm ? roundToOneDecimal(weightKg / (heightCm / 100) ** 2) : null,
    maxHeartRate: heartRate.maxHeartRate ?? null,
    maxHeartRateSource: heartRate.maxHeartRateSource ?? null,
    maxHeartRateWorkoutId: heartRate.maxHeartRateWorkoutId ?? null,
    maxHeartRateDate: heartRate.maxHeartRateDate ?? null,
    lactateThresholdHeartRate: heartRate.lactateThresholdHeartRate ?? null,
    easyCeilingBpm: heartRate.easyCeilingBpm ?? null,
    note: !latest && weightKg ? 'No weight-history entry; weightKg is the profile value from the app.' : null,
  };
}

function dailyDocuments(data) {
  const days = [...(data.daily || [])].filter((day) => day?.date);
  return days.map((day, index) => {
    const dayWorkouts = (data.workouts || [])
      .filter((workout) => localDate(workout.startTime || workout.date) === day.date)
      .map(enrichedWorkoutForMcp);
    const previousDays = days.slice(Math.max(0, index - 7), index);
    const nextDays = days.slice(index + 1, index + 4);
    const workoutOverview = workoutAggregate(dayWorkouts);
    return {
      id: `daily:${day.date}`,
      title: `Quantivita daily health ${day.date}`,
      text: JSON.stringify({
        day,
        quantivitaCoverage: quantivitaCoverageFor(data, day),
        missingDays: missingDailyDates(days),
        workoutOverview: {
          ...workoutOverview,
          workoutIdsForFetch: dayWorkouts.map((workout) => `workout:${workout.id}`),
          summary: workoutOverview.count
            ? `${workoutOverview.count} workout(s), ${workoutOverview.totalDurationMinutes} min, ${workoutOverview.totalDistanceKm} km, ${workoutOverview.totalEnergyKcal} kcal`
            : 'No workouts recorded for this date',
        },
        workouts: dayWorkouts,
        trainingLoad: trainingLoadForDay(day, dayWorkouts),
        trends: trendContextForDay(days, index),
        context: {
          previous7Days: previousDays,
          next3Days: nextDays,
          rolling7Day: dailyWindowAggregate(previousDays.concat([day])),
        },
      }, null, 2),
      url: `${publicBaseUrl}/mcp/docs/daily/${encodeURIComponent(day.date)}`,
      metadata: {
        source: 'quantivita',
        type: 'daily',
        date: day.date,
        readiness: day.readinessScore ?? day.recoveryScore ?? day.readiness ?? null,
        sleep: day.sleepScore ?? day.sleep ?? null,
        strain: day.strainScore ?? day.strain ?? null,
        workoutCount: dayWorkouts.length,
      },
    };
  });
}

function missingDailyDocument(data, date) {
  const days = [...(data.daily || [])].filter((day) => day?.date);
  const previousDays = days.filter((day) => day.date < date).slice(-7);
  const nextDays = days.filter((day) => day.date > date).slice(0, 3);
  return {
    id: `daily:${date}`,
    title: `Quantivita daily health ${date} (missing)`,
    text: JSON.stringify({
      day: { date, available: false },
      quantivitaCoverage: quantivitaCoverageFor(data, { date }),
      missingDays: missingDailyDates(days).includes(date)
        ? missingDailyDates(days)
        : [...missingDailyDates(days), date].sort(),
      workoutOverview: {
        count: 0,
        totalDurationMinutes: 0,
        totalEnergyKcal: 0,
        totalDistanceKm: 0,
        workoutIdsForFetch: [],
        summary: 'No daily health row found for this date',
      },
      workouts: [],
      trainingLoad: trainingLoadForDay({ date }, []),
      trends: {
        previous7: dailyWindowAggregate(previousDays),
        previous30: dailyWindowAggregate(days.filter((day) => day.date < date).slice(-30)),
        deltasVsPrevious7: {},
      },
      context: {
        previous7Days: previousDays,
        next3Days: nextDays,
        rolling7Day: dailyWindowAggregate(previousDays),
      },
    }, null, 2),
    url: `${publicBaseUrl}/mcp/docs/daily/${encodeURIComponent(date)}`,
    metadata: {
      source: 'quantivita',
      type: 'daily',
      date,
      available: false,
      workoutCount: 0,
    },
  };
}

function workoutDocuments(data, args) {
  const from = args.from
    ? numericTime(String(args.from))
    : args.all ? Number.NEGATIVE_INFINITY : Date.now() - 30 * 86_400_000;
  const to = args.to ? numericTimeEndOfDay(String(args.to)) : Number.POSITIVE_INFINITY;
  return [...(data.workouts || [])]
    .filter((workout) => {
      const time = numericTime(workout.startTime || workout.date || '');
      return !Number.isFinite(time) || (time >= from && time <= to);
    })
    .map((workout) => ({
      id: `workout:${workout.id}`,
      title: `${workout.source === 'progressa' ? 'Progressa' : 'Quantivita'} ${workoutDisplayTitle(workout)} ${workout.startTime || workout.date || ''}`.trim(),
      text: JSON.stringify(enrichedWorkoutForMcp(workout), null, 2),
      url: `${publicBaseUrl}/mcp/docs/workout/${encodeURIComponent(workout.id)}`,
      metadata: {
        source: workout.source || 'quantivita',
        type: 'workout',
        date: String(workout.startTime || workout.date || '').slice(0, 10),
        workoutType: workout.workoutType || workout.type || workout.typeCode || null,
        durationMinutes: workout.durationMinutes ?? null,
        energyKcal: workout.energyKcal ?? null,
        avgPowerWatts: measuredOrStrava(workout, 'avgPowerWatts').value,
        avgCadenceRpm: measuredOrStrava(workout, 'avgCadenceRpm').value,
        averageHeartRate: measuredOrStrava(workout, 'averageHeartRate').value,
        metricsSource: metricsSourceFor(workout),
        metricsNote: metricsNoteFor(workout),
        combinedSourceCount: workout.merge?.sources.length ?? null,
        progressaSetCount: workout.progressaDetails?.totalSets ?? null,
        progressaVolumeKg: workout.progressaDetails?.totalVolumeKg ?? null,
        ...sportMetricFields(workout),
      },
    }));
}

function workoutsInRange(workouts, args = {}) {
  const from = args.from
    ? numericTime(String(args.from))
    : String(args.all || '') === 'true' ? Number.NEGATIVE_INFINITY : Date.now() - 30 * 86_400_000;
  const to = args.to ? numericTimeEndOfDay(String(args.to)) : Number.POSITIVE_INFINITY;
  return [...workouts]
    .filter((workout) => {
      const time = numericTime(workout.startTime || workout.date || '');
      return !Number.isFinite(time) || (time >= from && time <= to);
    })
    .sort((a, b) => numericTime(b.startTime || b.date || '') - numericTime(a.startTime || a.date || ''));
}

// Fields a duplicate may fill in when the kept copy lacks them (e.g. the Watch copy of a Zwift
// ride has heart rate, the Zwift copy has power).
const DUPLICATE_FILL_FIELDS = ['averageHeartRate', 'avgPowerWatts', 'avgCadenceRpm', 'energyKcal', 'durationMinutes'];

function isProgressaWorkout(workout) {
  return workout?.source === 'progressa' || Boolean(workout?.progressaDetails);
}

/**
 * Below minDurationMinutes is noise (test recordings, stray HealthKit entries). A Progressa log
 * with at least one set stays, however short: it is the user's logged training, and dropping it
 * can make a training day look empty. Progressa-only logs without a duration stay as well.
 */
function isNoiseWorkout(workout, minMinutes) {
  if (!(minMinutes > 0)) return false;
  const minutes = Number(workout.durationMinutes || 0);
  if (minutes >= minMinutes) return false;
  if (isProgressaWorkout(workout) && (minutes <= 0 || progressaSetCountOf(workout) > 0)) return false;
  return true;
}

function progressaSetCountOf(workout) {
  return Number(workout?.progressaDetails?.totalSets || 0);
}

/**
 * get_workouts flags for Progressa logs: emptyLog (+ logNote) for a log without real sets,
 * whatever its duration; belowMinDuration only for a log kept although shorter than the minimum.
 */
function progressaLogFields(workout, minMinutes) {
  if (!isProgressaWorkout(workout)) return {};
  const minutes = Number(workout.durationMinutes || 0);
  const below = minMinutes > 0 && minutes > 0 && minutes < minMinutes;
  const emptyLog = isEmptyProgressaLog(workout);
  if (!below && !emptyLog) return {};
  const sets = progressaSetCountOf(workout);
  const duration = minutes >= 1 ? `${roundToOneDecimal(minutes)} min` : `${Math.round(minutes * 60)} s`;
  return {
    ...(below ? { belowMinDuration: true } : {}),
    emptyLog,
    logNote: emptyLog
      ? `Progressa log with ${sets} set(s), 0 kg volume and no reps or weight (${duration}): an empty or unfinished log, not a training session.`
      : `Progressa log shorter than ${minMinutes} min, kept because it has ${sets} logged set(s).`,
  };
}

function workoutRichness(workout) {
  return (isUntypedWorkout(workout) ? 0 : 1000)
    + (isProgressaWorkout(workout) ? 100 : 0)
    + (Array.isArray(workout.heartRateSamples) && workout.heartRateSamples.length ? 10 : 0)
    + (Number(workout.averageHeartRate) > 0 ? 5 : 0)
    + Number(workout.durationMinutes || 0) / 1000;
}

function duplicateSourceSummary(workout) {
  return {
    id: `workout:${workout.id}`,
    title: workoutDisplayTitle(workout),
    source: workout.source || 'quantivita',
    sourceName: workout.sourceName ?? null,
    startTime: workout.startTime || workout.date || null,
    durationMinutes: numericOrNull(workout.durationMinutes),
    workoutType: workout.workoutType || workout.type || workout.typeCode || null,
  };
}

function workoutsForMcp(data, args = {}, stravaLinks = {}) {
  const minMinutes = args.minDurationMinutes === undefined ? DEFAULT_MIN_WORKOUT_MINUTES : Number(args.minDurationMinutes);
  const includeDuplicates = args.includeDuplicates === true || String(args.includeDuplicates) === 'true';
  const inRange = workoutsInRange(data.workouts || [], args);
  const kept = inRange.filter((workout) => !isNoiseWorkout(workout, minMinutes));
  const groups = includeDuplicates
    ? kept.map((workout) => ({ members: [workout] }))
    : [
        ...groupDuplicateWorkouts(kept),
        // Rows without a parseable start can't be matched; list them as they are.
        ...kept.filter((workout) => !Number.isFinite(Date.parse(workout.startTime || workout.date))).map((workout) => ({ members: [workout] })),
      ];
  const items = groups.map(({ members }) => {
    const ranked = [...members].sort((a, b) => workoutRichness(b) - workoutRichness(a));
    const primary = ranked[0];
    const duplicates = ranked.slice(1);
    const filled = [];
    const merged = { ...primary };
    for (const field of DUPLICATE_FILL_FIELDS) {
      if (Number(merged[field]) > 0) continue;
      const donor = duplicates.find((workout) => Number(workout[field]) > 0);
      if (donor) { merged[field] = donor[field]; filled.push(field); }
    }
    // Only one HealthKit copy of a Strava-written ride carries the Strava link and its metrics.
    if (!merged.stravaMetrics) {
      const linked = duplicates.find((workout) => workout.stravaMetrics);
      if (linked) { merged.stravaMetrics = linked.stravaMetrics; filled.push('stravaMetrics'); }
    }
    const [doc] = workoutDocuments({ workouts: [merged] }, { all: true });
    const stravaActivityId = members.map((workout) => stravaActivityIdFor(stravaLinks, workout.id)).find(Boolean) ?? null;
    const item = { id: doc.id, title: doc.title, url: doc.url, metadata: { ...doc.metadata, stravaActivityId, ...progressaLogFields(primary, minMinutes) } };
    if (duplicates.length) {
      item.duplicateSources = duplicates.map(duplicateSourceSummary);
      if (filled.length) item.metadata = { ...item.metadata, filledFromDuplicates: filled };
    }
    return { item, time: numericTime(primary.startTime || primary.date || '') };
  }).sort((a, b) => b.time - a.time).map(({ item }) => item);
  const selected = args.limit ? items.slice(0, Number(args.limit)) : items;
  return {
    workouts: selected,
    filtered: {
      belowMinDuration: inRange.length - kept.length,
      shortProgressaLogsKept: kept.filter((workout) => progressaLogFields(workout, minMinutes).belowMinDuration).length,
      duplicatesCollapsed: kept.length - groups.length,
      minDurationMinutes: minMinutes,
      includeDuplicates,
    },
  };
}

const WEIGHT_RANGE_DAYS = { '7d': 7, '30d': 30, '90d': 90, '180d': 180, '365d': 365 };

async function bodyMeasurementsForMcp(accountId, args = {}, data = null) {
  const accounts = await readAccounts();
  const account = accounts[safeAccountId(accountId)];
  // Apple Health values still answer when Progressa is not linked or cannot be reached.
  const rows = await readSharedMeasurements(account?.userId || account?.progressa?.userId).catch(() => null);
  return bodyMeasurements(data || await mcpData(accountId), rows, args);
}

function weightHistoryForMcp(data, args = {}) {
  const entries = [...(data.daily || [])]
    .filter((day) => day?.date && Number.isFinite(Number(day.bodyMassKg)) && Number(day.bodyMassKg) > 0)
    .map((day) => ({ date: day.date, bodyMassKg: Number(day.bodyMassKg) }))
    .sort((a, b) => a.date.localeCompare(b.date));

  const rangeDays = WEIGHT_RANGE_DAYS[String(args.range || '')];
  const from = args.from
    ? numericTime(String(args.from))
    : rangeDays ? Date.now() - rangeDays * 86_400_000 : Number.NEGATIVE_INFINITY;
  const to = args.to ? numericTimeEndOfDay(String(args.to)) : Number.POSITIVE_INFINITY;

  const filtered = entries.filter((entry) => {
    const time = numericTime(entry.date);
    return !Number.isFinite(time) || (time >= from && time <= to);
  });
  const limited = args.limit ? filtered.slice(-Number(args.limit)) : filtered;

  const first = limited[0] || null;
  const latest = limited[limited.length - 1] || null;
  return {
    entries: limited,
    unit: 'kg',
    count: limited.length,
    latestKg: latest ? latest.bodyMassKg : null,
    changeKg: first && latest && limited.length > 1
      ? roundToOneDecimal(latest.bodyMassKg - first.bodyMassKg)
      : null,
  };
}

function compactWorkout(workout) {
  const progressaSetCount = Number(workout.progressaDetails?.totalSets || 0);
  const progressaExerciseCount = Number(workout.progressaDetails?.exerciseCount || 0);
  const progressaVolumeKg = Number(workout.progressaDetails?.totalVolumeKg || 0);
  const durationMinutes = Number(workout.durationMinutes ?? 0);
  const energyKcal = Number(workout.energyKcal ?? workout.activeEnergyKcal ?? 0);
  const effectiveDurationMinutes = durationMinutes > 0
    ? durationMinutes
    : workout.source === 'progressa'
      ? clamp(progressaSetCount * 2.5 + progressaExerciseCount * 4, 0, 180)
      : 0;
  const effectiveEnergyKcal = energyKcal > 0
    ? energyKcal
    : workout.source === 'progressa'
      ? clamp(effectiveDurationMinutes * 4.5 + progressaVolumeKg / 120, 0, 900)
      : 0;
  return {
    id: workout.id,
    source: workout.source || 'quantivita',
    startTime: workout.startTime || workout.date || null,
    durationMinutes,
    energyKcal: workout.energyAvailable === false || workout.energyKcal == null ? null : energyKcal,
    effectiveDurationMinutes: roundToOneDecimal(effectiveDurationMinutes),
    effectiveEnergyKcal: workout.energyAvailable === false ? null : roundToOneDecimal(effectiveEnergyKcal),
    distanceMeters: workout.distanceAvailable === false || workout.distanceMeters == null ? null : Number(workout.distanceMeters),
    averageHeartRate: measuredOrStrava(workout, 'averageHeartRate').value,
    maxHeartRate: measuredOrStrava(workout, 'maxHeartRate').value,
    avgPowerWatts: measuredOrStrava(workout, 'avgPowerWatts').value, maxPowerWatts: measuredOrStrava(workout, 'maxPowerWatts').value,
    avgCadenceRpm: measuredOrStrava(workout, 'avgCadenceRpm').value, maxCadenceRpm: workout.maxCadenceRpm ?? null,
    normalizedPowerWatts: measuredOrStrava(workout, 'normalizedPowerWatts').value,
    metricsSource: metricsSourceFor(workout),
    merge: workout.merge ?? null, duplicateSources: otherDuplicateSources(workout),
    metricsNote: workout.metricsNote ?? metricsNoteFor(workout), elapsedDurationMinutes: workout.elapsedDurationMinutes ?? null,
    progressaDetails: workout.progressaDetails
      ? {
          exerciseCount: progressaExerciseCount,
          totalSets: progressaSetCount,
          totalVolumeKg: progressaVolumeKg,
        }
      : null,
  };
}

function enrichedWorkoutForMcp(workout, { includeLaps = false } = {}) {
  const compact = compactWorkout(workout);
  return {
    ...workout,
    title: workoutDisplayTitle(workout),
    quantivitaDerived: {
      ...compact,
      localDate: localDate(workout.startTime || workout.date),
      startTimestampMs: numericTime(workout.startTime || workout.date),
      estimatedDurationMinutes: compact.effectiveDurationMinutes,
      estimatedEnergyKcal: compact.effectiveEnergyKcal,
      distanceKm: Number(workout.distanceMeters || 0) > 0
        ? roundToOneDecimal(Number(workout.distanceMeters) / 1000)
        : null,
      paceMinPerKm: paceMinPerKm(workout),
      kilometerSplits: kilometerSplitsForWorkout(workout),
      ...sportMetricFields(workout, { includeLaps }),
      progressaStrength: workout.progressaDetails
        ? {
            exerciseCount: workout.progressaDetails.exerciseCount || 0,
            totalSets: workout.progressaDetails.totalSets || 0,
            totalVolumeKg: workout.progressaDetails.totalVolumeKg || 0,
            // muscleGroup comes from the exercise name when Progressa stores none.
            exercises: (workout.progressaDetails.exercises || []).map((exercise) => ({
              ...exercise, muscleGroup: muscleGroupFor(exercise) || '', secondaryMuscleGroups: secondaryMusclesFor(exercise),
            })),
            setsByMuscleGroup: setsByMuscleGroup(workout.progressaDetails.exercises),
          }
        : null,
    },
  };
}

async function workoutDetailsForMcp(data, requestedId, accountId, { includeStreams = false } = {}) {
  const id = String(requestedId || '').replace(/^workout:/, '');
  const comparableId = id.replace(/^progressa:/, '');
  const workout = (data.workouts || []).find((candidate) =>
    String(candidate.id || '') === id ||
    String(candidate.externalWorkoutId || '') === id ||
    String(candidate.id || '').replace(/^progressa:/, '') === comparableId,
  );
  if (!workout) throw new Error(`Workout not found: ${requestedId}`);
  const stravaLinks = accountId ? (await readEnrichment(accountId)).links : {};
  // The Strava app often writes a ride to HealthKit several times and only one copy is linked:
  // a copy without its own link uses the linked copy of the same session.
  const linkHolder = stravaLinks[workout.id]?.status === 'matched'
    ? workout
    : groupDuplicateWorkouts(data.workouts || []).find(({ members }) => members.includes(workout))
      ?.members.find((member) => stravaLinks[member.id]?.status === 'matched') ?? workout;
  const viaCopy = linkHolder !== workout;
  const strava = await stravaEnrichmentSummaryForMcp(accountId, linkHolder.id);
  const enriched = enrichedWorkoutForMcp(viaCopy ? { ...workout, stravaMetrics: linkHolder.stravaMetrics } : workout, { includeLaps: true });
  const link = stravaLinks[linkHolder.id];
  const details = {
    workout: {
      ...enriched,
      ...(Array.isArray(workout.duplicateSources) ? { duplicateSources: otherDuplicateSources(workout) } : {}),
      stravaActivityId: strava?.stravaActivityId ?? stravaActivityIdFor(stravaLinks, linkHolder.id),
      stravaLink: link
        ? { status: link.status, matchedBy: link.matchedBy ?? 'app', lastAttemptAt: link.lastAttemptAt ?? null, ...(viaCopy ? { viaDuplicateId: linkHolder.id } : {}) }
        : { status: 'not-attempted' },
      stravaEnrichment: strava,
      quantivitaDerived: withConsistentZoneMinutes({
        ...withRunAnalysis(withStravaFallback(enriched.quantivitaDerived, strava), workout),
        ...heartRateZoneFields(zoneSampleSource(workout, strava), accountId ? await heartRateSettingsFor(accountId, data) : null),
      }),
    },
  };
  return includeStreams ? details : withoutStreams(details);
}

// Raw per-sample arrays make a run's details ~130k characters (mostly Strava streams); the
// default answer leaves them out and says so. includeStreams: true returns everything.
const RAW_SAMPLE_FIELDS = ['heartRateSamples', 'speedSamples', 'powerSamples', 'cadenceSamples', 'runningPowerSamples', 'swimLaps', 'routePoints'];
function withoutStreams(details) {
  const workout = { ...details.workout };
  const omitted = [];
  for (const field of RAW_SAMPLE_FIELDS) {
    if (Array.isArray(workout[field]) && workout[field].length) { omitted.push(`${field} (${workout[field].length})`); }
    if (Array.isArray(workout[field])) delete workout[field];
  }
  if (workout.stravaEnrichment?.streams) {
    workout.stravaEnrichment = { ...workout.stravaEnrichment, streams: null };
    omitted.push('stravaEnrichment.streams');
  }
  workout.streamsOmitted = omitted.length ? { fields: omitted, note: 'Raw sample arrays left out; call again with includeStreams: true for them.' } : null;
  return { workout };
}

// Time in zones uses the workout's own HR samples; a Strava-written copy has none, so the
// linked activity's HR stream stands in (same zones either way).
function zoneSampleSource(workout, strava) {
  if (Array.isArray(workout.heartRateSamples) && workout.heartRateSamples.length) return workout;
  const hr = strava?.streams?.heartrate?.data;
  const time = strava?.streams?.time?.data;
  const start = Date.parse(workout.startTime || '');
  if (!Array.isArray(hr) || !Array.isArray(time) || hr.length !== time.length || !Number.isFinite(start)) return workout;
  return {
    ...workout,
    heartRateSamples: hr.map((bpm, index) => ({ time: new Date(start + Number(time[index]) * 1000).toISOString(), bpm })),
    heartRateZoneSampleSource: 'strava-stream',
  };
}

// heartRateSamples.zoneMinutes used to be Strava's own HR zones (the athlete's Strava zone
// settings), which disagreed with timeInZonesSeconds. It now uses the same zones and samples
// as timeInZonesSeconds; Strava's buckets stay available as stravaZoneMinutes.
function withConsistentZoneMinutes(derived) {
  const seconds = derived.timeInZonesSeconds;
  const strava = derived.heartRateSamples?.available ? derived.heartRateSamples.zoneMinutes : null;
  const power = derived.powerSamples?.available
    ? {
        ...derived.powerSamples,
        zoneSource: 'strava',
        zoneNote: "Strava's own power distribution (GET /activities/{id}/zones): Strava's buckets based on the FTP set in the Strava account, bucket 1 = lowest. Not a Quantivita zone model; no FTP is applied here.",
      }
    : derived.powerSamples;
  if (!seconds) {
    return {
      ...derived,
      ...(derived.powerSamples ? { powerSamples: power } : {}),
      ...(derived.heartRateSamples?.available
        ? { heartRateSamples: { ...derived.heartRateSamples, zoneSource: 'strava', zoneNote: "Strava's own HR zones: the Quantivita zones could not be applied (no heart-rate samples or no max heart rate)." } }
        : {}),
    };
  }
  const zoneMinutes = Object.fromEntries(Object.entries(seconds).map(([key, value]) => [key.replace(/^z/, ''), Math.round(value / 60 * 100) / 100]));
  return {
    ...derived,
    ...(derived.powerSamples ? { powerSamples: power } : {}),
    heartRateSamples: {
      available: true,
      zoneMinutes,
      zoneSource: 'quantivita',
      ...(strava ? { stravaZoneMinutes: strava, stravaZoneNote: "Strava's own HR zones (the athlete's Strava zone settings); they differ from the Quantivita zones." } : {}),
    },
  };
}

// The app stores a merged workout's duplicateSources including the workout itself; MCP lists only the others.
function otherDuplicateSources(workout) {
  return (Array.isArray(workout.duplicateSources) ? workout.duplicateSources : [])
    .filter((source) => String(source?.id ?? source) !== String(workout.id));
}

function stravaActivityIdFor(links, workoutId) {
  const link = links?.[workoutId];
  return link?.status === 'matched' ? String(link.stravaActivityId) : null;
}

function heartRateZoneFields(workout, settings) {
  const result = settings ? timeInZones(workout, settings) : null;
  if (!result) return { timeInZonesSeconds: null, timeAboveEasyCeilingSeconds: null };
  return {
    timeInZonesSeconds: result.timeInZonesSeconds,
    timeAboveEasyCeilingSeconds: result.timeAboveEasyCeilingSeconds,
    heartRateZoneContext: {
      easyCeilingBpm: result.easyCeilingBpm,
      zoneBasis: result.zoneBasis,
      maxHeartRateSource: result.maxHeartRateSource,
      zones: settings.zones.map(({ zone, minBpm, maxBpm }) => ({ zone, minBpm, maxBpm })),
      source: workout.heartRateZoneSampleSource || 'heartRateSamples',
      zoneSource: 'get_heart_rate_zones',
    },
  };
}

// Detail-only analysis (kept out of the daily/summary documents to keep those small):
// per-split heart rate and walk time, plus contiguous run/walk segments from speedSamples.
function withRunAnalysis(derived, workout) {
  const walkSpeedMps = walkSpeedThresholdMps();
  const stopSpeedMps = stopSpeedThresholdMps();
  const segments = runWalkSegments(workout, { walkSpeedMps, stopSpeedMps });
  const kilometerSplits = derived.kilometerSplits;
  const splits = kilometerSplits?.available
    ? analyzedSplits(workout, kilometerSplits.splits, segments)
    : kilometerSplits?.splits || [];
  const ofType = (type) => segments.filter((segment) => segment.type === type);
  const walkSegments = ofType('walk');
  const stopSegments = ofType('stop');
  return {
    ...derived,
    kilometerSplits: kilometerSplits
      ? {
          ...kilometerSplits,
          splits,
          elevationNote: splits.some((split) => split.elevationGainMeters !== null)
            ? null
            : 'Per-split elevation is not synced (no altitude series); only the workout total elevationGainMeters is available.',
        }
      : kilometerSplits,
    segments,
    segmentSummary: segments.length
      ? {
          walkSpeedThresholdMps: walkSpeedMps,
          stopSpeedThresholdMps: stopSpeedMps,
          minSegmentSeconds: DEFAULT_MIN_SEGMENT_SECONDS,
          minStartSegmentSeconds: DEFAULT_MIN_START_SEGMENT_SECONDS,
          runSegments: ofType('run').length,
          walkSegments: walkSegments.length,
          walkSeconds: walkSegments.reduce((sum, segment) => sum + segment.durationSeconds, 0),
          stopSegments: stopSegments.length,
          stopSeconds: stopSegments.reduce((sum, segment) => sum + segment.durationSeconds, 0),
          source: 'speedSamples',
        }
      : null,
  };
}

// The classic quantivitaDerived power/cadence/HR fields come only from the HealthKit workout
// itself, which Strava-written workouts (e.g. a Zwift ride) often leave empty even though
// Strava has the real numbers — fall back to Strava there, same priority as the app's own UI.
function withStravaFallback(derived, strava) {
  const detail = strava?.detail;
  const computed = strava?.computed;
  if (!detail && !computed) return derived;
  return {
    ...derived,
    avgPowerWatts: derived.avgPowerWatts ?? (computed?.hasPowerMeter ? detail?.averageWatts ?? null : null),
    maxPowerWatts: derived.maxPowerWatts ?? (computed?.hasPowerMeter ? detail?.maxWatts ?? null : null),
    normalizedPowerWatts: derived.normalizedPowerWatts ?? computed?.normalizedPowerWatts ?? null,
    avgCadenceRpm: derived.avgCadenceRpm ?? detail?.averageCadence ?? null,
    averageHeartRate: derived.averageHeartRate ?? detail?.averageHeartrate ?? null,
    maxHeartRate: derived.maxHeartRate ?? detail?.maxHeartrate ?? null,
    powerSamples: powerSamplesForMcp(computed),
    heartRateSamples: heartRateSamplesForMcp(computed),
  };
}

function powerSamplesForMcp(computed) {
  if (!computed?.hasPowerMeter) return { available: false };
  return {
    available: true,
    bestPowerWatts: computed.bestPowerWatts || null,
    zoneMinutes: computed.powerZoneMinutes || null,
  };
}

function heartRateSamplesForMcp(computed) {
  if (!computed?.heartRateZoneMinutes) return { available: false };
  return {
    available: true,
    zoneMinutes: computed.heartRateZoneMinutes,
  };
}

// Strava enrichment (power, zones, NP/IF-friendly metrics, virtual-ride flag, raw per-second
// streams) lives in its own cache file, not in the main workout store — attach it for MCP tools.
// MCP view of the account: calibrated strain plus, for workouts linked to Strava, the Strava
// summary metrics (stravaMetrics). HealthKit copies written by the Strava app (e.g. Zwift
// rides) carry no HR/power samples, so list and daily views fall back to these.
async function mcpData(accountId) {
  if (accountId) {
    // Give a due Strava backfill a few seconds so this answer can include it; never block longer.
    await Promise.race([scheduleStravaSync(accountId), new Promise((resolve) => setTimeout(resolve, 4000).unref())]);
  }
  const data = withCalibratedStrain(await readUserData(accountId));
  if (!accountId) return data;
  const cache = await readEnrichment(accountId);
  if (!Object.keys(cache.links).length) return data;
  return {
    ...data,
    workouts: (data.workouts || []).map((workout) => {
      const link = cache.links[workout?.id];
      if (link?.status !== 'matched') return workout;
      const activity = cache.activities[link.stravaActivityId];
      const detail = activity?.detail;
      const metrics = {
        stravaActivityId: String(link.stravaActivityId),
        averageHeartRate: detail?.averageHeartrate ?? null,
        maxHeartRate: detail?.maxHeartrate ?? null,
        avgPowerWatts: activity?.computed?.hasPowerMeter ? detail?.averageWatts ?? null : null,
        maxPowerWatts: activity?.computed?.hasPowerMeter ? detail?.maxWatts ?? null : null,
        normalizedPowerWatts: activity?.computed?.normalizedPowerWatts ?? null,
        avgCadenceRpm: detail?.averageCadence ?? null,
        indoor: detail ? detail.trainer === true || detail.sportType === 'VirtualRide' : null,
      };
      metrics.note = stravaMetricsNote(activity, metrics);
      return { ...workout, stravaMetrics: metrics };
    }),
  };
}

/** Why the linked Strava activity can't supply HR or power, or null when it does. */
function stravaMetricsNote(activity, metrics) {
  if (!activity) return 'Linked to Strava, but the activity details have not been fetched yet (retried in the background).';
  const reasons = [];
  if (!(metrics.averageHeartRate > 0)) reasons.push('Strava has no heart-rate data for this activity (no HR sensor recorded)');
  if (!(metrics.avgPowerWatts > 0)) {
    reasons.push(activity.computed?.hasPowerMeter === false || activity.detail?.deviceWatts === false
      ? 'Strava has no measured power (no power meter; Strava estimates are not used)'
      : 'Strava has no power data for this activity');
  }
  return reasons.length ? `${reasons.join('; ')}.` : null;
}

/** HealthKit value when present, else the linked Strava value; source says which. */
function measuredOrStrava(workout, field) {
  const own = Number(workout?.[field]);
  if (own > 0) return { value: own, source: 'healthkit' };
  const strava = Number(workout?.stravaMetrics?.[field]);
  if (strava > 0) return { value: strava, source: 'strava' };
  return { value: null, source: null };
}

/** Only when HR or power is still missing after the Strava fallback. */
function metricsNoteFor(workout) {
  const missingHr = measuredOrStrava(workout, 'averageHeartRate').value === null;
  const missingPower = Number(workout?.typeCode) === 3 && measuredOrStrava(workout, 'avgPowerWatts').value === null;
  if (!missingHr && !missingPower) return null;
  return workout?.stravaMetrics?.note ?? workout?.metricsNote ?? noSamplesNote(workout);
}

// A workout saved to HealthKit without any heart-rate or energy samples (e.g. started on the
// phone with no Watch recording) has nothing to recover; say so instead of leaving bare nulls.
function noSamplesNote(workout) {
  const noHrSamples = !(Array.isArray(workout?.heartRateSamples) && workout.heartRateSamples.length);
  const noEnergy = workout?.energyAvailable === false || !(Number(workout?.energyKcal) > 0);
  if (!noHrSamples || !noEnergy || workout?.source === 'progressa') return null;
  return `${workout?.sourceName || 'The recording app'} saved this workout to Apple Health without heart-rate or energy samples, so there are no measured values for it.`;
}

function metricsSourceFor(workout) {
  const used = ['averageHeartRate', 'avgPowerWatts'].map((field) => measuredOrStrava(workout, field).source).filter(Boolean);
  if (!used.length) return null;
  return used.every((source) => source === used[0]) ? used[0] : 'mixed';
}

async function stravaLinksFor(accountId) {
  return accountId ? (await readEnrichment(accountId)).links : {};
}

async function stravaEnrichmentSummaryForMcp(accountId, healthKitId) {
  if (!accountId || !healthKitId) return null;
  const cache = await readEnrichment(accountId);
  const link = cache.links[healthKitId];
  if (!link || link.status !== 'matched') return null;
  const activity = cache.activities[link.stravaActivityId];
  if (!activity) return null;
  return {
    stravaActivityId: link.stravaActivityId,
    detail: activity.detail || null,
    computed: activity.computed || null,
    streams: activity.streams || null,
    fetchedAt: activity.fetchedAt || null,
  };
}



function trainingLoadForDay(day, workouts) {
  const strain = Number(day.strainScore ?? day.strain ?? 0);
  const aggregate = workoutAggregate(workouts);
  const cardiovascularLoad = workouts.reduce((sum, workout) => {
    const compact = compactWorkout(workout);
    const duration = Number(compact.effectiveDurationMinutes || 0);
    const resting = Number(day.restingHeartBpm || 60);
    const maxHr = Number(workout.maxHeartRate || day.maxHeartBpm || 190);
    const reserve = Math.max(maxHr - resting, 1);
    const avg = Number(workout.averageHeartRate || 0);
    const reservePercent = avg > 0
      ? (avg - resting) / reserve
      : estimatedReserveFromEnergy(Number(compact.effectiveEnergyKcal || 0), duration);
    return sum + duration * strainZoneWeight(reservePercent);
  }, 0);
  return {
    strain,
    strainLabel: day.strainLabel || strainBandForPercent(strain),
    strainRawScore: day.strainRawScore ?? null,
    strainLoad: day.strainLoad ?? null,
    cardiovascularLoad: roundToOneDecimal(cardiovascularLoad),
    workoutLoad: aggregate,
    interpretation:
      strain >= 95
        ? 'exceptional daily load'
        : strain >= 80
          ? 'high but not capped-out daily load'
          : strain >= 55
            ? 'moderate training load'
            : 'light training load',
  };
}

function trendContextForDay(days, index) {
  const previous7Days = days.slice(Math.max(0, index - 7), index);
  const previous30Days = days.slice(Math.max(0, index - 30), index);
  const current = days[index] || {};
  const previous7 = dailyWindowAggregate(previous7Days);
  const previous30 = dailyWindowAggregate(previous30Days);
  return {
    previous7,
    previous30,
    deltasVsPrevious7: {
      recovery: delta(Number(current.recoveryScore ?? current.readinessScore ?? current.readiness), previous7.avgRecovery),
      sleepScore: delta(Number(current.sleepScore ?? current.sleep), previous7.avgSleepScore),
      strain: delta(Number(current.strainScore ?? current.strain), previous7.avgStrain),
      hrvMs: delta(Number(current.hrvMs), previous7.avgHrvMs),
      restingHeartBpm: delta(Number(current.restingHeartBpm), previous7.avgRestingHeartBpm),
    },
  };
}

function healthAggregates(data) {
  const daily = [...(data.daily || [])].filter((day) => day?.date);
  const workouts = Array.isArray(data.workouts) ? data.workouts : [];
  return {
    dailyCount: daily.length,
    workoutCount: workouts.length,
    latest7Days: dailyWindowAggregate(daily.slice(-7)),
    latest30Days: dailyWindowAggregate(daily.slice(-30)),
    workoutsLatest30Days: workoutAggregate(workouts.filter((workout) => {
      const time = numericTime(workout.startTime || workout.date);
      return time && time >= Date.now() - 30 * 24 * 60 * 60 * 1000;
    })),
    progressa: {
      workoutCount: workouts.filter((workout) => workout.source === 'progressa').length,
      totalSets: workouts.reduce((sum, workout) => sum + Number(workout.progressaDetails?.totalSets || 0), 0),
      totalVolumeKg: roundToOneDecimal(workouts.reduce(
        (sum, workout) => sum + Number(workout.progressaDetails?.totalVolumeKg || 0),
        0,
      )),
    },
  };
}

function dailyWindowAggregate(days) {
  const rows = days.filter(Boolean);
  return {
    count: rows.length,
    avgRecovery: average(rows.map((day) => day.recoveryScore ?? day.readinessScore ?? day.readiness)),
    avgSleepScore: average(rows.map((day) => day.sleepScore ?? day.sleep)),
    avgStrain: average(rows.map((day) => day.strainScore ?? day.strain)),
    avgHrvMs: average(rows.map((day) => day.hrvMs)),
    avgRestingHeartBpm: average(rows.map((day) => day.restingHeartBpm)),
    totalSleepMinutes: roundToOneDecimal(rows.reduce((sum, day) => sum + Number(day.sleepMinutes || 0), 0)),
    totalSteps: Math.round(rows.reduce((sum, day) => sum + Number(day.steps || 0), 0)),
    totalActiveEnergyKcal: Math.round(rows.reduce((sum, day) => sum + Number(day.activeEnergyKcal || 0), 0)),
  };
}

function workoutAggregate(workouts) {
  return {
    count: workouts.length,
    missingEnergyCount: workouts.filter(w => w.energyAvailable === false || w.energyKcal == null).length,
    missingDistanceCount: workouts.filter(w => w.distanceAvailable === false || w.distanceMeters == null).length,
    totalsNote: 'Totals include available canonical measurements only; missing values are not measured zeroes.',
    totalDurationMinutes: roundToOneDecimal(workouts.reduce((sum, workout) => {
      const compact = compactWorkout(workout);
      return sum + Number(compact.effectiveDurationMinutes || 0);
    }, 0)),
    totalEnergyKcal: Math.round(workouts.reduce((sum, workout) => {
      const compact = compactWorkout(workout);
      return sum + Number(compact.effectiveEnergyKcal || 0);
    }, 0)),
    totalDistanceKm: roundToOneDecimal(workouts.reduce((sum, workout) => sum + Number(workout.distanceMeters || 0), 0) / 1000),
  };
}

function delta(value, baselineValue) {
  if (!Number.isFinite(value) || !Number.isFinite(Number(baselineValue))) return null;
  return roundToOneDecimal(value - Number(baselineValue));
}

function strainBandForPercent(percent) {
  if (percent >= 95) return 'Very high';
  if (percent >= 80) return 'High';
  if (percent >= 55) return 'Moderate';
  if (percent >= 24) return 'Light';
  return 'Restorative';
}

function average(values) {
  const numbers = values.map(Number).filter((value) => Number.isFinite(value) && value > 0);
  if (!numbers.length) return null;
  return roundToOneDecimal(numbers.reduce((sum, value) => sum + value, 0) / numbers.length);
}

function paceMinPerKm(workout) {
  const distanceKm = Number(workout.distanceMeters || 0) / 1000;
  const duration = Number(workout.durationMinutes || 0);
  if (distanceKm <= 0 || duration <= 0) return null;
  return roundToOneDecimal(duration / distanceKm);
}

function numericTimeEndOfDay(value) {
  if (/^\d{4}-\d{2}-\d{2}$/.test(String(value))) return numericTime(String(value) + 'T23:59:59.999Z');
  return numericTime(value);
}

function numericTime(value) {
  if (!value) return 0;
  if (typeof value === 'number') {
    return value < 1000000000000 ? value * 1000 : value;
  }
  const parsed = Date.parse(String(value));
  return Number.isFinite(parsed) ? parsed : 0;
}

function latestDaily(data) {
  return [...(data.daily || [])].filter((day) => day?.date).sort((a, b) => b.date.localeCompare(a.date))[0] || null;
}

function scoreHealthDocument(doc, terms, query) {
  const haystack = `${doc.id} ${doc.title} ${doc.text} ${JSON.stringify(doc.metadata || {})}`.toLowerCase();
  if (!terms.length) return 1;
  let score = 0;
  if (query && haystack.includes(query)) score += 10;
  for (const term of terms) {
    if (haystack.includes(term)) score += 2;
  }
  if (doc.metadata?.type === 'summary') score += 1;
  return score;
}

function quantivitaCoverageFor(data, day = null) {
  const selectedDay = day || latestDaily(data) || {};
  const workouts = Array.isArray(data.workouts) ? data.workouts : [];
  const dayWorkouts = selectedDay?.date
    ? workouts.filter((workout) => localDate(workout.startTime || workout.date) === selectedDay.date)
    : [];
  const nutrition = nutritionHydrationForDay(selectedDay, dayWorkouts);
  return {
    vo2Max: vo2MaxFor(data, selectedDay, dayWorkouts),
    bodyBattery: bodyBatteryForDay(data, selectedDay, dayWorkouts),
    kilometerSplits: kilometerSplitCoverage(dayWorkouts),
    missingDays: missingDayCoverage(data),
    nutrition,
    hydration: nutrition.hydration,
  };
}

function vo2MaxFor(data, day, workouts) {
  const value = firstNumeric(
    day?.vo2Max,
    day?.vo2max,
    day?.vo2MaxMlKgMin,
    day?.cardioFitness,
    data.profile?.vo2Max,
    data.profile?.vo2max,
    ...workouts.flatMap((workout) => [
      workout.vo2Max,
      workout.vo2max,
      workout.vo2MaxMlKgMin,
      workout.cardioFitness,
    ]),
  );
  return {
    value,
    unit: 'ml/kg/min',
    available: value !== null,
    source: value === null ? null : 'synced',
    note: value === null ? 'No explicit VO2max field was found in the synced Quantivita data.' : null,
  };
}

function bodyBatteryForDay(data, day, workouts) {
  const explicit = firstNumeric(day?.bodyBattery, day?.bodyBatteryScore, day?.energyReserveScore);
  if (explicit !== null) {
    return {
      value: Math.round(clamp(explicit, 0, 100)),
      available: true,
      source: 'synced',
      inputs: { explicit: true },
      note: null,
    };
  }

  const daily = Array.isArray(data.daily) ? data.daily : [];
  const hrvValues = daily.map((row) => Number(row.hrvMs || 0)).filter((value) => value > 0);
  const rhrValues = daily.map((row) => Number(row.restingHeartBpm || 0)).filter((value) => value > 0);
  const sleepValues = daily.map((row) => Number(row.sleepMinutes || 0)).filter((value) => value > 0);
  const baselines = {
    hrvMs: baseline(hrvValues),
    restingHeartBpm: baseline(rhrValues),
    sleepMinutes: baseline(sleepValues),
  };
  const sleepScore = sleepScoreFor(day || {}, baselines.sleepMinutes.median);
  const recovery = Number(day?.recoveryScore ?? day?.readinessScore ?? day?.readiness);
  const recoveryScore = Number.isFinite(recovery) && recovery > 0
    ? Math.round(clamp(recovery, 0, 100))
    : recoveryDebugFor(day || {}, baselines, sleepScore, workouts).score;
  const strainPercent = Number((day?.strainScore ?? day?.strain ?? calibratedStrainForDay(day || {}, workouts).percent) || 0);
  const stressScore = Math.round(clamp(Number(day?.stressScore ?? day?.stress ?? day?.stressAverage ?? 20), 0, 100));
  const activeEnergyKcal = Number(day?.activeEnergyKcal || 0);
  const steps = Number(day?.steps || 0);
  const activityDrain = clamp(activeEnergyKcal / 18, 0, 28);
  const stepDrain = clamp((steps / 12000) * 8, 0, 10);
  const strainDrain = clamp(strainPercent * 0.32, 0, 34);
  const stressDrain = clamp(stressScore * 0.22, 0, 24);
  const restCharge = stressScore <= 12 ? 8 : stressScore <= 20 ? 3 : 0;
  const value = Math.round(clamp(
    recoveryScore * 0.7 + sleepScore * 0.3 - activityDrain - stepDrain - strainDrain - stressDrain + restCharge,
    0,
    100,
  ));
  return {
    value,
    available: true,
    source: 'estimated',
    inputs: {
      recoveryScore,
      sleepScore,
      strainPercent: roundToOneDecimal(strainPercent),
      stressScore,
      activeEnergyKcal,
      steps,
    },
    factors: [
      { label: 'Recovery charge', points: roundToOneDecimal(recoveryScore * 0.7) },
      { label: 'Sleep charge', points: roundToOneDecimal(sleepScore * 0.3) },
      { label: 'Active burn drain', points: -roundToOneDecimal(activityDrain) },
      { label: 'Movement drain', points: -roundToOneDecimal(stepDrain) },
      { label: 'Strain drain', points: -roundToOneDecimal(strainDrain) },
      { label: 'Stress drain', points: -roundToOneDecimal(stressDrain) },
      ...(restCharge > 0 ? [{ label: 'Low-stress recharge', points: restCharge }] : []),
    ],
    note: 'Estimated by Quantivita from recovery/readiness, sleep, HRV/RHR-derived recovery, strain, stress, active energy, steps, and workouts; not a Garmin Body Battery field.',
  };
}

function nutritionHydrationForDay(day, workouts) {
  const dietaryEnergyKcal = Number(day?.dietaryEnergyKcal || 0);
  const dietaryWaterMl = Number(day?.dietaryWaterMl || 0);
  const dietaryCarbohydratesG = Number(day?.dietaryCarbohydratesG || 0);
  const dietaryProteinG = Number(day?.dietaryProteinG || 0);
  const dietaryFatG = Number(day?.dietaryFatG || 0);
  const activeEnergyKcal = Number(day?.activeEnergyKcal || 0);
  const workoutMinutes = workouts.reduce((sum, workout) => sum + Number(compactWorkout(workout).effectiveDurationMinutes || 0), 0);
  const waterBaseTargetMl = 2500;
  const waterActivityExtraMl = activeEnergyKcal * 0.35;
  const waterWorkoutExtraMl = workoutMinutes * 8;
  const waterTargetMl = Math.round(clamp(waterBaseTargetMl + waterActivityExtraMl + waterWorkoutExtraMl, 2000, 4500));
  const nutritionAvailable = [dietaryEnergyKcal, dietaryCarbohydratesG, dietaryProteinG, dietaryFatG].some((value) => value > 0);
  const hydrationAvailable = dietaryWaterMl > 0;
  return {
    available: nutritionAvailable,
    dietaryEnergyKcal,
    dietaryCarbohydratesG,
    dietaryProteinG,
    dietaryFatG,
    netEnergyKcal: Math.round(dietaryEnergyKcal - activeEnergyKcal),
    note: nutritionAvailable ? null : 'Nutrition fields are present but empty or zero for this day.',
    hydration: {
      available: hydrationAvailable,
      dietaryWaterMl,
      waterTargetMl,
      waterBaseTargetMl,
      waterActivityExtraMl: Math.round(waterActivityExtraMl),
      waterWorkoutExtraMl: Math.round(waterWorkoutExtraMl),
      note: hydrationAvailable ? null : 'Hydration/water field is present but empty or zero for this day.',
    },
  };
}

function kilometerSplitCoverage(workouts) {
  const workoutSplits = workouts.map(kilometerSplitsForWorkout);
  const availableWorkouts = workoutSplits.filter((split) => split.available).length;
  return {
    available: availableWorkouts > 0,
    workoutCount: workouts.length,
    availableWorkoutCount: availableWorkouts,
    workouts: workoutSplits,
    note: availableWorkouts > 0
      ? null
      : 'No per-kilometer split series was found. Quantivita exposes workout distance/pace and any synced route flags, but cannot reconstruct exact kilometer splits without split or route samples.',
  };
}

function kilometerSplitsForWorkout(workout) {
  const explicit = Array.isArray(workout.kilometerSplits)
    ? workout.kilometerSplits
    : Array.isArray(workout.splits)
      ? workout.splits
      : Array.isArray(workout.laps)
        ? workout.laps
        : [];
  const splits = explicit.map((split, index) => {
    const durationSeconds = numericOrNull(split.durationSeconds ?? split.seconds ?? split.elapsedSeconds);
    const distanceMeters = numericOrNull(split.distanceMeters ?? split.distance_m ?? split.distance);
    const derivedPace = durationSeconds > 0 && distanceMeters > 0
      ? Math.round((durationSeconds / 60 / (distanceMeters / 1000)) * 100) / 100
      : null;
    return {
      kilometer: Number(split.kilometer ?? split.km ?? index + 1),
      durationSeconds,
      paceMinPerKm: numericOrNull(split.paceMinPerKm ?? split.pace) ?? derivedPace,
      distanceMeters,
    };
  });
  const hasRoute = Boolean(workout.hasRoute || workout.routePointCount || workout.routeSegments);
  return {
    workoutId: String(workout.id || ''),
    available: splits.length > 0,
    source: splits.length > 0 ? 'synced' : null,
    splits,
    hasRoute,
    routePointCount: numericOrNull(workout.routePointCount),
    note: splits.length > 0
      ? null
      : 'No kilometer split field was synced for this workout.',
  };
}

function missingDayCoverage(data) {
  const dates = missingDailyDates(data.daily || []);
  return {
    available: true,
    count: dates.length,
    dates,
    note: dates.length ? 'These calendar dates are absent between the first and latest synced daily rows.' : null,
  };
}

function missingDailyDates(days) {
  const dates = [...new Set((days || []).map((day) => day?.date).filter(Boolean))].sort();
  if (dates.length < 2) return [];
  const missing = [];
  const current = new Date(`${dates[0]}T00:00:00Z`);
  const end = new Date(`${dates.at(-1)}T00:00:00Z`);
  const present = new Set(dates);
  while (current < end) {
    current.setUTCDate(current.getUTCDate() + 1);
    const date = current.toISOString().slice(0, 10);
    if (!present.has(date) && date < dates.at(-1)) missing.push(date);
  }
  return missing;
}

function firstNumeric(...values) {
  for (const value of values) {
    const number = numericOrNull(value);
    if (number !== null && number > 0) return number;
  }
  return null;
}

function mcpToolOutput(structuredContent) {
  return {
    structuredContent,
    content: [{ type: 'text', text: JSON.stringify(structuredContent) }],
  };
}

function searchOutputSchema() {
  return {
    type: 'object',
    properties: {
      results: {
        type: 'array',
        items: {
          type: 'object',
          properties: {
            id: { type: 'string' },
            title: { type: 'string' },
            url: { type: 'string' },
          },
          required: ['id', 'title', 'url'],
        },
      },
    },
    required: ['results'],
  };
}

function fetchOutputSchema() {
  return {
    type: 'object',
    properties: {
      id: { type: 'string' },
      title: { type: 'string' },
      text: { type: 'string' },
      url: { type: 'string' },
      metadata: { type: 'object' },
    },
    required: ['id', 'title', 'text', 'url'],
  };
}

async function authForMcpMessage(request, message) {
  if (!mcpMethodRequiresAuth(message.method)) {
    return { ok: true, accountId: '' };
  }
  return mcpAuthContext(request);
}

function mcpMethodRequiresAuth(method) {
  return ['tools/call', 'resources/list', 'resources/read'].includes(String(method || ''));
}

async function mcpAuthContext(request) {
  const token = bearerToken(request);
  const tokenMap = parseMcpTokens();
  const accountId = tokenMap.get(token) || accountIdFromMcpAccessToken(token);
  if (!accountId) {
    return { ok: false, status: 401, error: 'Unauthorized' };
  }
  const accounts = await readAccounts();
  if (!accounts[safeAccountId(accountId)]) {
    return { ok: false, status: 403, error: 'MCP account is not registered' };
  }
  return { ok: true, accountId };
}

function parseMcpTokens() {
  const rows = String(process.env.QUANTIVITA_MCP_TOKENS || '')
    .split(',')
    .map((row) => row.trim())
    .filter(Boolean);
  const tokens = new Map();
  for (const row of rows) {
    const separator = row.indexOf(':');
    if (separator <= 0) continue;
    const token = row.slice(0, separator);
    const accountId = row.slice(separator + 1);
    if (token && accountId) tokens.set(token, accountId);
  }
  return tokens;
}

function mcpAuthError(response, auth) {
  response
    .status(auth.status || 401)
    .set(
      'WWW-Authenticate',
      `Bearer realm="Quantivita MCP", resource_metadata="${publicBaseUrl}/.well-known/oauth-protected-resource/mcp"`,
    )
    .json({ error: auth.error || 'Unauthorized' });
}

function originAllowed(request) {
  const origin = request.get('origin');
  if (!origin) return true;
  try {
    const host = new URL(origin).hostname;
    return [
      'chatgpt.com',
      'chat.openai.com',
      'platform.openai.com',
      'api.openai.com',
      'localhost',
      '127.0.0.1',
    ].some((allowed) => host === allowed || host.endsWith(`.${allowed}`));
  } catch {
    return false;
  }
}

function mcpResult(id, result) {
  return { jsonrpc: '2.0', id, result };
}

function mcpError(id, code, message) {
  return { jsonrpc: '2.0', id, error: { code, message } };
}

function escapeHtml(value) {
  return String(value)
    .replace(/&/g, '&amp;')
    .replace(/"/g, '&quot;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;');
}

function oauthAuthorizationServerMetadata(_request, response) {
  response.json({
    issuer: publicBaseUrl,
    authorization_endpoint: `${publicBaseUrl}/oauth/authorize`,
    token_endpoint: `${publicBaseUrl}/oauth/token`,
    registration_endpoint: `${publicBaseUrl}/oauth/register`,
    response_types_supported: ['code'],
    grant_types_supported: ['authorization_code'],
    token_endpoint_auth_methods_supported: ['none'],
    code_challenge_methods_supported: ['S256', 'plain'],
    scopes_supported: ['healthdata:read'],
  });
}

function oauthProtectedResourceMetadata(request, response) {
  const resourcePath = request.path.endsWith('/mcp-v2') ? '/mcp-v2' : '/mcp';
  response.json({
    resource: `${publicBaseUrl}${resourcePath}`,
    authorization_servers: [publicBaseUrl],
    bearer_methods_supported: ['header'],
    scopes_supported: ['healthdata:read'],
  });
}

function oauthRegisterClient(request, response) {
  const clientId = `qv_mcp_${crypto.randomBytes(16).toString('hex')}`;
  const redirectUris = Array.isArray(request.body?.redirect_uris)
    ? request.body.redirect_uris.map(String)
    : [];
  oauthClients.set(clientId, {
    clientId,
    redirectUris,
    name: String(request.body?.client_name || 'ChatGPT'),
    createdAt: Date.now(),
  });
  response.status(201).json({
    client_id: clientId,
    client_id_issued_at: Math.floor(Date.now() / 1000),
    token_endpoint_auth_method: 'none',
    redirect_uris: redirectUris,
    grant_types: ['authorization_code'],
    response_types: ['code'],
    scope: 'healthdata:read',
  });
}

function oauthAuthorizePage(request, response) {
  const error = validateAuthorizeRequest(request.query);
  if (error) {
    response.status(400).send(oauthPage(`Quantivita MCP`, `<p>${escapeHtml(error)}</p>`));
    return;
  }

  const accountId = accountIdFromSession(request);
  if (accountId) {
    issueOauthCodeForAccount(accountId, request.query, response);
    return;
  }

  response.cookie('qv_after_login', safeAfterLoginPath(request.originalUrl) || '/oauth/authorize', sessionCookieOptions(10 * 60 * 1000));
  response.type('html').send(oauthPage(
    'Quantivita MCP toegang',
    `<p>Log in met Apple om ChatGPT read-only toegang te geven tot jouw Quantivita healthdata.</p>
    <p>Na het inloggen sturen we je automatisch terug naar ChatGPT. Er is geen handmatige tokenstap meer.</p>
    <a class="button" href="/auth/apple/start">Log in met Apple</a>`,
  ));
}

async function oauthAuthorizeSubmit(request, response) {
  const params = request.body || {};
  const error = validateAuthorizeRequest(params);
  if (error) {
    response.status(400).send(oauthPage('Quantivita MCP', `<p>${escapeHtml(error)}</p>`));
    return;
  }

  const accountId = accountIdFromSession(request);
  if (!accountId) {
    const query = new URLSearchParams();
    for (const key of ['client_id', 'redirect_uri', 'response_type', 'scope', 'state', 'code_challenge', 'code_challenge_method']) {
      if (params[key]) query.set(key, String(params[key]));
    }
    response.redirect(`/oauth/authorize?${query.toString()}`);
    return;
  }
  issueOauthCodeForAccount(accountId, params, response);
}

function issueOauthCodeForAccount(accountId, params, response) {
  const code = crypto.randomBytes(32).toString('base64url');
  oauthCodes.set(code, {
    accountId,
    clientId: String(params.client_id),
    redirectUri: String(params.redirect_uri),
    codeChallenge: String(params.code_challenge || ''),
    codeChallengeMethod: String(params.code_challenge_method || 'plain'),
    expiresAt: Date.now() + 10 * 60 * 1000,
  });
  const redirectUrl = new URL(String(params.redirect_uri));
  redirectUrl.searchParams.set('code', code);
  if (params.state) redirectUrl.searchParams.set('state', String(params.state));
  response.redirect(redirectUrl.toString());
}

function oauthToken(request, response) {
  const grantType = String(request.body?.grant_type || '');
  const code = String(request.body?.code || '');
  const verifier = String(request.body?.code_verifier || '');
  const redirectUri = String(request.body?.redirect_uri || '');
  const clientId = String(request.body?.client_id || '');
  if (grantType !== 'authorization_code') {
    response.status(400).json({ error: 'unsupported_grant_type' });
    return;
  }
  const entry = oauthCodes.get(code);
  oauthCodes.delete(code);
  if (!entry || entry.expiresAt < Date.now()) {
    response.status(400).json({ error: 'invalid_grant' });
    return;
  }
  if (entry.clientId !== clientId || entry.redirectUri !== redirectUri || !pkceMatches(entry, verifier)) {
    response.status(400).json({ error: 'invalid_grant' });
    return;
  }
  response.json({
    access_token: signMcpAccessToken(entry.accountId),
    token_type: 'Bearer',
    expires_in: 30 * 24 * 60 * 60,
    scope: 'healthdata:read',
  });
}

function validateAuthorizeRequest(params) {
  if (String(params.response_type || '') !== 'code') return 'response_type=code is verplicht.';
  if (!params.client_id) return 'client_id ontbreekt.';
  if (!params.redirect_uri) return 'redirect_uri ontbreekt.';
  const client = oauthClients.get(String(params.client_id));
  if (client?.redirectUris?.length && !client.redirectUris.includes(String(params.redirect_uri))) {
    return 'redirect_uri is niet geregistreerd voor deze client.';
  }
  return '';
}

function hiddenOauthFields(params) {
  return ['client_id', 'redirect_uri', 'response_type', 'scope', 'state', 'code_challenge', 'code_challenge_method']
    .map((key) => `<input type="hidden" name="${key}" value="${escapeHtml(String(params[key] || ''))}">`)
    .join('\n');
}

function safeAfterLoginPath(value) {
  const raw = String(value || '');
  if (!raw.startsWith('/oauth/authorize')) return '';
  try {
    const url = new URL(raw, publicBaseUrl);
    if (url.origin !== publicBaseUrl || url.pathname !== '/oauth/authorize') return '';
    return `${url.pathname}${url.search}`;
  } catch {
    return '';
  }
}

function oauthPage(title, body) {
  return `<!doctype html>
<html lang="nl">
  <head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <title>${escapeHtml(title)}</title>
    <style>
      :root { color-scheme: light; font-family: -apple-system, BlinkMacSystemFont, "SF Pro Display", "Segoe UI", sans-serif; }
      body { margin: 0; min-height: 100vh; display: grid; place-items: center; background: linear-gradient(135deg, #f7fbff, #edf8f3); color: #111827; }
      main { width: min(440px, calc(100vw - 32px)); padding: 28px; border-radius: 28px; background: rgba(255,255,255,.76); border: 1px solid rgba(255,255,255,.72); box-shadow: 0 24px 80px rgba(17,24,39,.12); backdrop-filter: blur(28px); }
      h1 { margin: 0 0 10px; font-size: 28px; }
      p { color: #4b5563; line-height: 1.45; }
      label { display: block; margin: 18px 0 8px; font-weight: 700; }
      input { width: 100%; box-sizing: border-box; padding: 14px 16px; border-radius: 16px; border: 1px solid #d1d5db; font-size: 16px; }
      button, .button { display: block; box-sizing: border-box; width: 100%; margin-top: 18px; padding: 14px 16px; border: 0; border-radius: 16px; background: #111827; color: white; font-weight: 800; font-size: 16px; text-align: center; text-decoration: none; }
    </style>
  </head>
  <body><main><h1>${escapeHtml(title)}</h1>${body}</main></body>
</html>`;
}

function signMcpAccessToken(accountId) {
  const payload = Buffer.from(JSON.stringify({
    sub: accountId,
    scope: 'healthdata:read',
    exp: Date.now() + 30 * 24 * 60 * 60 * 1000,
  })).toString('base64url');
  const signature = crypto.createHmac('sha256', sessionSecret).update(payload).digest('base64url');
  return `qv_mcp.${payload}.${signature}`;
}

function accountIdFromMcpAccessToken(token) {
  const [prefix, payload, signature] = String(token || '').split('.');
  if (prefix !== 'qv_mcp' || !payload || !signature) return '';
  const expected = crypto.createHmac('sha256', sessionSecret).update(payload).digest('base64url');
  if (signature.length !== expected.length) return '';
  if (!crypto.timingSafeEqual(Buffer.from(signature), Buffer.from(expected))) return '';
  try {
    const parsed = JSON.parse(Buffer.from(payload, 'base64url').toString('utf8'));
    if (parsed.exp < Date.now() || parsed.scope !== 'healthdata:read') return '';
    return String(parsed.sub || '');
  } catch {
    return '';
  }
}

function pkceMatches(entry, verifier) {
  if (!entry.codeChallenge) return true;
  if (entry.codeChallengeMethod === 'S256') {
    const digest = crypto.createHash('sha256').update(verifier).digest('base64url');
    return digest === entry.codeChallenge;
  }
  return verifier === entry.codeChallenge;
}

function clampNumber(value, min, max) {
  if (!Number.isFinite(value)) return min;
  return Math.max(min, Math.min(max, Math.round(value)));
}

async function proxyProgressaRequest(request, response) {
  if (!progressaApiBaseUrl) {
    response.status(503).json({
      error: 'PROGRESSA_API_BASE_URL is not configured on the Quantivita homeserver',
    });
    return;
  }

  try {
    const originalUrl = request.originalUrl || request.url || '';
    const targetPath = originalUrl.replace(/^\/progressa(?=\/)/, '');
    const targetUrl = new URL(targetPath, progressaApiBaseUrl);
    const headers = {
      accept: request.get('accept') || 'application/json',
    };
    const authorization = request.get('authorization');
    if (authorization) headers.authorization = authorization;

    const init = {
      method: request.method,
      headers,
      signal: AbortSignal.timeout(15000),
    };
    if (!['GET', 'HEAD'].includes(request.method)) {
      headers['content-type'] = 'application/json';
      init.body = JSON.stringify(request.body || {});
    }

    const remoteResponse = await fetch(targetUrl, init);
    response.status(remoteResponse.status);
    response.type(remoteResponse.headers.get('content-type') || 'application/json');
    response.send(await remoteResponse.text());
  } catch (error) {
    response.status(502).json({ error: `Progressa proxy failed: ${error.message}` });
  }
}

async function readRawUserData(accountId) {
  const pg = await postgresUserFor(accountId);
  if (pg) return pg.store.readUserData(pg.userId, accountId);
  await mkdir(dataDir, { recursive: true });
  const file = path.join(dataDir, `${safeAccountId(accountId)}.json`);
  let text;
  try {
    text = await readFile(file, 'utf8');
  } catch (error) {
    // No file yet: a new account, with nothing stored.
    if (error.code === 'ENOENT') return emptyUserData(accountId);
    throw unreadableUserData(error);
  }
  try {
    const data = JSON.parse(text);
    if (!data || typeof data !== 'object' || Array.isArray(data)) throw new Error('not a JSON object');
    return data;
  } catch (error) {
    // Never answer with made-up data, and never let a write replace the damaged file.
    throw unreadableUserData(error);
  }
}

function emptyUserData(accountId) {
  return { accountId, profile: {}, integrations: {}, daily: [], workouts: [] };
}

function unreadableUserData(cause) {
  return Object.assign(new Error('Stored data for this account could not be read'), { status: 500, code: 'user_data_unreadable', cause });
}

function withCalibratedStrain(data) {
  const workouts = Array.isArray(data.workouts) ? data.workouts : [];
  if (!Array.isArray(data.daily) || workouts.length === 0) return data;
  const daily = data.daily.map((day) => {
    if (!day?.date) return day;
    const dayWorkouts = workouts.filter((workout) => localDate(workout.startTime || workout.date) === day.date);
    if (dayWorkouts.length === 0) return day;
    const result = calibratedStrainForDay(day, dayWorkouts);
    return {
      ...day,
      strainScore: result.percent,
      strain: result.percent,
      strainRawScore: result.score,
      strainLoad: result.totalLoad,
      strainLabel: result.label,
    };
  });
  return { ...data, daily };
}

function calibratedStrainForDay(day, workouts) {
  let cardioLoad = 0;
  let muscularLoad = 0;
  for (const workout of workouts) {
    const duration = clamp(Number(workout.durationMinutes || workout.effectiveDurationMinutes || 0), 0, 600);
    const resting = Number(day.restingHeartBpm || workout.restingHeartRate || 60);
    const maxHr = Number(workout.maxHeartRate || day.maxHeartBpm || 190);
    const reserve = Math.max(maxHr - resting, 1);
    const averageHeartRate = Number(workout.averageHeartRate || 0);
    const reservePercent = averageHeartRate > 0
      ? (averageHeartRate - resting) / reserve
      : estimatedReserveFromEnergy(Number(workout.energyKcal || workout.activeEnergyKcal || 0), duration);
    cardioLoad += duration * strainZoneWeight(reservePercent);
    muscularLoad += muscularLoadForWorkout(workout, duration);
  }

  const totalLoad = cardioLoad + muscularLoad * 0.35;
  const k = Math.max(120 * 1.45, 110);
  const score = roundToOneDecimal(clamp(21 * (1 - Math.exp(-totalLoad / k)), 0, 21));
  const percent = clamp(Math.round((score / 21) * 100), 0, 100);
  return {
    score,
    percent,
    totalLoad: roundToOneDecimal(totalLoad),
    label: strainLabelForScore(score),
  };
}

function strainZoneWeight(reservePercent) {
  if (reservePercent >= 0.90) return 9.5;
  if (reservePercent >= 0.80) return 6.5;
  if (reservePercent >= 0.70) return 3.4;
  if (reservePercent >= 0.60) return 1.8;
  if (reservePercent >= 0.50) return 0.9;
  return 0;
}

function estimatedReserveFromEnergy(activeEnergyKcal, durationMinutes) {
  if (durationMinutes <= 0 || activeEnergyKcal <= 0) return 0.45;
  return clamp(0.45 + (activeEnergyKcal / durationMinutes) / 32, 0.45, 0.88);
}

function muscularLoadForWorkout(workout, duration) {
  const typeCode = Math.round(Number(workout.typeCode || workout.type || 0));
  const typeMultiplier = typeCode === 5 ? 1.25 : typeCode === 6 ? 1.15 : typeCode === 7 ? 0.45 : 0.25;
  const activeEnergyKcal = Number(workout.energyKcal || workout.activeEnergyKcal || 0);
  const kcalMultiplier = activeEnergyKcal <= 0
    ? 1
    : clamp(activeEnergyKcal / Math.max(duration * 8, 1), 0.65, 1.45);
  return duration * typeMultiplier * kcalMultiplier;
}

function strainLabelForScore(score) {
  if (score >= 20) return 'Very high';
  if (score >= 17) return 'High';
  if (score >= 11) return 'Moderate';
  if (score >= 5) return 'Light';
  return 'Restorative';
}

function roundToOneDecimal(value) {
  return Math.round(value * 10) / 10;
}

async function readAccounts() {
  await mkdir(dataDir, { recursive: true });
  let text;
  try {
    text = await readFile(path.join(dataDir, 'accounts.json'), 'utf8');
  } catch (error) {
    // No file yet: a fresh data directory, with no accounts.
    if (error.code === 'ENOENT') return {};
    throw unreadableAccounts(error);
  }
  try {
    const accounts = JSON.parse(text);
    if (!accounts || typeof accounts !== 'object' || Array.isArray(accounts)) throw new Error('not a JSON object');
    return accounts;
  } catch (error) {
    // Answering {} here would let the next writeAccounts replace every account and token.
    throw unreadableAccounts(error);
  }
}

function unreadableAccounts(cause) {
  return Object.assign(new Error('The account registry could not be read'), { status: 500, code: 'accounts_unreadable', cause });
}

async function writeAccounts(accounts) {
  await mkdir(dataDir, { recursive: true });
  await writeFileAtomic(path.join(dataDir, 'accounts.json'), `${JSON.stringify(accounts, null, 2)}\n`);
}

async function isAuthorized(accountId, syncToken) {
  if (!accountId || !syncToken) return false;
  const accounts = await readAccounts();
  const account = accounts[safeAccountId(accountId)];
  return Boolean(account?.tokenHash) && account.tokenHash === hashToken(syncToken);
}

async function appOfToken(accountId, token) {
  if (!accountId || !token) return null;
  const accounts = await readAccounts();
  return appForToken(accounts[safeAccountId(accountId)], hashToken(token));
}

function bearerToken(request) {
  const header = request.get('authorization') || '';
  const [scheme, token] = header.split(' ');
  return scheme?.toLowerCase() === 'bearer' ? token : '';
}

function hashToken(token) {
  return crypto.createHash('sha256').update(String(token)).digest('hex');
}

function secretKey() {
  return crypto.createHash('sha256').update(sessionSecret).digest();
}

function encryptSecret(value) {
  const iv = crypto.randomBytes(12);
  const cipher = crypto.createCipheriv('aes-256-gcm', secretKey(), iv);
  const encrypted = Buffer.concat([cipher.update(String(value), 'utf8'), cipher.final()]);
  const tag = cipher.getAuthTag();
  return `${iv.toString('base64url')}.${tag.toString('base64url')}.${encrypted.toString('base64url')}`;
}

function decryptSecret(value) {
  const [ivText, tagText, encryptedText] = String(value || '').split('.');
  if (!ivText || !tagText || !encryptedText) return '';
  const decipher = crypto.createDecipheriv(
    'aes-256-gcm',
    secretKey(),
    Buffer.from(ivText, 'base64url'),
  );
  decipher.setAuthTag(Buffer.from(tagText, 'base64url'));
  return Buffer.concat([
    decipher.update(Buffer.from(encryptedText, 'base64url')),
    decipher.final(),
  ]).toString('utf8');
}

async function validStravaAccessToken(accountId) {
  const accounts = await readAccounts();
  const key = safeAccountId(accountId);
  const strava = accounts[key]?.strava;
  if (!strava) return '';
  const now = Math.floor(Date.now() / 1000);
  if (strava.accessToken && Number(strava.expiresAt || 0) > now + 60) {
    return decryptSecret(strava.accessToken);
  }
  const refreshToken = decryptSecret(strava.refreshToken);
  if (!refreshToken || !stravaClientId || !stravaClientSecret) return '';
  const remote = await fetchWithTimeout(new URL('/oauth/token', stravaApiBaseUrl), {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({
      client_id: stravaClientId,
      client_secret: stravaClientSecret,
      refresh_token: refreshToken,
      grant_type: 'refresh_token',
    }),
  });
  const body = await remote.json().catch(() => ({}));
  if (!remote.ok || !body.access_token) throw new Error(body.message || 'Token refresh rejected');
  accounts[key].strava = {
    ...strava,
    accessToken: encryptSecret(body.access_token),
    refreshToken: encryptSecret(body.refresh_token || refreshToken),
    expiresAt: Number(body.expires_at || 0),
  };
  await writeAccounts(accounts);
  return body.access_token;
}

function normalizeStravaScopes(value) {
  const values = Array.isArray(value) ? value : String(value || '').split(',');
  return [...new Set(values.map((scope) => String(scope).trim()).filter(Boolean))].sort();
}

async function fetchWithTimeout(url, options = {}, timeoutMs = 15_000) {
  const signal = AbortSignal.timeout(timeoutMs);
  return fetch(url, { ...options, signal });
}

function publicProgressaIntegration(progressa) {
  return {
    connected: true,
    userId: progressa.userId,
    connectedAt: progressa.connectedAt,
    tokenFingerprint: String(progressa.tokenHash || '').slice(0, 12),
  };
}

async function saveProgressaConnection(accountId, { progressaUserId, accessToken, refreshToken }) {
  const accounts = await readAccounts();
  const key = safeAccountId(accountId);
  const account = accounts[key];
  if (!account) {
    return { ok: false, status: 404, error: 'Account is not registered' };
  }

  const progressa = {
    userId: String(progressaUserId),
    accessToken: encryptSecret(String(accessToken)),
    refreshToken: refreshToken ? encryptSecret(String(refreshToken)) : account.progressa?.refreshToken,
    tokenHash: hashToken(accessToken),
    connectedAt: new Date().toISOString(),
  };
  accounts[key] = { ...account, progressa, updatedAt: new Date().toISOString() };
  await writeAccounts(accounts);

  const data = await readRawUserData(accountId);
  const next = {
    ...data,
    updatedAt: new Date().toISOString(),
    integrations: {
      ...(data.integrations || {}),
      progressa: publicProgressaIntegration(progressa),
    },
  };
  await writeUserData(accountId, next);

  // Best-effort shared-DB backfill (Phase 5, §2.8/§2.3) — never blocks or fails the link
  // itself. A no-op today: isSharedDbConfigured() is false until SUPABASE_URL /
  // SUPABASE_SERVICE_ROLE_KEY are deliberately configured for this service, which hasn't
  // happened yet (see docs/progressa-integration.md §2.8's flagged operational question).
  if (isSharedDbConfigured()) {
    try {
      await backfillOnLink(accountId, progressa.userId, data.workouts || []);
    } catch (error) {
      observability.log('warn', 'shared_db_backfill_failed', 'Shared-DB backfill on Progressa link failed', {
        error_code: 'PROG-BACKFILL-001',
        user_id_hash: userHash(accountId),
        metadata: { cause: error.message },
      });
    }
  }

  return { ok: true, progressa: next.integrations.progressa };
}

// Hard link (docs/progressa-integration.md §10): once an account is bound to its Supabase
// user and data lives in Postgres, Progressa's rows belong to the same user, so they are read
// straight from the shared database. No Progressa token or bridge call is involved.
async function sharedProgressaAccount(accountId) {
  if (storageMode !== 'postgres' || !isSharedDbConfigured() || !accountId) return null;
  const account = (await readAccounts())[safeAccountId(accountId)];
  return account?.userId ? account : null;
}

function sharedProgressaIntegration(account) {
  return { connected: true, shared: true, userId: account.userId, connectedAt: account.boundAt || null };
}

async function fetchProgressa(accountId, query, index = false) {
  const shared = await sharedProgressaAccount(accountId);
  if (shared) {
    const parsed = index
      ? await readSharedProgressIndex(shared.userId, query)
      : await readSharedWorkouts(shared.userId, {
        from: query.from, to: query.to, limit: query.limit, workoutId: query.workoutId, linkedOnly: true,
      });
    return { parsed, integration: sharedProgressaIntegration(shared), normalized: !index };
  }
  const accounts = await readAccounts();
  const progressa = accounts[safeAccountId(accountId)]?.progressa;
  if (!progressa?.accessToken || !progressa?.userId) {
    throw Object.assign(new Error('Progressa is not connected for this Quantivita account'), { status: 409 });
  }
  if (!progressaApiBaseUrl) {
    throw Object.assign(new Error('PROGRESSA_API_BASE_URL is not configured on the Quantivita homeserver'), { status: 503 });
  }

    const remoteUrl = new URL(
      `/api/users/${encodeURIComponent(progressa.userId)}/workouts`,
      progressaApiBaseUrl,
    );
    if (index) remoteUrl.searchParams.set('metric', 'progress-index');
    else remoteUrl.searchParams.set('linkedOnly', 'true');
    for (const key of ['from', 'to', 'limit', 'workoutId']) {
      const value = query[key];
      if (value != null && value !== '') remoteUrl.searchParams.set(key, String(value));
    }

    let accessToken = decryptSecret(progressa.accessToken);
    let remoteResponse = await fetch(remoteUrl, {
      headers: {
        authorization: `Bearer ${accessToken}`,
        accept: 'application/json',
      },
    });
    if (remoteResponse.status === 401 && progressa.refreshToken) {
      const refreshed = await refreshProgressaToken(progressa);
      if (refreshed?.accessToken) {
        accessToken = refreshed.accessToken;
        progressa.accessToken = encryptSecret(refreshed.accessToken);
        if (refreshed.refreshToken) {
          progressa.refreshToken = encryptSecret(refreshed.refreshToken);
        }
        progressa.tokenHash = hashToken(refreshed.accessToken);
        const allAccounts = await readAccounts();
        const key = safeAccountId(accountId);
        allAccounts[key] = {
          ...allAccounts[key],
          progressa,
          updatedAt: new Date().toISOString(),
        };
        await writeAccounts(allAccounts);
        remoteResponse = await fetch(remoteUrl, {
          headers: {
            authorization: `Bearer ${accessToken}`,
            accept: 'application/json',
          },
        });
      }
    }
    const body = await remoteResponse.text();
    if (!remoteResponse.ok) {
      const parsedError = parseJsonObject(body);
      throw Object.assign(new Error(parsedError?.error || 'Progressa workout fetch failed'), { status: remoteResponse.status });
    }
    const parsed = body ? JSON.parse(body) : [];
    if (index && (!Array.isArray(parsed.loggedDates) || !Array.isArray(parsed.exercises))) {
      throw new Error('Progressa API does not support Progress Index');
    }
    return { parsed, integration: publicProgressaIntegration(progressa) };
}

async function progressIndex(accountId, args) {
  return (await fetchProgressa(accountId, args, true)).parsed;
}

async function sendProgressaWorkouts(accountId, request, response) {
  try {
    const { parsed, integration, normalized } = await fetchProgressa(accountId, request.query);
    const workouts = normalized ? parsed : normalizeProgressaWorkouts(parsed);
    const next = await withUserDataLock(accountId, async () => {
      const data = await readRawUserData(accountId);
      const next = {
        ...data,
        updatedAt: new Date().toISOString(),
        integrations: {
          ...(data.integrations || {}),
          progressa: {
            ...integration,
            lastWorkoutFetchAt: new Date().toISOString(),
          },
        },
        workouts: attachProgressaToHealthWorkouts(data.workouts, workouts),
      };
      await writeUserData(accountId, next);
      return next;
    });
    response.json({ workouts, integration: next.integrations.progressa });
  } catch (error) {
    response.status(error.status || 502).json({ error: `Progressa workout fetch failed: ${error.message}` });
  }
}

async function refreshProgressaToken(progressa) {
  const refreshToken = decryptSecret(progressa.refreshToken);
  if (!refreshToken || !progressaApiBaseUrl) return null;
  const remoteResponse = await fetch(new URL('/api/quantivita/refresh-token', progressaApiBaseUrl), {
    method: 'POST',
    headers: {
      'content-type': 'application/json',
      accept: 'application/json',
    },
    body: JSON.stringify({ refreshToken }),
  });
  const body = await remoteResponse.json().catch(() => ({}));
  if (!remoteResponse.ok || !body.accessToken) return null;
  return {
    accessToken: String(body.accessToken),
    refreshToken: body.refreshToken ? String(body.refreshToken) : refreshToken,
  };
}

function signSession(accountId) {
  const payload = Buffer.from(JSON.stringify({ accountId, iat: Date.now() })).toString('base64url');
  const signature = crypto.createHmac('sha256', sessionSecret).update(payload).digest('base64url');
  return `${payload}.${signature}`;
}

function accountIdFromSession(request) {
  const session = request.cookies?.qv_session;
  if (!session) return null;
  const [payload, signature] = session.split('.');
  if (!payload || !signature) return null;
  const expected = crypto.createHmac('sha256', sessionSecret).update(payload).digest('base64url');
  if (signature.length !== expected.length) return null;
  if (!crypto.timingSafeEqual(Buffer.from(signature), Buffer.from(expected))) return null;
  try {
    return JSON.parse(Buffer.from(payload, 'base64url').toString('utf8')).accountId;
  } catch {
    return null;
  }
}

function sessionCookieOptions(maxAge) {
  return {
    httpOnly: true,
    sameSite: 'lax',
    secure: publicBaseUrl.startsWith('https://'),
    maxAge,
    ...(sessionCookieDomain ? { domain: sessionCookieDomain } : {}),
  };
}

// clearCookie must be called with the same `domain` the cookie was set with, or the
// browser treats it as a different cookie and leaves the real one in place.
function clearSessionCookie(response, name) {
  response.clearCookie(name, sessionCookieDomain ? { domain: sessionCookieDomain } : {});
}

// Validates an Apple sign-in return destination against an explicit allowlist of known
// web frontends, returning just the origin (never an arbitrary path) to avoid open redirects.
function safeWebReturnOrigin(value) {
  try {
    const url = new URL(String(value || ''));
    if (url.protocol !== 'https:') return '';
    if (!webReturnOrigins.includes(url.origin)) return '';
    return `${url.origin}/`;
  } catch {
    return '';
  }
}

async function writeUserData(accountId, data) {
  const pg = await postgresUserFor(accountId);
  if (pg) await pg.store.writeUserData(pg.userId, accountId, data);
  else {
    await mkdir(dataDir, { recursive: true });
    const file = path.join(dataDir, `${safeAccountId(accountId)}.json`);
    await writeFileAtomic(file, `${JSON.stringify(data, null, 2)}\n`);
  }
  // Workouts, day values and Progressa logs all arrive through here.
  macLive.notify(accountId, 'health');
}

/**
 * Writes through a temporary file and a rename, so a crash or a full disk halfway leaves the
 * previous file intact. The temporary name is unique: two writers never share one.
 */
async function writeFileAtomic(file, text) {
  const temporary = `${file}.${process.pid}.${crypto.randomUUID()}.tmp`;
  try {
    await writeFile(temporary, text);
    await rename(temporary, file);
  } catch (error) {
    await rm(temporary, { force: true });
    throw error;
  }
}

function normalizePayload(value) {
  return {
    profile: value?.profile || {},
    daily: Array.isArray(value?.daily) ? value.daily : [],
    workouts: Array.isArray(value?.workouts) ? value.workouts.map(normalizeWorkoutLog) : [],
    integrations: value?.integrations || {},
  };
}




function parseJsonObject(value) {
  try {
    const parsed = JSON.parse(value);
    return parsed && typeof parsed === 'object' && !Array.isArray(parsed) ? parsed : null;
  } catch {
    return null;
  }
}

function numericOrNull(value) {
  if (value == null || value === '') return null;
  const number = Number(value);
  return Number.isFinite(number) ? number : null;
}

function summaryFor(data) {
  const latest = [...(data.daily || [])].at(-1) || {};
  const workouts = data.workouts || [];
  const totals = workouts.reduce(
    (sum, workout) => ({
      minutes: sum.minutes + Number(workout.durationMinutes || 0),
      energy: sum.energy + Number(workout.energyKcal || 0),
      distance: sum.distance + Number(workout.distanceMeters || 0),
    }),
    { minutes: 0, energy: 0, distance: 0 },
  );
  return {
    accountId: data.accountId,
    updatedAt: data.updatedAt,
    latest,
    workoutCount: workouts.length,
    missingEnergyCount: workouts.filter(w => w.energyAvailable === false || w.energyKcal == null).length,
    missingDistanceCount: workouts.filter(w => w.distanceAvailable === false || w.distanceMeters == null).length,
    totals,
    readinessSignals: {
      hrvMs: latest.hrvMs || 0,
      restingHeartBpm: latest.restingHeartBpm || 0,
      sleepMinutes: latest.sleepMinutes || 0,
      respiratoryRate: latest.respiratoryRate || 0,
      oxygenSaturation: latest.oxygenSaturation || 0,
    },
  };
}

const OVERVIEW_TREND_DAYS = 30;

function overviewFor(data) {
  const daily = [...(data.daily || [])].filter((day) => day?.date).sort((a, b) => a.date.localeCompare(b.date));
  const latest = daily.at(-1) || null;
  const latestWorkout = workoutsInRange(data.workouts || [], { all: 'true' })[0] || null;
  const coverage = quantivitaCoverageFor(data, latest);
  const trend = daily.slice(-OVERVIEW_TREND_DAYS);
  const series = (key) => trend.map((day) => ({ date: day.date, value: numericOrNull(day[key]) }));

  return {
    accountId: data.accountId,
    updatedAt: data.updatedAt,
    date: latest?.date || null,
    metrics: {
      activeEnergyKcal: numericOrNull(latest?.activeEnergyKcal),
      restingHeartBpm: numericOrNull(latest?.restingHeartBpm),
      hrvMs: numericOrNull(latest?.hrvMs),
      steps: numericOrNull(latest?.steps),
      sleepMinutes: numericOrNull(latest?.sleepMinutes),
      bodyMassKg: numericOrNull(latest?.bodyMassKg),
      recoveryScore: numericOrNull(latest?.recoveryScore),
      vo2Max: coverage.vo2Max?.value ?? null,
    },
    trends: {
      restingHeartBpm: series('restingHeartBpm'),
      sleepMinutes: series('sleepMinutes'),
      steps: series('steps'),
      activeEnergyKcal: series('activeEnergyKcal'),
    },
    latestWorkout: latestWorkout ? overviewWorkoutFor(latestWorkout) : null,
  };
}

function overviewWorkoutFor(workout) {
  const compact = compactWorkout(workout);
  return {
    id: workout.id,
    title: workoutDisplayTitle(workout),
    startTime: workout.startTime || workout.date || null,
    durationMinutes: compact.effectiveDurationMinutes,
    energyKcal: compact.effectiveEnergyKcal,
    distanceKm: compact.distanceMeters != null ? roundToOneDecimal(compact.distanceMeters / 1000) : null,
    paceMinPerKm: paceMinPerKm(workout),
    averageHeartRate: compact.averageHeartRate,
  };
}

function debugDailyFor(data, date) {
  const daily = data.daily || [];
  const day = daily.find((row) => row.date === date) || daily.at(-1) || {};
  const workouts = (data.workouts || []).filter((workout) => localDate(workout.startTime) === day.date);
  const hrvValues = daily.map((row) => Number(row.hrvMs || 0)).filter((value) => value > 0);
  const rhrValues = daily.map((row) => Number(row.restingHeartBpm || 0)).filter((value) => value > 0);
  const sleepValues = daily.map((row) => Number(row.sleepMinutes || 0)).filter((value) => value > 0);
  const baselines = {
    hrvMs: baseline(hrvValues),
    restingHeartBpm: baseline(rhrValues),
    sleepMinutes: baseline(sleepValues),
  };
  const sleepScore = sleepScoreFor(day, baselines.sleepMinutes.median);
  const recovery = recoveryDebugFor(day, baselines, sleepScore, workouts);
  return {
    date: day.date || date || null,
    raw: {
      daily: day,
      workouts,
    },
    selected: {
      overnightHrv: day.hrvMs || null,
      restingHeartRate: day.restingHeartBpm || null,
      sleepDurationMinutes: day.sleepMinutes || null,
    },
    baselines,
    contributors: recovery.contributors,
    sleepScore,
    recoveryScore: recovery.score,
    confidence: recovery.confidence,
    calibrationStatus: calibrationStatus(baselines.hrvMs.sampleCount),
    capsApplied: recovery.capsApplied,
  };
}

function recoveryDebugFor(day, baselines, sleepScore, workouts) {
  const hrv = Number(day.hrvMs || 0);
  const rhr = Number(day.restingHeartBpm || 0);
  const hrvScore = hrv > 0 ? higherIsBetterScore(robustZ(Math.log(hrv), logBaseline(baselines.hrvMs))) : null;
  const rhrScore = rhr > 0 ? lowerIsBetterScore(robustZ(rhr, baselines.restingHeartBpm)) : null;
  const strainBalance = workouts.length ? 75 : 100;
  const sleepAvailable = Number(day.sleepMinutes || 0) > 0;
  const contributors = {
    hrv: hrvScore,
    rhr: rhrScore,
    sleep: sleepAvailable ? sleepScore : null,
    strainBalance,
    respiratory: day.respiratoryRate ? 85 : null,
    temperature: 85,
  };
  const weights = { hrv: 0.35, rhr: 0.25, sleep: 0.2, strainBalance: 0.1, respiratory: 0.05, temperature: 0.05 };
  let total = 0;
  let weight = 0;
  for (const [key, value] of Object.entries(contributors)) {
    if (value == null) continue;
    total += value * weights[key];
    weight += weights[key];
  }
  let score = weight ? total / weight : 0;
  const capsApplied = [];
  if (!hrvScore || !rhrScore) {
    score = Math.min(score, 58);
    capsApplied.push('missing_physiology_cap');
  }
  if (day.sleepMinutes && day.sleepMinutes < 300) {
    score = Math.min(score, 45);
    capsApplied.push('sleep_under_5h');
  }
  if (rhr && baselines.restingHeartBpm.median && rhr > baselines.restingHeartBpm.median + 5) {
    score -= 10;
    capsApplied.push('rhr_plus_5_penalty');
  }
  return {
    score: clamp(Math.round(score), 0, 100),
    contributors,
    capsApplied,
    confidence: Math.round((Object.values(contributors).filter((value) => value != null).length / 6) * 100) / 100,
  };
}

function sleepScoreFor(day, baselineMinutes) {
  const minutes = Number(day.sleepMinutes || 0);
  if (!minutes) return 0;
  const target = baselineMinutes ? clamp(baselineMinutes, 420, 540) : 480;
  let score = clamp(100 - Math.abs(minutes - target) * 0.35, 0, 100);
  if (minutes < 300) score = Math.min(score, 45);
  if (minutes < 360) score = Math.min(score, 65);
  return Math.round(score);
}

function baseline(values) {
  const clean = values.filter((value) => Number.isFinite(value) && value > 0).sort((a, b) => a - b);
  if (!clean.length) return { median: 0, mad: 0, sampleCount: 0 };
  const median = percentile(clean, 0.5);
  const deviations = clean.map((value) => Math.abs(value - median)).sort((a, b) => a - b);
  return {
    median,
    mad: percentile(deviations, 0.5),
    sampleCount: clean.length,
  };
}

function logBaseline(value) {
  if (!value?.median) return { median: 0, mad: 0, sampleCount: 0 };
  return {
    median: Math.log(value.median),
    mad: value.mad / value.median,
    sampleCount: value.sampleCount,
  };
}

function percentile(values, p) {
  if (!values.length) return 0;
  const index = (values.length - 1) * p;
  const lower = Math.floor(index);
  const upper = Math.ceil(index);
  if (lower === upper) return values[lower];
  return values[lower] * (1 - (index - lower)) + values[upper] * (index - lower);
}

function robustZ(value, baselineValue) {
  if (!baselineValue?.mad || baselineValue.mad < 0.0001) return 0;
  return (value - baselineValue.median) / (1.4826 * baselineValue.mad);
}

function sigmoidScore(z) {
  return clamp(Math.round(100 / (1 + Math.exp(-1.15 * z))), 0, 100);
}

function higherIsBetterScore(z) {
  return sigmoidScore(z);
}

function lowerIsBetterScore(z) {
  return sigmoidScore(-z);
}

function calibrationStatus(sampleCount) {
  if (sampleCount < 14) return 'INSUFFICIENT_DATA';
  if (sampleCount < 42) return 'CALIBRATING';
  return 'READY';
}

/** The account's local calendar day of a workout start ('' when it has none). */
function localDate(value) {
  const time = numericTime(value);
  return time ? localDateOf(time) : '';
}

function clamp(value, min, max) {
  return Math.max(min, Math.min(max, value));
}

function csvFor(data) {
  const rows = [
    ['section', 'date_or_id', 'field', 'value'],
    ...Object.entries(summaryFor(data).readinessSignals).map(([key, value]) => [
      'latest',
      'today',
      key,
      value,
    ]),
    ...(data.daily || []).flatMap((day) =>
      Object.entries(day).map(([key, value]) => ['daily', day.date, key, value]),
    ),
    ...(data.workouts || []).flatMap((workout) =>
      Object.entries(workout).map(([key, value]) => ['workout', workout.id, key, value]),
    ),
  ];
  return rows.map((row) => row.map(csvCell).join(',')).join('\n');
}

function csvCell(value) {
  const text = String(value ?? '');
  return /[",\n\r]/.test(text) ? `"${text.replaceAll('"', '""')}"` : text;
}

function safeAccountId(accountId) {
  return String(accountId).replace(/[^a-zA-Z0-9_-]/g, '_');
}

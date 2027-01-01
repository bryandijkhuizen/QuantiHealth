// Sharing a strength workout from Progressa to Strava.
//
// Strava counts one connection per app and athlete, and a new refresh token ends the old one. So
// someone who connected Strava in Quantivita shares through that connection; anyone else gets one
// of their own in quantivita_integrations. Which workouts are on Strava is kept there for both.
import { readProgressaWorkoutDetail } from './shared-db.js';
import { mergedDescription, performedExercises, strengthDescription, strengthFile } from './strava-strength.js';

const PROVIDER = 'progressa_strava';
const WRITE = 'activity:write';
const READ = 'activity:read_all';
const STRENGTH_SPORTS = new Set(['WeightTraining', 'Workout', 'Crossfit', 'HighIntensityIntervalTraining']);
const UUID = /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const SEARCH_MARGIN_S = 12 * 3600;
const MAX_REMEMBERED = 2000;

const problem = (status, code, message) => Object.assign(new Error(message), { status, code });
const notConnected = () => problem(409, 'strava_not_connected', 'Connect Strava again to share this workout.');

export function registerProgressaStravaRoutes(app, deps) {
  const {
    progressaSession, client, readAccounts, writeAccounts, validStravaAccessToken, encryptSecret, decryptSecret, fetchWithTimeout, normalizeScopes,
    config, pollMs = 1500, onFailure = () => {},
  } = deps;
  const sharing = new Set();

  const forUser = progressaSession({
    unavailable: { error: 'Strava is not available on this server', code: 'strava_disabled' },
    onError: (response, error) => {
      const chosen = Number.isInteger(error?.status) && error.status >= 400 && error.status < 500;
      if (!chosen) onFailure(error);
      response.status(chosen ? error.status : 502).json({
        error: chosen ? error.message : 'Strava could not be reached. Try again later.', ...(chosen && error.code ? { code: error.code } : {}),
      });
    },
  });

  // --- The connection ---

  async function query(request) {
    const { data, error } = await request;
    if (error) throw new Error(`Strava connection storage failed: ${error.message}`);
    return data;
  }
  const readRow = (userId) => query(client().from('quantivita_integrations')
    .select('access_token_encrypted,refresh_token_encrypted,expires_at,metadata,cache').eq('user_id', userId).eq('provider', PROVIDER).maybeSingle());
  const writeRow = (userId, values) => query(client().from('quantivita_integrations')
    .upsert({ user_id: userId, provider: PROVIDER, ...values, updated_at: new Date().toISOString() }, { onConflict: 'user_id,provider' }));

  const quantivitaAccount = (accounts) => accounts.find((account) => account.strava?.refreshToken || account.strava?.accessToken);

  async function connectionOf(user, accounts) {
    const account = quantivitaAccount(accounts);
    const row = await readRow(user.id);
    const scopes = normalizeScopes(account ? account.strava.scopes : row?.metadata?.scopes);
    return {
      account, row,
      connected: Boolean(account || row?.refresh_token_encrypted) && scopes.includes(WRITE) && scopes.includes(READ),
      // Strava lets only a few people in until it has approved the app; those with a connection are in.
      available: Boolean(config.clientId && config.clientSecret) && Boolean(config.openToAll || account || row?.refresh_token_encrypted),
    };
  }

  async function tokenRequest(fields) {
    const remote = await fetchWithTimeout(new URL('/oauth/token', config.apiBaseUrl), {
      method: 'POST', headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ client_id: config.clientId, client_secret: config.clientSecret, ...fields }),
    });
    const body = await remote.json().catch(() => ({}));
    if (remote.ok && body.access_token) return body;
    if (remote.status === 400 || remote.status === 401) throw notConnected();
    if (remote.status === 403) throw problem(403, 'strava_refused', 'Strava does not accept new connections for Progressa yet.');
    throw new Error(`Strava token request failed with ${remote.status}`);
  }

  const tokenColumns = (body, oldRefresh = '') => ({
    access_token_encrypted: encryptSecret(body.access_token),
    refresh_token_encrypted: encryptSecret(body.refresh_token || oldRefresh),
    expires_at: new Date(Number(body.expires_at || 0) * 1000).toISOString(),
  });

  async function accessToken(user, { account, row, connected }) {
    if (!connected) throw notConnected();
    if (account) {
      const token = await validStravaAccessToken(account.accountId).catch(() => '');
      if (!token) throw notConnected();
      return token;
    }
    if (Date.parse(row.expires_at) > Date.now() + 60_000) return decryptSecret(row.access_token_encrypted);
    const refresh = decryptSecret(row.refresh_token_encrypted);
    const body = await tokenRequest({ grant_type: 'refresh_token', refresh_token: refresh });
    await writeRow(user.id, tokenColumns(body, refresh));
    return body.access_token;
  }

  const sharedIn = (row) => row?.cache?.shared || {};
  const answer = ({ connected, available, row, account }) => ({ available, connected, viaQuantivita: Boolean(account), shared: sharedIn(row) });

  app.get('/api/progressa/strava', forUser(async ({ user, accounts }) => answer(await connectionOf(user, accounts))));

  app.post('/api/progressa/strava/authorize', forUser(async ({ user, accounts, request }) => {
    const connection = await connectionOf(user, accounts);
    if (!connection.available) throw problem(403, 'strava_refused', 'Strava does not accept new connections for Progressa yet.');
    const state = String(request.body?.state || '');
    if (!state || state.length > 200) throw problem(400, 'invalid_state', 'The request is incomplete.');
    const url = new URL('/oauth/mobile/authorize', config.apiBaseUrl);
    url.searchParams.set('client_id', config.clientId);
    url.searchParams.set('redirect_uri', config.redirectUri);
    url.searchParams.set('response_type', 'code');
    url.searchParams.set('approval_prompt', 'auto');
    // A shared connection keeps what Quantivita needs.
    url.searchParams.set('scope', ['read', READ, ...(connection.account ? ['profile:read_all'] : []), WRITE].join(','));
    url.searchParams.set('state', state);
    return { url: url.toString() };
  }));

  app.post('/api/progressa/strava/exchange', forUser(async ({ user, accounts, request }) => {
    const code = String(request.body?.code || '');
    const scopes = normalizeScopes(request.body?.scope);
    if (!code) throw problem(400, 'invalid_code', 'The request is incomplete.');
    if (!scopes.includes(WRITE) || !scopes.includes(READ)) {
      throw problem(403, 'strava_scope', 'Leave both activity boxes ticked at Strava. Progressa needs them to add your workout and to avoid doubles.');
    }
    const connection = await connectionOf(user, accounts);
    if (!connection.available) throw problem(403, 'strava_refused', 'Strava does not accept new connections for Progressa yet.');
    const body = await tokenRequest({ grant_type: 'authorization_code', code });
    const athleteId = body.athlete?.id ?? null;
    if (connection.account) {
      const all = await readAccounts();
      const key = Object.keys(all).find((id) => all[id]?.accountId === connection.account.accountId);
      const known = all[key]?.strava;
      if (!known) throw notConnected();
      if (known.athleteId && athleteId && String(known.athleteId) !== String(athleteId)) {
        throw problem(409, 'strava_other_athlete', 'This is another Strava account than the one connected in Quantivita.');
      }
      all[key] = {
        ...all[key], updatedAt: new Date().toISOString(),
        strava: { ...known, accessToken: encryptSecret(body.access_token), refreshToken: encryptSecret(body.refresh_token || ''), expiresAt: Number(body.expires_at || 0), scopes },
      };
      await writeAccounts(all);
    } else {
      await writeRow(user.id, { ...tokenColumns(body), metadata: { scopes, athleteId } });
    }
    return answer({ ...connection, connected: true });
  }));

  app.delete('/api/progressa/strava', forUser(async ({ user, accounts }) => {
    const { account, row } = await connectionOf(user, accounts);
    if (account) {
      // Revoking at Strava would also cut off Quantivita, so Progressa only gives up its own right.
      const all = await readAccounts();
      const key = Object.keys(all).find((id) => all[id]?.accountId === account.accountId);
      if (all[key]?.strava) {
        all[key] = { ...all[key], strava: { ...all[key].strava, scopes: normalizeScopes(all[key].strava.scopes).filter((scope) => scope !== WRITE) } };
        await writeAccounts(all);
      }
    } else if (row?.refresh_token_encrypted) {
      const token = await accessToken(user, { row, connected: true }).catch(() => '');
      if (token) {
        await fetchWithTimeout(new URL('/oauth/deauthorize', config.apiBaseUrl), { method: 'POST', headers: { authorization: `Bearer ${token}` } }).catch(() => {});
      }
      await writeRow(user.id, { access_token_encrypted: null, refresh_token_encrypted: null, expires_at: null, metadata: {} });
    }
    return answer(await connectionOf(user, await readAccounts().then((all) => Object.values(all).filter((item) => item?.userId === user.id && item.accountId))));
  }));

  // --- Sharing ---

  async function strava(token, path, options = {}) {
    const remote = await fetchWithTimeout(new URL(`/api/v3${path}`, config.apiBaseUrl), {
      ...options, headers: { authorization: `Bearer ${token}`, ...options.headers },
    });
    const body = await remote.json().catch(() => ({}));
    if (remote.ok) return body;
    if (remote.status === 401) throw notConnected();
    if (remote.status === 429) throw problem(429, 'strava_busy', 'Strava is busy. Try again in fifteen minutes.');
    throw Object.assign(new Error(`Strava answered ${remote.status}: ${body.error || body.message || ''}`), { stravaError: body.error });
  }

  const externalId = (workoutId) => `progressa-${workoutId}`;

  /** What Strava already has for this time, such as the copy it takes from Apple Health by itself. */
  async function existingActivity(token, workoutId, start, end) {
    const after = Math.floor(start / 1000) - SEARCH_MARGIN_S;
    const before = Math.ceil(end / 1000) + SEARCH_MARGIN_S;
    const list = await strava(token, `/athlete/activities?after=${after}&before=${before}&per_page=100`);
    const activities = (Array.isArray(list) ? list : []);
    const own = activities.find((activity) => String(activity.external_id || '').startsWith(externalId(workoutId)));
    if (own) return { activity: own, own: true };
    const overlap = (activity) => {
      const from = Date.parse(activity.start_date);
      return Math.min(end, from + Number(activity.elapsed_time || 0) * 1000) - Math.max(start, from);
    };
    const [best] = activities
      .filter((activity) => STRENGTH_SPORTS.has(activity.sport_type || activity.type) && overlap(activity) > 0 && overlap(activity) >= (end - start) / 2)
      // Another Progressa workout at the same time is not this one.
      .filter((activity) => !String(activity.external_id || '').startsWith('progressa-'))
      .sort((a, b) => overlap(b) - overlap(a));
    return best ? { activity: best, own: false } : null;
  }

  async function addToActivity(token, activityId, description) {
    const { description: current } = await strava(token, `/activities/${activityId}`);
    const merged = mergedDescription(current, description);
    if (merged === String(current || '').trim()) return;
    await strava(token, `/activities/${activityId}`, { method: 'PUT', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ description: merged }) });
  }

  const duplicateOf = (error) => (/duplicate/i.test(error || '') ? (/activit(?:y|ies)[\s/]+(\d+)/i.exec(error)?.[1] || '') : null);

  /** Uploads and waits for Strava to process it. Gives an activity, a duplicate, or neither when Strava needs longer. */
  async function upload(token, { workoutId, title, description, file }) {
    const form = new FormData();
    form.set('data_type', 'json');
    form.set('sport_type', 'WeightTraining');
    form.set('name', title);
    form.set('description', description);
    form.set('external_id', externalId(workoutId));
    form.set('file', new Blob([JSON.stringify(file)], { type: 'application/json' }), `${externalId(workoutId)}.json`);
    let state;
    try {
      state = await strava(token, '/uploads', { method: 'POST', body: form });
    } catch (error) {
      const duplicate = duplicateOf(error.stravaError);
      if (duplicate === null) throw error;
      return { duplicate };
    }
    for (let attempt = 0; ; attempt += 1) {
      if (state.activity_id) return { activityId: String(state.activity_id) };
      const duplicate = duplicateOf(state.error);
      if (duplicate !== null) return { duplicate };
      if (state.error) throw new Error(`Strava refused the workout: ${state.error}`);
      const id = state.id_str || state.id;
      if (!id || attempt >= 12) return {};
      await new Promise((resolve) => { setTimeout(resolve, pollMs); });
      state = await strava(token, `/uploads/${id}`);
    }
  }

  async function remember(user, workoutId, activityId) {
    const row = await readRow(user.id);
    const shared = Object.fromEntries([...Object.entries(sharedIn(row)).filter(([id]) => id !== workoutId), [workoutId, activityId]].slice(-MAX_REMEMBERED));
    await writeRow(user.id, { cache: { ...row?.cache, shared } });
  }

  app.post('/api/progressa/strava/share', forUser(async ({ user, accounts, request }) => {
    const input = request.body || {};
    const workoutId = String(input.workoutId || '').toLowerCase();
    if (!UUID.test(workoutId)) throw problem(400, 'invalid_workout', 'This workout cannot be shared.');
    const connection = await connectionOf(user, accounts);
    const key = `${user.id}:${workoutId}`;
    if (sharing.has(key)) throw problem(409, 'already_sharing', 'This workout is already on its way to Strava.');
    sharing.add(key);
    try {
      const { workout, exercises } = await readProgressaWorkoutDetail(user.id, workoutId);
      const start = Date.parse(workout.startTime || '');
      const end = Date.parse(workout.endTime || '');
      if (!(end > start)) throw problem(409, 'workout_open', 'Finish the workout first.');
      if (!performedExercises(exercises).length) throw problem(409, 'workout_empty', 'No sets are logged in this workout.');
      const token = await accessToken(user, connection);

      const description = strengthDescription(exercises, { usesPounds: input.usesPounds === true });
      const finish = async (activityId, result) => { await remember(user, workoutId, String(activityId)); return { activityId: String(activityId), result }; };

      const found = await existingActivity(token, workoutId, start, end);
      if (found) {
        await addToActivity(token, found.activity.id, description);
        return await finish(found.activity.id, found.own ? 'updated' : 'added');
      }
      // Strava takes a recording of Apple's Workout app by itself. A new activity next to it would be double,
      // and Strava would put that one in Apple Health too. So the app waits, unless the user wants a new one.
      if (input.onlyExisting === true) return { activityId: null, result: 'waiting' };
      const title = String(input.title || workout.title || '').trim().slice(0, 200) || 'Strength training';
      const offset = Number(input.utcOffset);
      const uploaded = await upload(token, {
        workoutId, title, description,
        file: strengthFile({
          start, end, exercises, utcOffset: Number.isInteger(offset) && Math.abs(offset) <= 50_400 ? offset : 0,
          calories: Number(input.calories) || 0,
          heartRate: Array.isArray(input.heartRate) ? input.heartRate.slice(0, 20_000).filter(Array.isArray) : [],
        }),
      });
      if (uploaded.activityId) return await finish(uploaded.activityId, 'created');
      if (uploaded.duplicate) {
        await addToActivity(token, uploaded.duplicate, description);
        return await finish(uploaded.duplicate, 'added');
      }
      // Strava is still at it. Sharing again finds the activity by its external id and makes no second one.
      return { activityId: null, result: 'processing' };
    } finally {
      sharing.delete(key);
    }
  }));
}

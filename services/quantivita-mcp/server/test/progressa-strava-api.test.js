// Sharing from Progressa to Strava: the real server in postgres mode against the in-memory Supabase
// and a fake Strava that keeps activities.
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import { once } from 'node:events';
import { mkdtemp, readFile, rm, writeFile } from 'node:fs/promises';
import http from 'node:http';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import test from 'node:test';
import { startFakeSupabase } from './fixtures/fake-postgrest.js';
import { accountIdForAppleSubject } from '../src/identity.js';

const LINKED = '11111111-1111-4111-8111-111111111111';
const PLAIN = '22222222-2222-4222-8222-222222222222';
const LINKED_WORKOUT = 'aaaaaaaa-0000-4000-8000-000000000001';
const PLAIN_WORKOUT = 'bbbbbbbb-0000-4000-8000-000000000001';
const OPEN_WORKOUT = 'bbbbbbbb-0000-4000-8000-000000000002';
const EMPTY_WORKOUT = 'bbbbbbbb-0000-4000-8000-000000000003';
const START = '2027-01-01T09:00:00Z';
const account = accountIdForAppleSubject('apple-sub');
function encrypted(value) {
  const iv = crypto.randomBytes(12);
  const cipher = crypto.createCipheriv('aes-256-gcm', crypto.createHash('sha256').update('test').digest(), iv);
  const data = Buffer.concat([cipher.update(value, 'utf8'), cipher.final()]);
  return [iv, cipher.getAuthTag(), data].map((part) => part.toString('base64url')).join('.');
}

async function startFakeStrava(t) {
  const fake = { activities: [], requests: [], uploads: [], uploadAnswer: null, athlete: 42, tokenStatus: 200, polls: 1, issued: 0 };
  const server = http.createServer(async (request, response) => {
    let body = '';
    for await (const chunk of request) body += chunk;
    const url = new URL(request.url, 'http://strava');
    fake.requests.push({ method: request.method, path: url.pathname, auth: request.headers.authorization, body });
    const send = (payload, status = 200) => { response.writeHead(status, { 'content-type': 'application/json' }); response.end(JSON.stringify(payload)); };
    if (url.pathname === '/oauth/token') {
      if (fake.tokenStatus !== 200) return send({ message: 'no' }, fake.tokenStatus);
      fake.issued += 1;
      return send({ access_token: `token-${fake.issued}`, refresh_token: `refresh-${fake.issued}`, expires_at: Math.floor(Date.now() / 1000) + 21_600, athlete: { id: fake.athlete } });
    }
    if (url.pathname === '/oauth/deauthorize') return send({});
    if (url.pathname === '/api/v3/athlete/activities') {
      const [after, before] = ['after', 'before'].map((name) => Number(url.searchParams.get(name)) * 1000);
      return send(fake.activities.filter((a) => Date.parse(a.start_date) > after && Date.parse(a.start_date) < before).map(({ description, ...rest }) => rest));
    }
    if (url.pathname === '/api/v3/uploads') {
      if (fake.uploadAnswer) return send(...fake.uploadAnswer);
      fake.uploads.push(body);
      return send({ id: 7, id_str: '7', error: null, activity_id: null }, 201);
    }
    if (url.pathname === '/api/v3/uploads/7') {
      fake.polls -= 1;
      if (fake.polls > 0) return send({ id_str: '7', error: null, activity_id: null });
      fake.activities.push({ id: 5001, sport_type: 'WeightTraining', start_date: START, elapsed_time: 3000, external_id: `progressa-${PLAIN_WORKOUT}.json`, description: '' });
      return send({ id_str: '7', error: null, activity_id: 5001 });
    }
    const activity = fake.activities.find((item) => url.pathname === `/api/v3/activities/${item.id}`);
    if (!activity) return send({ message: 'Record Not Found' }, 404);
    if (request.method === 'PUT') Object.assign(activity, JSON.parse(body));
    return send(activity);
  });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(() => server.close());
  return Object.assign(fake, { url: `http://127.0.0.1:${server.address().port}` });
}

function addWorkout(supabase, userId, id, { end = '2027-01-01T09:50:00Z', sets = [[80, 8], [80, 7]] } = {}) {
  supabase.table('workouts').push({ id, user_id: userId, title: 'Push Day', created_at: START, start_time: START, end_time: end, quantivita_workout_id: null });
  supabase.table('workout_exercise_blocks').push({ id: `${id}-block`, workout_id: id, exercise_id: 'bench', sort_order: 0, exercises: { id: 'bench', name: 'Bench Press', weight_type: 'standard' } });
  sets.forEach(([weight, reps], index) => supabase.table('sets').push({
    id: `${id}-${index}`, user_id: userId, workout_id: id, exercise_block_id: `${id}-block`, exercise_id: 'bench', weight_kg: weight, reps, is_warmup: false, created_at: `2027-01-01T09:0${index}:00Z`,
  }));
}

async function setUp(t, { open = true, scopes = ['read', 'activity:read_all', 'activity:write', 'profile:read_all'] } = {}) {
  const supabase = await startFakeSupabase({
    users: {
      'linked-jwt': { id: LINKED, identities: [{ provider: 'apple', identity_data: { sub: 'apple-sub' } }] },
      'plain-jwt': { id: PLAIN, identities: [{ provider: 'email', identity_data: {} }] },
    },
    rpc: { quantivita_user_is_empty: () => false },
  });
  const strava = await startFakeStrava(t);
  const dataDir = await mkdtemp(path.join(os.tmpdir(), 'progressa-strava-'));
  await writeFile(path.join(dataDir, 'accounts.json'), JSON.stringify({ [account]: {
    accountId: account, appleLinked: true, tokenHash: crypto.createHash('sha256').update('sync').digest('hex'),
    strava: { accessToken: encrypted('quantivita-token'), refreshToken: encrypted('quantivita-refresh'), expiresAt: Math.floor(Date.now() / 1000) + 86_400, athleteId: 42, scopes },
  } }));
  await writeFile(path.join(dataDir, `${account}.json`), JSON.stringify({ accountId: account, daily: [], workouts: [] }));
  addWorkout(supabase, LINKED, LINKED_WORKOUT);
  addWorkout(supabase, PLAIN, PLAIN_WORKOUT);
  addWorkout(supabase, PLAIN, OPEN_WORKOUT, { end: null });
  addWorkout(supabase, PLAIN, EMPTY_WORKOUT, { sets: [] });

  const port = await availablePort();
  const base = { ...process.env };
  for (const key of ['SUPABASE_URL', 'NEXT_PUBLIC_SUPABASE_URL', 'SUPABASE_SERVICE_ROLE_KEY', 'SUPABASE_ANON_KEY', 'QUANTIVITA_STORAGE', 'STRAVA_REDIRECT_URI']) delete base[key];
  const child = spawn(process.execPath, ['src/server.js'], {
    cwd: path.resolve(import.meta.dirname, '..'),
    env: {
      ...base, PORT: String(port), QUANTIVITA_DATA_DIR: dataDir, QUANTIVITA_SESSION_SECRET: 'test', QUANTIVITA_STORAGE: 'postgres',
      SUPABASE_URL: supabase.url, SUPABASE_SERVICE_ROLE_KEY: 'service-role', SUPABASE_ANON_KEY: 'anon',
      STRAVA_API_BASE_URL: strava.url, STRAVA_CLIENT_ID: 'client', STRAVA_CLIENT_SECRET: 'top-secret', PROGRESSA_STRAVA_OPEN: String(open),
    },
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  let output = ''; child.stdout.on('data', (c) => { output += c; }); child.stderr.on('data', (c) => { output += c; });
  t.after(async () => {
    if (child.exitCode === null) { child.kill(); await once(child, 'exit'); }
    await supabase.close();
    await rm(dataDir, { recursive: true, force: true });
  });
  for (let attempt = 0; ; attempt += 1) {
    if (child.exitCode !== null || attempt > 200) throw new Error(`server did not start: ${output}`);
    if (await fetch(`http://127.0.0.1:${port}/healthz`).then((r) => r.ok, () => false)) break;
    await new Promise((resolve) => { setTimeout(resolve, 50); });
  }
  const send = async (route, bearer, method = 'GET', body) => {
    const response = await fetch(`http://127.0.0.1:${port}/api/progressa/strava${route}`, {
      method, headers: { 'content-type': 'application/json', ...(bearer ? { authorization: `Bearer ${bearer}` } : {}) }, body: body && JSON.stringify(body),
    });
    return { status: response.status, body: await response.json() };
  };
  return {
    supabase, strava, send,
    share: (bearer, workoutId, extra = {}) => send('/share', bearer, 'POST', { workoutId, ...extra }),
    connect: () => send('/exchange', 'plain-jwt', 'POST', { code: 'abc', scope: 'read,activity:write,activity:read_all' }),
    accounts: async () => JSON.parse(await readFile(path.join(dataDir, 'accounts.json'), 'utf8')),
  };
}

test('connecting, sharing with sets, sharing again, and disconnecting', async (t) => {
  const { supabase, strava, send, share, connect } = await setUp(t);
  assert.equal((await send('', undefined)).status, 401);
  assert.deepEqual((await send('', 'plain-jwt')).body, { available: true, connected: false, viaQuantivita: false, shared: {} });
  assert.equal((await share('plain-jwt', PLAIN_WORKOUT)).body.code, 'strava_not_connected');

  const { url } = (await send('/authorize', 'plain-jwt', 'POST', { state: 's1' })).body;
  const query = new URL(url).searchParams;
  assert.equal(query.get('redirect_uri'), 'progressa://quantivita.app/strava-auth');
  assert.equal(query.get('scope'), 'read,activity:read_all,activity:write');
  assert.equal(query.get('state'), 's1');
  assert.doesNotMatch(url, /top-secret/);

  const unticked = await send('/exchange', 'plain-jwt', 'POST', { code: 'abc', scope: 'read,activity:read_all' });
  assert.equal(unticked.body.code, 'strava_scope');
  assert.equal((await connect()).body.connected, true);
  const row = supabase.table('quantivita_integrations').find((item) => item.user_id === PLAIN);
  assert.doesNotMatch(JSON.stringify(row), /token-1|refresh-1/, 'tokens are stored encrypted');

  // Strava needs a second look before the activity is there.
  strava.polls = 2;
  const made = await share('plain-jwt', PLAIN_WORKOUT.toUpperCase(), { title: 'Chest', utcOffset: 3600, calories: 200, heartRate: [[0, 90], [60, 120]] });
  assert.deepEqual(made.body, { activityId: '5001', result: 'created' });
  const sent = strava.uploads[0];
  assert.match(sent, /name="sport_type"\r\n\r\nWeightTraining/);
  assert.match(sent, /name="name"\r\n\r\nChest/);
  assert.match(sent, /Bench Press: 80 kg × 8, 7/);
  const file = JSON.parse(sent.match(/\{"version".*\}/)[0]);
  assert.deepEqual(file.sets, [8, 7].map((repetitions) => ({ exercise_type: 'BENCH_PRESS_GENERIC', repetitions, weight: 80 })));
  assert.deepEqual([file.elapsed_time, file.utc_offset, file.total_calories, file.streams.heartrate], [3000, 3600, 200, [90, 120]]);
  assert.deepEqual((await send('', 'plain-jwt')).body.shared, { [PLAIN_WORKOUT]: '5001' });

  assert.deepEqual((await share('plain-jwt', PLAIN_WORKOUT)).body, { activityId: '5001', result: 'updated' });
  assert.equal(strava.uploads.length, 1, 'no second activity');

  const gone = (await send('', 'plain-jwt', 'DELETE')).body;
  assert.equal(gone.connected, false);
  assert.ok(strava.requests.some((request) => request.path === '/oauth/deauthorize'));
  assert.equal((await connect()).body.connected, true);
  assert.deepEqual((await send('', 'plain-jwt')).body.shared, { [PLAIN_WORKOUT]: '5001' }, 'what is on Strava stays known');
});

test('a copy from Apple Health gets the exercises, and no second activity is made', async (t) => {
  const { strava, send, share } = await setUp(t);
  strava.activities.push(
    { id: 1, sport_type: 'Run', start_date: START, elapsed_time: 3000 },
    { id: 2, sport_type: 'WeightTraining', start_date: '2027-01-01T05:00:00Z', elapsed_time: 3000 },
    { id: 3, sport_type: 'WeightTraining', start_date: '2027-01-01T09:02:00Z', elapsed_time: 2800, description: 'Felt strong' },
  );
  assert.deepEqual((await send('', 'linked-jwt')).body, { available: true, connected: true, viaQuantivita: true, shared: {} });
  assert.deepEqual((await share('linked-jwt', LINKED_WORKOUT)).body, { activityId: '3', result: 'added' });
  assert.equal(strava.activities[2].description, 'Felt strong\n\nBench Press: 80 kg × 8, 7\n\nLogged with Progressa');
  await share('linked-jwt', LINKED_WORKOUT);
  assert.equal(strava.requests.filter((request) => request.method === 'PUT').length, 1, 'nothing to change the second time');
  assert.equal(strava.uploads.length, 0);
  assert.ok(strava.requests.every((request) => request.auth === 'Bearer quantivita-token'));
});

test('with only existing activities allowed, nothing new is made until Strava has the recording', async (t) => {
  const { strava, send, share } = await setUp(t);
  assert.deepEqual((await share('linked-jwt', LINKED_WORKOUT, { onlyExisting: true })).body, { activityId: null, result: 'waiting' });
  assert.equal(strava.uploads.length, 0);
  assert.deepEqual((await send('', 'linked-jwt')).body.shared, {});
  strava.activities.push({ id: 9, sport_type: 'WeightTraining', start_date: START, elapsed_time: 3000 });
  assert.deepEqual((await share('linked-jwt', LINKED_WORKOUT, { onlyExisting: true })).body, { activityId: '9', result: 'added' });
  assert.equal(strava.uploads.length, 0);
});

test('Strava reporting a duplicate leads to the activity that is there', async (t) => {
  const { strava, share } = await setUp(t);
  strava.activities.push({ id: 77, sport_type: 'Yoga', start_date: START, elapsed_time: 3000 });
  strava.uploadAnswer = [{ error: 'file.json duplicate of <a href="/activities/77">Morning</a>', activity_id: null }, 400];
  assert.deepEqual((await share('linked-jwt', LINKED_WORKOUT)).body, { activityId: '77', result: 'added' });
  strava.activities.length = 0;
  strava.uploadAnswer = [{ error: 'Malformed', activity_id: null }, 400];
  const failed = await share('linked-jwt', LINKED_WORKOUT);
  assert.equal(failed.status, 502);
  assert.doesNotMatch(failed.body.error, /Malformed/);
});

test('only an own, finished workout with sets can be shared', async (t) => {
  const { strava, share, connect } = await setUp(t);
  await connect();
  assert.equal((await share('plain-jwt', LINKED_WORKOUT)).status, 404);
  assert.equal((await share('plain-jwt', 'x')).status, 400);
  assert.equal((await share('plain-jwt', OPEN_WORKOUT)).body.code, 'workout_open');
  assert.equal((await share('plain-jwt', EMPTY_WORKOUT)).body.code, 'workout_empty');
  assert.equal(strava.uploads.length, 0);
});

test('a Quantivita connection is extended, kept, and never cut off', async (t) => {
  const { strava, send, share, accounts } = await setUp(t, { open: false, scopes: ['read', 'activity:read_all', 'profile:read_all'] });
  // Not open to everyone: whoever has a connection is in, others are not.
  assert.equal((await send('', 'plain-jwt')).body.available, false);
  assert.equal((await send('/authorize', 'plain-jwt', 'POST', { state: 's' })).status, 403);
  assert.deepEqual((await send('', 'linked-jwt')).body, { available: true, connected: false, viaQuantivita: true, shared: {} });
  assert.match((await send('/authorize', 'linked-jwt', 'POST', { state: 's' })).body.url, /profile%3Aread_all/);

  const scope = 'read,activity:write,activity:read_all,profile:read_all';
  strava.athlete = 43;
  assert.equal((await send('/exchange', 'linked-jwt', 'POST', { code: 'a', scope })).body.code, 'strava_other_athlete');
  strava.athlete = 42;
  assert.equal((await send('/exchange', 'linked-jwt', 'POST', { code: 'a', scope })).body.connected, true);
  strava.polls = 1;
  assert.equal((await share('linked-jwt', LINKED_WORKOUT)).body.result, 'created');
  assert.equal(strava.requests.at(-1).auth, 'Bearer token-2', 'the renewed shared token');

  assert.equal((await send('', 'linked-jwt', 'DELETE')).body.connected, false);
  assert.ok(!strava.requests.some((request) => request.path === '/oauth/deauthorize'));
  const kept = (await accounts())[account].strava;
  assert.ok(kept.refreshToken && kept.athleteId === 42);
  assert.deepEqual(kept.scopes, ['activity:read_all', 'profile:read_all', 'read']);
});

test('an expired token is renewed, and a withdrawn one asks to connect again', async (t) => {
  const { supabase, strava, share, connect } = await setUp(t);
  await connect();
  const row = supabase.table('quantivita_integrations').find((item) => item.user_id === PLAIN);
  row.expires_at = '2020-01-01T00:00:00Z';
  strava.polls = 1;
  assert.equal((await share('plain-jwt', PLAIN_WORKOUT)).body.result, 'created');
  assert.equal(strava.requests.at(-1).auth, 'Bearer token-2');
  row.expires_at = '2020-01-01T00:00:00Z';
  strava.tokenStatus = 400;
  const refused = await share('plain-jwt', PLAIN_WORKOUT);
  assert.deepEqual([refused.status, refused.body.code], [409, 'strava_not_connected']);
});

async function availablePort() {
  const server = net.createServer();
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  const { port } = server.address();
  await new Promise((resolve) => { server.close(resolve); });
  return port;
}

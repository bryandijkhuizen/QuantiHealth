// Statistics and weekly goals in Progressa: the real server in postgres mode against the in-memory
// Supabase and a fake Strava. Whose data it is, and that the numbers equal Quantivita's own routes.
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import { once } from 'node:events';
import { mkdtemp, rm, writeFile } from 'node:fs/promises';
import http from 'node:http';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import test from 'node:test';
import { startFakeSupabase } from './fixtures/fake-postgrest.js';
import { accountIdForAppleSubject } from '../src/identity.js';

const APPLE_USER = '11111111-1111-4111-8111-111111111111';
const EMAIL_USER = '22222222-2222-4222-8222-222222222222';
const OTHER_USER = '33333333-3333-4333-8333-333333333333';
const appleAccount = accountIdForAppleSubject('apple-sub');
const otherAccount = accountIdForAppleSubject('other-sub');
const hash = (token) => crypto.createHash('sha256').update(token).digest('hex');
// As the server stores tokens: AES-256-GCM with the session secret ('test' below).
function encrypted(value) {
  const iv = crypto.randomBytes(12);
  const cipher = crypto.createCipheriv('aes-256-gcm', crypto.createHash('sha256').update('test').digest(), iv);
  const data = Buffer.concat([cipher.update(value, 'utf8'), cipher.final()]);
  return [iv, cipher.getAuthTag(), data].map((part) => part.toString('base64url')).join('.');
}
const ago = (days, minutes = 0) => new Date(Date.now() - days * 86_400_000 + minutes * 60_000).toISOString();
const ROUTES = ['strength-history', 'progress-index', 'training-progress', 'performance'];

const run = (id, daysAgo, km, extra = {}) => ({
  id, title: 'Run', source: 'healthkit', startTime: ago(daysAgo), durationMinutes: km * 5, distanceMeters: km * 1000,
  averageHeartRate: 150, typeCode: 1, ...extra,
});
const ride = (id, daysAgo, extra = {}) => ({
  id, title: 'Ride', source: 'healthkit', startTime: ago(daysAgo), durationMinutes: 60, distanceMeters: 30_000, averageHeartRate: 140, typeCode: 3, ...extra,
});

function strengthLog(supabase, userId, id, daysAgo, sets, exercise = { id: 'bench', name: 'Bench Press', default_muscles: 'chest' }) {
  supabase.table('workouts').push({
    id, user_id: userId, title: 'Push', created_at: ago(daysAgo), start_time: ago(daysAgo), end_time: ago(daysAgo, 50), quantivita_workout_id: null,
  });
  sets.forEach(([weight, reps], index) => supabase.table('sets').push({
    id: `${id}-${index}`, user_id: userId, workout_id: id, exercise_id: exercise.id, weight_kg: weight, base_weight_kg: 0, reps,
    is_warmup: false, created_at: ago(daysAgo, index), exercises: exercise,
  }));
}

async function startFakeStrava(t) {
  const requests = [];
  const server = http.createServer((request, response) => {
    const url = new URL(request.url, 'http://strava');
    requests.push(url.pathname);
    const send = (payload) => { response.writeHead(200, { 'content-type': 'application/json' }); response.end(JSON.stringify(payload)); };
    if (url.pathname === '/api/v3/athlete') return send({ ftp: 255, weight: 75 });
    if (url.pathname === '/api/v3/athlete/activities') {
      const after = Number(url.searchParams.get('after')) + 7200;
      return send([{ id: 900, type: 'Ride', sport_type: 'Ride', start_date: new Date(after * 1000).toISOString(), elapsed_time: 3600, distance: 30_000 }]);
    }
    if (url.pathname === '/api/v3/activities/900') return send({ id: 900, device_watts: true, average_heartrate: 141, sport_type: 'Ride' });
    if (url.pathname.endsWith('/streams')) {
      const time = Array.from({ length: 400 }, (_, second) => second);
      return send({ time: { data: time }, watts: { data: time.map(() => 210) } });
    }
    return send([]);
  });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(() => server.close());
  return { url: `http://127.0.0.1:${server.address().port}`, requests };
}

async function setUp(t) {
  const indexCalls = [];
  const supabase = await startFakeSupabase({
    users: {
      'apple-jwt': { id: APPLE_USER, identities: [{ provider: 'apple', identity_data: { sub: 'apple-sub' } }] },
      'email-jwt': { id: EMAIL_USER, identities: [{ provider: 'email', identity_data: {} }] },
      'other-jwt': { id: OTHER_USER, identities: [{ provider: 'apple', identity_data: { sub: 'other-sub' } }] },
    },
    rpc: {
      quantivita_user_is_empty: () => false,
      progress_index: (args) => { indexCalls.push(args); return { loggedDates: ['2026-11-10'], exercises: [{ id: args.p_user_id, name: 'Bench', index: 1.1 }] }; },
    },
  });
  const strava = await startFakeStrava(t);
  const dataDir = await mkdtemp(path.join(os.tmpdir(), 'progressa-analysis-'));
  const token = { accessToken: encrypted('strava-token'), refreshToken: encrypted('refresh'), expiresAt: Math.floor(Date.now() / 1000) + 86_400, scopes: ['activity:read_all'] };
  await writeFile(path.join(dataDir, 'accounts.json'), JSON.stringify({
    [appleAccount]: { accountId: appleAccount, appleLinked: true, tokenHash: hash('apple-sync'), strava: token },
    [otherAccount]: { accountId: otherAccount, appleLinked: true, tokenHash: hash('other-sync') },
  }));
  const file = (account, kind, value) => writeFile(path.join(dataDir, `${account}${kind}.json`), JSON.stringify(value));
  const splits = [300, 290, 280].map((durationSeconds) => ({ distanceMeters: 1000, durationSeconds }));
  await file(appleAccount, '', { accountId: appleAccount, daily: [], workouts: [
    run('RUN-LONG', 1, 12), ride('RIDE-KNOWN', 2), ride('RIDE-PENDING', 3), ride('RIDE-NONE', 4),
    run('PART-1', 5, 3, { telemetry: { kilometerSplits: splits, heartRateSamples: [{ time: ago(5), bpm: 150 }] } }),
    run('PART-2', 5, 4, { startTime: ago(5, 30) }),
  ] });
  await file(appleAccount, '.merges', [{ id: 'm1', sourceWorkoutIds: ['PART-1', 'PART-2'], strategy: 'concatenate', createdAt: ago(4), createdBy: appleAccount }]);
  await file(appleAccount, '.strava-enrichment', {
    links: { 'RIDE-KNOWN': { status: 'matched', stravaActivityId: '800' }, 'RIDE-PENDING': { status: 'matched', stravaActivityId: '801' }, 'RIDE-NONE': { status: 'unmatched' } },
    activities: { 800: { detail: { averageHeartrate: 139 }, computed: { bestPowerWatts: { 300: 280, 3600: null }, normalizedPowerWatts: 230 }, streams: { watts: { data: [1, 2] } } } },
  });
  await file(otherAccount, '', { accountId: otherAccount, daily: [], workouts: [run('SECRET-RUN', 1, 21)] });
  strengthLog(supabase, APPLE_USER, 'aaaaaaaa-0000-4000-8000-000000000001', 1, [[80, 5], [82.5, 5], [80, 5], [80, 5], [80, 5], [80, 5]]);
  strengthLog(supabase, OTHER_USER, 'log-secret', 1, [[200, 1]]);
  strengthLog(supabase, EMAIL_USER, 'log-email', 0, [[60, 8]]);

  const port = await availablePort();
  const base = { ...process.env };
  for (const key of ['SUPABASE_URL', 'NEXT_PUBLIC_SUPABASE_URL', 'SUPABASE_SERVICE_ROLE_KEY', 'SUPABASE_ANON_KEY', 'QUANTIVITA_STORAGE']) delete base[key];
  const child = spawn(process.execPath, ['src/server.js'], {
    cwd: path.resolve(import.meta.dirname, '..'),
    env: {
      ...base, PORT: String(port), QUANTIVITA_DATA_DIR: dataDir, QUANTIVITA_SESSION_SECRET: 'test', QUANTIVITA_STORAGE: 'postgres',
      SUPABASE_URL: supabase.url, SUPABASE_SERVICE_ROLE_KEY: 'service-role', SUPABASE_ANON_KEY: 'anon',
      STRAVA_API_BASE_URL: strava.url, STRAVA_CLIENT_ID: 'client', STRAVA_CLIENT_SECRET: 'secret',
    },
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  let output = ''; child.stdout.on('data', (c) => { output += c; }); child.stderr.on('data', (c) => { output += c; });
  t.after(async () => {
    if (child.exitCode === null) { child.kill(); await once(child, 'exit'); }
    await supabase.close();
    await rm(dataDir, { recursive: true, force: true });
  });
  await waitUntilHealthy(port, child, () => output);
  const send = async (url, bearer, method = 'GET', body) => {
    const response = await fetch(`http://127.0.0.1:${port}${url}`, {
      method, headers: { 'content-type': 'application/json', ...(bearer ? { authorization: `Bearer ${bearer}` } : {}) },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    return { status: response.status, body: await response.json() };
  };
  return {
    supabase, strava, indexCalls, send,
    progressa: (route, bearer, method, body) => send(`/api/progressa/${route}`, bearer, method, body),
    quantivita: (route) => send(`/api/users/${appleAccount}/${route}`, 'apple-sync'),
  };
}

test('Progressa statistics: only the signed-in user, whatever the request says', async (t) => {
  const { progressa, indexCalls } = await setUp(t);
  for (const route of ROUTES) {
    for (const bearer of [undefined, 'nonsense', 'apple-sync', 'other-sync', 'service-role', 'anon']) {
      assert.equal((await progressa(route, bearer)).status, 401, `${route} with ${bearer}`);
    }
  }
  assert.equal((await progressa('performance/strava', 'apple-sync', 'POST', { workouts: [] })).status, 401);
  assert.equal(indexCalls.length, 0);

  const naming = `?userId=${OTHER_USER}&accountId=${otherAccount}&user_id=${OTHER_USER}&p_user_id=${OTHER_USER}`;
  for (const route of ROUTES) {
    for (const bearer of ['apple-jwt', 'email-jwt']) {
      const plain = await progressa(route, bearer);
      const named = await progressa(`${route}${naming}`, bearer);
      assert.equal(plain.status, 200, `${route}: ${JSON.stringify(plain.body)}`);
      assert.deepEqual(named.body, plain.body, `${route} ignores the ids it is given`);
      assert.doesNotMatch(JSON.stringify(plain.body), /SECRET|secret/);
    }
  }
  assert.ok(indexCalls.every((call) => call.p_user_id !== OTHER_USER));

  // No Quantivita account: their own logs, and an empty answer where there is nothing.
  assert.deepEqual((await progressa('strength-history', 'email-jwt')).body.workouts.map((w) => w.id), ['progressa:log-email']);
  assert.deepEqual((await progressa('performance', 'email-jwt')).body, { stravaConnected: false, ftpWatts: null, power: {}, merged: [], hiddenWorkoutIds: [] });
  const own = (await progressa('training-progress', 'email-jwt')).body;
  assert.equal(own.weeks.at(-1).strengthSessions, 1);
  // Someone else's Strava connection is not used either.
  const refused = await progressa('performance/strava', 'email-jwt', 'POST', { accountId: appleAccount, workouts: [{ healthKitId: 'RIDE-KNOWN', startTime: ago(2) }] });
  assert.equal(refused.status, 409);
  assert.equal(refused.body.code, 'strava_not_connected');
});

test('Progressa statistics equal the Quantivita routes for the same data', async (t) => {
  const { progressa, quantivita, indexCalls } = await setUp(t);
  await progressa('performance', 'apple-jwt'); // links the account on first use
  const from = encodeURIComponent(ago(364));
  const history = await progressa(`strength-history?from=${from}`, 'apple-jwt');
  assert.deepEqual(history.body.workouts, (await quantivita(`training/workouts?from=${from}&limit=200`)).body.workouts);
  assert.equal(history.body.workouts[0].progressaDetails.exercises[0].muscleGroup, 'chest');

  assert.deepEqual((await progressa('progress-index?from=2026-11-01&to=2026-12-01', 'apple-jwt')).body,
    (await quantivita('integrations/progressa/progress-index?from=2026-11-01&to=2026-12-01')).body);
  assert.deepEqual(indexCalls.at(-1), { p_user_id: APPLE_USER, p_from: '2026-11-01', p_to: '2026-12-01' });
  assert.equal((await progressa('progress-index?from=yesterday', 'apple-jwt')).status, 400);
  assert.equal((await progressa('strength-history?from=yesterday', 'apple-jwt')).status, 400);

  // The strength log is not in Quantivita's stored workouts yet; Progressa counts it at once.
  const fresh = (await progressa('training-progress', 'apple-jwt')).body;
  const sessions = (progress) => progress.weeks.reduce((sum, week) => sum + week.strengthSessions, 0);
  assert.equal(sessions(fresh), 1);
  assert.equal(sessions((await quantivita('training-progress')).body), 0);
  assert.ok(fresh.weeks.some((week) => week.runs.includes(12)));
});

test('strength history has every workout, also with more than 200', async (t) => {
  const { progressa, supabase } = await setUp(t);
  for (let day = 1; day <= 230; day += 1) strengthLog(supabase, EMAIL_USER, `log-${day}`, day, [[60, 8]]);
  const ids = async (query) => (await progressa(`strength-history${query}`, 'email-jwt')).body.workouts.map((workout) => workout.id);
  const all = await ids('');
  assert.equal(all.length, 231);
  assert.equal(new Set(all).size, 231);
  assert.equal((await ids(`?from=${encodeURIComponent(ago(210, 1))}`)).length, 210);
});

test('weekly goals equal Quantivita once it has the logs too', async (t) => {
  const { progressa, quantivita, send } = await setUp(t);
  await progressa('performance', 'apple-jwt');
  const stored = (await quantivita('training/workouts')).body.workouts;
  const synced = await send(`/api/users/${appleAccount}/ingest`, 'apple-sync', 'POST', { workouts: stored });
  assert.ok(synced.status < 300, JSON.stringify(synced.body));
  assert.deepEqual((await progressa('training-progress', 'apple-jwt')).body, (await quantivita('training-progress')).body);
});

test('more than 200 strength logs all count for the weekly goals', async (t) => {
  const { progressa, supabase } = await setUp(t);
  const start = Date.parse('2026-11-10T08:00:00Z');
  for (let index = 0; index < 230; index += 1) {
    const at = new Date(start + index * 3_600_000).toISOString();
    supabase.table('workouts').push({ id: `many-${String(index).padStart(3, '0')}`, user_id: EMAIL_USER, title: 'Lift', created_at: at, start_time: at, end_time: new Date(Date.parse(at) + 30 * 60_000).toISOString(), quantivita_workout_id: null });
    supabase.table('sets').push({ id: `many-set-${index}`, user_id: EMAIL_USER, workout_id: `many-${String(index).padStart(3, '0')}`, exercise_id: 'bench', weight_kg: 50, reps: 5, is_warmup: false, created_at: at, exercises: { id: 'bench', name: 'Bench Press' } });
  }
  const { body } = await progressa('training-progress', 'email-jwt');
  assert.equal(body.weeks[0].strengthSessions, 6, 'the oldest week, Tuesday to Sunday');
});

test('performance: power from Strava, combined workouts, and matching new rides', async (t) => {
  const { progressa, strava } = await setUp(t);
  const { body } = await progressa('performance', 'apple-jwt');
  assert.equal(body.stravaConnected, true);
  assert.equal(body.ftpWatts, 255);
  assert.deepEqual(body.power['RIDE-KNOWN'], { status: 'matched', bestPowerWatts: { 300: 280, 3600: null }, normalizedPowerWatts: 230, averageHeartRate: 139 });
  assert.deepEqual(body.power['RIDE-NONE'], { status: 'unmatched' });
  assert.equal(body.power['RIDE-PENDING'], undefined, 'no details yet: the app may ask for it');
  assert.deepEqual(body.hiddenWorkoutIds.sort(), ['PART-1', 'PART-2']);
  assert.deepEqual(body.merged.map((w) => w.id), ['merge:m1']);
  assert.equal(body.merged[0].distanceMeters, 7000);
  assert.doesNotMatch(JSON.stringify(body), /heartRateSamples|streams|strava-token/);

  const item = { healthKitId: 'RIDE-NEW', startTime: new Date(Math.floor(Date.now() / 1000) * 1000 - 9 * 86_400_000).toISOString(), elapsedSeconds: 3600 };
  const matched = await progressa('performance/strava', 'apple-jwt', 'POST', { workouts: [item] });
  assert.equal(matched.status, 200, JSON.stringify(matched.body));
  assert.equal(matched.body.power['RIDE-NEW'].bestPowerWatts[300], 210);
  assert.equal(matched.body.power['RIDE-NEW'].averageHeartRate, 141);
  const calls = strava.requests.length;
  assert.deepEqual((await progressa('performance/strava', 'apple-jwt', 'POST', { workouts: [item] })).body, matched.body);
  assert.equal(strava.requests.length, calls, 'a known ride is not asked for again');
  assert.equal((await progressa('performance/strava', 'apple-jwt', 'POST', { workouts: Array(11).fill(item) })).status, 400);
});

async function availablePort() {
  const server = net.createServer();
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  const { port } = server.address();
  await new Promise((resolve) => { server.close(resolve); });
  return port;
}

async function waitUntilHealthy(port, child, output) {
  for (let attempt = 0; attempt < 100; attempt += 1) {
    if (child.exitCode !== null) throw new Error(`Server exited: ${output()}`);
    try { if ((await fetch(`http://127.0.0.1:${port}/healthz`)).ok) return; } catch {}
    await new Promise((resolve) => { setTimeout(resolve, 100); });
  }
  throw new Error(`Server did not start: ${output()}`);
}

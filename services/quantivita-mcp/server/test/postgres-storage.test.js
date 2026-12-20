// End to end: the real server with QUANTIVITA_STORAGE=postgres against an in-memory
// PostgREST (fixtures/fake-postgrest.js) must answer exactly like the JSON-file server for
// the same legacy data, keep doing so after a restart (no in-memory cache), import the
// legacy files once without touching them, and delete only Quantivita's own rows.
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import { once } from 'node:events';
import { mkdtemp, readFile, readdir, rm, writeFile } from 'node:fs/promises';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import test from 'node:test';
import { startFakeSupabase } from './fixtures/fake-postgrest.js';
import { accountIdForAppleSubject } from '../src/identity.js';

const USER_ID = '11111111-1111-4111-8111-111111111111';
const PROGRESSA_WORKOUT_ID = '22222222-2222-4222-8222-222222222222';
const HK_RUN = 'A1B2C3D4-0000-4000-8000-000000000001';
const HK_RIDE = 'A1B2C3D4-0000-4000-8000-000000000002';
const SYNC_TOKEN = 'postgres-storage-sync-token';
const accountId = accountIdForAppleSubject('postgres-storage-sub');

function legacyFiles() {
  const day = (date, extra) => ({ date, steps: 8000, hrvMs: 52, restingHeartBpm: 51, sleepMinutes: 430, activeEnergyKcal: 520, ...extra });
  const samples = Array.from({ length: 30 }, (_, index) => ({
    time: new Date(Date.UTC(2026, 11, 14, 7, 0, index * 60)).toISOString(), bpm: 130 + (index % 15),
  }));
  return {
    [`${accountId}.json`]: {
      accountId,
      updatedAt: '2026-12-15T08:00:00.000Z',
      lastHealthSyncAt: '2026-12-15T07:59:00.000Z',
      profile: { birthYear: 1990, biologicalSex: 'male', heightCm: 183, weightKg: 78 },
      daily: [
        day('2026-12-12', { hrv: 49 }),
        day('2026-12-13', { readinessScore: 71, vo2MaxMlKgMin: 51.2 }),
        day('2026-12-14', { steps: 12000, dietaryProteinG: 140 }),
        day('2026-12-15', { sleepScore: 82 }),
      ],
      workouts: [
        {
          id: HK_RUN, title: 'Running', typeCode: 37, source: 'healthkit', startTime: '2026-12-14T07:00:00.000Z',
          endTime: '2026-12-14T07:30:00.000Z', durationMinutes: 30, energyKcal: 330, distanceMeters: 5200,
          averageHeartRate: 142, maxHeartRate: 171, heartRateSamples: samples, splits: [{ km: 1, seconds: 340 }],
        },
        {
          id: HK_RIDE, title: 'Cycling', typeCode: 13, source: 'healthkit', startTime: '2026-12-13T17:00:00.000Z',
          durationMinutes: 60, energyKcal: 600, distanceMeters: 30000, averageHeartRate: 135,
        },
        {
          id: 'strava-987', title: 'Evening Ride', typeCode: 13, source: 'strava', provider: 'strava',
          externalWorkoutId: '987', sourceBundleIdentifier: 'com.strava.stravaride',
          startTime: '2026-12-13T17:00:05.000Z', durationMinutes: 60, energyKcal: 590, distanceMeters: 30100,
        },
        // Same start time: the server keeps arrival order, and duplicate grouping depends on it.
        ...['C', 'A', 'D', 'B'].map((letter, index) => ({
          id: `tie-${letter}`, title: `Tie ${letter}`, typeCode: 52, source: index % 2 ? 'strava' : 'healthkit',
          startTime: '2026-12-11T08:00:00.000Z', durationMinutes: 10 + index, energyKcal: 40 + index,
        })),
        // Older app builds stored Unix seconds instead of ISO strings.
        {
          id: 'A1B2C3D4-0000-4000-8000-000000000004', title: 'Strength', typeCode: 50, source: 'healthkit',
          startTime: 1781629056.418683, durationMinutes: 63.9, energyKcal: 300,
        },
        {
          id: `progressa:${PROGRESSA_WORKOUT_ID}`, source: 'progressa', externalWorkoutId: PROGRESSA_WORKOUT_ID,
          title: 'Push day', startTime: '2026-12-15T06:00:00.000Z', durationMinutes: 50,
          progressaDetails: { exerciseCount: 1, totalSets: 3, totalVolumeKg: 1800, exercises: [] },
        },
      ],
      integrations: { appleHealth: { connected: true } },
      deletedWorkoutIds: [{ id: 'A1B2C3D4-0000-4000-8000-0000000000FF', deletedAt: '2026-12-11T10:00:00.000Z' }],
    },
    [`${accountId}.merges.json`]: [{
      id: '33333333-3333-4333-8333-333333333333', sourceWorkoutIds: [HK_RIDE, 'strava-987'], strategy: 'duplicate',
      createdAt: '2026-12-14T09:00:00.000Z', createdBy: accountId,
    }],
    [`${accountId}.settings.json`]: { heartRate: { maxHeartRate: 191, updatedAt: '2026-12-10T10:00:00.000Z' } },
    [`${accountId}.plans.json`]: {
      revision: 2, plans: [], sessions: [], templates: [], proposals: [], deletedPlanIds: [], events: [], assistantMaySchedule: false,
    },
    [`${accountId}.strava-enrichment.json`]: {
      links: { [HK_RIDE]: { status: 'matched', stravaActivityId: '987', lastAttemptAt: '2026-12-14T09:00:00.000Z', matchedBy: 'run-sync' } },
      activities: {
        987: {
          detail: { id: 987, sportType: 'Ride', averageWatts: 180, distanceMeters: 30100, movingTimeSeconds: 3500 },
          streams: { time: { data: [0, 1, 2] }, watts: { data: [170, 180, 190] } },
          computed: { normalizedPowerWatts: 185, hasPowerMeter: true },
          fetchedAt: '2026-12-14T09:00:01.000Z',
        },
      },
      athlete: { ftp: 250, weightKg: 78, fetchedAt: '2026-12-14T09:00:00.000Z' },
    },
  };
}

async function writeLegacy(dataDir) {
  for (const [name, content] of Object.entries(legacyFiles())) {
    await writeFile(path.join(dataDir, name), `${JSON.stringify(content, null, 2)}\n`);
  }
  await writeFile(path.join(dataDir, 'accounts.json'), `${JSON.stringify({
    [accountId]: {
      accountId, appleLinked: true, updatedAt: '2026-12-15T08:00:00.000Z',
      tokenHash: crypto.createHash('sha256').update(SYNC_TOKEN).digest('hex'),
    },
  }, null, 2)}\n`);
}

async function snapshotFiles(dataDir) {
  const out = {};
  for (const name of (await readdir(dataDir)).sort()) {
    if (name === 'accounts.json') continue;
    out[name] = await readFile(path.join(dataDir, name), 'utf8');
  }
  return out;
}

async function startServer(t, env) {
  const port = await availablePort();
  const base = { ...process.env };
  for (const key of ['SUPABASE_URL', 'NEXT_PUBLIC_SUPABASE_URL', 'SUPABASE_SERVICE_ROLE_KEY', 'SUPABASE_ANON_KEY', 'QUANTIVITA_STORAGE']) delete base[key];
  const child = spawn(process.execPath, ['src/server.js'], {
    cwd: path.resolve(import.meta.dirname, '..'),
    env: { ...base, PORT: String(port), QUANTIVITA_PUBLIC_BASE_URL: `http://127.0.0.1:${port}`, QUANTIVITA_SESSION_SECRET: 'pg-test-secret', ...env },
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  let output = '';
  child.stdout.on('data', (chunk) => { output += chunk; });
  child.stderr.on('data', (chunk) => { output += chunk; });
  const stop = async () => {
    if (child.exitCode === null && child.signalCode === null) { child.kill('SIGTERM'); await once(child, 'exit'); }
  };
  t.after(stop);
  await waitUntilHealthy(port, child, () => output);
  const endpoint = `http://127.0.0.1:${port}`;
  const call = async (method, suffix, body) => {
    const response = await fetch(`${endpoint}/api/users/${accountId}${suffix}`, {
      method,
      headers: { authorization: `Bearer ${SYNC_TOKEN}`, 'content-type': 'application/json' },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    const text = await response.text();
    const isJson = String(response.headers.get('content-type') || '').includes('json');
    return { status: response.status, body: text && isJson ? JSON.parse(text) : text || null };
  };
  return { call, stop, base: endpoint, output: () => output };
}

// Values the two servers legitimately produce at different moments.
const VOLATILE = new Set(['updatedAt', 'lastHealthSyncAt', 'generatedAt', 'healthReceivedAt', 'now', 'asOf']);
function stable(value) {
  // CSV export: same rows, but field order follows object key order, which jsonb does not keep.
  if (typeof value === 'string' && value.startsWith('section,')) return value.trim().split('\n').sort();
  if (Array.isArray(value)) return value.map(stable);
  if (value && typeof value === 'object') {
    return Object.fromEntries(Object.entries(value).filter(([key]) => !VOLATILE.has(key)).map(([key, inner]) => [key, stable(inner)]));
  }
  return value;
}

const READS = [
  '/workouts', '/health', '/summary', '/workout-merges', '/settings/heart-rate', '/training-plans',
  `/integrations/strava/enrichment/${HK_RIDE}`, '/healthkit/sync-status', '/export.csv',
];

async function assertSameReads(jsonServer, pgServer, label) {
  for (const suffix of READS) {
    const [expected, actual] = await Promise.all([jsonServer.call('GET', suffix), pgServer.call('GET', suffix)]);
    assert.equal(actual.status, expected.status, `${label} ${suffix} status\n${pgServer.output()}`);
    assert.deepEqual(stable(actual.body), stable(expected.body), `${label} ${suffix}`);
  }
}

test('postgres storage answers like the JSON files, survives a restart and deletes only its own rows', async (t) => {
  const supabase = await startFakeSupabase({
    users: { 'jwt-user': { id: USER_ID, identities: [{ provider: 'apple', identity_data: { sub: 'postgres-storage-sub' } }] } },
    rpc: { quantivita_user_is_empty: () => true },
  });
  t.after(() => supabase.close());
  supabase.table('workouts').push({
    id: PROGRESSA_WORKOUT_ID, user_id: USER_ID, title: 'Push day', source: 'manual',
    start_time: '2026-12-15T06:00:00.000Z', end_time: '2026-12-15T06:50:00.000Z', quantivita_workout_id: null,
  });

  const jsonDir = await mkdtemp(path.join(os.tmpdir(), 'quantivita-json-'));
  const pgDir = await mkdtemp(path.join(os.tmpdir(), 'quantivita-pg-'));
  t.after(() => Promise.all([rm(jsonDir, { recursive: true, force: true }), rm(pgDir, { recursive: true, force: true })]));
  await writeLegacy(jsonDir);
  await writeLegacy(pgDir);
  const legacyBefore = await snapshotFiles(pgDir);

  const pgEnv = {
    QUANTIVITA_DATA_DIR: pgDir, QUANTIVITA_STORAGE: 'postgres', SUPABASE_URL: supabase.url,
    SUPABASE_SERVICE_ROLE_KEY: 'service-role', SUPABASE_ANON_KEY: 'anon',
    SUPABASE_PUBLIC_URL: 'https://supabase.example.test',
  };
  const jsonServer = await startServer(t, { QUANTIVITA_DATA_DIR: jsonDir });
  let pgServer = await startServer(t, pgEnv);

  // The app gets the public Supabase address, not the server's internal one.
  const signin = await (await fetch(`${pgServer.base}/api/auth/shared-signin`)).json();
  assert.deepEqual(signin, { enabled: true, supabaseUrl: 'https://supabase.example.test', supabaseAnonKey: 'anon' });

  // Unbound accounts keep using their files even in postgres mode.
  await assertSameReads(jsonServer, pgServer, 'unbound');
  assert.equal(supabase.table('health_daily_entries').length, 0);

  const bind = await pgServer.call('POST', '/identity', { accessToken: 'jwt-user' });
  assert.equal(bind.status, 200, JSON.stringify(bind.body));
  assert.equal(bind.body.userId, USER_ID);

  // First access imports the legacy files once; answers stay identical.
  await assertSameReads(jsonServer, pgServer, 'imported');
  const accounts = JSON.parse(await readFile(path.join(pgDir, 'accounts.json'), 'utf8'));
  assert.ok(accounts[accountId].migratedAt, 'account marked migrated');
  assert.ok(supabase.table('quantivita_accounts').find((row) => row.id === accountId && row.migrated_at));
  assert.deepEqual(await snapshotFiles(pgDir), legacyBefore, 'legacy files untouched');

  assert.equal(supabase.table('health_daily_entries').length, 4);
  const own = supabase.table('workouts').filter((row) => row.quantivita_workout_id);
  assert.deepEqual(own.map((row) => row.quantivita_workout_id).sort(), [HK_RUN, HK_RIDE, 'strava-987', 'A1B2C3D4-0000-4000-8000-000000000004', 'tie-A', 'tie-B', 'tie-C', 'tie-D'].sort());
  assert.equal(own.find((row) => row.quantivita_workout_id.endsWith('0004')).start_time, '2026-06-16T16:57:36.418Z');
  assert.ok(own.every((row) => row.user_id === USER_ID && row.source === 'quantivita' && row.end_time), 'finished rows');
  assert.equal(own.find((row) => row.quantivita_workout_id === HK_RUN).apple_health_workout_id, HK_RUN.toLowerCase());
  assert.equal(own.find((row) => row.quantivita_workout_id === 'strava-987').strava_activity_id, '987');
  const run = supabase.table('quantivita_workout_details').find((row) => row.payload.id === HK_RUN);
  assert.equal(run.payload.heartRateSamples, undefined, 'samples kept out of payload');
  assert.equal(run.telemetry.heartRateSamples.length, 30);
  const copy = supabase.table('quantivita_workout_details').find((row) => row.payload.source === 'progressa');
  assert.equal(copy.workout_id, PROGRESSA_WORKOUT_ID, 'Progressa copy attached to the Progressa row');
  assert.equal(supabase.table('workouts').filter((row) => row.id === PROGRESSA_WORKOUT_ID).length, 1, 'no duplicate Progressa row');

  // Writes go to Postgres and still match the JSON server.
  const ingest = {
    daily: [{ date: '2026-12-16', steps: 4000, hrvMs: 60 }, { date: '2026-12-15', sleepMinutes: 400 }],
    workouts: [{
      id: 'A1B2C3D4-0000-4000-8000-000000000003', title: 'Walking', typeCode: 52, source: 'healthkit',
      startTime: '2026-12-16T12:00:00.000Z', durationMinutes: 20, energyKcal: 90,
    }],
  };
  assert.equal((await jsonServer.call('POST', '/ingest', ingest)).status, 202);
  assert.equal((await pgServer.call('POST', '/ingest', ingest)).status, 202);
  const settings = { maxHeartRate: 188, lactateThresholdHeartRate: 170 };
  assert.equal((await jsonServer.call('PUT', '/settings/heart-rate', settings)).status, (await pgServer.call('PUT', '/settings/heart-rate', settings)).status);
  await assertSameReads(jsonServer, pgServer, 'after writes');
  assert.equal(supabase.table('health_daily_entries').length, 5);
  assert.deepEqual(await snapshotFiles(pgDir), legacyBefore, 'legacy files still untouched');

  // A fresh process has no cache: everything comes from the database.
  await pgServer.stop();
  pgServer = await startServer(t, pgEnv);
  await assertSameReads(jsonServer, pgServer, 'after restart');

  // Deleting the Quantivita account removes Quantivita's rows, never the Progressa workout.
  assert.equal((await pgServer.call('DELETE', '')).status, 204);
  for (const tableName of ['health_daily_entries', 'quantivita_workout_details', 'quantivita_profiles', 'quantivita_workout_merges',
    'quantivita_plan_libraries', 'quantivita_strava_links', 'quantivita_strava_activities', 'quantivita_integrations',
    'quantivita_deleted_workouts', 'quantivita_accounts']) {
    assert.equal(supabase.table(tableName).length, 0, `${tableName} emptied`);
  }
  assert.deepEqual(supabase.table('workouts').map((row) => row.id), [PROGRESSA_WORKOUT_ID]);
});

test('a bound account reads Progressa from the shared database and cannot disconnect it', async (t) => {
  const progressIndex = { loggedDates: ['2026-12-15'], exercises: [] };
  const rpcCalls = [];
  const supabase = await startFakeSupabase({
    users: { 'jwt-user': { id: USER_ID, identities: [{ provider: 'apple', identity_data: { sub: 'postgres-storage-sub' } }] } },
    rpc: {
      quantivita_user_is_empty: () => true,
      progress_index: (args) => { rpcCalls.push(args); return progressIndex; },
    },
  });
  t.after(() => supabase.close());
  supabase.table('workouts').push({
    id: PROGRESSA_WORKOUT_ID, user_id: USER_ID, title: 'Push day', source: 'manual',
    created_at: '2026-12-15T06:00:00.000Z', quantivita_workout_id: null,
  });
  supabase.table('workout_health_metadata').push({
    workout_id: PROGRESSA_WORKOUT_ID, activity_type: 'Strength Training',
    health_start: '2026-12-15T06:00:00.000Z', health_end: '2026-12-15T06:50:00.000Z',
  });

  const dataDir = await mkdtemp(path.join(os.tmpdir(), 'quantivita-pg-shared-'));
  t.after(() => rm(dataDir, { recursive: true, force: true }));
  await writeLegacy(dataDir);
  const server = await startServer(t, {
    QUANTIVITA_DATA_DIR: dataDir, QUANTIVITA_STORAGE: 'postgres', SUPABASE_URL: supabase.url,
    SUPABASE_SERVICE_ROLE_KEY: 'service-role', SUPABASE_ANON_KEY: 'anon',
  });

  // Not bound yet: still the old connect flow.
  assert.deepEqual((await server.call('GET', '/integrations/progressa')).body, { connected: false });
  assert.equal((await server.call('POST', '/identity', { accessToken: 'jwt-user' })).status, 200);

  const status = await server.call('GET', '/integrations/progressa');
  assert.equal(status.status, 200);
  assert.equal(status.body.connected, true);
  assert.equal(status.body.shared, true);
  assert.equal(status.body.userId, USER_ID);

  const workouts = await server.call('GET', '/integrations/progressa/workouts?from=2026-12-01T00:00:00Z');
  assert.equal(workouts.status, 200, JSON.stringify(workouts.body));
  assert.deepEqual(workouts.body.workouts.map((workout) => workout.id), [`progressa:${PROGRESSA_WORKOUT_ID}`]);
  assert.equal(workouts.body.integration.shared, true);

  const index = await server.call('GET', '/integrations/progressa/progress-index?from=2026-12-01&to=2026-12-31');
  assert.equal(index.status, 200, JSON.stringify(index.body));
  assert.deepEqual(index.body, progressIndex);
  assert.deepEqual(rpcCalls, [{ p_user_id: USER_ID, p_from: '2026-12-01', p_to: '2026-12-31' }]);
  assert.equal((await server.call('GET', '/integrations/progressa/progress-index?from=2026-12-31&to=2026-12-01')).status, 400);

  const disconnect = await server.call('DELETE', '/integrations/progressa');
  assert.equal(disconnect.status, 409);
  assert.equal(disconnect.body.shared, true);
  const after = await server.call('GET', '/integrations/progressa/workouts');
  assert.equal(after.body.workouts?.length, 1, `still readable: ${JSON.stringify(after.body)}`);
});

test('postgres mode refuses to start without the shared database', async () => {
  const child = spawn(process.execPath, ['src/server.js'], {
    cwd: path.resolve(import.meta.dirname, '..'),
    env: { ...process.env, PORT: String(await availablePort()), QUANTIVITA_STORAGE: 'postgres', SUPABASE_URL: '', SUPABASE_SERVICE_ROLE_KEY: '' },
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  let output = '';
  child.stderr.on('data', (chunk) => { output += chunk; });
  const [code] = await once(child, 'exit');
  assert.notEqual(code, 0);
  assert.match(output, /QUANTIVITA_STORAGE=postgres needs SUPABASE_URL/);
});

async function availablePort() {
  const server = net.createServer();
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  const { port } = server.address();
  server.close();
  await once(server, 'close');
  return port;
}

async function waitUntilHealthy(port, child, output) {
  const deadline = Date.now() + 5_000;
  while (Date.now() < deadline) {
    if (child.exitCode !== null) throw new Error(`Server exited early:\n${output()}`);
    try {
      const response = await fetch(`http://127.0.0.1:${port}/healthz`);
      if (response.ok) return;
    } catch {}
    await new Promise((resolve) => setTimeout(resolve, 25));
  }
  throw new Error(`Server did not become healthy:\n${output()}`);
}

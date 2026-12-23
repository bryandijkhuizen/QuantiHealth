// The stored account file: no demo data for a new account, an unreadable file is an error
// (and is never overwritten), writes go through a rename, and a workout is filed under its
// local day without changing the client's day-row keys.
import assert from 'node:assert/strict';
import { once } from 'node:events';
import { link, mkdtemp, readFile, readdir, rm, writeFile } from 'node:fs/promises';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import test from 'node:test';
import { createClient } from '@supabase/supabase-js';
import { findSeedData, withoutSeedData, run as removeSeedData } from '../scripts/remove-seed-data.js';
import { createPostgresStore } from '../src/postgres-store.js';
import { startFakeSupabase } from './fixtures/fake-postgrest.js';

const ACCOUNT = 'storage-safety-account';
const TOKEN = 'storage-safety-token';

async function startServer(t) {
  const dataDir = await mkdtemp(path.join(os.tmpdir(), 'quantivita-storage-'));
  const port = await availablePort();
  const server = spawn(process.execPath, ['src/server.js'], {
    cwd: path.resolve(import.meta.dirname, '..'),
    env: { ...process.env, PORT: String(port), QUANTIVITA_DATA_DIR: dataDir, QUANTIVITA_SESSION_SECRET: 'storage-safety-secret', QUANTIVITA_MCP_TOKENS: `mcp-test-token:${ACCOUNT}` },
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  let output = '';
  server.stdout.on('data', (chunk) => { output += chunk; });
  server.stderr.on('data', (chunk) => { output += chunk; });
  t.after(async () => {
    server.kill('SIGTERM');
    if (server.exitCode === null) await once(server, 'exit');
    await rm(dataDir, { recursive: true, force: true });
  });
  await waitUntilHealthy(port, server, () => output);
  const endpoint = `http://127.0.0.1:${port}`;
  assert.equal((await postJson(`${endpoint}/api/accounts/register`, { accountId: ACCOUNT, syncToken: TOKEN })).status, 202);
  return { endpoint, dataDir, server, file: path.join(dataDir, `${ACCOUNT}.json`) };
}

const auth = { authorization: `Bearer ${TOKEN}` };
const ingest = (endpoint, body) => postJson(`${endpoint}/api/users/${ACCOUNT}/ingest`, body, auth);

test('a new account has no demo data, before or after its first sync', async (t) => {
  const { endpoint, file } = await startServer(t);
  const before = await fetch(`${endpoint}/api/users/${ACCOUNT}/workouts`, { headers: auth });
  assert.equal(before.status, 200);
  assert.deepEqual(await before.json(), []);

  assert.equal((await ingest(endpoint, {
    profile: {}, daily: [{ date: '2026-12-21', steps: 9000 }],
    workouts: [{ id: 'hk-1', source: 'healthkit', typeCode: 1, startTime: '2026-12-21T08:00:00Z', durationMinutes: 30 }],
  })).status, 202);
  const stored = JSON.parse(await readFile(file, 'utf8'));
  assert.deepEqual(stored.workouts.map((w) => w.id), ['hk-1']);
  assert.deepEqual(stored.daily, [{ date: '2026-12-21', steps: 9000 }]);
});

test('an unreadable account file is an error, is not overwritten, and does not stop the server', async (t) => {
  const { endpoint, file, server } = await startServer(t);
  const damaged = '{"accountId":"storage-safety-account","daily":[{"date":"2026-12-2';
  await writeFile(file, damaged);

  const read = await fetch(`${endpoint}/api/users/${ACCOUNT}/workouts`, { headers: auth });
  assert.equal(read.status, 500);
  const write = await ingest(endpoint, { profile: {}, daily: [{ date: '2026-12-21', steps: 1 }], workouts: [] });
  assert.equal(write.status, 500);
  assert.equal(await readFile(file, 'utf8'), damaged);
  assert.equal(server.exitCode, null);
  assert.equal((await fetch(`${endpoint}/healthz`)).status, 200);
});

test('account data and accounts.json are replaced through a rename, never written in place', async (t) => {
  const { endpoint, dataDir, file } = await startServer(t);
  assert.equal((await ingest(endpoint, { profile: {}, daily: [{ date: '2026-12-20', steps: 1 }], workouts: [] })).status, 202);
  // A hard link keeps pointing at the old file content when the file is replaced by a rename;
  // an in-place write would change what the link reads too.
  const accountsFile = path.join(dataDir, 'accounts.json');
  await link(file, `${file}.link`);
  await link(accountsFile, `${accountsFile}.link`);
  const [oldData, oldAccounts] = [await readFile(file, 'utf8'), await readFile(accountsFile, 'utf8')];

  assert.equal((await ingest(endpoint, { profile: {}, daily: [{ date: '2026-12-21', steps: 2 }], workouts: [] })).status, 202);
  assert.equal((await postJson(`${endpoint}/api/accounts/register`, { accountId: 'second-account', syncToken: 'second-token' })).status, 202);

  assert.equal(JSON.parse(await readFile(file, 'utf8')).daily.length, 2);
  assert.ok(JSON.parse(await readFile(accountsFile, 'utf8'))['second-account']);
  assert.equal(await readFile(`${file}.link`, 'utf8'), oldData);
  assert.equal(await readFile(`${accountsFile}.link`, 'utf8'), oldAccounts);
  assert.deepEqual((await readdir(dataDir)).filter((name) => name.endsWith('.tmp')), []);
});

test('a workout just after local midnight belongs to the local day; day-row keys stay as sent', async (t) => {
  const { endpoint, file } = await startServer(t);
  assert.equal((await ingest(endpoint, {
    profile: {},
    daily: [{ date: '2026-12-20', steps: 5000 }, { date: '2026-12-21', steps: 6000 }],
    // 00:30 on 21 December in Amsterdam.
    workouts: [{ id: 'late-run', source: 'healthkit', typeCode: 1, title: 'Running', startTime: '2026-12-20T23:30:00Z', durationMinutes: 40, distanceMeters: 6000 }],
  })).status, 202);
  assert.deepEqual(JSON.parse(await readFile(file, 'utf8')).daily.map((day) => day.date), ['2026-12-20', '2026-12-21']);

  const day = async (date) => {
    const response = await postJson(`${endpoint}/mcp`, {
      jsonrpc: '2.0', id: 1, method: 'tools/call', params: { name: 'fetch', arguments: { id: `daily:${date}` } },
    }, { authorization: 'Bearer mcp-test-token', accept: 'application/json, text/event-stream' });
    const text = await response.text();
    const body = JSON.parse(text.startsWith('event:') ? text.split('\n').find((line) => line.startsWith('data: ')).slice(6) : text);
    return JSON.parse(body.result.structuredContent.text);
  };
  const [sunday, monday] = [await day('2026-12-20'), await day('2026-12-21')];
  assert.equal(sunday.day.steps, 5000);
  assert.deepEqual(sunday.workouts.map((w) => w.id), []);
  assert.deepEqual(monday.workouts.map((w) => w.id), ['late-run']);
  assert.equal(monday.workouts[0].quantivitaDerived.localDate, '2026-12-21');
});

// ---------------------------------------------------------------- scripts/remove-seed-data.js

/** The document an old server made up for an account without a file (seedData, now removed). */
function oldSeedDocument(today = new Date('2026-06-12T10:00:00Z')) {
  const daily = Array.from({ length: 14 }, (_, index) => {
    const date = new Date(today);
    date.setDate(today.getDate() - (13 - index));
    return {
      date: date.toISOString().slice(0, 10),
      recoveryScore: 62 + Math.round(Math.sin(index / 2) * 14),
      sleepMinutes: 390 + Math.round(Math.cos(index / 2) * 55),
      hrvMs: 42 + Math.round(Math.sin(index / 3) * 8),
      restingHeartBpm: 57 + Math.round(Math.cos(index / 3) * 5),
      respiratoryRate: 14.5 + Math.sin(index) * 0.7,
      oxygenSaturation: 97 + Math.round(Math.sin(index / 4)),
      activeEnergyKcal: 420 + index * 18,
      steps: 6200 + index * 310,
    };
  });
  return {
    accountId: ACCOUNT, profile: {}, integrations: {}, daily,
    workouts: [{ id: 'seed-run', title: 'Run', startTime: today.toISOString(), durationMinutes: 42, energyKcal: 480, distanceMeters: 8200, averageHeartRate: 151 }],
  };
}

function accountWithSeed() {
  const seed = oldSeedDocument();
  // Survives a JSON round trip, like the stored file.
  const data = JSON.parse(JSON.stringify(seed));
  // The app later wrote real values over one demo day and added real days and workouts.
  data.daily[13] = { ...data.daily[13], steps: 11873, sleepScore: 81 };
  data.daily.push({ date: '2026-06-13', steps: 7421, hrvMs: 55 });
  data.workouts.push({ id: 'hk-real', typeCode: 1, startTime: '2026-06-13T07:00:00Z', durationMinutes: 42, energyKcal: 480 });
  return data;
}

test('the seed cleanup finds exactly the demo rows and leaves real data alone', () => {
  const data = accountWithSeed();
  const found = findSeedData(data);
  assert.deepEqual(found.workoutIds, ['seed-run']);
  assert.equal(found.dayDates.length, 13);
  assert.ok(!found.dayDates.includes('2026-06-12') && !found.dayDates.includes('2026-06-13'));
  assert.deepEqual(found.partialDays.map((row) => row.date), ['2026-06-12']);

  const cleaned = withoutSeedData(data);
  assert.deepEqual(cleaned.workouts.map((w) => w.id), ['hk-real']);
  assert.deepEqual(cleaned.daily.map((day) => day.date), ['2026-06-12', '2026-06-13']);
  assert.deepEqual(findSeedData({ daily: [{ date: '2026-12-01', steps: 6200, hrvMs: 42 }], workouts: [{ id: 'seed-run', title: 'Run', durationMinutes: 50 }] }),
    { workoutIds: [], changedWorkoutIds: ['seed-run'], dayDates: [], partialDays: [] });
});

test('the seed cleanup writes nothing in a dry run, and keeps a backup when applied', async (t) => {
  const dataDir = await mkdtemp(path.join(os.tmpdir(), 'quantivita-seed-cleanup-'));
  t.after(() => rm(dataDir, { recursive: true, force: true }));
  const file = path.join(dataDir, `${ACCOUNT}.json`);
  const original = `${JSON.stringify(accountWithSeed(), null, 2)}\n`;
  await writeFile(file, original);

  const dry = await removeSeedData({ dataDir, accountId: ACCOUNT });
  assert.equal(dry.written, false);
  assert.equal(await readFile(file, 'utf8'), original);
  assert.deepEqual(await readdir(dataDir), [`${ACCOUNT}.json`]);

  const applied = await removeSeedData({ dataDir, accountId: ACCOUNT, apply: true });
  assert.equal(applied.written, true);
  assert.equal(await readFile(applied.backup, 'utf8'), original);
  const after = JSON.parse(await readFile(file, 'utf8'));
  assert.deepEqual(after.workouts.map((w) => w.id), ['hk-real']);
  assert.equal(after.daily.length, 2);
  assert.equal((await removeSeedData({ dataDir, accountId: ACCOUNT, apply: true })).written, false);
});

test('an unreadable accounts.json is an error and is never replaced by an empty registry', async (t) => {
  const { endpoint, dataDir, server } = await startServer(t);
  const accountsFile = path.join(dataDir, 'accounts.json');
  const damaged = (await readFile(accountsFile, 'utf8')).slice(0, 40);
  await writeFile(accountsFile, damaged);

  const register = await postJson(`${endpoint}/api/accounts/register`, { accountId: 'new-account', syncToken: 'new-token' });
  assert.equal(register.status, 500);
  assert.equal((await fetch(`${endpoint}/api/users/${ACCOUNT}/workouts`, { headers: auth })).status, 500);
  assert.equal(await readFile(accountsFile, 'utf8'), damaged);
  assert.equal(server.exitCode, null);
});

test('an unexpected error answers in general terms; its detail stays in the log', async (t) => {
  const { endpoint, file } = await startServer(t);
  await writeFile(file, JSON.stringify({ accountId: ACCOUNT, daily: [], workouts: { not: 'a list' } }));
  const response = await fetch(`${endpoint}/api/users/${ACCOUNT}/workouts`, { headers: auth });
  assert.equal(response.status, 500);
  assert.deepEqual(await response.json(), { error: 'Internal server error' });
});

test('a standalone Progressa row next to its Health workout counts once in the day figures', async (t) => {
  const { endpoint, file } = await startServer(t);
  assert.equal((await ingest(endpoint, {
    profile: {}, daily: [{ date: '2026-12-05', steps: 5000 }],
    workouts: [
      { id: 'hk-1', source: 'healthkit', typeCode: 5, title: 'Strength', startTime: '2026-12-05T18:00:00Z', durationMinutes: 45, energyKcal: 300, averageHeartRate: 120 },
      { id: 'progressa:p1', source: 'progressa', externalWorkoutId: 'p1', typeCode: 5, title: 'Leg day', startTime: '2026-12-05T18:00:40Z', durationMinutes: 44, energyKcal: 290, progressaDetails: { exerciseCount: 3, totalSets: 12, totalVolumeKg: 3000 } },
    ],
  })).status, 202);
  assert.equal(JSON.parse(await readFile(file, 'utf8')).workouts.length, 2, 'both rows stay stored');

  const listed = await (await fetch(`${endpoint}/api/users/${ACCOUNT}/workouts`, { headers: auth })).json();
  assert.deepEqual(listed.map((w) => w.id), ['hk-1']);
  assert.equal(listed[0].progressaDetails.totalSets, 12);

  const response = await postJson(`${endpoint}/mcp`, {
    jsonrpc: '2.0', id: 1, method: 'tools/call', params: { name: 'fetch', arguments: { id: 'daily:2026-12-05' } },
  }, { authorization: 'Bearer mcp-test-token', accept: 'application/json, text/event-stream' });
  const text = await response.text();
  const body = JSON.parse(text.startsWith('event:') ? text.split('\n').find((line) => line.startsWith('data: ')).slice(6) : text);
  const day = JSON.parse(body.result.structuredContent.text);
  assert.equal(day.workoutOverview.count, 1);
  assert.equal(day.workoutOverview.totalDurationMinutes, 45);
});

test('the seed cleanup works on a Postgres account: dry run writes nothing, apply removes only demo rows', async (t) => {
  const supabase = await startFakeSupabase({});
  t.after(() => supabase.close());
  const dataDir = await mkdtemp(path.join(os.tmpdir(), 'quantivita-seed-cleanup-pg-'));
  t.after(() => rm(dataDir, { recursive: true, force: true }));
  const userId = '11111111-1111-4111-8111-111111111111';
  await writeFile(path.join(dataDir, 'accounts.json'), JSON.stringify({ [ACCOUNT]: { accountId: ACCOUNT, userId, migratedAt: '2026-12-20T16:00:00.000Z' } }));
  const client = createClient(supabase.url, 'service-role', { auth: { persistSession: false } });
  await createPostgresStore(client).writeUserData(userId, ACCOUNT, accountWithSeed());
  // The detail row of a deleted workout goes with it through the database's own cascade.
  const rows = () => ({ days: supabase.table('health_daily_entries').length, workouts: supabase.table('workouts').length });
  assert.deepEqual(rows(), { days: 15, workouts: 2 });

  const dry = await removeSeedData({ storage: 'postgres', dataDir, accountId: ACCOUNT, client });
  assert.deepEqual(dry.workoutIds, ['seed-run']);
  assert.equal(dry.dayDates.length, 13);
  assert.equal(dry.written, false);
  assert.deepEqual(rows(), { days: 15, workouts: 2 });
  assert.deepEqual(await readdir(dataDir), ['accounts.json']);

  const applied = await removeSeedData({ storage: 'postgres', dataDir, accountId: ACCOUNT, client, apply: true });
  assert.equal(applied.written, true);
  assert.deepEqual(rows(), { days: 2, workouts: 1 });
  const removed = JSON.parse(await readFile(applied.backup, 'utf8'));
  assert.deepEqual(removed.workouts.map((w) => w.id), ['seed-run']);
  assert.equal(removed.daily.length, 13);
  const after = await createPostgresStore(client).readUserData(userId, ACCOUNT);
  assert.deepEqual(after.daily.map((day) => day.date), ['2026-06-12', '2026-06-13']);

  await assert.rejects(removeSeedData({ storage: 'postgres', dataDir, accountId: 'unknown-account', client }), /not stored in Postgres/);
});

async function availablePort() {
  const socket = net.createServer();
  socket.listen(0, '127.0.0.1');
  await once(socket, 'listening');
  const { port } = socket.address();
  socket.close();
  await once(socket, 'close');
  return port;
}

async function waitUntilHealthy(port, server, output) {
  const deadline = Date.now() + 5_000;
  while (Date.now() < deadline) {
    if (server.exitCode !== null) throw new Error(`Server exited early:\n${output()}`);
    try {
      const response = await fetch(`http://127.0.0.1:${port}/healthz`);
      if (response.ok) return;
    } catch {
      // The child process may still be binding its socket.
    }
    await new Promise((resolve) => setTimeout(resolve, 25));
  }
  throw new Error(`Server did not become healthy:\n${output()}`);
}

function postJson(url, body, headers = {}) {
  return fetch(url, { method: 'POST', headers: { 'content-type': 'application/json', ...headers }, body: JSON.stringify(body) });
}

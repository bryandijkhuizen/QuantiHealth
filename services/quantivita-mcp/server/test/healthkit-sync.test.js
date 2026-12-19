import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { mkdtemp, rm } from 'node:fs/promises';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { applyHealthKitChanges, workoutSyncStatus } from '../src/healthkit-sync.js';

const mergeById = (current = [], incoming = []) => {
  const rows = new Map(current.map((row) => [row.id, row]));
  for (const row of incoming) rows.set(row.id, { ...rows.get(row.id), ...row });
  return [...rows.values()];
};
const now = Date.parse('2026-12-19T10:00:00Z');
const ride = (id, extra = {}) => ({ id, typeCode: 3, startTime: '2026-12-19T08:00:00Z', durationMinutes: 60, sourceBundleIdentifier: 'com.apple.health', ...extra });

test('applyHealthKitChanges upserts, deletes and keeps a tombstone', () => {
  const current = { workouts: [ride('a'), ride('b', { startTime: '2026-12-18T08:00:00Z' })] };
  const { next, upserted, deleted } = applyHealthKitChanges(current, { upserts: [ride('c')], deletedIds: ['b', 'missing'] }, { mergeById, now: new Date(now) });
  assert.deepEqual(next.workouts.map((w) => w.id).sort(), ['a', 'c']);
  assert.deepEqual(upserted, ['c']);
  assert.deepEqual(deleted, ['b']);
  assert.deepEqual(next.deletedWorkoutIds.map((t) => t.id), ['b', 'missing']);
  assert.equal(next.lastHealthSyncAt, '2026-12-19T10:00:00.000Z');
  assert.equal(next.workouts.find((w) => w.id === 'c').healthReceivedAt, '2026-12-19T10:00:00.000Z');
  // An upsert of a deleted id in the same batch is dropped.
  const again = applyHealthKitChanges(next, { upserts: [ride('b')], deletedIds: ['b'] }, { mergeById, now: new Date(now) });
  assert.ok(!again.next.workouts.some((w) => w.id === 'b'));
});

test('workoutSyncStatus: Strava pending until a Strava copy lands, then linked (no duplicate)', () => {
  const watch = ride('watch');
  const before = workoutSyncStatus([watch], { stravaConnected: true, now });
  assert.deepEqual(before, [{ id: 'watch', health: 'synced', healthReceivedAt: null, strava: 'pending', progressa: null }]);
  const strava = ride('strava', { startTime: '2026-12-19T08:00:40Z', sourceBundleIdentifier: 'com.strava.stravaride' });
  const after = workoutSyncStatus([watch, strava], { stravaConnected: true, now });
  assert.equal(after.length, 1, 'the Strava copy is not listed as its own workout');
  assert.equal(after[0].strava, 'linked');
  assert.equal(workoutSyncStatus([watch], { stravaConnected: true, links: { watch: { status: 'matched' } }, now })[0].strava, 'linked');
  assert.equal(workoutSyncStatus([watch], { stravaConnected: false, now })[0].strava, null);
  assert.equal(workoutSyncStatus([watch], { stravaConnected: true, now: now + 25 * 3_600_000, days: 30 })[0].strava, 'none');
});

test('workoutSyncStatus: Progressa only for strength, linked by a Progressa copy', () => {
  const lift = { id: 'lift', typeCode: 5, startTime: '2026-12-19T07:00:00Z', durationMinutes: 45 };
  assert.equal(workoutSyncStatus([lift], { progressaConnected: true, now })[0].progressa, 'pending');
  assert.equal(workoutSyncStatus([ride('r')], { progressaConnected: true, now })[0].progressa, null);
  const log = { ...lift, id: 'progressa-1', source: 'progressa', startTime: '2026-12-19T07:01:00Z' };
  const status = workoutSyncStatus([lift, log], { progressaConnected: true, now });
  assert.deepEqual(status.map((s) => [s.id, s.progressa]), [['lift', 'linked']]);
});

test('HealthKit changes are visible through get_workouts at once; deletes stick through a stale full ingest', async (t) => {
  const dataDir = await mkdtemp(path.join(os.tmpdir(), 'quantivita-healthkit-sync-'));
  const port = await availablePort();
  const server = spawn(process.execPath, ['src/server.js'], {
    cwd: path.resolve(import.meta.dirname, '..'),
    env: {
      ...process.env,
      PORT: String(port),
      QUANTIVITA_DATA_DIR: dataDir,
      QUANTIVITA_SESSION_SECRET: 'healthkit-sync-test-secret',
      QUANTIVITA_MCP_TOKENS: 'hk-mcp-token:hk-account',
    },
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
  const accountId = 'hk-account';
  const auth = { authorization: 'Bearer hk-sync-token' };
  assert.equal((await postJson(`${endpoint}/api/accounts/register`, { accountId, syncToken: 'hk-sync-token' })).status, 202);

  const start = new Date(Date.now() - 50 * 60_000).toISOString();
  const run = { id: 'HK-RUN-1', typeCode: 1, title: 'Running', startTime: start, durationMinutes: 40, distanceMeters: 8000, sourceBundleIdentifier: 'com.apple.health.watch', importedVia: 'healthkit' };
  const old = { ...run, id: 'HK-RUN-0', startTime: new Date(Date.now() - 3 * 86_400_000).toISOString() };
  const first = await postJson(`${endpoint}/api/users/${accountId}/healthkit/workouts`, { upserts: [run, old], deletedIds: [], trigger: 'observer', observedAt: new Date().toISOString() }, auth);
  assert.equal(first.status, 202);
  assert.deepEqual((await first.json()).upserted, ['HK-RUN-1', 'HK-RUN-0']);

  const listed = JSON.parse((await callMcpTool(endpoint, 'get_workouts', { range: '7d' })).content[0].text);
  const ids = JSON.stringify(listed);
  assert.ok(ids.includes('HK-RUN-1') && ids.includes('HK-RUN-0'));

  assert.equal((await postJson(`${endpoint}/api/users/${accountId}/healthkit/workouts`, { upserts: [], deletedIds: ['HK-RUN-0'], trigger: 'observer' }, auth)).status, 202);
  // A full ingest built from an older cache still carries the deleted workout.
  assert.equal((await postJson(`${endpoint}/api/users/${accountId}/ingest`, { profile: {}, daily: [], workouts: [run, old] }, auth)).status, 202);
  const afterDelete = JSON.stringify(JSON.parse((await callMcpTool(endpoint, 'get_workouts', { range: '7d' })).content[0].text));
  assert.ok(afterDelete.includes('HK-RUN-1'));
  assert.ok(!afterDelete.includes('HK-RUN-0'));

  const status = await (await fetch(`${endpoint}/api/users/${accountId}/healthkit/sync-status`, { headers: auth })).json();
  assert.ok(status.lastHealthSyncAt);
  assert.deepEqual(status.workouts.filter((w) => w.id.startsWith('HK-')).map((w) => [w.id, w.health, w.strava]), [['HK-RUN-1', 'synced', null]]);
  assert.match(output, /healthkit_changes_received/);
});

async function callMcpTool(endpoint, name, args, token = 'hk-mcp-token') {
  const response = await fetch(`${endpoint}/mcp`, {
    method: 'POST',
    headers: {
      authorization: `Bearer ${token}`,
      'content-type': 'application/json',
      accept: 'application/json, text/event-stream',
    },
    body: JSON.stringify({
      jsonrpc: '2.0',
      id: cryptoRandomId(),
      method: 'tools/call',
      params: { name, arguments: args },
    }),
  });
  assert.equal(response.status, 200);
  const text = await response.text();
  const payload = text.startsWith('event:')
    ? JSON.parse(text.split('\n').find((line) => line.startsWith('data: ')).slice(6))
    : JSON.parse(text);
  return payload.result;
}

function postJson(url, body, headers = {}) {
  return fetch(url, {
    method: 'POST',
    headers: { 'content-type': 'application/json', ...headers },
    body: JSON.stringify(body),
  });
}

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
    } catch {}
    await new Promise((resolve) => setTimeout(resolve, 25));
  }
  throw new Error(`Server did not become healthy:\n${output()}`);
}

function cryptoRandomId() {
  return Math.floor(Math.random() * 1_000_000);
}

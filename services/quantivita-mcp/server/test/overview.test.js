import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { mkdtemp, rm, writeFile } from 'node:fs/promises';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';

test('GET /api/me/overview requires a session and returns dashboard-ready data for the signed-in account', async (t) => {
  const dataDir = await mkdtemp(path.join(os.tmpdir(), 'quantivita-overview-'));
  const port = await availablePort();
  const server = spawn(process.execPath, ['src/server.js'], {
    cwd: path.resolve(import.meta.dirname, '..'),
    env: {
      ...process.env,
      PORT: String(port),
      QUANTIVITA_DATA_DIR: dataDir,
      QUANTIVITA_SESSION_SECRET: 'overview-test-secret',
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
  const accountId = 'overview-account';
  const syncToken = 'overview-sync-token';

  const unauthenticated = await fetch(`${endpoint}/api/me/overview`);
  assert.equal(unauthenticated.status, 401);

  assert.equal((await postJson(`${endpoint}/api/accounts/register`, { accountId, syncToken })).status, 202);

  // Write the account's stored data file directly so the test is independent of
  // readRawUserData's seedData() fallback (which only applies when no file exists yet).
  await writeFile(path.join(dataDir, `${accountId}.json`), JSON.stringify({
    accountId,
    updatedAt: new Date().toISOString(),
    profile: {},
    integrations: {},
    daily: [
      { date: '2026-12-04', restingHeartBpm: 58, hrvMs: 44, steps: 7400, sleepMinutes: 410, activeEnergyKcal: 520, bodyMassKg: 79.1 },
      { date: '2026-12-05', restingHeartBpm: 56, hrvMs: 46, steps: 8100, sleepMinutes: 430, activeEnergyKcal: 560, bodyMassKg: 78.9 },
      { date: '2026-12-06', restingHeartBpm: 54, hrvMs: 48, steps: 8241, sleepMinutes: 444, activeEnergyKcal: 601, bodyMassKg: 78.6 },
    ],
    workouts: [
      {
        id: 'overview-run',
        title: 'Morning Run',
        startTime: '2026-12-06T08:52:00Z',
        durationMinutes: 70,
        energyKcal: 942,
        distanceMeters: 14300,
        averageHeartRate: 158,
      },
    ],
  }));

  const login = await postJson(`${endpoint}/api/accounts/login`, { accountId, syncToken });
  assert.equal(login.status, 200);
  const cookie = login.headers.get('set-cookie').split(';')[0];

  const response = await fetch(`${endpoint}/api/me/overview`, { headers: { cookie } });
  assert.equal(response.status, 200);
  const body = await response.json();

  assert.equal(body.date, '2026-12-06');
  assert.equal(body.metrics.restingHeartBpm, 54);
  assert.equal(body.metrics.steps, 8241);
  assert.equal(body.metrics.sleepMinutes, 444);
  assert.equal(body.metrics.bodyMassKg, 78.6);
  assert.equal(body.trends.restingHeartBpm.length, 3);
  assert.deepEqual(body.trends.restingHeartBpm.map((point) => point.value), [58, 56, 54]);
  assert.equal(body.latestWorkout.title, 'Morning Run');
  assert.equal(body.latestWorkout.distanceKm, 14.3);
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
  return fetch(url, {
    method: 'POST',
    headers: { 'content-type': 'application/json', ...headers },
    body: JSON.stringify(body),
  });
}

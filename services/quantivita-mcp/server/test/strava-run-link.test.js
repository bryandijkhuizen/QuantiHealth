import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { mkdtemp, rm } from 'node:fs/promises';
import http from 'node:http';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { findRunMatch } from '../src/strava-enrichment.js';

const runStart = new Date(Date.now() - 2 * 86_400_000);
runStart.setUTCHours(9, 39, 10, 0);
const isoAt = (seconds) => new Date(runStart.getTime() + seconds * 1000).toISOString();
const epoch = Math.floor(runStart.getTime() / 1000);

test('findRunMatch: start within 2 min and distance within 3%', () => {
  const activities = [
    { id: 1, sport_type: 'Ride', start_date: isoAt(0), distance: 5008 },
    { id: 2, sport_type: 'Run', start_date: isoAt(200), distance: 5008 },
    { id: 3, sport_type: 'Run', start_date: isoAt(30), distance: 5200 },
    { id: 4, sport_type: 'Run', start_date: isoAt(45), distance: 4950 },
  ];
  assert.equal(findRunMatch(activities, epoch, 5008.5).id, 4);
  assert.equal(findRunMatch(activities.slice(0, 3), epoch, 5008.5), null);
  assert.equal(findRunMatch(activities, epoch, 0), null);
});

test('a Watch run is linked to its Strava activity after sync', async (t) => {
  const dataDir = await mkdtemp(path.join(os.tmpdir(), 'quantivita-strava-run-link-'));
  let activitiesRequests = 0;
  const upstream = http.createServer((request, response) => {
    response.setHeader('content-type', 'application/json');
    if (request.url === '/oauth/token') {
      response.end(JSON.stringify({ access_token: 'strava-access-token', refresh_token: 'strava-refresh-token', expires_at: Math.floor(Date.now() / 1000) + 3600, athlete: { id: 42 } }));
      return;
    }
    if (request.url.startsWith('/api/v3/athlete/activities')) {
      activitiesRequests += 1;
      response.end(JSON.stringify([
        { id: 777, sport_type: 'Run', start_date: isoAt(20), elapsed_time: 2300, distance: 5050 },
        { id: 778, sport_type: 'Run', start_date: isoAt(86_400), elapsed_time: 1800, distance: 4000 },
      ]));
      return;
    }
    response.statusCode = 404;
    response.end(JSON.stringify({ error: 'not found' }));
  });
  upstream.listen(0, '127.0.0.1');
  await once(upstream, 'listening');
  const port = await availablePort();
  const server = spawn(process.execPath, ['src/server.js'], {
    cwd: path.resolve(import.meta.dirname, '..'),
    env: {
      ...process.env,
      PORT: String(port),
      QUANTIVITA_DATA_DIR: dataDir,
      QUANTIVITA_SESSION_SECRET: 'strava-run-link-test-secret',
      STRAVA_CLIENT_ID: 'test-client-id',
      STRAVA_CLIENT_SECRET: 'test-client-secret',
      STRAVA_API_BASE_URL: `http://127.0.0.1:${upstream.address().port}`,
      QUANTIVITA_MCP_TOKENS: 'mcp-coverage-token:strava-run-link-account',
    },
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  let output = '';
  server.stdout.on('data', (chunk) => { output += chunk; });
  server.stderr.on('data', (chunk) => { output += chunk; });
  t.after(async () => {
    server.kill('SIGTERM');
    if (server.exitCode === null) await once(server, 'exit');
    upstream.close();
    await once(upstream, 'close');
    await rm(dataDir, { recursive: true, force: true });
  });
  await waitUntilHealthy(port, server, () => output);
  const endpoint = `http://127.0.0.1:${port}`;
  const accountId = 'strava-run-link-account';
  const auth = { authorization: 'Bearer run-link-sync-token' };
  assert.equal((await postJson(`${endpoint}/api/accounts/register`, { accountId, syncToken: 'run-link-sync-token' })).status, 202);
  assert.equal((await postJson(`${endpoint}/api/users/${accountId}/integrations/strava/exchange`,
    { code: 'auth-code', scope: 'read,activity:read_all,profile:read_all' }, auth)).status, 202);

  const watchRun = { id: 'watch-run', typeCode: 1, title: 'Running', source: 'healthkit', startTime: isoAt(0), durationMinutes: 37.2, distanceMeters: 5008.5, sourceBundleIdentifier: 'com.apple.health.watch' };
  const shortRun = { id: 'other-run', typeCode: 1, title: 'Running', source: 'healthkit', startTime: isoAt(86_400), durationMinutes: 30, distanceMeters: 5000, sourceBundleIdentifier: 'com.apple.health.watch' };
  assert.equal((await postJson(`${endpoint}/api/users/${accountId}/ingest`, { profile: {}, daily: [], workouts: [watchRun, shortRun] }, auth)).status, 202);

  let details;
  const deadline = Date.now() + 5_000;
  do {
    await new Promise((resolve) => setTimeout(resolve, 50));
    details = (await callMcpTool(endpoint, 'get_workout_details', { workoutId: 'watch-run' })).structuredContent.workout;
  } while (!details.stravaActivityId && Date.now() < deadline);
  assert.equal(details.stravaActivityId, '777');
  // 4.0 km on Strava vs 5.0 km on the Watch: no link.
  assert.equal((await callMcpTool(endpoint, 'get_workout_details', { workoutId: 'other-run' })).structuredContent.workout.stravaActivityId, null);
  assert.equal(activitiesRequests, 1);

  const list = (await callMcpTool(endpoint, 'get_workouts', { all: true })).structuredContent.workouts;
  assert.equal(list.find((item) => item.id === 'workout:watch-run').metadata.stravaActivityId, '777');

  // A second sync does not query Strava again for runs already linked (the unmatched one waits 6 h).
  assert.equal((await postJson(`${endpoint}/api/users/${accountId}/ingest`, { profile: {}, daily: [], workouts: [watchRun] }, auth)).status, 202);
  await new Promise((resolve) => setTimeout(resolve, 200));
  assert.equal(activitiesRequests, 1);
});

async function callMcpTool(endpoint, name, args, token = 'mcp-coverage-token') {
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

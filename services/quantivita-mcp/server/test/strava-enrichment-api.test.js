import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { mkdtemp, rm } from 'node:fs/promises';
import http from 'node:http';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { localDateOf } from '../src/local-date.js';

const baseDate = new Date(Date.now() - 5 * 24 * 60 * 60 * 1000);
baseDate.setUTCHours(9, 0, 0, 0);
const isoAt = (offsetMinutes = 0) => new Date(baseDate.getTime() + offsetMinutes * 60000).toISOString();

test('matches, fetches, caches and exposes Strava enrichment for a HealthKit workout', async (t) => {
  const dataDir = await mkdtemp(path.join(os.tmpdir(), 'quantivita-strava-enrichment-'));
  let activitiesRequests = 0;
  let detailRequests = 0;
  const upstream = http.createServer((request, response) => {
    response.setHeader('content-type', 'application/json');
    if (request.url === '/oauth/token') {
      response.end(JSON.stringify({ access_token: 'strava-access-token', refresh_token: 'strava-refresh-token', expires_at: Math.floor(Date.now() / 1000) + 3600, athlete: { id: 42 } }));
      return;
    }
    if (request.url.startsWith('/api/v3/athlete/activities')) {
      activitiesRequests += 1;
      assert.equal(request.headers.authorization, 'Bearer strava-access-token');
      response.end(JSON.stringify([
        { id: 999, start_date: isoAt(0), elapsed_time: 3600, sport_type: 'VirtualRide', trainer: true },
      ]));
      return;
    }
    if (request.url === '/api/v3/activities/999') {
      detailRequests += 1;
      response.end(JSON.stringify({
        id: 999, sport_type: 'VirtualRide', trainer: true, device_name: 'Zwift', device_watts: true,
        average_watts: 180, weighted_average_watts: 195, max_watts: 420, average_heartrate: 140, max_heartrate: 172,
        distance: 30000, moving_time: 3600, elapsed_time: 3600, total_elevation_gain: 150,
      }));
      return;
    }
    if (request.url.startsWith('/api/v3/activities/999/streams')) {
      // Two 60s blocks of steady but different power, not a per-second alternation — a 30s
      // rolling average needs sustained variability at that timescale to push NP above the
      // plain mean; alternating every sample would just smooth back down to the average.
      const time = Array.from({ length: 120 }, (_, i) => i);
      const watts = time.map((t) => (Math.floor(t / 60) % 2 === 0 ? 100 : 400));
      const heartrate = time.map(() => 140);
      response.end(JSON.stringify({ time: { data: time }, watts: { data: watts }, heartrate: { data: heartrate } }));
      return;
    }
    if (request.url === '/api/v3/activities/999/zones') {
      response.end(JSON.stringify([{ type: 'heartrate', distribution_buckets: [{ time: 600 }, { time: 1200 }] }]));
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
      QUANTIVITA_SESSION_SECRET: 'strava-enrichment-test-secret',
      STRAVA_CLIENT_ID: 'test-client-id',
      STRAVA_CLIENT_SECRET: 'test-client-secret',
      STRAVA_API_BASE_URL: `http://127.0.0.1:${upstream.address().port}`,
      QUANTIVITA_MCP_TOKENS: 'mcp-test-token:strava-enrichment-account',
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
  const accountId = 'strava-enrichment-account';
  const syncToken = 'quantivita-sync-token';
  const auth = { authorization: `Bearer ${syncToken}` };

  assert.equal((await postJson(`${endpoint}/api/accounts/register`, { accountId, syncToken })).status, 202);
  const exchange = await postJson(
    `${endpoint}/api/users/${accountId}/integrations/strava/exchange`,
    { code: 'auth-code', scope: 'read,activity:read_all,profile:read_all' },
    auth,
  );
  assert.equal(exchange.status, 202);

  const enrich = await postJson(
    `${endpoint}/api/users/${accountId}/integrations/strava/enrich`,
    { workouts: [{ healthKitId: 'hk-1', startTime: isoAt(0), elapsedSeconds: 3600 }] },
    auth,
  );
  assert.equal(enrich.status, 200);
  const enrichBody = await enrich.json();
  assert.equal(enrichBody.results[0].status, 'matched');
  assert.equal(enrichBody.results[0].stravaActivityId, '999');
  assert.equal(activitiesRequests, 1);

  const enrichmentResponse = await fetch(`${endpoint}/api/users/${accountId}/integrations/strava/enrichment/hk-1`, { headers: auth });
  assert.equal(enrichmentResponse.status, 200);
  const enrichment = await enrichmentResponse.json();
  assert.equal(enrichment.status, 'matched');
  assert.equal(enrichment.detail.deviceName, 'Zwift');
  assert.equal(enrichment.detail.deviceWatts, true);
  assert.equal(enrichment.computed.isVirtual, true);
  assert.equal(enrichment.computed.hasPowerMeter, true);
  assert.ok(enrichment.computed.normalizedPowerWatts > 250, 'NP should be above the plain average (250) for a two-block effort');
  assert.equal(enrichment.computed.heartRateZoneMinutes[1], 10);
  assert.equal(detailRequests, 1);

  // Second fetch must come from cache, not a second Strava call.
  await fetch(`${endpoint}/api/users/${accountId}/integrations/strava/enrichment/hk-1`, { headers: auth });
  assert.equal(detailRequests, 1);

  // Re-enriching the same HealthKit id must not re-query /athlete/activities.
  await postJson(
    `${endpoint}/api/users/${accountId}/integrations/strava/enrich`,
    { workouts: [{ healthKitId: 'hk-1', startTime: isoAt(0), elapsedSeconds: 3600 }] },
    auth,
  );
  assert.equal(activitiesRequests, 1);

  assert.equal((await postJson(
    `${endpoint}/api/users/${accountId}/ingest`,
    { profile: {}, daily: [{ date: localDateOf(isoAt(0)), steps: 4000 }], workouts: [{ id: 'hk-1', source: 'healthkit', title: 'Cycling', startTime: isoAt(0), durationMinutes: 60, energyKcal: 500 }] },
    auth,
  )).status, 202);

  const zonesPut = await fetch(`${endpoint}/api/users/${accountId}/settings/heart-rate`, {
    method: 'PUT', headers: { ...auth, 'content-type': 'application/json' }, body: JSON.stringify({ maxHeartRate: 190 }),
  });
  assert.equal(zonesPut.status, 200);
  const mcp = await postJson(`${endpoint}/mcp`, {
    jsonrpc: '2.0', id: 1, method: 'tools/call',
    params: { name: 'get_workout_details', arguments: { workoutId: 'hk-1' } },
  }, { authorization: 'Bearer mcp-test-token', accept: 'application/json, text/event-stream' });
  assert.equal(mcp.status, 200);
  const mcpText = await mcp.text();
  assert.match(mcpText, /"stravaActivityId":"999"/);
  assert.match(mcpText, /"deviceName":"Zwift"/);
  assert.match(mcpText, /"isVirtual":true/);
  assert.match(mcpText, /"hasPowerMeter":true/);
  // quantivitaDerived's classic power/HR fields fall back to Strava's when HealthKit has none.
  assert.match(mcpText, /"avgPowerWatts":180/);
  assert.match(mcpText, /"maxPowerWatts":420/);
  assert.match(mcpText, /"averageHeartRate":140/);
  assert.match(mcpText, /"maxHeartRate":172/);
  // compact summaries (best powers, zone minutes) plus the raw per-second streams underneath.
  const mcpPayload = mcpText.startsWith('event:')
    ? JSON.parse(mcpText.split('\n').find((line) => line.startsWith('data: ')).slice(6))
    : JSON.parse(mcpText);
  const mcpBody = mcpPayload.result.structuredContent;
  const derived = mcpBody.workout.quantivitaDerived;
  assert.equal(derived.powerSamples.available, true);
  assert.ok(derived.powerSamples.bestPowerWatts);
  assert.equal(derived.heartRateSamples.available, true);
  // No HealthKit HR samples on this ride: zones come from the Strava HR stream, with the same
  // Quantivita zones as timeInZonesSeconds; Strava's own buckets stay as stravaZoneMinutes.
  assert.equal(derived.heartRateSamples.zoneSource, 'quantivita');
  assert.equal(derived.heartRateZoneContext.source, 'strava-stream');
  for (const [key, seconds] of Object.entries(derived.timeInZonesSeconds)) {
    assert.ok(Math.abs(derived.heartRateSamples.zoneMinutes[key.slice(1)] * 60 - seconds) <= 1);
  }
  assert.deepEqual(derived.heartRateSamples.stravaZoneMinutes, { 1: 10, 2: 20 });
  assert.equal(derived.powerSamples.zoneSource, 'strava');
  // Raw streams are left out by default and come back with includeStreams: true.
  assert.equal(mcpBody.workout.stravaEnrichment.streams, null);
  assert.ok(mcpBody.workout.streamsOmitted.fields.includes('stravaEnrichment.streams'));
  const full = await postJson(`${endpoint}/mcp`, {
    jsonrpc: '2.0', id: 2, method: 'tools/call',
    params: { name: 'get_workout_details', arguments: { workoutId: 'hk-1', includeStreams: true } },
  }, { authorization: 'Bearer mcp-test-token', accept: 'application/json, text/event-stream' });
  const fullText = await full.text();
  const fullBody = (fullText.startsWith('event:')
    ? JSON.parse(fullText.split('\n').find((line) => line.startsWith('data: ')).slice(6))
    : JSON.parse(fullText)).result.structuredContent;
  assert.deepEqual(fullBody.workout.stravaEnrichment.streams.watts.data.slice(0, 3), [100, 100, 100]);
  assert.equal(fullBody.workout.streamsOmitted, undefined);

  // The workout list and daily document fall back to Strava's HR/power for this ride too.
  const list = await postJson(`${endpoint}/mcp`, {
    jsonrpc: '2.0', id: 2, method: 'tools/call', params: { name: 'get_workouts', arguments: { all: true } },
  }, { authorization: 'Bearer mcp-test-token', accept: 'application/json, text/event-stream' });
  const listText = await list.text();
  const listBody = JSON.parse(listText.startsWith('event:') ? listText.split('\n').find((line) => line.startsWith('data: ')).slice(6) : listText);
  const rideMeta = listBody.result.structuredContent.workouts.find((item) => item.id === 'workout:hk-1').metadata;
  assert.equal(rideMeta.averageHeartRate, 140);
  assert.equal(rideMeta.avgPowerWatts, 180);
  assert.equal(rideMeta.metricsSource, 'strava');
  assert.equal(rideMeta.stravaActivityId, '999');
  const day = await postJson(`${endpoint}/mcp`, {
    jsonrpc: '2.0', id: 3, method: 'tools/call', params: { name: 'fetch', arguments: { id: `daily:${localDateOf(isoAt(0))}` } },
  }, { authorization: 'Bearer mcp-test-token', accept: 'application/json, text/event-stream' });
  const dayText = await day.text();
  const dayBody = JSON.parse(dayText.startsWith('event:') ? dayText.split('\n').find((line) => line.startsWith('data: ')).slice(6) : dayText);
  const dayWorkout = JSON.parse(dayBody.result.structuredContent.text).workouts.find((item) => item.id === 'hk-1');
  assert.equal(dayWorkout.quantivitaDerived.avgPowerWatts, 180);
  assert.equal(dayWorkout.quantivitaDerived.metricsSource, 'strava');

  const noMatch = await postJson(
    `${endpoint}/api/users/${accountId}/integrations/strava/enrich`,
    { workouts: [{ healthKitId: 'hk-2', startTime: isoAt(600), elapsedSeconds: 1800 }] },
    auth,
  );
  const noMatchBody = await noMatch.json();
  assert.equal(noMatchBody.results[0].status, 'unmatched');
});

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

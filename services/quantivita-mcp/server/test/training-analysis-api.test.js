import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { mkdtemp, rm } from 'node:fs/promises';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { runFixture, RUN_ID } from './fixtures/run-2026-12-18.js';

const placeholderExercise = { id: 'unknown', name: 'Exercise', sets: [{ weightKg: null, totalWeightKg: null, baseWeightKg: 0, reps: null }] };

test('MCP get_metric_history and run analysis in get_workout_details', async (t) => {
  const dataDir = await mkdtemp(path.join(os.tmpdir(), 'quantivita-mcp-analysis-'));
  const port = await availablePort();
  const server = spawn(process.execPath, ['src/server.js'], {
    cwd: path.resolve(import.meta.dirname, '..'),
    env: {
      ...process.env,
      PORT: String(port),
      QUANTIVITA_DATA_DIR: dataDir,
      QUANTIVITA_SESSION_SECRET: 'mcp-analysis-test-secret',
      QUANTIVITA_MCP_TOKENS: 'mcp-coverage-token:mcp-analysis-account',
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
  const accountId = 'mcp-analysis-account';
  const syncToken = 'mcp-analysis-sync-token';
  const auth = { authorization: `Bearer ${syncToken}` };
  assert.equal((await postJson(`${endpoint}/api/accounts/register`, { accountId, syncToken })).status, 202);
  assert.equal((await postJson(`${endpoint}/api/users/${accountId}/ingest`, {
    profile: { weightKg: 71.4, heightCm: 183.4, birthYear: 1990, birthMonth: 6, birthDay: 1, biologicalSex: 'male' },
    daily: [
      { date: '2026-11-28', bodyMassKg: 77.2 },
      { date: '2026-12-01', vo2Max: 41.234, vo2MaxSource: 'healthkit' },
      { date: '2026-12-03', vo2Max: 41.8 },
      { date: '2026-12-08', vo2Max: 42.1 },
    ],
    workouts: [
      runFixture(),
      { id: 'strava-run', typeCode: 1, title: 'Morning Run', startTime: '2026-12-18T09:39:12Z', durationMinutes: 37.1, distanceMeters: 5010 },
      { id: 'zwift-1', typeCode: 3, title: 'Zwift', startTime: '2026-12-15T18:00:00Z', durationMinutes: 60, avgPowerWatts: 98 },
      { id: 'zwift-2', typeCode: 3, title: 'Zwift', startTime: '2026-12-15T18:00:00Z', durationMinutes: 60 },
      { id: 'watch-ride', typeCode: 3, title: 'Cycling', startTime: '2026-12-15T18:00:30Z', durationMinutes: 60, averageHeartRate: 121 },
      { id: 'set-1', typeCode: 5, title: 'Strength', startTime: '2026-12-16T17:00:00Z', durationMinutes: 0.08 },
      { id: 'strength', typeCode: 5, title: 'Strength', startTime: '2026-12-16T17:10:00Z', durationMinutes: 45 },
      { id: 'set-log', typeCode: 5, title: 'Strength', startTime: '2026-12-14T17:00:00Z', durationMinutes: 0.08,
        progressaDetails: { exerciseCount: 1, totalSets: 1, totalVolumeKg: 0, exercises: [placeholderExercise] } },
      // Empty log longer than the minimum: same placeholder set, 18 min.
      { id: 'empty-long', typeCode: 5, title: 'Strength', startTime: '2026-12-15T07:00:00Z', durationMinutes: 18,
        progressaDetails: { exerciseCount: 1, totalSets: 1, totalVolumeKg: 0, exercises: [placeholderExercise] } },
      // Bodyweight log: 0 kg volume but real reps, so not empty.
      { id: 'real-log', typeCode: 5, title: 'Strength', startTime: '2026-12-17T07:00:00Z', durationMinutes: 30,
        progressaDetails: { exerciseCount: 1, totalSets: 2, totalVolumeKg: 0,
          exercises: [{ id: 'pull-up', name: 'Pull-up', sets: [{ reps: 8, weightKg: null }, { reps: 7, weightKg: 0 }] }] } },
      { id: 'no-samples', typeCode: 5, title: 'Strength', sourceName: 'Quantivita', startTime: '2026-12-17T15:39:06Z', durationMinutes: 8.8,
        energyAvailable: false, energyKcal: null, heartRateSamples: [] },
      { id: 'bare', typeCode: null, title: 'Workout', startTime: '2026-12-16T17:10:10Z', durationMinutes: 45 },
    ],
  }, auth)).status, 202);

  const listed = await listTools(endpoint);
  const tool = listed.find((item) => item.name === 'get_metric_history');
  assert.ok(tool, 'get_metric_history is listed');
  assert.match(tool.description, /summary:latest/);

  const history = await callMcpTool(endpoint, 'get_metric_history', {
    metric: 'vo2Max', from: '2026-11-01', to: '2026-12-31', aggregate: 'week',
  });
  assert.deepEqual(history.structuredContent.points.map((p) => [p.periodStart, p.value, p.count]), [
    ['2026-11-30', 41.52, 2], ['2026-12-07', 42.1, 1],
  ]);

  const summary = JSON.parse((await callMcpTool(endpoint, 'fetch', { id: 'summary:latest' })).structuredContent.text);
  assert.equal(summary.profile.weightKg, 71.4);
  assert.equal(summary.profile.latestBodyMassKg, 77.2);
  assert.equal(summary.profile.weightMeasuredAt, '2026-11-28');
  assert.match(summary.profile.weightNote, /weightKg/);

  assert.ok(listed.some((item) => item.name === 'get_profile'), 'get_profile is listed');
  const profile = (await callMcpTool(endpoint, 'get_profile', {})).structuredContent;
  const today = new Date();
  const expectedAge = today.getUTCFullYear() - 1990 - (today.getUTCMonth() + 1 < 6 ? 1 : 0);
  assert.deepEqual(
    [profile.weightKg, profile.weightMeasuredAt, profile.weightSource, profile.heightCm, profile.birthYear, profile.age, profile.ageSource],
    [77.2, '2026-11-28', 'weight-history', 183, 1990, expectedAge, 'profile-birth-date'],
  );
  assert.equal(profile.bmi, 23.1);
  assert.ok(profile.maxHeartRate > 0);
  assert.equal(profile.maxHeartRateSource, 'observed');
  assert.equal(profile.maxHeartRateWorkoutId, RUN_ID);

  const zonesBefore = (await callMcpTool(endpoint, 'get_heart_rate_zones', {})).structuredContent;
  assert.equal(zonesBefore.maxHeartRateSource, 'observed');
  assert.equal(zonesBefore.easyCeilingBpm, 150);
  const put = await fetch(`${endpoint}/api/users/${accountId}/settings/heart-rate`, {
    method: 'PUT', headers: { ...auth, 'content-type': 'application/json' },
    body: JSON.stringify({ maxHeartRate: 190, lactateThresholdHeartRate: 170, easyCeilingBpm: 150 }),
  });
  assert.equal(put.status, 200);
  const badPut = await fetch(`${endpoint}/api/users/${accountId}/settings/heart-rate`, {
    method: 'PUT', headers: { ...auth, 'content-type': 'application/json' }, body: JSON.stringify({ maxHeartRate: 20 }),
  });
  assert.equal(badPut.status, 400);
  const zones = (await callMcpTool(endpoint, 'get_heart_rate_zones', {})).structuredContent;
  assert.equal(zones.maxHeartRateSource, 'settings');
  assert.equal(zones.basis, 'lactateThresholdHeartRate');
  const profileAfter = (await callMcpTool(endpoint, 'get_profile', {})).structuredContent;
  assert.deepEqual([profileAfter.maxHeartRate, profileAfter.maxHeartRateSource, profileAfter.maxHeartRateWorkoutId], [190, 'settings', null]);

  const details = await callMcpTool(endpoint, 'get_workout_details', { workoutId: RUN_ID });
  const derived = details.structuredContent.workout.quantivitaDerived;
  assert.deepEqual(derived.kilometerSplits.splits.map((s) => s.pace), ['7:02', '7:10', '7:55', '7:30', '7:20', null]);
  // Default answer leaves raw sample arrays out and stays small; includeStreams brings them back.
  assert.equal(details.structuredContent.workout.heartRateSamples, undefined);
  assert.deepEqual(details.structuredContent.workout.streamsOmitted.fields, ['heartRateSamples (224)', 'speedSamples (225)']);
  assert.ok(JSON.stringify(details.structuredContent).length < 20_000);
  const withStreams = (await callMcpTool(endpoint, 'get_workout_details', { workoutId: RUN_ID, includeStreams: true })).structuredContent.workout;
  assert.equal(withStreams.heartRateSamples.length, 224);
  // zoneMinutes and timeInZonesSeconds use the same zones and samples.
  for (const [key, seconds] of Object.entries(derived.timeInZonesSeconds)) {
    assert.ok(Math.abs(derived.heartRateSamples.zoneMinutes[key.slice(1)] * 60 - seconds) <= 60);
  }
  assert.equal(derived.heartRateSamples.zoneSource, 'quantivita');
  assert.equal(derived.heartRateZoneContext.zoneSource, 'get_heart_rate_zones');
  // The server's canonical workouts list themselves as their own provenance; MCP drops that.
  assert.deepEqual(details.structuredContent.workout.duplicateSources, []);
  assert.deepEqual(derived.duplicateSources, []);
  const lastSplit = derived.kilometerSplits.splits.at(-1);
  assert.deepEqual([lastSplit.partial, lastSplit.distanceMeters, lastSplit.endTime], [true, 8.5, '2026-12-18T10:16:21.000Z']);
  assert.deepEqual(derived.kilometerSplits.splits.map((s) => s.walkSeconds), [0, 60, 117, 120, 153, 0]);
  assert.ok(derived.kilometerSplits.splits.every((s) => s.avgHeartRate > 0));
  assert.equal(derived.segments.filter((s) => s.type === 'walk').length, 8);
  assert.equal(derived.segmentSummary.walkSeconds, 450);
  assert.equal(derived.segmentSummary.walkSpeedThresholdMps, 1.9);
  assert.equal(derived.timeAboveEasyCeilingSeconds, 891);
  assert.equal(Object.values(derived.timeInZonesSeconds).reduce((a, b) => a + b, 0), 2231);
  assert.equal(derived.heartRateZoneContext.zoneBasis, 'lactateThresholdHeartRate');


  const list = (await callMcpTool(endpoint, 'get_workouts', { from: '2026-12-14', to: '2026-12-18' })).structuredContent;
  assert.deepEqual(list.workouts.map((w) => w.id).filter((id) => id !== 'workout:seed-run'), [`workout:${RUN_ID}`, 'workout:no-samples', 'workout:real-log', 'workout:strength', 'workout:watch-ride', 'workout:empty-long', 'workout:set-log']);
  const setLog = list.workouts.find((w) => w.id === 'workout:set-log').metadata;
  assert.deepEqual([setLog.belowMinDuration, setLog.emptyLog, setLog.progressaSetCount], [true, true, 1]);
  assert.match(setLog.logNote, /0 kg volume and no reps or weight \(5 s\)/);
  // An empty log above the minimum duration is flagged too, without belowMinDuration.
  const emptyLong = list.workouts.find((w) => w.id === 'workout:empty-long').metadata;
  assert.deepEqual([emptyLong.belowMinDuration, emptyLong.emptyLog], [undefined, true]);
  assert.match(emptyLong.logNote, /\(18 min\)/);
  // A log with real sets gets no log flags at all.
  const realLog = list.workouts.find((w) => w.id === 'workout:real-log').metadata;
  assert.deepEqual([realLog.belowMinDuration, realLog.emptyLog, realLog.logNote], [undefined, undefined, undefined]);
  const noSamples = list.workouts.find((w) => w.id === 'workout:no-samples').metadata;
  assert.deepEqual([noSamples.energyKcal, noSamples.averageHeartRate], [null, null]);
  assert.match(noSamples.metricsNote, /Quantivita saved this workout to Apple Health without heart-rate or energy samples/);
  assert.equal(list.workouts.find((w) => w.id === 'workout:strength').metadata.belowMinDuration, undefined);
  const rideItem = list.workouts.find((w) => w.id === 'workout:watch-ride');
  assert.deepEqual(rideItem.duplicateSources.map((d) => d.id).sort(), ['workout:zwift-1', 'workout:zwift-2']);
  assert.equal(rideItem.metadata.averageHeartRate, 121);
  assert.equal(rideItem.metadata.avgPowerWatts, 98);
  assert.deepEqual(rideItem.metadata.filledFromDuplicates, ['avgPowerWatts']);
  assert.deepEqual(list.workouts.find((w) => w.id === 'workout:strength').duplicateSources.map((d) => d.id), ['workout:bare']);
  assert.deepEqual(list.filtered, { belowMinDuration: 1, shortProgressaLogsKept: 1, duplicatesCollapsed: 4, minDurationMinutes: 2, includeDuplicates: false });

  const raw = (await callMcpTool(endpoint, 'get_workouts', { from: '2026-12-14', to: '2026-12-18', includeDuplicates: true, minDurationMinutes: 0 })).structuredContent;
  assert.equal(raw.workouts.filter((w) => w.id !== 'workout:seed-run').length, 12);

  // Running and swimming fields from Apple Health: uploaded through the incremental sync
  // route, stored as sent and readable through the API and the MCP tools.
  assert.equal(derived.running.avgSpeedSource, 'distance-over-duration');
  assert.equal(derived.running.avgPowerWatts, null);
  const swim = {
    id: 'pool-swim', typeCode: 4, title: 'Swimming', startTime: '2026-12-10T07:00:00Z', durationMinutes: 20, distanceMeters: 1000,
    swimmingDistanceMeters: 1000, swimmingStrokeCount: 640, swimmingLocationType: 'pool', swimmingLapLengthMeters: 25,
    swimLaps: [
      { startTime: '2026-12-10T07:00:00Z', endTime: '2026-12-10T07:00:28Z', durationSeconds: 28, strokeStyle: 'freestyle', strokeCount: 16 },
      { startTime: '2026-12-10T07:00:28Z', endTime: '2026-12-10T07:01:00Z', durationSeconds: 32, strokeStyle: 'freestyle', strokeCount: 18 },
    ],
  };
  const powerRun = {
    id: 'power-run', typeCode: 1, title: 'Running', startTime: '2026-12-11T07:00:00Z', durationMinutes: 30, distanceMeters: 5400,
    runningSpeedMetersPerSecond: 3.04, cadenceStepsPerMinute: 168, runningPowerWatts: 244, maxRunningPowerWatts: 410,
    runningStrideLengthMeters: 1.08, runningGroundContactTimeMilliseconds: 251, runningVerticalOscillationMeters: 0.091,
    runningPowerSamples: [{ time: '2026-12-11T07:00:00Z', endTime: '2026-12-11T07:00:03Z', value: 240 }],
  };
  const upload = await fetch(`${endpoint}/api/users/${accountId}/healthkit/workouts`, {
    method: 'POST', headers: { ...auth, 'content-type': 'application/json' },
    body: JSON.stringify({ upserts: [swim, powerRun], deletedIds: [], trigger: 'test' }),
  });
  assert.equal(upload.status, 202);
  const sportList = (await callMcpTool(endpoint, 'get_workouts', { from: '2026-12-10', to: '2026-12-11' })).structuredContent.workouts;
  const swimItem = sportList.find((w) => w.id === 'workout:pool-swim').metadata.swimming;
  assert.deepEqual([swimItem.distanceMeters, swimItem.strokeCount, swimItem.lapCount, swimItem.pacePer100m, swimItem.avgSwolf], [1000, 640, 2, '2:00', 47]);
  assert.equal(swimItem.laps, undefined);
  const runItem = sportList.find((w) => w.id === 'workout:power-run').metadata.running;
  assert.deepEqual([runItem.avgSpeedKmh, runItem.cadenceStepsPerMinute, runItem.avgPowerWatts, runItem.maxPowerWatts], [10.94, 168, 244, 410]);
  assert.deepEqual([runItem.strideLengthMeters, runItem.groundContactTimeMs, runItem.verticalOscillationCm], [1.08, 251, 9.1]);
  const swimDetails = (await callMcpTool(endpoint, 'get_workout_details', { workoutId: 'pool-swim' })).structuredContent.workout;
  assert.equal(swimDetails.quantivitaDerived.swimming.laps.length, 2);
  assert.deepEqual(swimDetails.quantivitaDerived.swimming.laps[0].swolf, 44);
  assert.equal(swimDetails.swimmingStrokeCount, 640);
  assert.equal(swimDetails.swimLaps, undefined);
  const runDetails = (await callMcpTool(endpoint, 'get_workout_details', { workoutId: 'power-run' })).structuredContent.workout;
  assert.equal(runDetails.runningPowerSamples, undefined);
  assert.ok(runDetails.streamsOmitted.fields.includes('runningPowerSamples (1)'));
  const strokes = (await callMcpTool(endpoint, 'get_metric_history', { metric: 'swimmingStrokeCount', from: '2026-12-01', to: '2026-12-18' })).structuredContent;
  assert.deepEqual(strokes.points, [{ date: '2026-12-10', value: 640, source: 'healthkit-workouts' }]);
  const power = (await callMcpTool(endpoint, 'get_metric_history', { metric: 'runningPowerWatts', from: '2026-12-01', to: '2026-12-18' })).structuredContent;
  assert.deepEqual(power.points.map((p) => [p.date, p.value]), [['2026-12-11', 244]]);
});

async function listTools(endpoint, token = 'mcp-coverage-token') {
  const response = await fetch(`${endpoint}/mcp`, {
    method: 'POST',
    headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json', accept: 'application/json, text/event-stream' },
    body: JSON.stringify({ jsonrpc: '2.0', id: 1, method: 'tools/list', params: {} }),
  });
  const text = await response.text();
  const payload = text.startsWith('event:')
    ? JSON.parse(text.split('\n').find((line) => line.startsWith('data: ')).slice(6))
    : JSON.parse(text);
  return payload.result.tools;
}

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

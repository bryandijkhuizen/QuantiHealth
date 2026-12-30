import assert from 'node:assert/strict';
import { once } from 'node:events';
import http from 'node:http';
import { mkdir, mkdtemp, rm, writeFile } from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import test from 'node:test';
import { SignJWT, exportJWK, generateKeyPair } from 'jose';
import { accountIdForAppleSubject } from '../src/identity.js';
import { dashboardNutrition, dashboardDays, dashboardPlan, dashboardSources, dashboardWorkouts, withSkating, workoutDetail, nextLive, macTokenMayAccess, muscleGroupFor } from '../src/mac-dashboard.js';
import { availablePort } from './fixtures/available-port.js';

const MAC_BUNDLE = 'com.example.quantivita.mac';
// One heart rate sample every 30 seconds.
const samples = (start, bpm, minutes) => Array.from({ length: minutes * 2 }, (_, i) => ({
  time: new Date(Date.parse(start) + i * 30_000).toISOString(), bpm,
}));
const zones = { easyCeilingBpm: 150, zones: [
  { zone: 1, minBpm: null, maxBpm: 124 }, { zone: 2, minBpm: 125, maxBpm: 143 }, { zone: 3, minBpm: 144, maxBpm: 158 },
  { zone: 4, minBpm: 159, maxBpm: 172 }, { zone: 5, minBpm: 173, maxBpm: null },
] };

test('a Mac token reads its own routes and nothing else', () => {
  assert.equal(macTokenMayAccess('GET', '/mac/dashboard'), true);
  assert.equal(macTokenMayAccess('GET', '/mac/events'), true);
  assert.equal(macTokenMayAccess('POST', '/vita/sign-out'), true);
  assert.equal(macTokenMayAccess('POST', '/mac/dashboard'), false);
  assert.equal(macTokenMayAccess('GET', '/health'), false);
  assert.equal(macTokenMayAccess('GET', '/vita/profile'), false);
  assert.equal(macTokenMayAccess('PUT', '/vita/profile'), false);
  assert.equal(macTokenMayAccess('GET', '/machine'), false);
  assert.equal(macTokenMayAccess('DELETE', '/vita/apps/mac'), false);
});

test('the same ride from Apple Health and Zwift becomes one row with both sets of values', () => {
  const rows = dashboardWorkouts({ workouts: [
    { id: 'watch', typeCode: 3, title: 'Indoor Cycling', startTime: '2026-12-10T18:00:00Z', durationMinutes: 60,
      averageHeartRate: 141, sourceName: 'Apple Watch', distanceMeters: 0 },
    { id: 'zwift', typeCode: 3, title: 'Zwift ride', startTime: '2026-12-10T18:01:10Z', durationMinutes: 59,
      distanceMeters: 31200, sourceName: 'Strava',
      stravaMetrics: { avgPowerWatts: 182, normalizedPowerWatts: 196, avgCadenceRpm: 86 } },
  ] });
  assert.equal(rows.length, 1);
  const [ride] = rows;
  assert.deepEqual(ride.sourceIds, ['watch', 'zwift']);
  assert.equal(ride.sport, 'cycling');
  assert.equal(ride.heartRate, 141);
  assert.equal(ride.distanceKm, 31.2);
  assert.equal(ride.powerWatts, 182);
  assert.equal(ride.normalizedPowerWatts, 196);
  assert.equal(ride.strava, true);
});

test('what was not measured is null, and test recordings are left out', () => {
  const rows = dashboardWorkouts({ workouts: [
    { id: 'run', typeCode: 1, startTime: '2026-12-12T08:00:00Z', durationMinutes: 40, distanceMeters: 7000, averageHeartRate: 0 },
    { id: 'blip', typeCode: 1, startTime: '2026-12-12T12:00:00Z', durationMinutes: 0.5, distanceMeters: 80 },
    { id: 'no-distance', typeCode: 3, startTime: '2026-12-13T08:00:00Z', durationMinutes: 30, distanceMeters: 0, distanceAvailable: false },
  ] });
  assert.deepEqual(rows.map((row) => row.id), ['no-distance', 'run']);
  assert.equal(rows[1].heartRate, null);
  assert.equal(rows[1].zoneSeconds, null);
  assert.equal(rows[1].kmSplits, null);
  assert.equal(rows[0].distanceKm, null);
});

test('a run carries its local day, full-kilometre splits and time in zones', () => {
  const start = '2026-12-14T23:30:00Z';
  const [run] = dashboardWorkouts({ workouts: [{
    id: 'late', typeCode: 1, startTime: start, durationMinutes: 30, distanceMeters: 5400, averageHeartRate: 150,
    heartRateSamples: samples(start, 150, 30),
    kilometerSplits: [330, 320, 325, 318, 322].map((s) => ({ distanceMeters: 1000, durationSeconds: s })).concat({ distanceMeters: 400, durationSeconds: 130 }),
  }] }, { heartRate: zones });
  // 23:30 UTC is already the next day in Amsterdam.
  assert.equal(run.localDate, '2026-12-15');
  assert.equal(run.startMinute, 30);
  assert.deepEqual(run.kmSplits, [330, 320, 325, 318, 322]);
  assert.deepEqual(run.zoneSeconds, [0, 0, 1800, 0, 0]);
  assert.equal(run.runKind, 'easy');
  assert.equal(run.runKindSource, 'derived');
});

test('the kind of run comes from the plan, and is otherwise derived', () => {
  const run = (id, day, km, bpm) => {
    const startTime = `2026-12-${day}T08:00:00Z`;
    return { id, typeCode: 1, startTime, durationMinutes: km * 6, distanceMeters: km * 1000, averageHeartRate: bpm, heartRateSamples: samples(startTime, bpm, km * 6) };
  };
  const library = {
    plans: [{ id: 'p', status: 'active', days: [{ id: 'd1', kind: 'running', name: 'Race day', runTarget: { style: 'race' } }] }],
    sessions: [{ date: '2026-12-05T09:00:00Z', source: { plan: { planId: 'p', dayId: 'd1' } } }],
  };
  const rows = dashboardWorkouts({ workouts: [
    run('a', '01', 7, 140), run('b', '02', 7, 141), run('c', '03', 8, 165), run('d', '04', 16, 142), run('e', '05', 10, 170),
  ] }, { heartRate: zones, library });
  const kinds = Object.fromEntries(rows.map((row) => [row.id, [row.runKind, row.runKindSource]]));
  assert.deepEqual(kinds, {
    a: ['easy', 'derived'], b: ['easy', 'derived'], c: ['quality', 'derived'], d: ['long', 'derived'], e: ['race', 'plan'],
  });
});

test('sources name Vitaplate and Vitaskate with the moment of their last data', () => {
  const sources = dashboardSources({ workouts: [] }, {
    foodDays: [{ date: '2026-12-25', entries: [{ loggedAt: '2026-12-25T08:10:00.000Z' }, { loggedAt: '2026-12-25T12:30:00.000Z' }] }],
    nutritionDoc: { current: { updatedAt: '2026-12-20T09:00:00.000Z' } },
    skating: [{ id: 'a', start: 0, duration: 3600 }],
  });
  assert.deepEqual(sources.vitaplate, { connected: true, lastReceivedAt: '2026-12-25T12:30:00.000Z' });
  assert.deepEqual(sources.vitaskate, { connected: true, lastReceivedAt: '2001-01-01T01:00:00.000Z' });
  assert.equal(dashboardSources({}).vitaplate.connected, false);
});

test('food per day: Vitaplate wins over Apple Health, and the plan comes along', () => {
  const out = dashboardNutrition(
    { daily: [{ date: '2026-12-14', dietaryEnergyKcal: 2100, dietaryProteinG: 120 }, { date: '2026-12-15', dietaryEnergyKcal: 1900, dietaryWaterMl: 1800, dietaryFatG: 55 }, { date: '2026-12-16', steps: 4000 }] },
    { current: { plan: { restDayMaximum: 2200, trainingExtra: 300, trainingWeekdays: [1, 3], proteinGrams: 150, fatGrams: 70 } } },
    [{ date: '2026-12-15', entries: [{ kcal: 500.4, protein: 30, carbs: 50 }, { kcal: 700, protein: 40.6, carbs: 80 }] }, { date: '2026-12-17', entries: [] }],
  );
  assert.deepEqual(out.days, [
    { date: '2026-12-14', kcal: 2100, protein: 120, carbs: null, fat: null, waterMl: null, source: 'health' },
    { date: '2026-12-15', kcal: 1200, protein: 71, carbs: 130, fat: 55, waterMl: 1800, source: 'vitaplate' },
  ]);
  assert.deepEqual(out.plan, { restDayMaximum: 2200, trainingExtra: 300, trainingWeekdays: [1, 3], proteinGrams: 150, fatGrams: 70 });
  assert.equal(dashboardNutrition({}, null, []).plan, null);
});

test('a workout carries its active energy and a day its resting energy', () => {
  const [run] = dashboardWorkouts({ workouts: [{ id: 'r', source: 'healthkit', typeCode: 1, startTime: '2026-12-16T07:00:00Z', durationMinutes: 30, energyKcal: 312.4 }] });
  assert.equal(run.energyKcal, 312);
  const [day] = dashboardDays({ daily: [{ date: '2026-12-16', activeEnergyKcal: 480, basalEnergyKcal: 1810 }] });
  assert.equal(day.basalEnergyKcal, 1810);
});

test('a swim reports its own distance, pace per 100 m and SWOLF', () => {
  const [swim] = dashboardWorkouts({ workouts: [{
    id: 'swim', source: 'healthkit', typeCode: 4, startTime: '2026-12-16T07:00:00Z', durationMinutes: 30,
    swimmingDistanceMeters: 1500, swimmingLapLengthMeters: 25, swimmingLocationType: 'pool',
    swimLaps: [{ durationSeconds: 30, strokeCount: 20 }, { durationSeconds: 32, strokeCount: 22 }],
  }] });
  assert.equal(swim.sport, 'swimming');
  assert.equal(swim.distanceKm, 1.5);
  assert.deepEqual(swim.swim, { distanceMeters: 1500, pacePer100mSeconds: 120, swolf: 52, poolLengthMeters: 25, lengths: 2, strokeRate: 40.6, openWater: false });
});

test('an exercise gets one of the seven muscle groups, from Progressa or else from its name', () => {
  const groups = {
    'Lat Pull': 'Back', 'Cable Lateral Raise': 'Shoulders', 'Triceps Pushdown': 'Arms', 'Leg Press': 'Legs',
    'Reardelt Fly': 'Shoulders', 'Hanging Leg Raise': 'Core', 'Iso Lateral Wide Chest': 'Chest',
    'iso Lateral Low Row': 'Back', 'Iso Lateral Shoulder Press': 'Shoulders', 'Seated Leg Curl': 'Legs',
    'Bicep Curl': 'Arms', 'Hip Thrust': 'Glutes', 'Hip Adduction': 'Legs', 'Hip Abduction': 'Glutes',
    'Romanian Deadlift': 'Legs', 'Face Pulls': 'Shoulders', 'Pull Up-bar': 'Back', 'Overhead Tricep': 'Arms',
    Fly: 'Chest', Abdominal: 'Core', 'Oblique Drops': 'Core', Pushups: 'Chest', 'Kettlebell Overhead Press': 'Shoulders',
    'Calf Extensions': 'Legs', 'Kettlebell Pullover': 'Back', 'Farmer walk': null,
  };
  for (const [name, group] of Object.entries(groups)) assert.equal(muscleGroupFor({ name, muscleGroup: '' }), group, name);
  assert.equal(muscleGroupFor({ name: 'Machine 4', muscleGroup: 'Quadriceps' }), 'Legs');
  assert.equal(muscleGroupFor({ name: 'Leg Press', muscleGroup: 'Glutes' }), 'Glutes');
  assert.equal(muscleGroupFor({ name: 'Machine 4', muscleGroup: 'Arms' }), 'Arms');
});

test('one arm in the name does not make it an arm exercise', () => {
  const groups = {
    'One Arm Dumbell Row': 'Back', 'Single Arm Lat Pulldown': 'Back', 'Straight Arm Pulldown': 'Back',
    'Kettlebell Floor Press (één arm)': 'Chest', 'Dumbell Floor Press': 'Chest', 'Dumbell Lat Raise': 'Shoulders',
    'Kettlebell Skull Crusher': 'Arms', 'Overhead Extensions': 'Arms', 'Leg Extensions': 'Legs',
    'Rotary Torso': 'Core', 'Kettlebell Around the World': 'Core', 'Lat Pull': 'Back', 'Dips': 'Arms',
  };
  for (const [name, group] of Object.entries(groups)) assert.equal(muscleGroupFor({ name, muscleGroup: '' }), group, name);
});

test('a strength session reports working sets and an estimated one-rep max', () => {
  const [session] = dashboardWorkouts({ workouts: [{
    id: 'gym', source: 'progressa', typeCode: 5, startTime: '2026-12-16T17:00:00Z', durationMinutes: 62,
    progressaDetails: { exerciseCount: 1, totalSets: 3, totalVolumeKg: 1500, exercises: [{ id: 'x', name: 'Bench press', muscleGroup: 'Chest', sets: [
      { weightKg: 40, reps: 10, isWarmup: true }, { weightKg: 70, reps: 6 }, { weightKg: 75, reps: 3 },
    ] }] },
  }] });
  assert.equal(session.sport, 'strength');
  assert.equal(session.strength.volumeKg, 1500);
  assert.deepEqual(session.strength.exercises, [{ name: 'Bench press', muscle: 'Chest', secondary: ['Arms', 'Shoulders'], sets: 2, reps: 6, kg: 70, estimatedMax: 84 }]);
});

test('secondary muscle groups come from the exercise name and never repeat the main group', async () => {
  const { secondaryMusclesFor, setsByMuscleGroup } = await import('../src/muscle-groups.js');
  const groups = {
    'Chest Press': ['Arms', 'Shoulders'], 'Seated Cable Row': ['Arms'], 'Lat Pull': ['Arms'], 'Shoulder Press': ['Arms'],
    'Romanian Deadlift': ['Glutes', 'Back'], 'Leg Press': ['Glutes'], 'Hip Thrust': ['Legs'], 'Dips': ['Chest', 'Shoulders'],
    'Rear Delt Fly (Reverse)': ['Back'], 'Kettlebell Pullover': ['Chest'], 'Fly': [], 'Bicep Curl': [], 'Biceps Pull': [],
    'Triceps Pushdown': [], 'Straight Arm Pulldown': [], 'Leg Extensions': [], 'CINDY': [],
  };
  for (const [name, secondary] of Object.entries(groups)) assert.deepEqual(secondaryMusclesFor({ name }), secondary, name);
  const set = { reps: 8, weightKg: 40 };
  assert.deepEqual(setsByMuscleGroup([
    { name: 'Chest Press', sets: [set, set, { ...set, isWarmup: true }] }, { name: 'Bicep Curl', sets: [set, set, set] },
  ]), {
    Chest: { direct: 2, secondary: 0, weighted: 2 }, Arms: { direct: 3, secondary: 2, weighted: 4 },
    Shoulders: { direct: 0, secondary: 2, weighted: 1 },
  });
});

test('day values leave out what was not measured, and sources say when they last brought data', () => {
  const data = {
    lastHealthSyncAt: '2026-12-20T20:40:00.000Z',
    daily: [{ date: '2026-12-19', steps: 9000, hrvMs: 0 }, { date: '2026-12-20', steps: 6400, restingHeartBpm: 50, computedAt: '2026-12-20T21:40:00.000Z' }],
    workouts: [
      { id: 'w', typeCode: 1, startTime: '2026-12-20T09:00:00.000Z', durationMinutes: 30, sourceName: 'Apple Watch van Sam' },
    ],
  };
  assert.deepEqual(dashboardDays(data), [
    { date: '2026-12-19', computedAt: null, steps: 9000 },
    { date: '2026-12-20', computedAt: '2026-12-20T21:40:00.000Z', steps: 6400, restingHeartBpm: 50 },
  ]);
  const sources = dashboardSources(data, { account: { strava: {} }, enrichment: { activities: { 1: { fetchedAt: '2026-12-18T10:00:00.000Z' } } } });
  assert.equal(sources.iphone.lastReceivedAt, '2026-12-20T21:40:00.000Z');
  assert.equal(sources.watch.lastReceivedAt, '2026-12-20T09:30:00.000Z');
  assert.deepEqual(sources.strava, { connected: true, lastReceivedAt: '2026-12-18T10:00:00.000Z' });
  assert.deepEqual(sources.progressa, { connected: false, lastReceivedAt: null });
});

test('planned sessions carry their sport and target', () => {
  const library = {
    plans: [{ id: 'p', status: 'active', days: [
      { id: 'd1', kind: 'running', name: 'Easy run', runTarget: { style: 'easy', distanceKm: 8, durationMin: 46 } },
      { id: 'd2', name: 'Upper body', exercises: [{ name: 'Bench press' }] },
    ] }],
    sessions: [
      { date: '2026-12-24T08:00:00Z', source: { plan: { planId: 'p', dayId: 'd1' } } },
      { date: '2026-12-25T08:00:00Z', source: { plan: { planId: 'p', dayId: 'd2' } } },
      { date: '2026-06-01T08:00:00Z', source: { plan: { planId: 'p', dayId: 'd1' } } },
    ],
  };
  assert.deepEqual(dashboardPlan(library, { now: Date.parse('2026-12-24T12:00:00Z') }), [
    { date: '2026-12-24', sport: 'running', title: 'Easy run', seconds: 2760, km: 8 },
    { date: '2026-12-25', sport: 'strength', title: 'Upper body', seconds: null, km: null },
  ]);
});

test('the Mac signs in with Apple, reads the dashboard, hears about new data and cannot write', async (t) => {
  const { publicKey, privateKey } = await generateKeyPair('RS256');
  const jwk = { ...(await exportJWK(publicKey)), kid: 'test-key', alg: 'RS256', use: 'sig' };
  const jwks = http.createServer((_request, response) => {
    response.setHeader('content-type', 'application/json');
    response.end(JSON.stringify({ keys: [jwk] }));
  });
  jwks.listen(0, '127.0.0.1');
  await once(jwks, 'listening');
  const dataDir = await mkdtemp(path.join(os.tmpdir(), 'quantivita-mac-'));
  const port = await availablePort();
  const server = spawn(process.execPath, ['src/server.js'], {
    cwd: path.resolve(import.meta.dirname, '..'),
    env: {
      ...process.env, PORT: String(port), QUANTIVITA_PUBLIC_BASE_URL: `http://127.0.0.1:${port}`, QUANTIVITA_DATA_DIR: dataDir,
      QUANTIVITA_SESSION_SECRET: 'mac-test-secret', QUANTIVITA_STORAGE: 'json',
      APPLE_JWKS_URL: `http://127.0.0.1:${jwks.address().port}/keys`, QUANTIVITA_MAC_BUNDLE_ID: MAC_BUNDLE,
      STRAVA_CLIENT_ID: '', STRAVA_CLIENT_SECRET: '',
    },
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  let output = '';
  server.stdout.on('data', (chunk) => { output += chunk; });
  server.stderr.on('data', (chunk) => { output += chunk; });
  t.after(async () => {
    server.kill('SIGTERM');
    if (server.exitCode === null) await once(server, 'exit');
    jwks.close();
    await rm(dataDir, { recursive: true, force: true });
  });
  await waitUntilHealthy(port, server, () => output);
  const endpoint = `http://127.0.0.1:${port}`;
  const call = async (method, route, token, body) => {
    const response = await fetch(`${endpoint}${route}`, {
      method,
      headers: { 'content-type': 'application/json', ...(token ? { authorization: `Bearer ${token}` } : {}) },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    const text = await response.text();
    return { status: response.status, body: text ? JSON.parse(text) : null };
  };

  // The iPhone registers the account and uploads a run.
  const accountId = accountIdForAppleSubject('apple-subject-mac');
  const base = `/api/users/${accountId}`;
  const registered = await call('POST', '/api/accounts/register', null, { accountId, syncToken: 'phone-sync-token-0123456789' });
  assert.ok(registered.status < 300, JSON.stringify(registered.body));
  const phone = 'phone-sync-token-0123456789';
  const run = (id, startTime) => ({ id, typeCode: 1, title: 'Running', startTime, durationMinutes: 40, distanceMeters: 7100, averageHeartRate: 139, sourceName: 'Apple Watch' });
  assert.equal((await call('POST', `${base}/ingest`, phone, { workouts: [run('run-1', '2026-12-22T07:00:00Z')], daily: [{ date: '2026-12-22', steps: 4200 }] })).status, 202);

  // Apple's token for another app does not open the Mac's door.
  const identityToken = (audience) => new SignJWT({}).setProtectedHeader({ alg: 'RS256', kid: 'test-key' })
    .setIssuer('https://appleid.apple.com').setAudience(audience).setSubject('apple-subject-mac')
    .setIssuedAt().setExpirationTime('5m').sign(privateKey);
  assert.equal((await call('POST', '/api/auth/apple/app-session', null, { app: 'mac', identityToken: await identityToken('com.example.other') })).status, 401);
  const signIn = await call('POST', '/api/auth/apple/app-session', null, { app: 'mac', identityToken: await identityToken(MAC_BUNDLE) });
  assert.equal(signIn.status, 200);
  assert.equal(signIn.body.accountId, accountId);
  assert.equal(signIn.body.hasQuantivita, true);
  const mac = signIn.body.token;

  const first = await call('GET', `${base}/mac/dashboard`, mac);
  assert.equal(first.status, 200);
  assert.deepEqual(first.body.workouts.map((w) => [w.id, w.sport, w.distanceKm, w.heartRate]), [['run-1', 'running', 7.1, 139]]);
  assert.deepEqual(first.body.days.map((d) => [d.date, d.steps]), [['2026-12-22', 4200]]);
  assert.equal(first.body.sources.strava.connected, false);
  assert.ok(first.body.sources.iphone.lastReceivedAt);
  // Nothing changed: the same revision answers 304 without a body.
  assert.equal((await fetch(`${endpoint}${base}/mac/dashboard?revision=${first.body.revision}`, { headers: { authorization: `Bearer ${mac}` } })).status, 304);

  // The Mac token reads the dashboard only.
  assert.equal((await call('GET', `${base}/health`, mac)).status, 401);
  assert.equal((await call('GET', `${base}/vita/profile`, mac)).status, 401);
  assert.equal((await call('POST', `${base}/ingest`, mac, { workouts: [run('evil', '2026-12-23T07:00:00Z')] })).status, 401);
  assert.equal((await call('PUT', `${base}/training-plans`, mac, {})).status, 401);
  assert.equal((await call('DELETE', base, mac)).status, 401);
  assert.equal((await call('GET', `${base}/mac/dashboard`, 'wrong-token')).status, 401);

  // The open connection says at once that something new arrived, without saying what.
  const events = new AbortController();
  const stream = await fetch(`${endpoint}${base}/mac/events`, { headers: { authorization: `Bearer ${mac}` }, signal: events.signal });
  assert.equal(stream.status, 200);
  const reader = stream.body.getReader();
  const decoder = new TextDecoder();
  let heard = '';
  const hears = async (text) => {
    while (!heard.includes(text)) {
      const { value, done } = await reader.read();
      if (done) throw new Error(`stream ended before "${text}"`);
      heard += decoder.decode(value);
    }
  };
  await hears(': connected');
  // The same run again plus a new one: still one row each.
  assert.equal((await call('POST', `${base}/healthkit/workouts`, phone, { upserts: [run('run-1', '2026-12-22T07:00:00Z'), run('run-2', '2026-12-24T07:00:00Z')] })).status, 202);
  await hears('data: health');
  assert.ok(!heard.includes('run-2'));

  // A workout in progress: the iPhone reports it, the Mac hears of it and reads it. Only the iPhone may report.
  const report = { id: 'live-1', sport: 'running', state: 'running', startedAt: new Date().toISOString(), elapsedSeconds: 12, heartRate: 132, position: [52.1, 5.1] };
  assert.equal((await call('GET', `${base}/mac/live`, mac)).body.live, null);
  assert.equal((await call('POST', `${base}/live`, mac, report)).status, 401);
  assert.equal((await call('POST', `${base}/live`, phone, { sport: 'running' })).status, 400);
  assert.equal((await call('POST', `${base}/live`, phone, report)).status, 200);
  await hears('data: live');
  assert.ok(!heard.includes('132'));
  const live = (await call('GET', `${base}/mac/live`, mac)).body.live;
  assert.deepEqual([live.id, live.sport, live.heartRate, live.trail], ['live-1', 'running', 132, [[52.1, 5.1]]]);
  events.abort();

  const second = await call('GET', `${base}/mac/dashboard?revision=${first.body.revision}`, mac);
  assert.equal(second.status, 200);
  assert.deepEqual(second.body.workouts.map((w) => w.id), ['run-2', 'run-1']);
  assert.notEqual(second.body.revision, first.body.revision);

  // The iPhone reads only what the Vita apps add, with the same numbers as the Mac.
  const skateId = 'aaaaaaaa-0000-4000-8000-000000000001';
  await mkdir(path.join(dataDir, `${accountId}.vitaskate`), { recursive: true });
  await writeFile(path.join(dataDir, `${accountId}.vitaskate`, 'sessions.json'), JSON.stringify({ [skateId]: {} }));
  await writeFile(path.join(dataDir, `${accountId}.vitaskate`, `session-${skateId}.json`), JSON.stringify({ session: {
    id: skateId, start: (Date.parse('2026-12-19T12:40:00Z') - Date.UTC(2001, 0, 1)) / 1000, sport: 'ice', source: 'watch', lapLength: 400,
    duration: 90, movingTime: 90, distance: 800, laps: [{ duration: 41, hasPause: false, startIsUncertain: true }, { duration: 44.4, hasPause: false, startIsUncertain: false }],
  } }));
  const plan = { restDayMaximum: 2200, trainingExtra: 300, trainingWeekdays: [1, 3], proteinGrams: 150, fatGrams: 70 };
  await writeFile(path.join(dataDir, `${accountId}.nutrition.json`), JSON.stringify({
    doc: { current: { plan } }, days: { [new Date().toISOString().slice(0, 10)]: { entries: [{ kcal: 640, protein: 40, carbs: 60, fat: 20 }] } },
  }));
  const whole = (await call('GET', `${base}/mac/dashboard`, mac)).body;
  const vita = await call('GET', `${base}/mac/dashboard?only=vita`, phone);
  assert.equal(vita.status, 200);
  assert.deepEqual(Object.keys(vita.body).sort(), ['nutrition', 'revision', 'serverTime', 'timeZone', 'workouts']);
  assert.deepEqual(vita.body.workouts, whole.workouts.filter((w) => w.sport === 'skating'));
  assert.equal(vita.body.workouts[0].bestLapSeconds, 44.4);
  assert.deepEqual(vita.body.nutrition, whole.nutrition);
  assert.deepEqual(vita.body.nutrition.plan, plan);
  assert.equal(vita.body.nutrition.days.at(-1).kcal, 640);
  assert.equal((await fetch(`${endpoint}${base}/mac/dashboard?only=vita&revision=${vita.body.revision}`, { headers: { authorization: `Bearer ${phone}` } })).status, 304);

  // Signing out ends this token; the phone's token still works.
  assert.equal((await call('POST', `${base}/vita/sign-out`, mac)).status, 204);
  assert.equal((await call('GET', `${base}/mac/dashboard`, mac)).status, 401);
  assert.equal((await call('GET', `${base}/mac/dashboard`, phone)).status, 200);
});

async function waitUntilHealthy(port, server, output) {
  for (let attempt = 0; attempt < 100; attempt += 1) {
    if (server.exitCode !== null) throw new Error(`server stopped early:\n${output()}`);
    try {
      if ((await fetch(`http://127.0.0.1:${port}/healthz`)).ok) return;
    } catch { /* not listening yet */ }
    await new Promise((resolve) => setTimeout(resolve, 100));
  }
  throw new Error(`server did not start:\n${output()}`);
}

test('a Vitaskate session and its Apple Health copy are one skating row', () => {
  const appleSeconds = (iso) => (Date.parse(iso) - Date.UTC(2001, 0, 1)) / 1000;
  const health = dashboardWorkouts({ workouts: [
    { id: 'hk-skate', typeCode: 39, title: 'Skating', startTime: '2026-12-19T12:38:00Z', durationMinutes: 56, averageHeartRate: 138, sourceName: 'Apple Watch' },
    { id: 'hk-run', typeCode: 1, title: 'Run', startTime: '2026-12-18T07:00:00Z', durationMinutes: 40, distanceMeters: 7000 },
  ] });
  const rows = withSkating(health, [
    { id: 'AAAAAAAA-0000-4000-8000-000000000001', start: appleSeconds('2026-12-19T12:40:00Z'), sport: 'ice', venue: 'indoor', source: 'watch', lapLength: 400,
      duration: 3400, movingTime: 3317, distance: 22800,
      laps: [{ duration: 44.4, hasPause: false, startIsUncertain: false }, { duration: 41.0, hasPause: false, startIsUncertain: true }, { duration: 90, hasPause: true, startIsUncertain: false }, { duration: 46.2, hasPause: false, startIsUncertain: false }] },
    { id: 'AAAAAAAA-0000-4000-8000-000000000002', start: appleSeconds('2026-12-12T09:00:00Z'), sport: 'inline', venue: 'tour', source: 'iphone', lapLength: 0,
      duration: 3000, movingTime: 2800, distance: 18000, laps: [] },
    { id: 'AAAAAAAA-0000-4000-8000-000000000003', start: appleSeconds('2026-12-11T09:00:00Z'), sport: 'ice', source: 'simulation', duration: 100, movingTime: 100, distance: 400, laps: [] },
  ]);
  assert.deepEqual(rows.map((row) => row.sport), ['skating', 'running', 'skating']);
  const ice = rows[0];
  assert.deepEqual(ice.sourceIds, ['hk-skate', 'vitaskate-aaaaaaaa-0000-4000-8000-000000000001']);
  assert.equal(ice.distanceKm, 22.8);
  assert.equal(ice.seconds, 3317);
  // Heart rate comes from the Apple Health copy; the fastest lap with an unsure start does not count.
  assert.equal(ice.heartRate, 138);
  assert.equal(ice.onIce, true);
  assert.equal(ice.bestLapSeconds, 44.4);
  assert.equal(ice.lapSeconds.length, 4);
  assert.deepEqual(ice.lapCounts, [true, false, false, true]);
  const road = rows[2];
  assert.equal(road.onIce, false);
  assert.equal(road.bestLapSeconds, null);
  assert.equal(road.lapCounts, null);
  assert.equal(road.heartRate, null);
});

test('only Strava says whether a ride was indoors', () => {
  const rows = dashboardWorkouts({ workouts: [
    { id: 'zwift', typeCode: 3, title: 'Zwift', startTime: '2026-12-10T18:00:00Z', durationMinutes: 60, distanceMeters: 30000, stravaMetrics: { indoor: true } },
    { id: 'road', typeCode: 3, title: 'Ride', startTime: '2026-12-09T10:00:00Z', durationMinutes: 90, distanceMeters: 40000, stravaMetrics: { indoor: false } },
    { id: 'unknown', typeCode: 3, title: 'Ride', startTime: '2026-12-08T10:00:00Z', durationMinutes: 90, distanceMeters: 40000 },
  ] });
  assert.deepEqual(rows.map((row) => row.indoor), [true, false, null]);
});

test('the detail of a workout: heart rate and route, from Apple first and Strava otherwise', () => {
  const start = '2026-12-20T08:00:00.000Z';
  const run = { id: 'run-1', typeCode: 1, startTime: start, durationMinutes: 30, distanceMeters: 5000,
    heartRateSamples: samples(start, 140, 30), routePoints: [[52.1, 5.1, 4.5, 0], [52.2, 5.2, null, 60]] };
  const ride = { id: 'ride-1', typeCode: 3, startTime: '2026-12-21T08:00:00.000Z', durationMinutes: 60 };
  const fromStrava = { streams: { time: { data: [0, 10, 20] }, heartrate: { data: [100, 0, 120] } }, computed: { mapPolyline: [[52.3, 5.3], [52.4, 5.4]] } };

  const detail = workoutDetail([run, ride], 'run-1');
  assert.deepEqual(detail.heartRate.slice(0, 2), [[0, 140], [30, 140]]);
  assert.deepEqual(detail.route, [[52.1, 5.1, 4.5], [52.2, 5.2, null]]);
  assert.equal(detail.routeSource, 'apple');

  // Nothing from the iPhone: Strava's stream and line, without the samples that hold no heart rate.
  assert.deepEqual(workoutDetail([run, ride], 'ride-1', (id) => (id === 'ride-1' ? fromStrava : null)),
    { id: 'ride-1', heartRate: [[0, 100], [20, 120]], route: [[52.3, 5.3, null], [52.4, 5.4, null]], routeSource: 'strava' });
  assert.deepEqual(workoutDetail([run, ride], 'ride-1'), { id: 'ride-1', heartRate: [], route: [], routeSource: null });
  assert.equal(workoutDetail([run, ride], 'unknown'), null);

  // A long workout is thinned out, and keeps its first and last sample.
  const long = { ...run, id: 'long', heartRateSamples: samples(start, 150, 600) };
  const thin = workoutDetail([long], 'long').heartRate;
  assert.equal(thin.length, 600);
  assert.deepEqual([thin[0][0], thin.at(-1)[0]], [0, 1199 * 30]);
});

test('an indoor ride without Strava uses the flag Apple Health recorded', () => {
  const ride = (id, day, extra) => ({ id, typeCode: 3, startTime: `2026-12-${day}T08:00:00.000Z`, durationMinutes: 60, distanceMeters: 30000, ...extra });
  const rows = dashboardWorkouts({ workouts: [
    ride('trainer', 20, { indoorWorkout: true }), ride('road', 21, { indoorWorkout: false }), ride('unknown', 22, {}),
    // Strava's answer goes first.
    ride('zwift', 23, { indoorWorkout: false, stravaMetrics: { indoor: true } }),
  ] }, {});
  const indoor = Object.fromEntries(rows.map((row) => [row.id, row.indoor]));
  assert.deepEqual(indoor, { trainer: true, road: false, unknown: null, zwift: true });
});

test('a live report builds up the route and the heart rates, and starts over for a new workout', () => {
  const t0 = Date.parse('2026-12-25T10:00:00.000Z');
  const report = (extra) => ({ id: 'w1', sport: 'running', state: 'running', startedAt: '2026-12-25T09:50:00.000Z', ...extra });
  let state = nextLive(undefined, report({ elapsedSeconds: 600, heartRate: 141.4, distanceMeters: 1800, speedMetersPerSecond: 2.9, position: [52.1, 5.1] }), t0);
  state = nextLive(state, report({ elapsedSeconds: 605, heartRate: 143, position: [52.1, 5.1] }), t0 + 5000);
  state = nextLive(state, report({ elapsedSeconds: 610, heartRate: 999, position: [52.1001, 5.1002] }), t0 + 10_000);
  assert.deepEqual(state.trail, [[52.1, 5.1], [52.1001, 5.1002]]);
  assert.deepEqual(state.heartRates, [[t0 / 1000, 141], [t0 / 1000 + 5, 143]]);
  assert.equal(state.heartRate, null);
  assert.equal(state.receivedAt, '2026-12-25T10:00:10.000Z');
  assert.equal(state.startedAt, '2026-12-25T09:50:00.000Z');

  // Paused: the heart rate is passed on, but not added to the line.
  assert.equal(nextLive(state, report({ state: 'paused', heartRate: 120 }), t0 + 15_000).heartRates.length, 2);
  // Another workout does not inherit the first one's route.
  assert.deepEqual(nextLive(state, { ...report({ position: [52.5, 5.5] }), id: 'w2' }, t0 + 20_000).trail, [[52.5, 5.5]]);
  for (const bad of [null, {}, report({ sport: 'chess' }), report({ state: 'flying' }), { ...report({}), id: 7 }]) {
    assert.equal(nextLive(state, bad, t0), null);
  }
});

test('a fresh strength log lands on the Health workout of the same session', async () => {
  const { attachProgressaToHealthWorkouts, foldStandaloneProgressa } = await import('../src/progressa-reconcile.js');
  const health = { id: 'HK1', source: 'healthkit', typeCode: 5, startTime: '2026-12-25T16:19:32Z', durationMinutes: 12.7 };
  const log = {
    id: 'progressa:p1', externalWorkoutId: 'p1', source: 'progressa', typeCode: 5, title: 'Push',
    startTime: '2026-12-25T16:19:00Z', durationMinutes: 13,
    progressaDetails: { totalSets: 2, totalVolumeKg: 400, exercises: [{ name: 'Bench Press', sets: [{ reps: 5, weightKg: 40 }, { reps: 5, weightKg: 40 }] }] },
  };
  const workouts = foldStandaloneProgressa(attachProgressaToHealthWorkouts([health], [log]));
  const rows = dashboardWorkouts({ workouts });
  assert.equal(rows.length, 1);
  assert.equal(rows[0].strength.sets, 2);
  assert.equal(rows[0].strength.volumeKg, 400);
});

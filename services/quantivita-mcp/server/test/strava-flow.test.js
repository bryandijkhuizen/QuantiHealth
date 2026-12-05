import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { mkdtemp, rm } from 'node:fs/promises';
import net from 'node:net';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';

test('protects and constructs the Strava connect flow', async (t) => {
  const dataDir = await mkdtemp(path.join(os.tmpdir(), 'quantivita-strava-flow-'));
  const port = await availablePort();
  const stravaPort = await availablePort();
  let statusChecks = 0;
  let uploads = 0;
  let remoteActivities = [];
  let rejectNext = false;
  let loseNextResponse = false;
  let lastExternalId;
  const strava = http.createServer(async (request, response) => {
    if (request.url === '/oauth/token' && request.method === 'POST') {
      response.setHeader('content-type', 'application/json');
      response.end(JSON.stringify({ access_token: 'access', refresh_token: 'refresh', expires_at: Math.floor(Date.now() / 1000) + 3600, athlete: { id: 42 } }));
      return;
    }
    if (request.url.startsWith('/api/v3/athlete/activities?')) {
      response.setHeader('content-type', 'application/json');
      response.end(JSON.stringify(remoteActivities)); return;
    }
    if (request.url === '/api/v3/uploads' && request.method === 'POST') {
      uploads++;
      assert.equal(request.headers.authorization, 'Bearer access');
      assert.match(request.headers['content-type'], /^multipart\/form-data; boundary=/);
      let body = '';
      for await (const chunk of request) body += chunk;
      if (body.includes('WeightTraining')) {
        assert.match(body, /BARBELL_BENCH_PRESS/);
        assert.match(body, /"weight":30/);
        assert.match(body, /"heartrate":\[120\]/);
      } else assert.match(body, /TrainingCenterDatabase/);
      lastExternalId = body.match(/name="external_id"\r\n\r\n([^\r]+)/)?.[1];
      if (loseNextResponse) { loseNextResponse = false; request.socket.destroy(); return; }
      if (rejectNext) { rejectNext = false; response.statusCode = 429; response.end(JSON.stringify({message:'Rate limit exceeded'})); return; }
      assert.match(body, /name="data_type"/);
      response.setHeader('content-type', 'application/json');
      response.end(JSON.stringify({ id: 776 + uploads, status: 'Your activity is still being processed.' }));
      return;
    }
    if (request.url.startsWith('/api/v3/uploads/')) {
      statusChecks += 1;
      response.setHeader('content-type', 'application/json');
      if (statusChecks === 1) { response.statusCode = 404; response.end('{}'); }
      else response.end(JSON.stringify({ id: Number(request.url.split('/').at(-1)), activity_id: Number(request.url.split('/').at(-1)) + 111, status: 'Your activity is ready.' }));
      return;
    }
    response.statusCode = 404; response.end('{}');
  });
  strava.listen(stravaPort, '127.0.0.1');
  await once(strava, 'listening');
  const startServer = () => spawn(process.execPath, ['src/server.js'], {
    cwd: path.resolve(import.meta.dirname, '..'),
    env: {
      ...process.env,
      PORT: String(port),
      QUANTIVITA_DATA_DIR: dataDir,
      QUANTIVITA_SESSION_SECRET: 'strava-flow-test-secret',
      STRAVA_CLIENT_ID: '12345',
      STRAVA_CLIENT_SECRET: 'test-secret',
      STRAVA_REDIRECT_URI: 'quantivita://quantivita.app/strava-auth',
      STRAVA_API_BASE_URL: `http://127.0.0.1:${stravaPort}`,
    },
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  let server = startServer();
  let output = '';
  server.stdout.on('data', (chunk) => { output += chunk; });
  server.stderr.on('data', (chunk) => { output += chunk; });

  t.after(async () => {
    server.kill('SIGTERM');
    if (server.exitCode === null) await once(server, 'exit');
    await rm(dataDir, { recursive: true, force: true });
    strava.close();
    await once(strava, 'close');
  });

  await waitUntilHealthy(port, server, () => output);
  const endpoint = `http://127.0.0.1:${port}`;
  const accountId = 'strava-flow-account';
  const syncToken = 'quantivita-sync-token';
  const auth = { authorization: `Bearer ${syncToken}` };
  await postJson(`${endpoint}/api/accounts/register`, { accountId, syncToken });

  assert.equal((await fetch(`${endpoint}/api/users/${accountId}/integrations/strava?state=x`)).status, 401);
  assert.equal((await fetch(`${endpoint}/api/users/${accountId}/integrations/strava/authorize-url`, { headers: auth })).status, 400);

  const authorization = await fetch(
    `${endpoint}/api/users/${accountId}/integrations/strava/authorize-url?state=secure-state`,
    { headers: auth },
  );
  assert.equal(authorization.status, 200);
  const url = new URL((await authorization.json()).url);
  assert.equal(url.origin, `http://127.0.0.1:${stravaPort}`);
  assert.equal(url.pathname, '/oauth/authorize');
  assert.equal(url.searchParams.get('client_id'), '12345');
  assert.equal(url.searchParams.get('redirect_uri'), 'quantivita://quantivita.app/strava-auth');
  assert.equal(url.searchParams.get('scope'), 'read,activity:read_all,activity:write');
  assert.equal(url.searchParams.get('approval_prompt'), 'force');
  assert.equal(url.searchParams.get('state'), 'secure-state');

  const upload = await postJson(
    `${endpoint}/api/users/${accountId}/integrations/strava/upload`,
    { name: 'Merged workout', externalId: 'merged.tcx', tcx: '<TrainingCenterDatabase />' },
    auth,
  );
  assert.equal(upload.status, 403);

  const missingScope = await postJson(
    `${endpoint}/api/users/${accountId}/integrations/strava/exchange`,
    { code: 'oauth-code', scope: 'read' }, auth,
  );
  assert.equal(missingScope.status, 403);

  await postJson(`${endpoint}/api/users/${accountId}/integrations/strava/exchange`,
    {code:'old-scope',scope:'read,activity:write'},auth);
  const oldPermissions = await (await fetch(`${endpoint}/api/users/${accountId}/integrations/strava`,{headers:auth})).json();
  assert.equal(oldPermissions.canUpload,false);
  assert.equal(oldPermissions.needsReauthorization,true);
  assert.equal((await fetch(`${endpoint}/api/users/${accountId}/integrations/strava/queue`,{headers:auth})).status,403);

  const exchange = await postJson(
    `${endpoint}/api/users/${accountId}/integrations/strava/exchange`,
    { code: 'oauth-code', scope: 'read,activity:read_all,activity:write' }, auth,
  );
  assert.equal(exchange.status, 202);
  const connected = await fetch(`${endpoint}/api/users/${accountId}/integrations/strava`, { headers: auth });
  assert.deepEqual(await connected.json(), { connected: true, canUpload: true, needsReauthorization: false, scopes: ['activity:read_all', 'activity:write', 'read'] });

  const workout = {id:'run', title:'Run', source:'healthkit', startTime:'2026-01-01T10:00:00Z', durationMinutes:30, energyKcal:200, distanceMeters:5000, typeCode:1};
  const strength = {...workout, id:'strength', title:'Strength', startTime:'2026-01-02T10:00:00Z', typeCode:5,
    progressaDetails:{exercises:[{name:'Barbell Bench Press', sets:[{reps:10, totalWeightKg:30, baseWeightKg:10, addedWeightKg:20}]}]},
    heartRateSamples:[{time:'2026-01-02T10:00:01Z',bpm:120}]};
  const ingest = rows => postJson(`${endpoint}/api/users/${accountId}/ingest`, {workouts:rows}, auth);
  assert.equal((await ingest([workout,strength,{...workout,id:'active',startTime:'2099-01-01T10:00:00Z'}])).status, 202);
  const queueURL = `${endpoint}/api/users/${accountId}/integrations/strava/queue`;
  const uploadURL = `${endpoint}/api/users/${accountId}/integrations/strava/upload`;
  const tcx = '<TrainingCenterDatabase><Id>2026-01-01T10:00:00Z</Id></TrainingCenterDatabase>';
  const uploadRun = () => postJson(uploadURL,{workoutId:'run',tcx},auth);
  const queue = await (await fetch(queueURL,{headers:auth})).json();
  assert.equal(queue.items.length,2);
  const [accepted,repeated] = await Promise.all([uploadRun(),uploadRun()]);
  assert.equal(accepted.status,202);
  assert.equal((await accepted.json()).state,'processing');
  assert.equal((await repeated.json()).state,'processing');
  assert.equal(uploads,1, 'concurrent retries must reuse the accepted upload');
  const ready = await (await fetch(`${queueURL}/run`,{headers:auth})).json();
  assert.equal(ready.state,'ready');
  assert.equal(ready.activityId,'888');
  await uploadRun();
  assert.equal(uploads,1);
  assert.equal((await (await fetch(queueURL,{headers:auth})).json()).items.filter(i => !['ready','existing'].includes(i.state)).length,1);

  rejectNext = true;
  const rejected = await postJson(uploadURL,{workoutId:'strength',utcOffset:3600},auth);
  assert.equal((await rejected.json()).state,'failed');
  const retried = await postJson(uploadURL,{workoutId:'strength',utcOffset:3600},auth);
  assert.equal((await retried.json()).state,'processing');
  assert.equal(uploads,3, 'definitively rejected uploads can be retried');

  const blocked = {...workout,id:'blocked',startTime:'2026-01-03T10:00:00Z'};
  await ingest([blocked]);
  remoteActivities = [{id:901,start_date:blocked.startTime,elapsed_time:1800}];
  const overlap = await postJson(uploadURL,{workoutId:'blocked',tcx:tcx.replace('01-01','01-03')},auth);
  assert.equal((await overlap.json()).state,'blocked');
  assert.equal(uploads,3, 'existing Strava activities must not be replaced or duplicated');

  const uncertain = {...workout,id:'uncertain',startTime:'2026-01-04T10:00:00Z'};
  await ingest([uncertain]);
  loseNextResponse = true;
  const lost = () => postJson(uploadURL,{workoutId:'uncertain',tcx:tcx.replace('01-01','01-04')},auth);
  assert.equal((await (await lost()).json()).state,'uncertain');
  const count = uploads;
  assert.equal((await (await lost()).json()).state,'uncertain');
  assert.equal(uploads,count, 'ambiguous acceptance must never trigger a blind second POST');
  assert.ok(lastExternalId);
  remoteActivities.push({id:902,external_id:lastExternalId,start_date:uncertain.startTime,elapsed_time:1800});
  assert.equal((await (await fetch(`${queueURL}/uncertain`,{headers:auth})).json()).state,'ready');
  assert.equal(uploads,count);

  server.kill('SIGTERM');
  await once(server,'exit');
  server = startServer();
  server.stdout.on('data', chunk => { output += chunk; });
  server.stderr.on('data', chunk => { output += chunk; });
  await waitUntilHealthy(port,server,() => output);
  assert.equal((await (await uploadRun()).json()).state,'ready');
  assert.equal(uploads,count,'server restarts must retain upload reservations');


  // Reconnecting to the same athlete must not erase the durable upload ledger.
  await postJson(`${endpoint}/api/users/${accountId}/integrations/strava/exchange`,{code:'again',scope:'read,activity:read_all,activity:write'},auth);
  await uploadRun();
  assert.equal(uploads,count);
  assert.equal((await fetch(queueURL)).status,401);
  const oldClient = await postJson(uploadURL,{tcx,externalId:'random'},auth);
  assert.equal(oldClient.status,400);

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

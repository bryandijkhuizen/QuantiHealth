import assert from 'node:assert/strict';
import { once } from 'node:events';
import http from 'node:http';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import test from 'node:test';
import { SignJWT, exportJWK, generateKeyPair } from 'jose';
import { accountIdForAppleSubject } from '../src/identity.js';
import { appTokenMayAccess, mergeSharedProfile, parseAppBundles, withAppToken } from '../src/vita-apps.js';

const BUNDLE = 'com.example.vitaskate';
const PLATE = 'com.example.vitaplate';
const SESSION = '0b0e7a52-1c7f-4c0a-9d53-1f2a3b4c5d6e';

test('an app token only opens the shared profile and its own routes', () => {
  assert.equal(appTokenMayAccess('vitaskate', '/vitaskate'), true);
  assert.equal(appTokenMayAccess('vitaskate', '/vitaskate/sessions/x'), true);
  assert.equal(appTokenMayAccess('vitaskate', '/vita/profile'), true);
  assert.equal(appTokenMayAccess('vitaplate', '/vitaskate/sessions/x'), false);
  assert.equal(appTokenMayAccess('vitaskate', '/vitaskate-other'), false);
  assert.equal(appTokenMayAccess('vitaskate', '/health'), false);
  assert.equal(appTokenMayAccess('vitaskate', '/'), false);
});

test('app names that could reach other routes are not accepted', () => {
  assert.deepEqual(parseAppBundles('vitaskate=a.b, vita=x.y, health/../x=z, UPPER=q, vitaplate=c.d'), { vitaskate: 'a.b', vitaplate: 'c.d' });
});

test('only the newest five app tokens are kept', () => {
  let account = {};
  for (let i = 0; i < 7; i += 1) account = withAppToken(account, 'vitaskate', `hash${i}`);
  assert.deepEqual(account.appTokens.vitaskate.map((entry) => entry.hash), ['hash2', 'hash3', 'hash4', 'hash5', 'hash6']);
});

test('the shared profile keeps the newest plausible value per field', () => {
  const now = new Date('2026-12-20T12:00:00Z');
  const first = mergeSharedProfile({}, {
    name: { value: '  Sam  ', updatedAt: '2026-12-01T10:00:00Z' },
    weightKg: { value: 900, updatedAt: '2026-12-01T10:00:00Z' },
    heightCm: { value: '181', updatedAt: '2026-12-01T10:00:00Z' },
    sex: { value: 'female', updatedAt: '2027-06-01T00:00:00Z' },
    shoeSize: { value: 43, updatedAt: '2026-12-01T10:00:00Z' },
  }, 'vitaskate', now);
  assert.deepEqual(first, {
    name: { value: 'Sam', updatedAt: '2026-12-01T10:00:00.000Z', by: 'vitaskate' },
    heightCm: { value: 181, updatedAt: '2026-12-01T10:00:00.000Z', by: 'vitaskate' },
    // A clock running ahead is pulled back to now.
    sex: { value: 'female', updatedAt: '2026-12-20T12:00:00.000Z', by: 'vitaskate' },
  });
  const second = mergeSharedProfile(first, {
    name: { value: 'Older', updatedAt: '2026-11-01T10:00:00Z' },
    heightCm: { value: null, updatedAt: '2026-12-05T10:00:00Z' },
  }, 'vitaplate', now);
  assert.equal(second.name.value, 'Sam');
  assert.deepEqual(second.heightCm, { value: null, updatedAt: '2026-12-05T10:00:00.000Z', by: 'vitaplate' });
});

test('Vitaskate signs in with Apple, syncs, and cannot reach Quantivita data', async (t) => {
  const { publicKey, privateKey } = await generateKeyPair('RS256');
  const jwk = { ...(await exportJWK(publicKey)), kid: 'test-key', alg: 'RS256', use: 'sig' };
  const jwks = http.createServer((_request, response) => {
    response.setHeader('content-type', 'application/json');
    response.end(JSON.stringify({ keys: [jwk] }));
  });
  jwks.listen(0, '127.0.0.1');
  await once(jwks, 'listening');

  const dataDir = await mkdtemp(path.join(os.tmpdir(), 'quantivita-vitaskate-'));
  const port = await availablePort();
  const server = spawn(process.execPath, ['src/server.js'], {
    cwd: path.resolve(import.meta.dirname, '..'),
    env: {
      ...process.env,
      PORT: String(port),
      QUANTIVITA_PUBLIC_BASE_URL: `http://127.0.0.1:${port}`,
      QUANTIVITA_DATA_DIR: dataDir,
      QUANTIVITA_SESSION_SECRET: 'vitaskate-test-secret',
      QUANTIVITA_STORAGE: 'json',
      APPLE_JWKS_URL: `http://127.0.0.1:${jwks.address().port}/keys`,
      VITA_APP_BUNDLE_IDS: `vitaskate=${BUNDLE},vitaplate=${PLATE}`,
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

  const identityToken = (audience, subject = 'apple-subject-1') => new SignJWT({})
    .setProtectedHeader({ alg: 'RS256', kid: 'test-key' })
    .setIssuer('https://appleid.apple.com').setAudience(audience).setSubject(subject)
    .setIssuedAt().setExpirationTime('5m').sign(privateKey);
  const call = async (method, route, token, body) => {
    const response = await fetch(`${endpoint}${route}`, {
      method,
      headers: { 'content-type': 'application/json', ...(token ? { authorization: `Bearer ${token}` } : {}) },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    const text = await response.text();
    return { status: response.status, body: text ? JSON.parse(text) : null };
  };

  // A token for another app, or one Apple did not sign, is refused.
  assert.equal((await call('POST', '/api/auth/apple/app-session', null, { app: 'vitaskate', identityToken: await identityToken('com.example.other') })).status, 401);
  assert.equal((await call('POST', '/api/auth/apple/app-session', null, { app: 'vitaskate', identityToken: 'not-a-token' })).status, 401);
  assert.equal((await call('POST', '/api/auth/apple/app-session', null, { app: 'other', identityToken: await identityToken(BUNDLE) })).status, 400);

  // A token Apple issued long ago is refused.
  const stale = await new SignJWT({}).setProtectedHeader({ alg: 'RS256', kid: 'test-key' })
    .setIssuer('https://appleid.apple.com').setAudience(BUNDLE).setSubject('apple-subject-1')
    .setIssuedAt(Math.floor(Date.now() / 1000) - 3600).setExpirationTime('5m').sign(privateKey);
  assert.equal((await call('POST', '/api/auth/apple/app-session', null, { app: 'vitaskate', identityToken: stale })).status, 401);

  const signIn = await call('POST', '/api/auth/apple/app-session', null, { app: 'vitaskate', identityToken: await identityToken(BUNDLE) });
  assert.equal(signIn.status, 200);
  const accountId = accountIdForAppleSubject('apple-subject-1');
  assert.equal(signIn.body.accountId, accountId);
  assert.equal(signIn.body.hasQuantivita, false);
  const token = signIn.body.token;
  const base = `/api/users/${accountId}`;

  const stored = JSON.parse(await readFile(path.join(dataDir, 'accounts.json'), 'utf8'));
  assert.ok(!JSON.stringify(stored).includes(token), 'the token itself is not stored');

  // A token Apple made out to another app of ours is not accepted for this one.
  assert.equal((await call('POST', '/api/auth/apple/app-session', null, { app: 'vitaskate', identityToken: await identityToken(PLATE) })).status, 401);

  // Nothing yet, and no Quantivita data because that app was never used.
  assert.deepEqual((await call('GET', `${base}/vitaskate`, token)).body, { prefs: null, sessions: [] });
  assert.deepEqual((await call('GET', `${base}/vita/profile`, token)).body, { fields: {}, quantivita: null });
  assert.equal((await call('GET', `${base}/vitaskate`, 'wrong-token')).status, 401);
  // The app token does not open the rest of the account.
  assert.equal((await call('GET', `${base}/health`, token)).status, 401);
  assert.equal((await call('DELETE', base, token)).status, 401);

  const saved = await call('PUT', `${base}/vitaskate/prefs`, token, { sport: 'ice', homeRink: 'Rink', lapLength: 400, updatedAt: '2026-12-10T10:00:00Z' });
  assert.equal(saved.body.kept, 'client');
  const older = await call('PUT', `${base}/vitaskate/prefs`, token, { sport: 'inline', updatedAt: '2026-12-01T10:00:00Z' });
  assert.equal(older.body.kept, 'server');
  assert.equal(older.body.prefs.sport, 'ice');

  // The shared profile: Vitaskate writes the name, Vitaplate reads it and adds the weight.
  await call('PUT', `${base}/vita/profile`, token, { fields: { name: { value: 'Sam', updatedAt: '2026-12-10T10:00:00Z' } } });
  const plate = await call('POST', '/api/auth/apple/app-session', null, { app: 'vitaplate', identityToken: await identityToken(PLATE) });
  assert.equal(plate.body.accountId, accountId);
  assert.equal((await call('GET', `${base}/vita/profile`, plate.body.token)).body.fields.name.value, 'Sam');
  await call('PUT', `${base}/vita/profile`, plate.body.token, { fields: { weightKg: { value: 71, updatedAt: '2026-12-11T10:00:00Z', measuredAt: '2026-12-09T07:00:00Z' } } });
  const shared = (await call('GET', `${base}/vita/profile`, token)).body.fields;
  assert.deepEqual([shared.name.by, shared.weightKg.value, shared.weightKg.by], ['vitaskate', 71, 'vitaplate']);
  assert.equal(shared.weightKg.measuredAt, '2026-12-09T07:00:00.000Z');
  // Vitaplate cannot read or remove Vitaskate's sessions.
  assert.equal((await call('GET', `${base}/vitaskate`, plate.body.token)).status, 401);
  assert.equal((await call('DELETE', `${base}/vita/apps/vitaskate`, plate.body.token)).status, 403);

  const session = { id: SESSION, start: '2026-12-20T09:00:00Z', distance: 4000, laps: [{ duration: 41.2 }] };
  assert.equal((await call('PUT', `${base}/vitaskate/sessions/${SESSION}`, token, { revision: 'r1', session })).status, 200);
  assert.equal((await call('PUT', `${base}/vitaskate/sessions/${SESSION}`, token, { revision: 'r1', session: { ...session, id: 'x' } })).status, 400);
  assert.equal((await call('PUT', `${base}/vitaskate/sessions/..%2F..%2Faccounts`, token, { revision: 'r1', session })).status, 400);
  assert.deepEqual((await call('GET', `${base}/vitaskate/sessions/${SESSION}`, token)).body, { revision: 'r1', session });

  // A second phone signs in; the first one keeps working.
  const second = await call('POST', '/api/auth/apple/app-session', null, { app: 'vitaskate', identityToken: await identityToken(BUNDLE) });
  const state = await call('GET', `${base}/vitaskate`, second.body.token);
  assert.equal(state.body.prefs.homeRink, 'Rink');
  assert.equal(state.body.sessions.length, 1);
  assert.equal(state.body.sessions[0].revision, 'r1');
  assert.equal((await call('GET', `${base}/vitaskate`, token)).status, 200);

  // Another Apple ID sees none of it.
  const other = await call('POST', '/api/auth/apple/app-session', null, { app: 'vitaskate', identityToken: await identityToken(BUNDLE, 'apple-subject-2') });
  assert.equal((await call('GET', `${base}/vitaskate`, other.body.token)).status, 401);

  // Live updates: the second phone keeps a connection open and hears about changes at once.
  const heard = [];
  const live = new AbortController();
  const stream = await fetch(`${endpoint}${base}/vita/events`, { headers: { authorization: `Bearer ${second.body.token}` }, signal: live.signal });
  assert.equal(stream.status, 200);
  assert.match(stream.headers.get('content-type'), /text\/event-stream/);
  (async () => {
    const decoder = new TextDecoder();
    try {
      for await (const chunk of stream.body) {
        for (const line of decoder.decode(chunk).split('\n')) if (line.startsWith('data: ')) heard.push(line.slice(6));
      }
    } catch { /* closed below */ }
  })();
  t.after(() => live.abort());
  const hears = async (what) => {
    for (let i = 0; i < 100 && !heard.includes(what); i += 1) await new Promise((resolve) => setTimeout(resolve, 20));
    return heard.includes(what);
  };
  // Another account, and a request without a token, get no connection.
  assert.equal((await call('GET', `${base}/vita/events`, other.body.token)).status, 401);
  assert.equal((await call('GET', `${base}/vita/events`, null)).status, 401);
  // Sending the same profile again is not news; a changed field is.
  await call('PUT', `${base}/vita/profile`, token, { fields: { name: { value: 'Sam', updatedAt: '2026-12-10T10:00:00Z' } } });
  await call('PUT', `${base}/vitaskate/sessions/${SESSION}`, token, { revision: 'r2', session });
  assert.ok(await hears('vitaskate'));
  assert.ok(!heard.includes('profile'));
  await call('PUT', `${base}/vita/profile`, token, { fields: { heightCm: { value: 180, updatedAt: '2026-12-12T10:00:00Z' } } });
  assert.ok(await hears('profile'));

  // Quantivita registers later with its own sync token and Vitaskate then gets its body data.
  assert.equal((await call('POST', '/api/accounts/register', null, { accountId, syncToken: 'quantivita-token', appleLinked: true })).status, 202);
  assert.equal((await call('POST', `${base}/ingest`, 'quantivita-token', { profile: { heightCm: 181, birthYear: 1990 }, daily: [{ date: '2026-12-21', bodyMassKg: 72.4 }] })).status < 300, true);
  const withQuantivita = (await call('GET', `${base}/vita/profile`, token)).body.quantivita;
  assert.equal(withQuantivita.heightCm, 181);
  assert.equal(withQuantivita.weightKg, 72.4);
  assert.equal(withQuantivita.birthYear, 1990);
  // The phone hears that Quantivita has new body data; an ingest that changes nothing about it is quiet.
  assert.ok(await hears('quantivita'));
  heard.length = 0;
  await call('POST', `${base}/ingest`, 'quantivita-token', { profile: { heightCm: 181 }, daily: [{ date: '2026-12-21', steps: 4000 }] });
  await call('PUT', `${base}/vitaskate/sessions/${SESSION}`, token, { revision: 'r3', session });
  assert.ok(await hears('vitaskate'));
  assert.ok(!heard.includes('quantivita'));

  // Deleting a session leaves a marker for other phones.
  assert.equal((await call('DELETE', `${base}/vitaskate/sessions/${SESSION}`, token)).status, 204);
  assert.equal((await call('GET', `${base}/vitaskate/sessions/${SESSION}`, token)).status, 404);
  assert.equal((await call('GET', `${base}/vitaskate`, token)).body.sessions[0].deleted, true);

  // Signing out stops only that phone.
  assert.equal((await call('POST', `${base}/vita/sign-out`, second.body.token)).status, 204);
  assert.equal((await call('GET', `${base}/vitaskate`, second.body.token)).status, 401);
  assert.equal((await call('GET', `${base}/vitaskate`, token)).status, 200);

  // Deleting the Vitaskate data leaves Quantivita, Vitaplate and the shared profile in place.
  assert.equal((await call('DELETE', `${base}/vita/apps/vitaskate`, token)).status, 204);
  assert.equal((await call('GET', `${base}/vitaskate`, token)).status, 401);
  assert.equal((await call('GET', `${base}/health`, 'quantivita-token')).status, 200);
  assert.deepEqual((await call('GET', `${base}/vitaskate`, 'quantivita-token')).body.sessions, []);
  assert.equal((await call('GET', `${base}/vita/profile`, plate.body.token)).body.fields.name.value, 'Sam');

  // An account that only one Vita app used disappears completely with that app.
  const lone = await call('POST', '/api/auth/apple/app-session', null, { app: 'vitaskate', identityToken: await identityToken(BUNDLE, 'apple-subject-3') });
  const loneBase = `/api/users/${lone.body.accountId}`;
  await call('PUT', `${loneBase}/vita/profile`, lone.body.token, { fields: { name: { value: 'Alex', updatedAt: '2026-12-10T10:00:00Z' } } });
  assert.equal((await call('DELETE', `${loneBase}/vita/apps/vitaskate`, lone.body.token)).status, 204);
  const accounts = JSON.parse(await readFile(path.join(dataDir, 'accounts.json'), 'utf8'));
  assert.equal(accounts[lone.body.accountId], undefined);
  const again = await call('POST', '/api/auth/apple/app-session', null, { app: 'vitaskate', identityToken: await identityToken(BUNDLE, 'apple-subject-3') });
  assert.deepEqual((await call('GET', `${loneBase}/vita/profile`, again.body.token)).body.fields, {});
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

async function waitUntilHealthy(port, server, output) {
  for (let attempt = 0; attempt < 200; attempt += 1) {
    if (server.exitCode !== null) throw new Error(`server stopped: ${output()}`);
    try {
      const response = await fetch(`http://127.0.0.1:${port}/healthz`);
      if (response.ok) return;
    } catch { /* not up yet */ }
    await new Promise((resolve) => setTimeout(resolve, 25));
  }
  throw new Error(`server did not start: ${output()}`);
}

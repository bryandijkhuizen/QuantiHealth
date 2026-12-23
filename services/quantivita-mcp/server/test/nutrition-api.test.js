import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import { once } from 'node:events';
import { mkdtemp, readFile, rm, writeFile } from 'node:fs/promises';
import http from 'node:http';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import test from 'node:test';
import { SignJWT, exportJWK, generateKeyPair } from 'jose';
import { startFakeSupabase } from './fixtures/fake-postgrest.js';

const AUDIENCE = 'com.bryandijkh.vitaplate';
const SUBJECT = 'apple-sub-vitaplate';
const ACCOUNT = `qv_${crypto.createHash('sha256').update(SUBJECT).digest('hex').slice(0, 24)}`;
const USER = '11111111-1111-4111-8111-111111111111';
const plan = { restDayMaximum: 2400, trainingExtra: 300, trainingWeekdays: [1, 3, 5], proteinGrams: 160, fatGrams: 70 };
const oats = { id: 'a', meal: 'breakfast', name: 'Oats', amount: 80, unit: 'g', kcal: 296, protein: 10.4, carbs: 48, fat: 5.6 };

test('Vitaplate in JSON storage: sign in with Apple, report the plan, upload days, answer a proposal, disconnect', async (t) => {
  const apple = await startFakeApple(t);
  const dataDir = await mkdtemp(path.join(os.tmpdir(), 'quantivita-nutrition-'));
  t.after(() => rm(dataDir, { recursive: true, force: true }));
  const server = await startServer(t, { QUANTIVITA_DATA_DIR: dataDir, APPLE_JWKS_URL: apple.jwksUrl });
  const { token } = await vitaplateFlow(server.base, apple);

  // A proposal as the MCP tool will store it (phase B); the app sees it and answers.
  const file = path.join(dataDir, `${ACCOUNT}.nutrition.json`);
  const stored = JSON.parse(await readFile(file, 'utf8'));
  stored.doc.proposals.push({ id: 'p1', status: 'open', plan: { ...plan, restDayMaximum: 2200, carbGrams: 233 }, reason: 'Slower pace.', createdAt: '2026-12-23T10:00:00Z' });
  await writeFile(file, JSON.stringify(stored));
  const api = caller(server.base, token);
  assert.equal((await (await api('GET', '/nutrition')).json()).proposal.id, 'p1');
  const accepted = await api('POST', '/nutrition/proposals/p1/accept');
  assert.equal(accepted.status, 200);
  assert.equal((await accepted.json()).proposal, null);
  assert.equal((await api('POST', '/nutrition/proposals/p1/dismiss')).status, 409);
  assert.equal((await api('POST', '/nutrition/proposals/nope/accept')).status, 404);

  // Quantivita can still register this Apple account later: Vitaplate set no sync token.
  const registered = await postJson(`${server.base}/api/accounts/register`, { accountId: ACCOUNT, syncToken: 'qv-token', appleLinked: true });
  assert.equal(registered.status, 202);
  // The Vitaplate token opens nothing of Quantivita or of another Vita app. The account's own
  // Quantivita key opens the whole account, Vitaplate's part included.
  assert.equal((await fetch(`${server.base}/api/users/${ACCOUNT}/training-plans`, { headers: { authorization: `Bearer ${token}` } })).status, 401);
  assert.equal((await fetch(`${server.base}/api/users/${ACCOUNT}/vitaskate`, { headers: { authorization: `Bearer ${token}` } })).status, 401);
  assert.equal((await fetch(`${server.base}/api/users/${ACCOUNT}`, { method: 'DELETE', headers: { authorization: `Bearer ${token}` } })).status, 401);
  assert.equal((await caller(server.base, 'qv-token')('GET', '/nutrition')).status, 200);

  // Disconnect removes Vitaplate's data and tokens, and leaves the Quantivita account.
  assert.equal((await api('DELETE', '/vita/apps/vitaplate')).status, 204);
  assert.equal((await api('GET', '/nutrition')).status, 401);
  await assert.rejects(readFile(file, 'utf8'), { code: 'ENOENT' });
  const accounts = JSON.parse(await readFile(path.join(dataDir, 'accounts.json'), 'utf8'));
  assert.equal(accounts[ACCOUNT].appTokens.vitaplate, undefined);
  assert.ok(accounts[ACCOUNT].tokenHash);
  assert.equal((await fetch(`${server.base}/api/users/${ACCOUNT}/training-plans`, { headers: { authorization: 'Bearer qv-token' } })).status, 200);
});

test('an account that only Vitaplate used is gone after disconnect', async (t) => {
  const apple = await startFakeApple(t);
  const dataDir = await mkdtemp(path.join(os.tmpdir(), 'quantivita-nutrition-'));
  t.after(() => rm(dataDir, { recursive: true, force: true }));
  const server = await startServer(t, { QUANTIVITA_DATA_DIR: dataDir, APPLE_JWKS_URL: apple.jwksUrl });
  const session = await (await signIn(server.base, await apple.token())).json();
  assert.equal((await caller(server.base, session.token)('DELETE', '/vita/apps/vitaplate')).status, 204);
  assert.deepEqual(JSON.parse(await readFile(path.join(dataDir, 'accounts.json'), 'utf8')), {});
});

test('Vitaplate in Postgres storage: the same flow lands in the nutrition tables', async (t) => {
  const apple = await startFakeApple(t);
  const supabase = await startFakeSupabase({});
  t.after(() => supabase.close());
  const dataDir = await mkdtemp(path.join(os.tmpdir(), 'quantivita-nutrition-pg-'));
  t.after(() => rm(dataDir, { recursive: true, force: true }));
  await writeFile(path.join(dataDir, 'accounts.json'), JSON.stringify({
    [ACCOUNT]: { accountId: ACCOUNT, tokenHash: 'x', appleLinked: true, userId: USER, migratedAt: '2026-12-20T00:00:00Z' },
  }));
  const server = await startServer(t, {
    QUANTIVITA_DATA_DIR: dataDir, APPLE_JWKS_URL: apple.jwksUrl, QUANTIVITA_STORAGE: 'postgres',
    SUPABASE_URL: supabase.url, SUPABASE_SERVICE_ROLE_KEY: 'service-role', SUPABASE_ANON_KEY: 'anon',
  });
  const { token } = await vitaplateFlow(server.base, apple);

  const [doc] = supabase.table('quantivita_vitaplate_nutrition');
  assert.equal(doc.user_id, USER);
  assert.equal(doc.document.current.plan.restDayMaximum, 2400);
  const days = supabase.table('quantivita_vitaplate_food_days');
  assert.deepEqual(days.map((row) => [row.user_id, row.date, row.kcal, row.protein_g, row.entries.length]), [[USER, '2026-12-22', 296, 10.4, 1]]);
  await assert.rejects(readFile(path.join(dataDir, `${ACCOUNT}.nutrition.json`), 'utf8'), { code: 'ENOENT' });

  assert.equal((await caller(server.base, token)('DELETE', '/vita/apps/vitaplate')).status, 204);
  assert.equal(supabase.table('quantivita_vitaplate_nutrition').length, 0);
  assert.equal(supabase.table('quantivita_vitaplate_food_days').length, 0);
  const accounts = JSON.parse(await readFile(path.join(dataDir, 'accounts.json'), 'utf8'));
  assert.equal(accounts[ACCOUNT].userId, USER, 'the bound account stays');
});

test('nutrition a person logged before their account moved to Postgres is carried along', async (t) => {
  const apple = await startFakeApple(t);
  const supabase = await startFakeSupabase({});
  t.after(() => supabase.close());
  const dataDir = await mkdtemp(path.join(os.tmpdir(), 'quantivita-nutrition-import-'));
  t.after(() => rm(dataDir, { recursive: true, force: true }));
  await writeFile(path.join(dataDir, 'accounts.json'), JSON.stringify({
    [ACCOUNT]: { accountId: ACCOUNT, tokenHash: 'x', appleLinked: true, userId: USER },
  }));
  await writeFile(path.join(dataDir, `${ACCOUNT}.nutrition.json`), JSON.stringify({
    doc: { revision: 2, current: { plan: { ...plan, carbGrams: 283 }, floorKcal: 1850 }, proposals: [] },
    days: { '2026-12-20': { entries: [oats] } },
  }));
  const server = await startServer(t, {
    QUANTIVITA_DATA_DIR: dataDir, APPLE_JWKS_URL: apple.jwksUrl, QUANTIVITA_STORAGE: 'postgres',
    SUPABASE_URL: supabase.url, SUPABASE_SERVICE_ROLE_KEY: 'service-role', SUPABASE_ANON_KEY: 'anon',
  });
  const { token } = await (await signIn(server.base, await apple.token())).json();
  const api = caller(server.base, token);
  assert.equal((await (await api('GET', '/nutrition')).json()).current.floorKcal, 1850);
  const { days } = await (await api('GET', '/nutrition/days?from=2026-12-20&to=2026-12-20')).json();
  assert.deepEqual(days.map((day) => [day.date, day.entries.length]), [['2026-12-20', 1]]);
  assert.equal(supabase.table('quantivita_vitaplate_food_days')[0].kcal, 296);
});

test('an assistant reads the plan and the food log over MCP and proposes a plan the app accepts', async (t) => {
  const apple = await startFakeApple(t);
  const dataDir = await mkdtemp(path.join(os.tmpdir(), 'quantivita-nutrition-mcp-'));
  t.after(() => rm(dataDir, { recursive: true, force: true }));
  const server = await startServer(t, {
    QUANTIVITA_DATA_DIR: dataDir, APPLE_JWKS_URL: apple.jwksUrl, QUANTIVITA_MCP_TOKENS: `nutrition-mcp-token:${ACCOUNT}`,
  });
  // The person already uses Quantivita with this Apple ID; Vitaplate comes later.
  await postJson(`${server.base}/api/accounts/register`, { accountId: ACCOUNT, syncToken: 'qv-token', appleLinked: true });
  let rpcId = 0;
  const mcp = async (method, params) => {
    const response = await fetch(`${server.base}/mcp`, {
      method: 'POST',
      headers: { authorization: 'Bearer nutrition-mcp-token', 'content-type': 'application/json', accept: 'application/json, text/event-stream' },
      body: JSON.stringify({ jsonrpc: '2.0', id: ++rpcId, method, params }),
    });
    assert.equal(response.status, 200);
    const line = (await response.text()).split('\n').find((l) => l.startsWith('data: '));
    return JSON.parse(line.slice(6)).result;
  };
  const tool = async (name, args = {}) => {
    const result = await mcp('tools/call', { name, arguments: args });
    return { ...result, data: result.structuredContent ?? JSON.parse(result.content[0].text) };
  };
  const tools = (await mcp('tools/list', {})).tools;
  for (const name of ['get_nutrition_plan', 'validate_nutrition_plan', 'propose_nutrition_plan', 'get_food_log']) {
    assert.ok(tools.some((item) => item.name === name), name);
  }
  assert.equal(tools.find((item) => item.name === 'propose_nutrition_plan').annotations.readOnlyHint, false);

  // Before Vitaplate is linked there is nothing to read, and a proposal says it has to wait.
  const before = (await tool('get_nutrition_plan')).data;
  assert.deepEqual([before.connected, before.plan, before.openProposal], [false, null, null]);
  const early = (await tool('propose_nutrition_plan', plan)).data;
  assert.match(early.message, /not linked to this account yet/);

  const { token } = await (await signIn(server.base, await apple.token())).json();
  const api = caller(server.base, token);
  await api('PUT', '/nutrition/plan', { plan, floorKcal: 1850 });
  await api('PUT', '/nutrition/days', { days: [
    { date: '2026-12-21', entries: [oats, { ...oats, id: 'b', meal: 'dinner', name: 'Pasta', kcal: 704, protein: 24, carbs: 130, fat: 8 }] },
    { date: '2026-12-22', entries: [oats] },
  ] });

  const current = (await tool('get_nutrition_plan')).data;
  assert.equal(current.connected, true);
  assert.equal(current.floorKcal, 1850);
  assert.equal(current.days.trainingDay.kcal, 2700);
  assert.equal(current.openProposal.id, early.proposalId, 'the early proposal is waiting');

  const log = (await tool('get_food_log', { from: '2026-12-20', to: '2026-12-23' })).data;
  assert.deepEqual(log.days.map((day) => [day.date, day.kcal, day.maximumKcal, day.entryCount, day.entries]), [
    ['2026-12-21', 1000, 2700, 2, undefined], ['2026-12-22', 296, 2400, 1, undefined],
  ]);
  assert.deepEqual([log.daysWithLog, log.average.kcal, log.average.protein], [2, 648, 22.4]);
  const detailed = (await tool('get_food_log', { from: '2026-12-21', to: '2026-12-21', detail: 'entries' })).data;
  assert.deepEqual(detailed.days[0].entries.map((entry) => [entry.meal, entry.name]), [['breakfast', 'Oats'], ['dinner', 'Pasta']]);
  const badRange = await tool('get_food_log', { from: '2026-12-23', to: '2026-12-20' });
  assert.equal(badRange.isError, true);

  // The floor Vitaplate reported holds for an assistant; a dry run saves nothing.
  const tooLow = await tool('validate_nutrition_plan', { ...plan, restDayMaximum: 1700 });
  assert.equal(tooLow.isError, true);
  assert.match(tooLow.content[0].text, /at least 1850/);
  assert.equal((await tool('propose_nutrition_plan', { ...plan, restDayMaximum: 1700 })).isError, true);
  const preview = (await tool('validate_nutrition_plan', { ...plan, restDayMaximum: 2200 })).data;
  assert.deepEqual([preview.saved, preview.days.restDay.kcal, preview.currentPlan.restDayMaximum], [false, 2200, 2400]);
  assert.equal((await tool('get_nutrition_plan')).data.openProposal.id, early.proposalId);

  // Vitaplate keeps a connection open and hears about a new proposal at once.
  const heard = [];
  const live = new AbortController();
  t.after(() => live.abort());
  const stream = await fetch(`${server.base}/api/users/${ACCOUNT}/vita/events`, { headers: { authorization: `Bearer ${token}` }, signal: live.signal });
  assert.equal(stream.status, 200);
  (async () => {
    try { for await (const chunk of stream.body) heard.push(...new TextDecoder().decode(chunk).split('\n').filter((line) => line.startsWith('data: '))); }
    catch { /* closed above */ }
  })();
  const hears = async (count) => {
    for (let i = 0; i < 100 && heard.length < count; i += 1) await new Promise((resolve) => setTimeout(resolve, 20));
    return heard.slice(0, count);
  };

  const proposed = (await tool('propose_nutrition_plan', { ...plan, restDayMaximum: 2200, reason: 'A slower pace fits your week better.' })).data;
  assert.match(proposed.message, /waiting in Vitaplate/);
  assert.deepEqual(await hears(1), ['data: vitaplate']);
  const forApp = await (await api('GET', '/nutrition')).json();
  assert.deepEqual([forApp.proposal.id, forApp.proposal.reason, forApp.current.plan.restDayMaximum],
    [proposed.proposalId, 'A slower pace fits your week better.', 2400]);

  // The app accepts, applies the plan on the iPhone and reports it back.
  assert.equal((await api('POST', `/nutrition/proposals/${proposed.proposalId}/accept`)).status, 200);
  assert.deepEqual(await hears(2), ['data: vitaplate', 'data: vitaplate']);
  await api('PUT', '/nutrition/plan', { plan: forApp.proposal.plan, floorKcal: 1850 });
  const after = (await tool('get_nutrition_plan')).data;
  assert.equal(after.plan.restDayMaximum, 2200);
  assert.equal(after.openProposal, null);
  assert.deepEqual(after.recentProposals.map((item) => item.status), ['replaced', 'accepted']);
});

/** Sign-in, plan and days; the same in both storage modes. Leaves one day (2026-12-22) and the plan. */
async function vitaplateFlow(base, apple) {
  // Only a fresh identity token from Apple, made for Vitaplate, opens a session.
  for (const identityToken of ['', 'not-a-token', await apple.token({ audience: 'com.example.other' }),
    await apple.token({ issuedAt: Math.floor(Date.now() / 1000) - 3600 }), await apple.token({ key: 'stranger' })]) {
    const refused = await signIn(base, identityToken);
    assert.ok([400, 401].includes(refused.status), `refused, got ${refused.status}`);
  }
  const signedIn = await signIn(base, await apple.token());
  assert.equal(signedIn.status, 200);
  const { accountId, token } = await signedIn.json();
  assert.equal(accountId, ACCOUNT);
  const api = caller(base, token);
  assert.equal((await caller(base, 'wrong')('GET', '/nutrition')).status, 401);

  assert.deepEqual(await (await api('GET', '/nutrition')).json(), { revision: 0, current: null, proposal: null });
  const reported = await (await api('PUT', '/nutrition/plan', { plan, floorKcal: 1850 })).json();
  assert.equal(reported.current.plan.carbGrams, 283);
  assert.equal(reported.current.floorKcal, 1850);
  const badPlan = await api('PUT', '/nutrition/plan', { plan: { ...plan, trainingWeekdays: [9] } });
  assert.equal(badPlan.status, 400);
  assert.match((await badPlan.json()).error, /ISO weekdays/);

  const saved = await api('PUT', '/nutrition/days', { days: [
    { date: '2026-12-21', entries: [{ ...oats, id: 'z' }] },
    { date: '2026-12-22', entries: [oats, { ...oats, id: 'b', meal: 'lunch', name: 'Soup', kcal: 120 }] },
  ] });
  assert.equal(saved.status, 200);
  assert.deepEqual((await saved.json()).saved.map((day) => [day.date, day.entries, day.totals.kcal]), [['2026-12-21', 1, 296], ['2026-12-22', 2, 416]]);
  // A day replaces what was there; a day without entries is removed.
  await api('PUT', '/nutrition/days', { days: [{ date: '2026-12-21', entries: [] }, { date: '2026-12-22', entries: [oats] }] });
  const read = await (await api('GET', '/nutrition/days?from=2026-12-01&to=2026-12-31')).json();
  assert.deepEqual(read.days.map((day) => [day.date, day.entries.map((entry) => entry.name)]), [['2026-12-22', ['Oats']]]);
  assert.deepEqual((await (await api('GET', '/nutrition/days?from=2026-12-01&to=2026-12-21')).json()).days, []);
  assert.equal((await api('PUT', '/nutrition/days', { days: [{ date: 'soon', entries: [] }] })).status, 400);
  assert.equal((await api('GET', '/nutrition/days?from=2026-12-31&to=2026-12-01')).status, 400);

  // A second sign-in (another iPhone) gets its own token; the first keeps working.
  const second = await (await signIn(base, await apple.token())).json();
  assert.notEqual(second.token, token);
  assert.equal((await caller(base, second.token)('GET', '/nutrition')).status, 200);
  assert.equal((await api('GET', '/nutrition')).status, 200);
  return { token };
}

function caller(base, token) {
  return (method, suffix, body) => fetch(`${base}/api/users/${ACCOUNT}${suffix.startsWith('/vita/') ? '' : '/vitaplate'}${suffix}`, {
    method, headers: { 'content-type': 'application/json', authorization: `Bearer ${token}` }, body: body ? JSON.stringify(body) : undefined,
  });
}

/** Stands in for Apple: serves a key set and signs identity tokens with it. */
async function startFakeApple(t) {
  const known = await generateKeyPair('ES256');
  const stranger = await generateKeyPair('ES256');
  const jwk = { ...(await exportJWK(known.publicKey)), kid: 'k1', alg: 'ES256', use: 'sig' };
  const server = http.createServer((_request, response) => {
    response.writeHead(200, { 'content-type': 'application/json' });
    response.end(JSON.stringify({ keys: [jwk] }));
  });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(() => server.close());
  return {
    jwksUrl: `http://127.0.0.1:${server.address().port}/keys`,
    token: ({ audience = AUDIENCE, issuedAt = Math.floor(Date.now() / 1000), key = 'known' } = {}) => new SignJWT({})
      .setProtectedHeader({ alg: 'ES256', kid: 'k1' }).setIssuer('https://appleid.apple.com').setAudience(audience)
      .setSubject(SUBJECT).setIssuedAt(issuedAt).setExpirationTime(issuedAt + 7200)
      .sign(key === 'known' ? known.privateKey : stranger.privateKey),
  };
}

async function startServer(t, env) {
  const port = await availablePort();
  const base = { ...process.env };
  for (const key of ['SUPABASE_URL', 'NEXT_PUBLIC_SUPABASE_URL', 'SUPABASE_SERVICE_ROLE_KEY', 'SUPABASE_ANON_KEY', 'QUANTIVITA_STORAGE']) delete base[key];
  const child = spawn(process.execPath, ['src/server.js'], {
    cwd: path.resolve(import.meta.dirname, '..'),
    env: { ...base, PORT: String(port), QUANTIVITA_SESSION_SECRET: 'nutrition-test-secret', ...env },
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  let output = ''; child.stdout.on('data', (c) => { output += c; }); child.stderr.on('data', (c) => { output += c; });
  t.after(async () => { child.kill(); if (child.exitCode === null) await once(child, 'exit'); });
  const deadline = Date.now() + 5_000;
  while (Date.now() < deadline) {
    if (child.exitCode !== null) throw new Error(`Server exited early:\n${output}`);
    try { if ((await fetch(`http://127.0.0.1:${port}/healthz`)).ok) return { base: `http://127.0.0.1:${port}` }; } catch { /* still starting */ }
    await new Promise((resolve) => setTimeout(resolve, 25));
  }
  throw new Error(`Server did not become healthy:\n${output}`);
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

function signIn(base, identityToken) {
  return postJson(`${base}/api/auth/apple/app-session`, { app: 'vitaplate', identityToken });
}

function postJson(url, body) {
  return fetch(url, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body) });
}

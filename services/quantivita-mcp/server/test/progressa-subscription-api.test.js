// Progressa Pro: the routes with a test certificate chain in place of Apple's, against the in-memory
// Supabase. Which purchase counts is decided in the database and tested there
// (ProgressaNative/Database/tests/progressa_pro_subscriptions.sql).
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { mkdtemp, rm } from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { createClient } from '@supabase/supabase-js';
import express from 'express';
import { createAppleVerifier } from '../src/apple-signed-data.js';
import { createProgressaSession } from '../src/progressa-session.js';
import { registerProgressaSubscriptionRoutes } from '../src/progressa-subscription.js';
import { createAppleSigner } from './fixtures/apple-signer.js';
import { availablePort } from './fixtures/available-port.js';
import { startFakeSupabase } from './fixtures/fake-postgrest.js';

const USER = '11111111-1111-4111-8111-111111111111';
const OTHER = '22222222-2222-4222-8222-222222222222';
const USERS = { 'user-jwt': { id: USER, identities: [] }, 'other-jwt': { id: OTHER, identities: [] } };
const PRO = { isPro: true, tier: 'pro', provider: 'apple', billingPeriod: 'monthly', currentPeriodEnd: '2027-02-01T00:00:00.000Z', willRenew: null };
const STORED = { ...PRO, currentPeriodEnd: '2027-02-01T00:00:00.000123+00:00' };
const NOW = Date.now();
const DAY = 86_400_000;
const signer = createAppleSigner();
const stranger = createAppleSigner();

const transaction = (changes = {}) => ({
  transactionId: '20', originalTransactionId: '10', bundleId: 'com.bryandijkh.progressa', productId: 'progressa_pro_monthly_billing',
  type: 'Auto-Renewable Subscription', environment: 'Production', purchaseDate: NOW - DAY, expiresDate: NOW + 29 * DAY, signedDate: NOW, ...changes,
});
const facts = (changes = {}) => ({
  originalTransactionId: '10', transactionId: '20', productId: 'progressa_pro_monthly_billing', billingPeriod: 'monthly', environment: 'Production',
  purchasedAt: new Date(NOW - DAY).toISOString(), expiresAt: new Date(NOW + 29 * DAY).toISOString(), signedAt: new Date(NOW).toISOString(),
  revokedAt: null, superseded: false, ...changes,
});
async function notification(type, { tx = {}, renewal, data = {}, by = signer } = {}) {
  return by.sign({
    notificationType: type, notificationUUID: 'n', version: '2.0', signedDate: NOW,
    data: {
      appAppleId: 6757167718, bundleId: 'com.bryandijkh.progressa', environment: 'Production',
      signedTransactionInfo: await signer.sign(transaction(tx)),
      ...(renewal ? { signedRenewalInfo: await signer.sign({ originalTransactionId: '10', environment: 'Production', signedDate: NOW, autoRenewStatus: 1, ...renewal }) } : {}),
      ...data,
    },
  });
}

async function setUp(t, { apply = () => ({ result: 'applied', subscription: STORED }), read = () => STORED, verifier, ...limits } = {}) {
  const calls = [];
  const failures = [];
  const supabase = await startFakeSupabase({
    users: USERS,
    rpc: {
      progressa_subscription: (args) => { calls.push(args); return read(args); },
      progressa_apply_apple_subscription: (args) => { calls.push(args); return apply(args); },
    },
  });
  const client = createClient(supabase.url, 'service-role', { auth: { persistSession: false } });
  const app = express();
  app.use(express.json({ limit: '2mb' }));
  registerProgressaSubscriptionRoutes(app, {
    client: () => client, onFailure: (error) => failures.push(error.message), ...limits,
    verifier: verifier || createAppleVerifier({ roots: [signer.root], onlineChecks: false }),
    progressaSession: createProgressaSession({
      client: () => client, bearerToken: (request) => (request.get('authorization') || '').replace('Bearer ', ''),
      readAccounts: async () => ({}), writeAccounts: async () => {}, importAccount: async () => {}, store: () => ({}),
    }),
  });
  const server = app.listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(async () => { server.closeAllConnections(); server.close(); await supabase.close(); });
  const request = async (method, route, body, token) => {
    const response = await fetch(`http://127.0.0.1:${server.address().port}${route}`, {
      method, headers: { 'content-type': 'application/json', ...(token ? { authorization: `Bearer ${token}` } : {}) },
      ...(body ? { body: JSON.stringify(body) } : {}),
    });
    return { status: response.status, body: await response.json() };
  };
  return {
    calls, failures,
    get: (token = 'user-jwt') => request('GET', '/api/progressa/subscription', null, token),
    buy: (signedTransaction, token = 'user-jwt') => request('POST', '/api/progressa/subscription', { signedTransaction }, token),
    notify: (signedPayload) => request('POST', '/api/apple/app-store-notifications', { signedPayload }),
  };
}
const outcome = ({ status, body }) => [status, body.code];

test('a signed-in user reads their own subscription, nobody else can', async (t) => {
  const { get, buy, calls } = await setUp(t);
  assert.deepEqual(await get(), { status: 200, body: PRO });
  assert.deepEqual(calls, [{ p_user_id: USER }]);
  const signed = await signer.sign(transaction());
  for (const token of ['', 'nonsense', 'service-role']) {
    assert.deepEqual(outcome(await get(token)), [401, 'invalid_session']);
    assert.deepEqual(outcome(await buy(signed, token)), [401, 'invalid_session']);
  }
  assert.equal(calls.length, 1);
});

test('a purchase signed by Apple is recorded for the caller', async (t) => {
  const { buy, calls } = await setUp(t);
  assert.deepEqual(await buy(await signer.sign(transaction({ appAccountToken: USER.toUpperCase() }))), { status: 200, body: PRO });
  assert.deepEqual(calls.pop(), { p_user_id: USER, p_data: facts() });
  await buy(await signer.sign(transaction({ environment: 'Sandbox', productId: 'progressa_pro_annual_billing', revocationDate: NOW, isUpgraded: true })));
  assert.deepEqual(calls.pop().p_data, facts({
    environment: 'Sandbox', productId: 'progressa_pro_annual_billing', billingPeriod: 'yearly', revokedAt: new Date(NOW).toISOString(), superseded: true,
  }));
});

test('anything Apple did not sign for this app is refused', async (t) => {
  const { buy, notify, calls } = await setUp(t);
  const good = await signer.sign(transaction());
  const [header, , signature] = good.split('.');
  const forged = [header, Buffer.from(JSON.stringify(transaction({ expiresDate: NOW + 9999 * DAY }))).toString('base64url'), signature].join('.');
  const bad = [
    undefined, '', 'x', 'a.b.c', 42, 'x'.repeat(70_000), forged, await stranger.sign(transaction()),
    await signer.sign(transaction({ bundleId: 'com.example.other' })),
    // The library does not check signatures in these two environments.
    await signer.sign(transaction({ environment: 'Xcode' })), await stranger.sign(transaction({ environment: 'LocalTesting' })),
  ];
  for (const signed of bad) assert.deepEqual(outcome(await buy(signed)), [400, 'invalid_transaction']);
  for (const signed of [undefined, 'x', good, await notification('DID_RENEW', { by: stranger }),
    await notification('DID_RENEW', { data: { bundleId: 'com.example.other' } }), await notification('DID_RENEW', { data: { appAppleId: 1 } }),
    await notification('DID_RENEW', { data: { signedTransactionInfo: await stranger.sign(transaction()) } }),
    await notification('DID_RENEW', { data: { signedRenewalInfo: await stranger.sign({ originalTransactionId: '10', environment: 'Production', signedDate: NOW }) } }),
  ]) assert.deepEqual(outcome(await notify(signed)), [400, 'invalid_notification']);
  assert.deepEqual(calls, []);
});

test('only Progressa Pro subscriptions count, and only for the account that bought them', async (t) => {
  const { buy, calls } = await setUp(t);
  for (const changes of [{ productId: 'something_else' }, { productId: 'constructor' }, { type: 'Consumable' }, { expiresDate: undefined }]) {
    assert.deepEqual(outcome(await buy(await signer.sign(transaction(changes)))), [400, 'unsupported_product']);
  }
  assert.deepEqual(outcome(await buy(await signer.sign(transaction({ appAccountToken: OTHER })))), [409, 'transaction_other_user']);
  assert.deepEqual(calls, []);
});

test('what the database refuses has its own code, and its own errors stay inside', async (t) => {
  let answer;
  const { buy, get, notify, failures } = await setUp(t, { apply: () => answer(), read: () => { throw new Error('secret table'); } });
  const signed = await signer.sign(transaction());
  for (const [result, code] of [['other_user', 'transaction_other_user'], ['expired', 'transaction_expired'], ['revoked', 'transaction_revoked']]) {
    answer = () => ({ result });
    assert.deepEqual(outcome(await buy(signed)), [409, code]);
  }
  answer = () => { throw new Error('secret table'); };
  for (const response of [await buy(signed), await get(), await notify(await notification('DID_RENEW'))]) {
    assert.deepEqual(outcome(response), [500, 'subscription_failed']);
    assert.ok(!JSON.stringify(response.body).includes('secret'));
  }
  assert.ok(failures.length === 3 && !failures.join().includes('secret'));
});

test('notifications pass on what Apple says about the subscription', async (t) => {
  const { notify, calls } = await setUp(t);
  const renewal = { signedAt: new Date(NOW).toISOString(), willRenew: true, graceUntil: null };
  const sent = async (type, options) => {
    assert.deepEqual(await notify(await notification(type, options)), { status: 200, body: { received: true } });
    return calls.pop();
  };
  assert.deepEqual(await sent('DID_RENEW', { renewal: {} }), { p_user_id: null, p_data: { ...facts(), renewal } });
  assert.equal((await sent('DID_CHANGE_RENEWAL_STATUS', { renewal: { autoRenewStatus: 0 } })).p_data.renewal.willRenew, false);
  assert.equal((await sent('DID_FAIL_TO_RENEW', { renewal: { gracePeriodExpiresDate: NOW + DAY } })).p_data.renewal.graceUntil, new Date(NOW + DAY).toISOString());
  assert.equal((await sent('REFUND', { tx: { revocationDate: NOW - 5 } })).p_data.revokedAt, new Date(NOW - 5).toISOString());
  assert.equal((await sent('REVOKE')).p_data.revokedAt, new Date(NOW).toISOString());
  assert.equal((await sent('REFUND_REVERSED')).p_data.revokedAt, null);
  assert.equal((await sent('DID_RENEW', { renewal: { originalTransactionId: '99' } })).p_data.renewal, undefined);
  for (const type of ['SUBSCRIBED', 'EXPIRED', 'GRACE_PERIOD_EXPIRED', 'DID_CHANGE_RENEWAL_PREF']) assert.ok(await sent(type), type);

  for (const [type, options] of [['TEST', { data: { signedTransactionInfo: undefined } }], ['CONSUMPTION_REQUEST'], ['SOMETHING_NEW'],
    ['DID_RENEW', { tx: { productId: 'something_else' } }], ['DID_RENEW', { data: { signedTransactionInfo: undefined } }]]) {
    assert.equal(await sent(type, options), undefined, `${type} does nothing`);
  }
});

test('a notification about a subscription nobody has is answered with 200', async (t) => {
  const { notify } = await setUp(t, { apply: () => ({ result: 'unknown' }) });
  assert.deepEqual(await notify(await notification('DID_RENEW')), { status: 200, body: { received: true } });
});

test('both ways in are limited per minute, purchases per user', async (t) => {
  const { buy, notify } = await setUp(t, { purchasesPerMinute: 1, notificationsPerMinute: 1 });
  const signed = await signer.sign(transaction());
  assert.equal((await buy(signed)).status, 200);
  assert.deepEqual(outcome(await buy(signed)), [429, 'too_many_requests']);
  assert.equal((await buy(signed, 'other-jwt')).status, 200);
  assert.equal((await notify('x')).status, 400);
  assert.deepEqual(outcome(await notify('x')), [429, 'too_many_requests']);
});

test('when the certificates cannot be checked with Apple, the answer is to try again', async (t) => {
  const { buy, notify, calls } = await setUp(t, { verifier: createAppleVerifier({ roots: [signer.root] }) });
  assert.deepEqual(outcome(await buy(await signer.sign(transaction()))), [503, 'verification_unavailable']);
  assert.deepEqual(outcome(await notify(await notification('DID_RENEW'))), [503, 'verification_unavailable']);
  assert.deepEqual(calls, []);
});

test('the real server has the routes and trusts Apple only', async (t) => {
  const calls = [];
  const supabase = await startFakeSupabase({ users: USERS, rpc: {
    progressa_subscription: (args) => { calls.push(args); return PRO; },
    progressa_apply_apple_subscription: (args) => { calls.push(args); return { result: 'applied', subscription: PRO }; },
  } });
  const dataDir = await mkdtemp(path.join(os.tmpdir(), 'progressa-subscription-'));
  const port = await availablePort();
  const env = { ...process.env };
  for (const key of ['SUPABASE_URL', 'NEXT_PUBLIC_SUPABASE_URL']) delete env[key];
  const child = spawn(process.execPath, ['src/server.js'], {
    cwd: path.resolve(import.meta.dirname, '..'), stdio: ['ignore', 'pipe', 'pipe'],
    env: {
      ...env, PORT: String(port), QUANTIVITA_DATA_DIR: dataDir, QUANTIVITA_SESSION_SECRET: 'test', QUANTIVITA_STORAGE: 'postgres',
      SUPABASE_URL: supabase.url, SUPABASE_SERVICE_ROLE_KEY: 'service-role', SUPABASE_ANON_KEY: 'anon',
    },
  });
  let log = '';
  for (const stream of [child.stdout, child.stderr]) stream.on('data', (chunk) => { log += chunk; });
  t.after(async () => {
    if (child.exitCode === null) { child.kill(); await once(child, 'exit'); }
    await supabase.close();
    await rm(dataDir, { recursive: true, force: true });
  });
  const root = `http://127.0.0.1:${port}`;
  for (let n = 0; ; n += 1) {
    if (await fetch(`${root}/healthz`).then((r) => r.ok, () => false)) break;
    assert.ok(n < 100, 'server did not start');
    await new Promise((resolve) => { setTimeout(resolve, 100); });
  }
  const headers = { authorization: 'Bearer user-jwt', 'content-type': 'application/json' };
  const read = await fetch(`${root}/api/progressa/subscription`, { headers });
  assert.deepEqual([read.status, await read.json()], [200, PRO]);
  const signedTransaction = await signer.sign(transaction());
  const signedPayload = await notification('DID_RENEW');
  const buy = await fetch(`${root}/api/progressa/subscription`, { method: 'POST', headers, body: JSON.stringify({ signedTransaction }) });
  assert.deepEqual([buy.status, (await buy.json()).code], [400, 'invalid_transaction']);
  const notify = await fetch(`${root}/api/apple/app-store-notifications`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ signedPayload }) });
  assert.deepEqual([notify.status, (await notify.json()).code], [400, 'invalid_notification']);
  assert.deepEqual(calls, [{ p_user_id: USER }]);
  assert.ok(!log.includes(signedPayload.slice(0, 200)) && !log.includes(USER), 'nothing personal in the log');
  const { paths } = await (await fetch(`${root}/openapi.json`)).json();
  assert.ok(paths['/api/progressa/subscription'].get && paths['/api/progressa/subscription'].post && paths['/api/apple/app-store-notifications'].post);
});

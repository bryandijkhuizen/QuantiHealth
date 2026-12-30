import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import { once } from 'node:events';
import http2 from 'node:http2';
import test from 'node:test';
import { jwtVerify } from 'jose';
import { apnsConfig, createApnsSender } from '../src/apns.js';
import { deliverPushes, pushPayload } from '../src/progressa-push.js';

const TOKEN = 'a'.repeat(64);
const { privateKey, publicKey } = crypto.generateKeyPairSync('ec', { namedCurve: 'P-256' });
const key = privateKey.export({ type: 'pkcs8', format: 'pem' });

async function fakeApple(t, answer) {
  const requests = [];
  const server = http2.createServer();
  server.on('stream', (stream, headers) => {
    let body = '';
    stream.on('data', (chunk) => { body += chunk; });
    stream.on('end', () => {
      requests.push({ headers, body: JSON.parse(body) });
      const { status, reason } = answer(headers, requests.length);
      stream.respond({ ':status': status });
      stream.end(reason ? JSON.stringify({ reason }) : '');
    });
  });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  const origin = `http://127.0.0.1:${server.address().port}`;
  const sender = createApnsSender({ key, keyId: 'KEY1', teamId: 'TEAM1', topic: 'app', origins: { production: origin, sandbox: origin }, timeoutMs: 500 });
  t.after(() => { sender.close(); server.close(); });
  return { requests, sender };
}

const message = { token: TOKEN, environment: 'production', payload: { aps: {} }, collapseId: 'n1', expiresAt: 5000 };

test('a push is signed with the team key and addressed to the app', async (t) => {
  const { requests, sender } = await fakeApple(t, () => ({ status: 200 }));
  assert.deepEqual(await sender.send(message), { result: 'sent' });
  await sender.send(message);
  const [first, second] = requests.map(({ headers }) => headers);
  assert.equal(first[':path'], `/3/device/${TOKEN}`);
  assert.equal(first['apns-topic'], 'app');
  assert.equal(first['apns-collapse-id'], 'n1');
  assert.equal(first['apns-expiration'], '5');
  assert.equal(second.authorization, first.authorization, 'the signature is reused, as Apple asks');
  const { payload, protectedHeader } = await jwtVerify(first.authorization.slice(7), publicKey);
  assert.equal(payload.iss, 'TEAM1');
  assert.equal(protectedHeader.kid, 'KEY1');
});

test('Apple\'s answers tell a dead phone from a passing problem', async (t) => {
  const answers = [
    [{ status: 410, reason: 'Unregistered' }, 'dead'], [{ status: 400, reason: 'BadDeviceToken' }, 'dead'],
    [{ status: 429, reason: 'TooManyRequests' }, 'retry'], [{ status: 503 }, 'retry'],
    [{ status: 403, reason: 'ExpiredProviderToken' }, 'retry'], [{ status: 403, reason: 'InvalidProviderToken' }, 'refused'],
  ];
  const { sender } = await fakeApple(t, (_headers, n) => answers[n - 1][0]);
  for (const [, expected] of answers) assert.equal((await sender.send(message)).result, expected);
  assert.equal((await sender.send({ ...message, token: 'fcm:old-token' })).result, 'dead', 'a Firebase token never goes to Apple');
});

test('no connection to Apple means: try again later', async () => {
  const sender = createApnsSender({ key, keyId: 'K', teamId: 'T', topic: 'app', origins: { production: 'http://127.0.0.1:1' } });
  assert.equal((await sender.send(message)).result, 'retry');
});

test('without a key there is no push', () => {
  assert.equal(apnsConfig({}), null);
  assert.equal(apnsConfig({ PROGRESSA_APNS_KEY: 'a\\nb', PROGRESSA_APNS_KEY_ID: 'k', PROGRESSA_APNS_TEAM_ID: 't' }).key, 'a\nb');
});

test('the message says who did what, and opens the right place', () => {
  const payload = pushPayload({ notification_id: 'n', type: 'post_comment', actor_id: 'u', actor_name: 'Alex', post_id: 'p', comment_id: 'c', preview: 'Strong!', unread: 3 });
  assert.deepEqual(payload.aps, { alert: { title: 'Alex commented on your post', body: 'Strong!' }, badge: 3, sound: 'default', 'thread-id': 'p' });
  assert.deepEqual([payload.post_id, payload.comment_id, payload.actor_id], ['p', 'c', 'u']);
  assert.equal(pushPayload({ type: 'follow_request', actor_name: ' ' }).aps.alert.body, 'Someone wants to follow you');
  assert.equal(pushPayload({ type: 'moderation_report' }).aps.alert.body, 'New report to review');
  const hidden = pushPayload({ type: 'moderation_hidden', post_id: 'p', preview: 'what I wrote' });
  assert.match(hidden.aps.alert.body, /^We made a decision/);
  assert.doesNotMatch(JSON.stringify(hidden), /what I wrote/);
  assert.equal(pushPayload({ type: 'health_import' }), null);
});

test('dead phones are removed, a passing problem is tried again', async () => {
  const finished = [];
  const rows = [
    { notification_id: 'ok', type: 'post_like', devices: [{ token: 'good' }, { token: 'dead' }] },
    { notification_id: 'later', type: 'post_like', devices: [{ token: 'busy' }] },
    { notification_id: 'unknown', type: 'other', devices: [{ token: 'good' }] },
  ];
  const client = { rpc: async (name, args) => {
    if (name === 'progressa_claim_pushes') return { data: rows };
    finished.push(args); return {};
  } };
  const sender = { send: async ({ token }) => ({ result: { good: 'sent', dead: 'dead', busy: 'retry' }[token] }) };
  const result = await deliverPushes({ client, sender });
  assert.equal(result.sent, 1);
  const byId = Object.fromEntries(finished.map((args) => [args.p_notification_id, args]));
  assert.deepEqual(byId.ok, { p_notification_id: 'ok', p_done: true, p_dead_tokens: ['dead'] });
  assert.equal(byId.later.p_done, false);
  assert.equal(byId.unknown.p_done, true);
});

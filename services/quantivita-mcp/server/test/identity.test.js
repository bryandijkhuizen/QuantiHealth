import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import { once } from 'node:events';
import { mkdtemp, rm } from 'node:fs/promises';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import test from 'node:test';
import {
  accountIdForAppleSubject, isAppleDerivedAccountId, appleSubjectsOf, hasOnlyAppleIdentities,
  bindingProblem, mergeProblem, verifySupabaseUser, bindAccountWithClient,
  userIsEmptyWithClient, mergeAppleUserWithClient,
} from '../src/identity.js';

const appleUser = (id, sub) => ({ id, identities: [{ provider: 'apple', identity_data: { sub } }] });
const emailUser = (id) => ({ id, identities: [{ provider: 'email', identity_data: { sub: id } }] });

test('Apple account ids match the app and the database helper', () => {
  // Same value the SQL quantivita_apple_account_map() test checks for 'apple-sub-123'.
  assert.equal(accountIdForAppleSubject('apple-sub-123'), 'qv_4926ee64cfc5a413f3fd7983');
  assert.equal(isAppleDerivedAccountId('qv_4926ee64cfc5a413f3fd7983'), true);
  assert.equal(isAppleDerivedAccountId('qv_local_0123456789abcdef01'), false);
  assert.equal(isAppleDerivedAccountId('native-account-1'), false);
});

test('identity helpers read Apple subjects from Supabase users', () => {
  const user = { id: 'u', identities: [
    { provider: 'apple', identity_data: { sub: 's1' } },
    { provider: 'email', identity_data: { sub: 'u' } },
  ] };
  assert.deepEqual(appleSubjectsOf(user), ['s1']);
  assert.equal(hasOnlyAppleIdentities(user), false);
  assert.equal(hasOnlyAppleIdentities(appleUser('u', 's')), true);
  assert.equal(hasOnlyAppleIdentities({ id: 'u', identities: [] }), false);
});

test('binding requires a valid user, the matching Apple ID and no other owner', () => {
  const accountId = accountIdForAppleSubject('sub-a');
  assert.equal(bindingProblem({ accountId, account: {}, user: null }).code, 'invalid_supabase_token');
  assert.equal(bindingProblem({ accountId, account: {}, user: appleUser('u1', 'sub-a') }), null);
  assert.equal(bindingProblem({ accountId, account: { userId: 'u1' }, user: appleUser('u1', 'sub-a') }), null);
  assert.equal(bindingProblem({ accountId, account: { userId: 'u2' }, user: appleUser('u1', 'sub-a') }).code, 'bound_to_other_user');
  assert.equal(bindingProblem({ accountId, account: {}, user: appleUser('u1', 'sub-b') }).code, 'apple_identity_mismatch');
  assert.equal(bindingProblem({ accountId, account: {}, user: emailUser('u1') }).code, 'apple_identity_mismatch');
  // Device accounts have no Apple sub: any proven user may claim them.
  assert.equal(bindingProblem({ accountId: 'qv_local_abc', account: {}, user: emailUser('u1') }), null);
});

test('merge only moves a fresh Apple-only user into an account without Apple', () => {
  const current = appleUser('fresh', 'sub-a');
  const target = emailUser('existing');
  assert.equal(mergeProblem({ account: { userId: 'fresh' }, currentUser: current, targetUser: target }), null);
  assert.equal(mergeProblem({ account: { userId: 'fresh' }, currentUser: current, targetUser: null }).code, 'invalid_supabase_token');
  assert.equal(mergeProblem({ account: {}, currentUser: current, targetUser: target }).code, 'not_bound');
  assert.equal(mergeProblem({ account: { userId: 'fresh' }, currentUser: current, targetUser: current }).code, 'same_user');
  assert.equal(mergeProblem({ account: { userId: 'fresh' }, currentUser: { ...current, identities: [...current.identities, ...target.identities] }, targetUser: target }).code, 'not_mergeable');
  assert.equal(mergeProblem({ account: { userId: 'fresh' }, currentUser: current, targetUser: appleUser('existing', 'sub-z') }).code, 'target_has_apple');
});

function fakeClient({ user = null, userError = null, rpcData = null, rpcError = null, upsertError = null } = {}) {
  const calls = [];
  return {
    calls,
    auth: { async getUser(token) { calls.push(['getUser', token]); return { data: { user }, error: userError }; } },
    from(table) {
      return { async upsert(row, options) { calls.push(['upsert', table, row, options]); return { error: upsertError }; } };
    },
    async rpc(name, args) { calls.push(['rpc', name, args]); return { data: rpcData, error: rpcError }; },
  };
}

test('Supabase calls are shaped for the hard-link schema', async () => {
  const user = appleUser('u1', 's');
  assert.equal(await verifySupabaseUser(fakeClient({ user }), ''), null);
  assert.deepEqual(await verifySupabaseUser(fakeClient({ user }), 'jwt'), user);
  assert.equal(await verifySupabaseUser(fakeClient({ userError: { message: 'bad jwt' } }), 'jwt'), null);

  const client = fakeClient();
  await bindAccountWithClient(client, { accountId: 'qv_x', userId: 'u1', appleLinked: 1, tokenHash: 'h' });
  assert.deepEqual(client.calls[0], ['upsert', 'quantivita_accounts',
    { id: 'qv_x', user_id: 'u1', apple_linked: true, legacy_token_hash: 'h' }, { onConflict: 'id' }]);

  assert.equal(await userIsEmptyWithClient(fakeClient({ rpcData: true }), 'u1'), true);
  assert.equal(await userIsEmptyWithClient(fakeClient({ rpcData: false }), 'u1'), false);
  const mergeClient = fakeClient();
  await mergeAppleUserWithClient(mergeClient, 'fresh', 'existing');
  assert.deepEqual(mergeClient.calls[0], ['rpc', 'quantivita_merge_apple_user', { p_from: 'fresh', p_to: 'existing' }]);
  await assert.rejects(mergeAppleUserWithClient(fakeClient({ rpcError: { message: 'source user already has data' } }), 'a', 'b'));
});

test('identity routes stay off until the shared database is configured', async (t) => {
  const dataDir = await mkdtemp(path.join(os.tmpdir(), 'quantivita-identity-'));
  const port = await availablePort();
  const env = { ...process.env };
  for (const key of ['SUPABASE_URL', 'NEXT_PUBLIC_SUPABASE_URL', 'SUPABASE_SERVICE_ROLE_KEY', 'SUPABASE_ANON_KEY']) delete env[key];
  const server = spawn(process.execPath, ['src/server.js'], {
    cwd: path.resolve(import.meta.dirname, '..'),
    env: { ...env, PORT: String(port), QUANTIVITA_PUBLIC_BASE_URL: `http://127.0.0.1:${port}`,
      QUANTIVITA_DATA_DIR: dataDir, QUANTIVITA_SESSION_SECRET: 'identity-test-secret' },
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

  assert.deepEqual(await (await fetch(`${endpoint}/api/auth/shared-signin`)).json(), { enabled: false });

  const accountId = accountIdForAppleSubject('route-sub');
  const token = crypto.randomBytes(16).toString('hex');
  const registered = await fetch(`${endpoint}/api/accounts/register`, {
    method: 'POST', headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ accountId, syncToken: token, appleLinked: true }),
  });
  assert.equal(registered.status, 202);
  const auth = { authorization: `Bearer ${token}`, 'content-type': 'application/json' };

  assert.equal((await fetch(`${endpoint}/api/users/${accountId}/identity`)).status, 401);
  assert.deepEqual(await (await fetch(`${endpoint}/api/users/${accountId}/identity`, { headers: auth })).json(), { userId: null });
  const bind = await fetch(`${endpoint}/api/users/${accountId}/identity`, {
    method: 'POST', headers: auth, body: JSON.stringify({ accessToken: 'jwt' }),
  });
  assert.equal(bind.status, 503);
  assert.equal((await bind.json()).code, 'identity_disabled');
  const merge = await fetch(`${endpoint}/api/users/${accountId}/identity/merge`, {
    method: 'POST', headers: auth, body: JSON.stringify({ accessToken: 'a', targetAccessToken: 'b' }),
  });
  assert.equal(merge.status, 503);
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
  for (let attempt = 0; attempt < 50; attempt += 1) {
    if (server.exitCode !== null) throw new Error(`Server exited early:\n${output()}`);
    try {
      const response = await fetch(`http://127.0.0.1:${port}/healthz`);
      if (response.ok) return;
    } catch {}
    await new Promise((resolve) => setTimeout(resolve, 100));
  }
  throw new Error(`Server did not become healthy:\n${output()}`);
}

// "Delete account" in Progressa: the real server in postgres mode against the in-memory Supabase.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import crypto from 'node:crypto';
import { once } from 'node:events';
import { mkdtemp, readFile, readdir, rm, writeFile } from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { availablePort } from './fixtures/available-port.js';
import { startFakeSupabase } from './fixtures/fake-postgrest.js';

const USER = '11111111-1111-4111-8111-111111111111';
const OTHER = '22222222-2222-4222-8222-222222222222';
const hash = (token) => crypto.createHash('sha256').update(token).digest('hex');

async function setUp(t, { deleteUser } = {}) {
  const users = { 'user-jwt': { id: USER, identities: [] }, 'other-jwt': { id: OTHER, identities: [] } };
  const buckets = {
    avatars: [...Array.from({ length: 130 }, (_, n) => `${USER}/profile_${n}.jpg`), `${OTHER}/profile_1.jpg`],
    posts: [`${USER}/2026/a.jpg`, `${OTHER}/2026/b.jpg`],
  };
  const calls = [];
  const supabase = await startFakeSupabase({
    users, buckets,
    rpc: { progressa_delete_user: (args) => { calls.push(args); if (deleteUser) return deleteUser(args); delete users['user-jwt']; return null; } },
  });
  const dataDir = await mkdtemp(path.join(os.tmpdir(), 'progressa-account-'));
  await writeFile(path.join(dataDir, 'accounts.json'), JSON.stringify({
    qv_user: { accountId: 'qv_user', userId: USER, tokenHash: hash('user-sync') },
    qv_other: { accountId: 'qv_other', userId: OTHER, tokenHash: hash('other-sync') },
  }));
  for (const id of ['qv_user', 'qv_other']) await writeFile(path.join(dataDir, `${id}.strava-uploads.json`), '{}');
  const port = await availablePort();
  const base = { ...process.env };
  for (const key of ['SUPABASE_URL', 'NEXT_PUBLIC_SUPABASE_URL', 'SUPABASE_SERVICE_ROLE_KEY', 'SUPABASE_ANON_KEY', 'QUANTIVITA_STORAGE']) delete base[key];
  const child = spawn(process.execPath, ['src/server.js'], {
    cwd: path.resolve(import.meta.dirname, '..'), stdio: 'ignore',
    env: {
      ...base, PORT: String(port), QUANTIVITA_DATA_DIR: dataDir, QUANTIVITA_SESSION_SECRET: 'test', QUANTIVITA_STORAGE: 'postgres',
      SUPABASE_URL: supabase.url, SUPABASE_SERVICE_ROLE_KEY: 'service-role', SUPABASE_ANON_KEY: 'anon',
    },
  });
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
  const remove = async (token, suffix = '') => {
    const response = await fetch(`${root}/api/progressa/account${suffix}`, { method: 'DELETE', headers: token ? { authorization: `Bearer ${token}` } : {} });
    return { status: response.status, body: await response.json() };
  };
  const accounts = async () => Object.keys(JSON.parse(await readFile(path.join(dataDir, 'accounts.json'), 'utf8')));
  return { remove, accounts, buckets, calls, files: () => readdir(dataDir) };
}

test('deleting an account removes that user everywhere and nobody else', async (t) => {
  const { remove, accounts, buckets, calls, files } = await setUp(t);
  assert.deepEqual(await remove('user-jwt', `?userId=${OTHER}`), { status: 200, body: { deleted: true } });
  assert.deepEqual(calls, [{ p_user_id: USER }]);
  assert.deepEqual(buckets, { avatars: [`${OTHER}/profile_1.jpg`], posts: [`${OTHER}/2026/b.jpg`] });
  assert.deepEqual(await accounts(), ['qv_other']);
  const left = await files();
  assert.ok(!left.includes('qv_user.strava-uploads.json') && left.includes('qv_other.strava-uploads.json'));
  assert.equal((await remove('user-jwt')).status, 401, 'the sign-in is gone too');
});

test('only a signed-in Progressa user can delete, and only themselves', async (t) => {
  const { remove, accounts, calls } = await setUp(t);
  for (const token of [undefined, 'nonsense', 'user-sync', 'service-role']) assert.equal((await remove(token)).status, 401);
  assert.deepEqual(calls, []);
  assert.deepEqual(await accounts(), ['qv_user', 'qv_other']);
});

test('when the database refuses, the account stays and no database text is shown', async (t) => {
  const { remove, accounts } = await setUp(t, { deleteUser: () => { throw new Error('secret table name'); } });
  const { status, body } = await remove('user-jwt');
  assert.equal(status, 500);
  assert.equal(body.code, 'account_delete_failed');
  assert.ok(!JSON.stringify(body).includes('secret'));
  assert.deepEqual(await accounts(), ['qv_user', 'qv_other']);
});

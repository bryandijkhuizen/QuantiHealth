import assert from 'node:assert/strict';
import { mkdtemp, readFile, readdir, rm, writeFile } from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { createClient } from '@supabase/supabase-js';
import { startFakeSupabase } from './fixtures/fake-postgrest.js';
import { accountIdForAppleSubject } from '../src/identity.js';
import { planMigration, validateAccount, runMigration, listAccountIds } from '../scripts/migrate-to-postgres.js';

const USER_A = '11111111-1111-4111-8111-11111111111a';
const USER_B = '11111111-1111-4111-8111-11111111111b';
const PROGRESSA_ROW = '22222222-2222-4222-8222-222222222222';
const apple = (sub) => accountIdForAppleSubject(sub);

test('plan maps accounts by binding, Apple identity or legacy link and never resolves conflicts', () => {
  const accounts = {
    [apple('bound')]: { userId: USER_A, migratedAt: '2026-12-20T00:00:00Z' },
    [apple('mapped')]: {},
    [apple('mapped-with-link')]: { progressa: { userId: USER_B } },
    [apple('no-user')]: {},
    [apple('link-no-apple')]: { progressa: { userId: USER_B } },
    qv_local_aaaaaaaaaaaaaaaaaa: { progressa: { userId: USER_B } },
    qv_local_bbbbbbbbbbbbbbbbbb: {},
    [apple('bound-elsewhere')]: { userId: USER_B },
    [apple('db-elsewhere')]: {},
    [apple('no-data')]: {},
  };
  const accountIds = Object.keys(accounts).filter((id) => id !== apple('no-data')).concat('qv_orphan');
  const appleMap = [
    { quantivita_account_id: apple('mapped'), user_id: USER_A },
    { quantivita_account_id: apple('mapped-with-link'), user_id: USER_A },
    { quantivita_account_id: apple('bound-elsewhere'), user_id: USER_A },
    { quantivita_account_id: apple('db-elsewhere'), user_id: USER_A },
    { quantivita_account_id: apple('no-data'), user_id: USER_A },
  ];
  const dbAccounts = [{ id: apple('db-elsewhere'), user_id: USER_B }];
  const plan = planMigration({ accounts, accountIds, appleMap, dbAccounts });
  const by = Object.fromEntries(plan.accounts.map((entry) => [entry.accountId, entry]));

  assert.equal(by[apple('bound')].action, 'migrated');
  assert.deepEqual([by[apple('mapped')].action, by[apple('mapped')].userId, by[apple('mapped')].source], ['bind_and_import', USER_A, 'apple_identity']);
  assert.deepEqual([by[apple('mapped-with-link')].action, by[apple('mapped-with-link')].reason], ['conflict', 'legacy_link_differs_from_apple_user']);
  assert.equal(by[apple('no-user')].action, 'lazy');
  assert.equal(by[apple('link-no-apple')].action, 'merge_at_sign_in');
  assert.deepEqual([by.qv_local_aaaaaaaaaaaaaaaaaa.action, by.qv_local_aaaaaaaaaaaaaaaaaa.source], ['bind_and_import', 'legacy_link']);
  assert.equal(by.qv_local_bbbbbbbbbbbbbbbbbb.action, 'stays_json');
  assert.equal(by[apple('bound-elsewhere')].reason, 'bound_user_differs_from_apple_user');
  assert.equal(by[apple('db-elsewhere')].reason, 'database_maps_account_to_other_user');
  assert.equal(by[apple('no-data')].action, 'bind_only');
  assert.equal(by.qv_orphan.reason, 'data_without_registry_entry');
  assert.equal(plan.summary.conflict, 3);
  assert.ok(plan.usersWithSeveralAccounts[USER_A].includes(apple('bound')));
});

test('validation reports what is missing and tolerates Progressa copies whose row is gone', () => {
  const legacy = {
    data: {
      daily: [{ date: '2026-12-01' }, { date: '2026-12-02' }],
      workouts: [
        { id: 'w1', source: 'healthkit' },
        { id: `progressa:${PROGRESSA_ROW}`, source: 'progressa', externalWorkoutId: PROGRESSA_ROW },
        { id: 'progressa:33333333-3333-4333-8333-333333333333', source: 'progressa', externalWorkoutId: '33333333-3333-4333-8333-333333333333' },
      ],
      deletedWorkoutIds: [{ id: 'gone' }],
    },
    merges: [{ id: 'm1' }],
    settings: { heartRate: {} },
    plans: null,
    enrichment: { links: { w1: {} }, activities: {}, athlete: null },
  };
  const stored = {
    doc: { daily: [{ date: '2026-12-01' }], workouts: [{ id: 'w1' }, { id: `progressa:${PROGRESSA_ROW}`, source: 'progressa', externalWorkoutId: PROGRESSA_ROW }], deletedWorkoutIds: [{ id: 'gone' }] },
    merges: [{ id: 'm1' }], settings: { heartRate: {} }, plans: null,
    enrichment: { links: { w1: {} }, activities: {}, athlete: null },
  };
  const result = validateAccount({ legacy, stored, progressaRowIds: new Set([PROGRESSA_ROW]) });
  assert.equal(result.ok, false);
  assert.deepEqual(result.problems, [{ kind: 'missing_daily', count: 1, ids: ['2026-12-02'] }]);
  assert.equal(result.progressaCopiesWithoutRow, 1);
  stored.doc.daily.push({ date: '2026-12-02' });
  assert.equal(validateAccount({ legacy, stored, progressaRowIds: new Set([PROGRESSA_ROW]) }).ok, true);
});

test('apply binds, imports and validates; a second run changes nothing; files stay untouched', async (t) => {
  const supabase = await startFakeSupabase({
    rpc: {
      quantivita_apple_account_map: () => [{ quantivita_account_id: apple('alice'), user_id: USER_A }],
    },
  });
  t.after(() => supabase.close());
  supabase.table('workouts').push({ id: PROGRESSA_ROW, user_id: USER_A, title: 'Push', source: 'manual', quantivita_workout_id: null });
  const dataDir = await mkdtemp(path.join(os.tmpdir(), 'quantivita-migrate-'));
  t.after(() => rm(dataDir, { recursive: true, force: true }));

  const alice = apple('alice');
  const files = {
    'accounts.json': { [alice]: { accountId: alice, appleLinked: true, tokenHash: 'h' }, [apple('bob')]: { accountId: apple('bob') } },
    [`${alice}.json`]: {
      accountId: alice,
      profile: { heightCm: 180 },
      daily: [{ date: '2026-12-01', steps: 100 }, { date: '2026-12-02', steps: 200 }],
      workouts: [
        { id: 'HK-1', source: 'healthkit', title: 'Running', startTime: '2026-12-01T07:00:00.000Z', durationMinutes: 30, heartRateSamples: [{ time: '2026-12-01T07:00:00.000Z', bpm: 120 }] },
        { id: `progressa:${PROGRESSA_ROW}`, source: 'progressa', externalWorkoutId: PROGRESSA_ROW, startTime: '2026-12-02T07:00:00.000Z' },
      ],
    },
    [`${alice}.merges.json`]: [],
    [`${alice}.settings.json`]: { heartRate: { maxHeartRate: 190 } },
    [`${apple('bob')}.json`]: { accountId: apple('bob'), daily: [{ date: '2026-12-01' }], workouts: [] },
  };
  for (const [name, content] of Object.entries(files)) await writeFile(path.join(dataDir, name), JSON.stringify(content));
  const before = await snapshot(dataDir);
  const client = createClient(supabase.url, 'service-role', { auth: { persistSession: false } });

  const plan = await runMigration({ dataDir, client });
  assert.equal(plan.mode, 'plan');
  assert.deepEqual(plan.summary, { total: 2, bind_and_import: 1, lazy: 1 });
  assert.equal(supabase.table('quantivita_accounts').length, 0, 'plan writes nothing');
  assert.deepEqual(await snapshot(dataDir), before);

  const applied = await runMigration({ dataDir, client, mode: 'apply' });
  assert.deepEqual(applied.result, { applied: 1, validated: 1, validationFailures: [], errors: [] });
  const entry = applied.accounts.find((row) => row.accountId === alice);
  assert.equal(entry.validation.ok, true, JSON.stringify(entry.validation));
  assert.deepEqual(entry.validation.counts.progressaCopies, { json: 1, postgres: 1 });
  const registry = JSON.parse(await readFile(path.join(dataDir, 'accounts.json'), 'utf8'));
  assert.equal(registry[alice].userId, USER_A);
  assert.ok(registry[alice].migratedAt);
  assert.equal(registry[alice].tokenHash, 'h', 'other fields kept');
  assert.equal(registry[apple('bob')].userId, undefined, 'unmapped account left for its next sign-in');
  const accountRow = supabase.table('quantivita_accounts').find((row) => row.id === alice);
  assert.equal(accountRow.user_id, USER_A);
  assert.ok(accountRow.migrated_at);
  assert.equal(supabase.table('health_daily_entries').length, 2);
  assert.equal(supabase.table('workouts').filter((row) => row.id === PROGRESSA_ROW).length, 1);
  const { 'accounts.json': _ignored, ...dataFiles } = await snapshot(dataDir);
  const { 'accounts.json': _ignoredBefore, ...dataFilesBefore } = before;
  assert.deepEqual(dataFiles, dataFilesBefore, 'legacy data files untouched');

  const writeCount = () => supabase.requests.filter((request) => request.method !== 'GET' && !request.path.includes('/rpc/')).length;
  const writesBefore = writeCount();
  const again = await runMigration({ dataDir, client, mode: 'apply' });
  assert.equal(again.accounts.find((row) => row.accountId === alice).action, 'migrated');
  assert.equal(again.result.applied, 0);
  assert.equal(again.result.validated, 1);
  assert.equal(writeCount(), writesBefore, 'second run writes nothing');

  // Data lost in Postgres shows up in validation.
  supabase.tables.set('health_daily_entries', supabase.table('health_daily_entries').slice(1));
  const validated = await runMigration({ dataDir, client, mode: 'validate' });
  assert.deepEqual(validated.result.validationFailures, [alice]);
  assert.equal(validated.accounts.find((row) => row.accountId === alice).validation.problems[0].kind, 'missing_daily');
});

test('account files are recognised by name only', async (t) => {
  const dataDir = await mkdtemp(path.join(os.tmpdir(), 'quantivita-migrate-ids-'));
  t.after(() => rm(dataDir, { recursive: true, force: true }));
  for (const name of ['accounts.json', 'qv_a.json', 'qv_a.merges.json', 'qv_a.strava-enrichment.json', 'qv_b.plans.json', 'notes.txt']) {
    await writeFile(path.join(dataDir, name), '{}');
  }
  assert.deepEqual(await listAccountIds(dataDir), ['qv_a']);
});

async function snapshot(dir) {
  const out = {};
  for (const name of (await readdir(dir)).sort()) out[name] = await readFile(path.join(dir, name), 'utf8');
  return out;
}

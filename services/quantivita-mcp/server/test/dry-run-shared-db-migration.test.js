import assert from 'node:assert/strict';
import { mkdtemp, rm, writeFile } from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { buildMigrationPlan } from '../scripts/dry-run-shared-db-migration.js';

test('dry-run plan: links, skips, flags and migrates by the documented rules', async (t) => {
  const dataDir = await mkdtemp(path.join(os.tmpdir(), 'quantivita-dryrun-'));
  t.after(() => rm(dataDir, { recursive: true, force: true }));

  await writeFile(
    path.join(dataDir, 'accounts.json'),
    JSON.stringify({
      linked_account: { progressa: { userId: 'progressa-uuid-1' } },
      unlinked_account: {},
    }),
  );

  await writeFile(
    path.join(dataDir, 'linked_account.json'),
    JSON.stringify({
      workouts: [
        { id: 'progressa:p1', source: 'progressa', title: 'Already native' },
        { id: 'merge-candidate', title: 'Ambiguous', duplicateSources: [{ id: 'a' }, { id: 'b' }] },
        { id: 'health-1', title: 'Morning run', startTime: '2026-12-01T08:00:00Z', durationMinutes: 30, energyKcal: 300 },
        { id: 'dup', title: 'Dup A' },
        { id: 'dup', title: 'Dup B (should be flagged as duplicate, not double-counted)' },
      ],
      daily: [{ date: '2026-12-01', steps: 5000 }],
    }),
  );

  await writeFile(
    path.join(dataDir, 'unlinked_account.json'),
    JSON.stringify({
      workouts: [{ id: 'health-2', title: 'Unlinked workout' }],
      daily: [{ date: '2026-12-01', steps: 1000 }],
    }),
  );

  const plan = await buildMigrationPlan({ dataDir });

  assert.equal(plan.dryRun, true);
  assert.equal(plan.summary.accountsTotal, 2);
  assert.equal(plan.summary.accountsLinked, 1);
  assert.equal(plan.summary.accountsUnlinked, 1);
  // 'dup's first occurrence is a normal, valid workout and migrates; only its second
  // occurrence (same id, same account) is rejected as a data-quality duplicate.
  assert.equal(plan.summary.workoutsToMigrate, 2);
  assert.equal(plan.summary.workoutsSkippedNativeProgressa, 1);
  assert.equal(plan.summary.workoutsFlaggedForMergeLab, 1);
  assert.equal(plan.summary.duplicateWorkoutIdsFound, 1);
  assert.equal(plan.summary.dailyRowsToMigrate, 1);

  const linked = plan.accounts.find((a) => a.accountId === 'linked_account');
  assert.equal(linked.workouts.toMigrateCount, 2);
  assert.deepEqual(
    linked.workouts.toMigrate.map((w) => w.quantivitaWorkoutId).sort(),
    ['dup', 'health-1'],
  );
  assert.deepEqual(linked.workouts.duplicateWorkoutIds, ['dup']);
  assert.equal(linked.daily.toMigrateCount, 1);

  const unlinked = plan.accounts.find((a) => a.accountId === 'unlinked_account');
  assert.equal(unlinked.linked, false);
  assert.equal(unlinked.workouts.toMigrateCount, 0, 'unlinked accounts are never planned for migration');
  assert.equal(unlinked.daily.toMigrateCount, 0);
  assert.ok(unlinked.skippedReason);
});

test('dry-run plan is idempotent: running it twice on the same data yields the same plan (minus the timestamp)', async (t) => {
  const dataDir = await mkdtemp(path.join(os.tmpdir(), 'quantivita-dryrun-idem-'));
  t.after(() => rm(dataDir, { recursive: true, force: true }));

  await writeFile(path.join(dataDir, 'accounts.json'), JSON.stringify({ a: { progressa: { userId: 'u1' } } }));
  await writeFile(
    path.join(dataDir, 'a.json'),
    JSON.stringify({ workouts: [{ id: 'w1', title: 'One' }, { id: 'w2', title: 'Two' }], daily: [{ date: '2026-12-01' }] }),
  );

  const first = await buildMigrationPlan({ dataDir });
  const second = await buildMigrationPlan({ dataDir });
  const { generatedAt: _a, ...firstRest } = first;
  const { generatedAt: _b, ...secondRest } = second;
  assert.deepEqual(firstRest, secondRest);
});

test('dry-run plan never touches the filesystem beyond reading it', async (t) => {
  const dataDir = await mkdtemp(path.join(os.tmpdir(), 'quantivita-dryrun-readonly-'));
  t.after(() => rm(dataDir, { recursive: true, force: true }));
  await writeFile(path.join(dataDir, 'accounts.json'), JSON.stringify({}));

  await buildMigrationPlan({ dataDir });

  const { readdir } = await import('node:fs/promises');
  const entries = await readdir(dataDir);
  assert.deepEqual(entries, ['accounts.json'], 'no new files should appear from a dry run');
});

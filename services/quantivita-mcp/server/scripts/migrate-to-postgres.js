// Phase E of the Quantivita/Progressa hard link (docs/progressa-integration.md §10.4, §10.10).
// Moves the server's legacy JSON accounts into the shared Postgres, in three modes:
//
//   plan      (default) read-only: maps every account to a Supabase user and says what
//             would happen. Reads the data dir and the database; writes nothing.
//   apply     binds and imports the accounts the plan can map, then validates them.
//             Needs --apply and --confirm-backup (take a pg_dump and a tarball of the
//             data dir first). Stop the server while it runs: both write accounts.json.
//   validate  read-only: compares every migrated account's JSON against Postgres.
//
// The import is the same code the server runs lazily (src/legacy-import.js): additive,
// idempotent, JSON files are never written or removed. Accounts the plan cannot map are
// left for the server to migrate at their next sign-in. Conflicts are reported, never
// resolved. The report holds ids and counts only, never health values.
import { readdir, readFile, rename, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { createClient } from '@supabase/supabase-js';
import { isAppleDerivedAccountId, bindAccountWithClient } from '../src/identity.js';
import { createPostgresStore, isStoredWorkout, progressaRowId } from '../src/postgres-store.js';
import { importLegacyJson, readLegacyAccount, legacyFileKey } from '../src/legacy-import.js';

const PAGE_SIZE = 1000;

// ---------------------------------------------------------------------------- planning

/**
 * Pure: decides per account what the migration does.
 *   accounts    accounts.json content
 *   accountIds  account ids that have a <id>.json data file
 *   appleMap    [{ quantivita_account_id, user_id }] from quantivita_apple_account_map()
 *   dbAccounts  [{ id, user_id, migrated_at }] rows of quantivita_accounts
 */
export function planMigration({ accounts = {}, accountIds = [], appleMap = [], dbAccounts = [] }) {
  const appleUsers = new Map();
  for (const row of appleMap) {
    const id = row.quantivita_account_id;
    if (!appleUsers.has(id)) appleUsers.set(id, new Set());
    appleUsers.get(id).add(row.user_id);
  }
  const dbRows = new Map(dbAccounts.map((row) => [row.id, row]));
  const ids = [...new Set([...Object.keys(accounts), ...accountIds])].sort();
  const withData = new Set(accountIds);

  const entries = ids.map((accountId) => {
    const account = accounts[accountId] || null;
    const appleDerived = isAppleDerivedAccountId(accountId);
    const bound = account?.userId || null;
    const legacyLink = account?.progressa?.userId || null;
    const apple = [...(appleUsers.get(accountId) || [])];
    const dbUser = dbRows.get(accountId)?.user_id || null;
    const entry = { accountId, appleDerived, hasData: withData.has(accountId) };
    const conflict = (reason) => ({ ...entry, action: 'conflict', reason });

    if (!account) return { ...entry, action: 'skip', reason: 'data_without_registry_entry' };
    if (apple.length > 1) return conflict('apple_identity_on_several_users');

    let userId = null;
    let source = null;
    if (bound) {
      userId = bound; source = 'bound';
      if (appleDerived && apple.length && apple[0] !== bound) return conflict('bound_user_differs_from_apple_user');
    } else if (appleDerived && apple.length) {
      userId = apple[0]; source = 'apple_identity';
      if (legacyLink && legacyLink !== userId) return conflict('legacy_link_differs_from_apple_user');
    } else if (!appleDerived && legacyLink) {
      // Device accounts may bind to any proven user (§10.8); the old link code proved this one.
      userId = legacyLink; source = 'legacy_link';
    }
    if (userId && dbUser && dbUser !== userId) return conflict('database_maps_account_to_other_user');

    if (!userId) {
      if (appleDerived && legacyLink) {
        // Binding an Apple account to a user without that Apple identity would break the
        // §10.8 invariant: the app offers the merge screen at the next sign-in instead.
        return { ...entry, action: 'merge_at_sign_in', reason: 'legacy_link_to_user_without_apple' };
      }
      if (appleDerived) return { ...entry, action: 'lazy', reason: 'no_supabase_user_yet' };
      return { ...entry, action: 'stays_json', reason: 'device_account_without_link' };
    }
    if (!entry.hasData) return { ...entry, action: 'bind_only', userId, source };
    if (bound && account.migratedAt) return { ...entry, action: 'migrated', userId, source };
    return { ...entry, action: bound ? 'import' : 'bind_and_import', userId, source };
  });

  const usersWithSeveralAccounts = {};
  for (const entry of entries) {
    if (!entry.userId) continue;
    (usersWithSeveralAccounts[entry.userId] ||= []).push(entry.accountId);
  }
  for (const [userId, list] of Object.entries(usersWithSeveralAccounts)) {
    if (list.length < 2) delete usersWithSeveralAccounts[userId];
  }
  const counts = {};
  for (const entry of entries) counts[entry.action] = (counts[entry.action] || 0) + 1;
  return { accounts: entries, summary: { total: entries.length, ...counts }, usersWithSeveralAccounts };
}

// -------------------------------------------------------------------------- validation

/**
 * Pure: is everything from the legacy files present in Postgres? Postgres may hold more
 * (several accounts per user, writes since the import). Counts and ids only.
 *   progressaRowIds  ids of this user's own Progressa `workouts` rows
 */
export function validateAccount({ legacy, stored, progressaRowIds }) {
  const problems = [];
  const missing = (label, expected, actual) => {
    const have = new Set(actual);
    const lost = [...new Set(expected)].filter((id) => !have.has(id));
    if (lost.length) problems.push({ kind: `missing_${label}`, count: lost.length, ids: lost.slice(0, 20) });
    return lost.length;
  };
  const data = legacy.data || {};
  const doc = stored.doc;

  const legacyDates = (data.daily || []).map((row) => row?.date).filter(Boolean);
  missing('daily', legacyDates, (doc.daily || []).map((row) => row.date));

  const eligible = (data.workouts || []).filter(isStoredWorkout);
  const copiesWithoutRow = eligible.filter((workout) => {
    const rowId = progressaRowId(workout);
    return rowId && !progressaRowIds.has(rowId);
  }).map((workout) => String(workout.id));
  const dropped = new Set(copiesWithoutRow);
  missing('workouts', eligible.map((workout) => String(workout.id)).filter((id) => !dropped.has(id)),
    (doc.workouts || []).map((workout) => String(workout.id)));

  const copies = new Map();
  for (const workout of doc.workouts || []) {
    const rowId = progressaRowId(workout);
    if (rowId) copies.set(rowId, (copies.get(rowId) || 0) + 1);
  }
  const doubled = [...copies].filter(([, count]) => count > 1).map(([id]) => id);
  if (doubled.length) problems.push({ kind: 'progressa_workout_more_than_once', count: doubled.length, ids: doubled.slice(0, 20) });

  missing('tombstones', (data.deletedWorkoutIds || []).map((entry) => entry?.id).filter(Boolean),
    (doc.deletedWorkoutIds || []).map((entry) => entry.id));
  missing('merges', legacy.merges.map((merge) => merge.id), stored.merges.map((merge) => merge.id));
  missing('strava_links', Object.keys(legacy.enrichment.links), Object.keys(stored.enrichment.links));
  missing('strava_activities', Object.keys(legacy.enrichment.activities), Object.keys(stored.enrichment.activities));
  if (legacy.settings && !Object.keys(stored.settings || {}).length) problems.push({ kind: 'missing_settings', count: 1 });
  if (legacy.plans && !stored.plans) problems.push({ kind: 'missing_plan_library', count: 1 });

  return {
    ok: problems.length === 0,
    counts: {
      daily: { json: legacyDates.length, postgres: (doc.daily || []).length },
      workouts: { json: eligible.length, postgres: (doc.workouts || []).length },
      progressaCopies: { json: eligible.filter(progressaRowId).length, postgres: copies.size },
      merges: { json: legacy.merges.length, postgres: stored.merges.length },
      stravaActivities: {
        json: Object.keys(legacy.enrichment.activities).length,
        postgres: Object.keys(stored.enrichment.activities).length,
      },
    },
    // Copies of Progressa workouts deleted in Progressa since: not imported, by design.
    progressaCopiesWithoutRow: copiesWithoutRow.length,
    problems,
  };
}

// ------------------------------------------------------------------------------ runner

export async function runMigration({ dataDir, client, mode = 'plan', only = null, now = () => new Date(), log = () => {} }) {
  if (!['plan', 'apply', 'validate'].includes(mode)) throw new Error(`unknown mode ${mode}`);
  const accounts = await readAccounts(dataDir);
  const accountIds = await listAccountIds(dataDir);
  const appleMap = await rpcRows(client, 'quantivita_apple_account_map');
  const dbAccounts = await selectAll(client, 'quantivita_accounts', 'id,user_id,migrated_at');
  const plan = planMigration({ accounts, accountIds, appleMap, dbAccounts });
  const selected = plan.accounts.filter((entry) => !only || entry.accountId === only);
  const report = { mode, generatedAt: now().toISOString(), summary: plan.summary, usersWithSeveralAccounts: plan.usersWithSeveralAccounts, accounts: selected };
  if (mode === 'plan') return report;

  const store = createPostgresStore(client, { now });
  for (const entry of selected) {
    const actionable = mode === 'apply'
      ? ['bind_only', 'bind_and_import', 'import', 'migrated'].includes(entry.action)
      : entry.action === 'migrated';
    if (!actionable) continue;
    try {
      if (mode === 'apply' && entry.action !== 'migrated') {
        const account = (await readAccounts(dataDir))[entry.accountId];
        if (entry.action !== 'import') {
          await bindAccountWithClient(client, {
            accountId: entry.accountId, userId: entry.userId,
            appleLinked: Boolean(account.appleLinked) || entry.appleDerived, tokenHash: account.tokenHash,
          });
          await updateAccount(dataDir, entry.accountId, { userId: entry.userId, boundAt: now().toISOString() });
        }
        if (entry.hasData) {
          await importLegacyJson({ dataDir, accountId: entry.accountId, userId: entry.userId, store });
          await updateAccount(dataDir, entry.accountId, { migratedAt: now().toISOString() });
        }
        entry.applied = true;
        log(`applied ${entry.accountId} (${entry.action})`);
      }
      if (entry.hasData) {
        store.forget(entry.userId);
        entry.validation = await validateFromStore({ dataDir, client, store, accountId: entry.accountId, userId: entry.userId });
      }
    } catch (error) {
      entry.error = String(error.message || error);
      log(`failed ${entry.accountId}: ${entry.error}`);
    }
  }
  report.result = {
    applied: selected.filter((entry) => entry.applied).length,
    validated: selected.filter((entry) => entry.validation).length,
    validationFailures: selected.filter((entry) => entry.validation && !entry.validation.ok).map((entry) => entry.accountId),
    errors: selected.filter((entry) => entry.error).map((entry) => entry.accountId),
  };
  return report;
}

async function validateFromStore({ dataDir, client, store, accountId, userId }) {
  const legacy = await readLegacyAccount(dataDir, accountId);
  const stored = {
    doc: await store.readUserData(userId, accountId),
    merges: await store.readMerges(userId, accountId),
    settings: await store.readUserSettings(userId),
    plans: await store.readPlanLibrary(userId),
    enrichment: await store.readEnrichmentCache(userId),
  };
  const rows = await selectAll(client, 'workouts', 'id', (query) => query.eq('user_id', userId).is('quantivita_workout_id', null));
  return validateAccount({ legacy, stored, progressaRowIds: new Set(rows.map((row) => String(row.id).toLowerCase())) });
}

// ----------------------------------------------------------------------------- helpers

async function readAccounts(dataDir) {
  try { return JSON.parse(await readFile(path.join(dataDir, 'accounts.json'), 'utf8')); }
  catch (error) { if (error.code === 'ENOENT') return {}; throw error; }
}

// Re-reads right before writing and swaps the file atomically: only the named fields change.
async function updateAccount(dataDir, accountId, fields) {
  const accounts = await readAccounts(dataDir);
  accounts[accountId] = { ...accounts[accountId], ...fields };
  const file = path.join(dataDir, 'accounts.json');
  await writeFile(`${file}.migrate.tmp`, `${JSON.stringify(accounts, null, 2)}\n`);
  await rename(`${file}.migrate.tmp`, file);
}

export async function listAccountIds(dataDir) {
  let names;
  try { names = await readdir(dataDir); }
  catch (error) { if (error.code === 'ENOENT') return []; throw error; }
  return names
    .map((name) => name.match(/^([A-Za-z0-9_-]+)\.json$/)?.[1])
    .filter((id) => id && id !== 'accounts' && legacyFileKey(id) === id)
    .sort();
}

async function rpcRows(client, fn) {
  const { data, error } = await client.rpc(fn);
  if (error) throw new Error(`${fn}: ${error.message}`);
  return data || [];
}

async function selectAll(client, table, columns, filter = (query) => query) {
  const rows = [];
  for (let offset = 0; ; offset += PAGE_SIZE) {
    const { data, error } = await filter(client.from(table).select(columns)).range(offset, offset + PAGE_SIZE - 1);
    if (error) throw new Error(`${table}: ${error.message}`);
    rows.push(...(data || []));
    if (!data || data.length < PAGE_SIZE) return rows;
  }
}

// --------------------------------------------------------------------------------- CLI

const USAGE = `Usage: node scripts/migrate-to-postgres.js --data-dir <dir> [--validate | --apply --confirm-backup] [--only <accountId>] [--out <report.json>]
Needs SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY (quantivita-mcp's own key).
Default is a read-only plan. --apply binds + imports; stop the server first and take a
pg_dump plus a tarball of the data dir.`;

async function main(args) {
  const value = (name) => { const index = args.indexOf(name); return index === -1 ? null : args[index + 1]; };
  const dataDir = value('--data-dir') || process.env.QUANTIVITA_DATA_DIR;
  const url = process.env.SUPABASE_URL || process.env.NEXT_PUBLIC_SUPABASE_URL;
  const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
  const mode = args.includes('--apply') ? 'apply' : args.includes('--validate') ? 'validate' : 'plan';
  if (!dataDir || !url || !key || (args.includes('--apply') && args.includes('--validate'))) {
    console.error(USAGE);
    return 1;
  }
  if (mode === 'apply' && !args.includes('--confirm-backup')) {
    console.error('--apply changes the database and accounts.json: take a backup, then add --confirm-backup.');
    return 1;
  }
  const client = createClient(url, key, { auth: { persistSession: false } });
  const report = await runMigration({ dataDir, client, mode, only: value('--only'), log: (line) => console.error(line) });
  const json = `${JSON.stringify(report, null, 2)}\n`;
  if (value('--out')) await writeFile(value('--out'), json);
  else process.stdout.write(json);
  console.error(`Plan: ${Object.entries(report.summary).map(([name, count]) => `${name} ${count}`).join(', ')}`);
  if (report.result) {
    const { applied, validated, validationFailures, errors } = report.result;
    console.error(`Result: applied ${applied}, validated ${validated}, validation failures ${validationFailures.length}, errors ${errors.length}`);
    return validationFailures.length || errors.length ? 2 : 0;
  }
  return report.accounts.some((entry) => entry.action === 'conflict') ? 2 : 0;
}

if (import.meta.url === `file://${process.argv[1]}`) {
  main(process.argv.slice(2)).then((code) => { process.exitCode = code; }, (error) => {
    console.error(error.message);
    process.exitCode = 1;
  });
}

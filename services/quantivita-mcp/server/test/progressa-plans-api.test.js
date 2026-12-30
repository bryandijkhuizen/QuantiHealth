// Training plans in Progressa: the real server in postgres mode against the in-memory Supabase.
// Who may see which plans, what happens when two apps (or an old copy) write, and that the
// Quantivita routes keep working on the same library.
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import { once } from 'node:events';
import { mkdtemp, readFile, rm, writeFile } from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import test from 'node:test';
import { startFakeSupabase } from './fixtures/fake-postgrest.js';
import { accountIdForAppleSubject } from '../src/identity.js';
import { enduranceDays, mixedPlan, mixedSessions } from './fixtures/mixed-plan.js';
import { availablePort } from './fixtures/available-port.js';

const APPLE_USER = '11111111-1111-4111-8111-111111111111';
const EMAIL_USER = '22222222-2222-4222-8222-222222222222';
const appleAccount = accountIdForAppleSubject('apple-sub');
const strangerAccount = accountIdForAppleSubject('stranger-sub');
const hash = (token) => crypto.createHash('sha256').update(token).digest('hex');
const inDays = (days) => new Date(Date.now() + days * 86_400_000).toISOString().replace(/\.\d+Z$/, 'Z');

const plan = (id, extra = {}) => ({
  id, name: `Plan ${id}`, type: 'strength', weeksCount: 1, sessionsPerWeek: 2, status: 'draft', source: 'app', revision: 1,
  createdAt: '2026-12-01T00:00:00Z',
  days: [1, 2].map((n) => ({
    id: `${id}-d${n}`, week: 1, index: n, name: `Day ${n}`, kind: 'strength',
    exercises: [{ id: `${id}-e${n}`, order: 0, exerciseName: 'Bench Press', targetSets: 3, repRangeLow: 6, repRangeHigh: 8 }],
  })),
  ...extra,
});
const planSession = (id, planId, dayId, days = 2) => ({ id, date: inDays(days), weekNumber: 1, source: { plan: { planId, dayId } } });
const looseSession = (id, days = 3) => ({ id, date: inDays(days), weekNumber: 1, source: { adHocRun: { name: 'Easy run', target: { distanceKm: 5, style: 'easy' } } } });
const ids = (items) => items.map((item) => item.id).sort();

async function setUp(t, { plans, env = {} } = {}) {
  const supabase = await startFakeSupabase({
    users: {
      'apple-jwt': { id: APPLE_USER, identities: [{ provider: 'apple', identity_data: { sub: 'apple-sub' } }] },
      'email-jwt': { id: EMAIL_USER, identities: [{ provider: 'email', identity_data: {} }] },
    },
    rpc: { quantivita_user_is_empty: () => false },
  });
  const dataDir = await mkdtemp(path.join(os.tmpdir(), 'progressa-plans-'));
  await writeFile(path.join(dataDir, 'accounts.json'), JSON.stringify({
    [appleAccount]: { accountId: appleAccount, appleLinked: true, tokenHash: hash('apple-sync') },
    [strangerAccount]: { accountId: strangerAccount, appleLinked: true, tokenHash: hash('stranger-sync') },
    qv_local_phone: { accountId: 'qv_local_phone', tokenHash: hash('phone-sync') },
  }));
  if (plans) for (const [accountId, library] of Object.entries(plans)) await writeFile(path.join(dataDir, `${accountId}.plans.json`), JSON.stringify(library));
  const port = await availablePort();
  const base = { ...process.env };
  for (const key of ['SUPABASE_URL', 'NEXT_PUBLIC_SUPABASE_URL', 'SUPABASE_SERVICE_ROLE_KEY', 'SUPABASE_ANON_KEY', 'QUANTIVITA_STORAGE']) delete base[key];
  const child = spawn(process.execPath, ['src/server.js'], {
    cwd: path.resolve(import.meta.dirname, '..'),
    env: {
      ...base, PORT: String(port), QUANTIVITA_DATA_DIR: dataDir, QUANTIVITA_SESSION_SECRET: 'test', QUANTIVITA_STORAGE: 'postgres',
      SUPABASE_URL: supabase.url, SUPABASE_SERVICE_ROLE_KEY: 'service-role', SUPABASE_ANON_KEY: 'anon',
      QUANTIVITA_MCP_TOKENS: `mcp-token:${appleAccount}`, ...env,
    },
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  let output = ''; child.stdout.on('data', (c) => { output += c; }); child.stderr.on('data', (c) => { output += c; });
  t.after(async () => {
    if (child.exitCode === null) { child.kill(); await once(child, 'exit'); }
    await supabase.close();
    await rm(dataDir, { recursive: true, force: true });
  });
  await waitUntilHealthy(port, child, () => output);
  const send = async (url, token, method, body) => {
    const response = await fetch(`http://127.0.0.1:${port}${url}`, {
      method, headers: { 'content-type': 'application/json', ...(token ? { authorization: `Bearer ${token}` } : {}) },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    const text = await response.text();
    return { status: response.status, body: text ? JSON.parse(text) : null };
  };
  return {
    supabase, dataDir,
    progressa: (token, method = 'GET', body, suffix = '') => send(`/api/progressa/training-plans${suffix}`, token, method, body),
    quantivita: (accountId, token, method = 'GET', body, suffix = '/training-plans') => send(`/api/users/${accountId}${suffix}`, token, method, body),
    tool: async (name, args) => {
      const response = await fetch(`http://127.0.0.1:${port}/mcp`, {
        method: 'POST', headers: { authorization: 'Bearer mcp-token', 'content-type': 'application/json', accept: 'application/json, text/event-stream' },
        body: JSON.stringify({ jsonrpc: '2.0', id: 1, method: 'tools/call', params: { name, arguments: args } }),
      });
      const line = (await response.text()).split('\n').find((l) => l.startsWith('data: '));
      const { result } = JSON.parse(line.slice(6));
      return result.structuredContent ?? JSON.parse(result.content[0].text);
    },
  };
}

test('Progressa plans: only the signed-in user, whatever the request says', async (t) => {
  const { progressa, quantivita, supabase, dataDir } = await setUp(t, {
    plans: {
      [appleAccount]: { revision: 4, plans: [plan('A')], sessions: [planSession('S1', 'A', 'A-d1')], templates: [], proposals: [] },
      [strangerAccount]: { revision: 1, plans: [plan('SECRET')], sessions: [], templates: [], proposals: [] },
    },
  });
  for (const token of [undefined, 'nonsense', 'apple-sync', 'stranger-sync', 'mcp-token', 'anon', 'service-role']) {
    assert.equal((await progressa(token)).status, 401, `GET with ${token}`);
    assert.equal((await progressa(token, 'PUT', { deletedPlanIds: ['A'] })).status, 401, `PUT with ${token}`);
  }
  // Someone with an email sign-in and no Quantivita account: their own, empty library.
  const empty = await progressa('email-jwt');
  assert.equal(empty.status, 200);
  assert.deepEqual(empty.body.plans, []);
  assert.equal(supabase.table('quantivita_plan_libraries').length, 0, 'looking does not store anything');
  // Naming another user or account changes nothing.
  assert.deepEqual((await progressa('email-jwt', 'GET', undefined, `?userId=${APPLE_USER}&accountId=${appleAccount}`)).body.plans, []);
  assert.equal((await progressa('email-jwt', 'PUT', { userId: APPLE_USER, accountId: appleAccount, plans: [plan('E')], deletedPlanIds: ['A'] })).status, 200);

  // The Apple user never opened the new Quantivita: the plans in the old file are theirs and appear unchanged.
  const apple = await progressa('apple-jwt');
  assert.equal(apple.status, 200, JSON.stringify(apple.body));
  assert.deepEqual(ids(apple.body.plans), ['A']);
  assert.deepEqual(ids(apple.body.sessions), ['S1']);
  assert.equal(apple.body.plans[0].revision, 1);
  const accounts = JSON.parse(await readFile(path.join(dataDir, 'accounts.json'), 'utf8'));
  assert.equal(accounts[appleAccount].userId, APPLE_USER);
  assert.equal(accounts[strangerAccount].userId, undefined, 'another Apple ID is not linked');
  assert.deepEqual(ids((await progressa('email-jwt')).body.plans), ['E']);
  // Quantivita sees the same library.
  assert.deepEqual(ids((await quantivita(appleAccount, 'apple-sync')).body.plans), ['A']);
  assert.equal((await quantivita(appleAccount, 'apple-jwt')).status, 401, 'a Progressa sign-in opens nothing else');
});

test('Progressa plans: linking a phone account later keeps the plans of both', async (t) => {
  const { progressa, quantivita } = await setUp(t, {
    plans: { qv_local_phone: { revision: 9, plans: [plan('OLD')], sessions: [planSession('S1', 'OLD', 'OLD-d1')], templates: [], proposals: [] } },
  });
  await progressa('email-jwt', 'PUT', { plans: [plan('NEW')], sessions: { added: [looseSession('L1')] } });
  assert.equal((await quantivita('qv_local_phone', 'phone-sync', 'POST', { accessToken: 'email-jwt' }, '/identity')).status, 200);
  const library = (await progressa('email-jwt')).body;
  assert.deepEqual(ids(library.plans), ['NEW', 'OLD']);
  assert.deepEqual(ids(library.sessions), ['L1', 'S1']);
});

test('Progressa plans: an old copy never overwrites newer plans', async (t) => {
  const { progressa, quantivita } = await setUp(t, {
    plans: { [appleAccount]: { revision: 1, plans: [plan('A'), plan('B')], sessions: [planSession('S1', 'A', 'A-d1'), planSession('S2', 'B', 'B-d1')], templates: [], proposals: [] } },
  });
  const old = (await progressa('apple-jwt')).body;
  const [oldA] = old.plans;

  // Quantivita renames A; Progressa was offline and edited its older A and its B.
  await quantivita(appleAccount, 'apple-sync', 'PUT', { ...old, plans: [{ ...oldA, name: 'Newer' }, old.plans[1]] });
  const upload = { plans: [{ ...oldA, name: 'Older' }, { ...old.plans[1], name: 'B edited' }], sessions: { updated: [{ ...old.sessions[0], date: inDays(5) }], removedIds: ['S2'] } };
  const result = (await progressa('apple-jwt', 'PUT', upload)).body;
  assert.deepEqual(result.conflicts, ['A']);
  assert.equal(result.plans.find((p) => p.id === 'A').name, 'Newer');
  assert.equal(result.plans.find((p) => p.id === 'B').name, 'B edited');
  assert.equal(result.sessions.find((s) => s.id === 'S1').date, old.sessions[0].date, 'the calendar of a plan that lost stays too');
  assert.deepEqual(ids(result.sessions), ['S1']);

  // The answer got lost and the same upload is sent again: B is already so, and no conflict.
  const retry = (await progressa('apple-jwt', 'PUT', upload)).body;
  assert.deepEqual(retry.conflicts, ['A']);
  assert.equal(retry.plans.find((p) => p.id === 'B').revision, result.plans.find((p) => p.id === 'B').revision);

  // A cleared field stays cleared, and a deleted plan does not come back with an old upload.
  const b = retry.plans.find((p) => p.id === 'B');
  await progressa('apple-jwt', 'PUT', { plans: [{ ...b, progressionNote: 'Add 2.5 kg' }] });
  const noted = (await progressa('apple-jwt')).body.plans.find((p) => p.id === 'B');
  assert.equal(noted.progressionNote, 'Add 2.5 kg');
  const cleared = (await progressa('apple-jwt', 'PUT', { plans: [{ ...noted, progressionNote: null }] })).body.plans.find((p) => p.id === 'B');
  assert.equal(cleared.progressionNote, undefined);
  await progressa('apple-jwt', 'PUT', { deletedPlanIds: ['B'] });
  await quantivita(appleAccount, 'apple-sync', 'PUT', old);
  assert.deepEqual(ids((await progressa('apple-jwt')).body.plans), ['A']);
  // An empty upload changes nothing.
  assert.deepEqual(ids((await progressa('apple-jwt', 'PUT', {})).body.sessions), ['S1']);
});

test('Progressa plans: Quantivita with an old copy keeps what Progressa scheduled', async (t) => {
  const template = { id: 'T1', name: 'Push', kind: 'strength', exercises: [] };
  const { progressa, quantivita } = await setUp(t, {
    plans: { [appleAccount]: { revision: 1, plans: [plan('A')], sessions: [planSession('S1', 'A', 'A-d1'), looseSession('L0')], templates: [], proposals: [] } },
  });
  const cached = (await quantivita(appleAccount, 'apple-sync')).body;
  const moved = { ...cached.sessions[0], date: inDays(4) };
  const after = (await progressa('apple-jwt', 'PUT', {
    sessions: { updated: [moved], added: [planSession('S3', 'A', 'A-d2', 6), looseSession('L1'), { id: 'bad', date: 'soon', source: {} }, planSession('S4', 'NOPE', 'x')], removedIds: ['L0'] },
    templates: { added: [template] },
  })).body;
  assert.deepEqual(ids(after.sessions), ['L1', 'S1', 'S3'], 'unusable sessions are left out');
  assert.equal(after.plans[0].revision, 2, 'a new calendar is a new revision');
  assert.equal('unseenIds' in after || 'removedIds' in after, false);

  // Quantivita uploads its cache first: nothing of Progressa disappears or returns.
  const answer = (await quantivita(appleAccount, 'apple-sync', 'PUT', cached)).body;
  assert.deepEqual(ids(answer.sessions), ['L1', 'S1', 'S3']);
  assert.equal(answer.sessions.find((s) => s.id === 'S1').date, moved.date);
  assert.deepEqual(ids(answer.templates), ['T1']);
  // Now up to date, Quantivita can remove them.
  await quantivita(appleAccount, 'apple-sync', 'PUT', answer);
  const removed = (await quantivita(appleAccount, 'apple-sync', 'PUT', { ...answer, sessions: answer.sessions.filter((s) => s.id === 'S1'), templates: [] })).body;
  assert.deepEqual(ids(removed.sessions), ['S1']);
  assert.deepEqual(removed.templates, []);
  // Removed elsewhere: a late move from Progressa does not bring it back.
  assert.deepEqual(ids((await progressa('apple-jwt', 'PUT', { sessions: { updated: [looseSession('L1', 9)] } })).body.sessions), ['S1']);
});

test('Progressa plans: proposals can be accepted, undone and dismissed, also after moving a session', async (t) => {
  const { progressa, tool } = await setUp(t);
  await progressa('apple-jwt', 'PUT', { plans: [plan('A', { reviewedAt: '2026-12-02T00:00:00Z' })], sessions: { added: [planSession('S1', 'A', 'A-d1')] } });
  const revision = (await progressa('apple-jwt')).body.plans[0].revision;
  const proposed = await tool('update_plan', { planId: 'A', baseRevision: revision, changes: [{ op: 'update_exercise', dayName: 'Day 2', exercise: 'Bench Press', sets: 5 }] });
  assert.equal(proposed.mode, 'proposed', JSON.stringify(proposed));
  assert.match(proposed.message, /Progressa/);

  let library = (await progressa('apple-jwt', 'PUT', { sessions: { updated: [planSession('S1', 'A', 'A-d1', 4)] } })).body;
  const proposal = library.proposals.find((p) => p.status === 'open' || p.status === 'pending');
  assert.ok(proposal, JSON.stringify(library.proposals));
  assert.equal((await progressa('email-jwt', 'POST', {}, `/proposals/${proposal.id}/accept`)).status, 404, 'not somebody else\'s');
  const accepted = await progressa('apple-jwt', 'POST', {}, `/proposals/${proposal.id}/accept`);
  assert.equal(accepted.status, 200, JSON.stringify(accepted.body));
  const setsOf = (body) => body.plans[0].days.find((d) => d.id === 'A-d2').exercises[0].targetSets;
  assert.equal(setsOf(accepted.body), 5);
  library = (await progressa('apple-jwt', 'PUT', { sessions: { updated: [planSession('S1', 'A', 'A-d1', 5)] } })).body;
  const undone = await progressa('apple-jwt', 'POST', {}, `/proposals/${proposal.id}/undo`);
  assert.equal(undone.status, 200, JSON.stringify(undone.body));
  assert.equal(setsOf(undone.body), 3);

  const next = await tool('update_plan', { planId: 'A', baseRevision: undone.body.plans[0].revision, changes: [{ op: 'update_exercise', dayName: 'Day 2', exercise: 'Bench Press', sets: 6 }] });
  const dismissed = await progressa('apple-jwt', 'POST', {}, `/proposals/${next.proposalId}/dismiss`);
  assert.equal(dismissed.status, 200, JSON.stringify(dismissed.body));
  assert.equal(setsOf(dismissed.body), 3);

  assert.equal((await progressa('apple-jwt', 'PUT', { assistantMaySchedule: true })).body.assistantMaySchedule, true);
  assert.equal((await progressa('apple-jwt', 'PUT', {})).body.assistantMaySchedule, true, 'left out means unchanged');
});

test('Progressa plans: a stored plan with runs and rides survives every way of saving it', async (t) => {
  const start = Date.now() + 2 * 86_400_000;
  const { progressa, quantivita, tool } = await setUp(t, {
    plans: { [appleAccount]: { revision: 1, plans: [mixedPlan()], sessions: mixedSessions(start), templates: [], proposals: [] } },
  });
  const intact = ({ plans, sessions }, label) => {
    assert.deepEqual(enduranceDays(plans[0]), enduranceDays(mixedPlan()), label);
    assert.equal(sessions.length, 24, label);
  };
  let library = (await progressa('apple-jwt')).body;
  intact(library, 'read');
  const [first] = enduranceDays(library.plans[0]);
  const planned = library.sessions.find((s) => s.source.plan.dayId === first.id);
  library = (await progressa('apple-jwt', 'PUT', { plans: [{ ...library.plans[0], name: 'By Progressa' }], sessions: { updated: [{ ...planned, date: inDays(9) }] } })).body;
  intact(library, 'Progressa');
  assert.equal(library.sessions.find((s) => s.id === planned.id).date.slice(0, 10), inDays(9).slice(0, 10));
  library = (await quantivita(appleAccount, 'apple-sync', 'PUT', { ...library, plans: [{ ...library.plans[0], name: 'By Quantivita' }] })).body;
  intact(library, 'Quantivita');
  assert.equal(library.plans[0].name, 'By Quantivita');

  const { revision } = library.plans[0];
  const refused = await tool('update_plan', { planId: 'MIXED', baseRevision: revision, changes: [{ op: 'add_day', weeks: [1], day: { name: 'Run', kind: 'running' } }] });
  assert.match(refused.error, /strength only/);
  const { proposalId } = await tool('update_plan', { planId: 'MIXED', baseRevision: revision, changes: [{ op: 'update_exercise', dayName: 'Push', exercise: 'Chest Press', sets: 4 }] });
  library = (await progressa('apple-jwt', 'POST', {}, `/proposals/${proposalId}/accept`)).body;
  intact(library, 'accepted proposal');
  assert.equal(library.plans[0].days[0].exercises[0].targetSets, 4);
});

test('Progressa plans: 503 while plans are still stored in files', async (t) => {
  const { progressa } = await setUp(t, { env: { QUANTIVITA_STORAGE: 'json' } });
  const response = await progressa('apple-jwt');
  assert.equal(response.status, 503);
  assert.equal(response.body.code, 'plans_disabled');
});

async function waitUntilHealthy(port, child, output) {
  const deadline = Date.now() + 5_000;
  while (Date.now() < deadline) {
    if (child.exitCode !== null) throw new Error(`Server exited early:\n${output()}`);
    try { if ((await fetch(`http://127.0.0.1:${port}/healthz`)).ok) return; } catch {}
    await new Promise((resolve) => setTimeout(resolve, 25));
  }
  throw new Error(`Server did not become healthy:\n${output()}`);
}

import assert from 'node:assert/strict';
import { once } from 'node:events';
import { mkdtemp, rm, writeFile } from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import test from 'node:test';
import { availablePort } from './fixtures/available-port.js';

test('plans flow: Claude creates and edits via MCP, the app syncs, reviews and accepts proposals', async (t) => {
  const dataDir = await mkdtemp(path.join(os.tmpdir(), 'quantivita-plans-'));
  const port = await availablePort();
  const server = spawn(process.execPath, ['src/server.js'], {
    cwd: path.resolve(import.meta.dirname, '..'),
    env: { ...process.env, PORT: String(port), QUANTIVITA_DATA_DIR: dataDir, QUANTIVITA_SESSION_SECRET: 'test-secret', QUANTIVITA_MCP_TOKENS: 'plans-mcp-token:alice' },
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  let output = ''; server.stdout.on('data', (c) => { output += c; }); server.stderr.on('data', (c) => { output += c; });
  t.after(async () => { server.kill(); if (server.exitCode === null) await once(server, 'exit'); await rm(dataDir, { recursive: true, force: true }); });
  await waitUntilHealthy(port, server, () => output);
  const base = `http://127.0.0.1:${port}`;
  await postJson(`${base}/api/accounts/register`, { accountId: 'alice', syncToken: 'alice-token' });
  await postJson(`${base}/api/accounts/register`, { accountId: 'bob', syncToken: 'bob-token' });
  await writeFile(path.join(dataDir, 'alice.json'), JSON.stringify({ daily: [], workouts: [
    { id: 'w1', startTime: '2026-12-01T07:00:00Z', progressaDetails: { exercises: [{ name: 'Bench Press' }, { name: 'Back Squat' }] } },
  ] }));

  const api = (suffix, { method = 'GET', body, token = 'alice-token' } = {}) => fetch(`${base}/api/users/alice/training-plans${suffix}`, {
    method, headers: { 'content-type': 'application/json', authorization: `Bearer ${token}` }, body: body ? JSON.stringify(body) : undefined,
  });
  let rpcId = 0;
  const mcp = async (method, params) => {
    const response = await fetch(`${base}/mcp`, {
      method: 'POST',
      headers: { authorization: 'Bearer plans-mcp-token', 'content-type': 'application/json', accept: 'application/json, text/event-stream' },
      body: JSON.stringify({ jsonrpc: '2.0', id: ++rpcId, method, params }),
    });
    assert.equal(response.status, 200);
    const line = (await response.text()).split('\n').find((l) => l.startsWith('data: '));
    return JSON.parse(line.slice(6)).result;
  };
  const tool = async (name, args) => {
    const result = await mcp('tools/call', { name, arguments: args });
    return { ...result, data: result.structuredContent ?? JSON.parse(result.content[0].text) };
  };

  const tools = (await mcp('tools/list', {})).tools.map((t) => t.name);
  for (const name of ['list_plans', 'get_plan', 'list_exercises', 'create_plan', 'update_plan', 'delete_plan', 'reschedule_sessions',
    'validate_plan', 'get_plan_schema', 'replace_plan', 'get_plan_events', 'get_week_progress']) assert.ok(tools.includes(name), name);

  const schema = (await tool('get_plan_schema', {})).data;
  assert.deepEqual(schema.allowed.kinds, ['strength']);
  assert.deepEqual(schema.schema.properties.type.enum, ['strength']);
  const preview = await tool('validate_plan', schema.example);
  assert.equal(preview.isError, undefined, JSON.stringify(preview.data));
  assert.equal(preview.data.saved, false);
  assert.equal(preview.data.weeksOverview.length, 4);
  assert.equal((await tool('list_plans', {})).data.plans.length, 0, 'validate_plan saves nothing');
  const badPreview = await tool('validate_plan', { ...schema.example, pattern: [{ weekday: 'xyz', template: 'push' }] });
  assert.equal(badPreview.isError, true);
  assert.match(badPreview.content[0].text, /xyz/);
  const progress = await tool('get_week_progress', { trackingStart: '2026-11-30' });
  assert.equal(progress.isError, undefined);
  assert.ok(Array.isArray(progress.data.weeks));
  const progressApi = await fetch(`${base}/api/users/alice/training-progress`, { headers: { authorization: 'Bearer alice-token' } });
  assert.equal(progressApi.status, 200);

  assert.deepEqual((await tool('list_exercises', {})).data.exercises.map((e) => e.name), ['Back Squat', 'Bench Press']);

  const created = await tool('create_plan', {
    name: 'Upper / Lower', type: 'strength', weeks: 1, sessionsPerWeek: 2, idempotencyKey: 'abc',
    days: [
      { week: 1, name: 'Upper', exercises: [{ exercise: 'Bench Press', sets: 3, repMin: 6, repMax: 8 }, { exercise: 'Pendlay Row', sets: 3, repMin: 8 }] },
      { week: 1, name: 'Lower', exercises: [{ exercise: 'Back Squat', sets: 4, repMin: 5 }] },
    ],
  });
  assert.equal(created.isError, undefined);
  assert.deepEqual(created.data.unmappedExercises, ['Pendlay Row']);
  const planId = created.data.planId;
  assert.equal((await tool('create_plan', { name: 'Upper / Lower', type: 'strength', weeks: 1, sessionsPerWeek: 2, idempotencyKey: 'abc', days: [{ week: 1, name: 'A' }] })).data.planId, planId);

  const invalid = await tool('create_plan', { name: 'Bad', type: 'yoga', weeks: 99, sessionsPerWeek: 2, days: [] });
  assert.equal(invalid.isError, true);
  assert.match(invalid.content[0].text, /validation_failed/);

  // Strength only, with a reason the assistant can pass on. Real clients open a session first, and
  // then the MCP SDK checks the input before our own code does.
  const ride = { name: 'Ride', type: 'cycling', weeks: 1, days: [{ week: 1, name: 'Ride', kind: 'cycling', runTarget: { durationMin: 60, style: 'endurance' } }] };
  const inSession = await openSession(base);
  for (const name of ['create_plan', 'validate_plan', 'replace_plan']) {
    for (const call of [tool, inSession]) {
      for (const args of [ride, { ...ride, type: 'strength' }]) {
        const result = await call(name, { ...args, replacesPlanIds: name === 'replace_plan' ? [planId] : undefined });
        assert.equal(result.isError, true, name);
        assert.match(result.content[0].text, /strength only/, name);
      }
    }
  }

  // delete_plan: only works on this assistant's own unreviewed draft.
  const toDelete = await tool('create_plan', {
    name: 'Scratch', type: 'strength', weeks: 1, sessionsPerWeek: 1, days: [{ week: 1, name: 'Upper' }],
  });
  assert.equal(toDelete.isError, undefined);
  const deleted = await tool('delete_plan', { planId: toDelete.data.planId, baseRevision: 1 });
  assert.equal(deleted.isError, undefined);
  assert.ok(!(await tool('list_plans', {})).data.plans.some((p) => p.id === toDelete.data.planId), 'deleted plan is gone');

  assert.equal((await api('', { token: 'bob-token' })).status, 401);
  let library = await (await api('')).json();
  assert.equal(library.plans.length, 1);
  const plan = library.plans[0];
  assert.equal(plan.source, 'mcp');
  assert.equal(plan.status, 'draft');

  const direct = await tool('update_plan', { planId, baseRevision: 1, changes: [{ op: 'update_exercise', dayName: 'Lower', exercise: 'Back Squat', sets: 5 }] });
  assert.equal(direct.data.mode, 'applied');
  assert.equal(direct.data.revision, 2);

  // App pulls, user taps "Keep plan" and schedules one session.
  library = await (await api('')).json();
  const reviewedPlan = { ...library.plans[0], reviewedAt: '2026-12-15T12:00:00Z' };
  const sessionDate = new Date(Date.now() + 2 * 86_400_000).toISOString().slice(0, 10);
  const session = { id: 'S1', date: `${sessionDate}T07:00:00Z`, weekNumber: 1, source: { plan: { planId, dayId: reviewedPlan.days[1].id } } };
  const synced = await (await api('', { method: 'PUT', body: { plans: [reviewedPlan], sessions: [session], templates: [] } })).json();
  assert.equal(synced.plans[0].revision, 3);
  assert.deepEqual(synced.conflicts, []);

  const proposed = await tool('update_plan', { planId, baseRevision: 3, summary: 'Knee-friendly', changes: [{ op: 'replace_exercise', dayName: 'Lower', exercise: 'back squat', with: 'Leg Press', repMin: 10, repMax: 12 }] });
  assert.equal(proposed.data.mode, 'proposed');
  const stale = await tool('update_plan', { planId, baseRevision: 1, changes: [{ op: 'rename_plan', name: 'x' }] });
  assert.equal(stale.isError, true);
  assert.match(stale.content[0].text, /revision_conflict/);

  library = await (await api('')).json();
  assert.equal(library.plans[0].days[1].exercises[0].exerciseName, 'Back Squat', 'nothing changes before acceptance');
  assert.equal(library.proposals.length, 1);
  assert.equal(library.proposals[0].summary, 'Knee-friendly');
  assert.equal(library.proposals[0].status, 'open');

  const accepted = await (await api(`/proposals/${library.proposals[0].id}/accept`, { method: 'POST', body: {} })).json();
  assert.equal(accepted.plans[0].days[1].exercises[0].exerciseName, 'Leg Press');
  assert.equal(accepted.plans[0].days[1].exercises[0].repRangeLow, 10);
  assert.equal(accepted.proposals[0].undoAvailable, true);

  const move = await tool('reschedule_sessions', { planId, baseRevision: 4, moves: [{ sessionId: 'S1', date: new Date(Date.now() + 4 * 86_400_000).toISOString().slice(0, 10) }] });
  assert.equal(move.data.mode, 'proposed');
  library = await (await api('')).json();
  const moveProposal = library.proposals.find((p) => p.status === 'open');
  assert.equal((await api(`/proposals/${moveProposal.id}/dismiss`, { method: 'POST', body: {} })).status, 200);
  library = await (await api('')).json();
  assert.equal(library.sessions[0].date, session.date);

  const listed = await tool('list_plans', {});
  assert.equal(listed.data.plans[0].editMode, 'proposal');
  assert.equal(listed.data.plans[0].sessionsScheduled, 1);

  const undone = await (await api(`/proposals/${accepted.proposals[0].id}/undo`, { method: 'POST', body: {} })).json();
  assert.equal(undone.plans[0].days[1].exercises[0].exerciseName, 'Back Squat');

  const current = await tool('get_plan', { planId });
  const cannotDelete = await tool('delete_plan', { planId, baseRevision: current.data.plan.revision });
  assert.equal(cannotDelete.isError, true);
  assert.match(cannotDelete.content[0].text, /not_directly_deletable/);

  // schedule_plan needs a Monday that is not in the past.
  const nextMonday = (() => {
    const date = new Date();
    date.setUTCHours(0, 0, 0, 0);
    date.setUTCDate(date.getUTCDate() + (((8 - date.getUTCDay()) % 7) || 7));
    return date.toISOString().slice(0, 10);
  })();
  // schedule_plan: this plan is reviewed, but "assistant may schedule" is off by default, so it's a proposal.
  const scheduleProposed = await tool('update_plan', { planId, baseRevision: current.data.plan.revision, changes: [{ op: 'schedule_plan', startDate: nextMonday }] });
  assert.equal(scheduleProposed.data.mode, 'proposed');
  library = await (await api('')).json();
  assert.equal(library.assistantMaySchedule, false);

  // The user turns the setting on in the app; now schedule_plan applies directly.
  await api('', { method: 'PUT', body: { ...library, assistantMaySchedule: true } });
  const scheduled = await tool('update_plan', { planId, baseRevision: current.data.plan.revision, changes: [{ op: 'schedule_plan', startDate: nextMonday }] });
  assert.equal(scheduled.data.mode, 'applied');
  assert.equal(scheduled.data.status, 'scheduled');
  assert.equal(scheduled.data.sessionsScheduled, 2);
  assert.equal(scheduled.data.scheduledFrom, nextMonday);
  library = await (await api('')).json();
  assert.equal(library.assistantMaySchedule, true);
  assert.equal(library.plans.find((p) => p.id === planId).status, 'scheduled');
  assert.ok(library.sessions.some((s) => s.source?.plan?.planId === planId && s.date.startsWith(nextMonday)));

  // unschedule_plan follows the normal rule (not schedule_plan's special one): this plan has been
  // reviewed, so it's a proposal like any other edit, regardless of the assistant-scheduling setting.
  const unscheduled = await tool('update_plan', { planId, baseRevision: scheduled.data.revision, changes: [{ op: 'unschedule_plan' }] });
  assert.equal(unscheduled.data.mode, 'proposed');
  library = await (await api('')).json();
  const unscheduleProposal = library.proposals.find((p) => p.status === 'open');
  const afterUnschedule = await (await api(`/proposals/${unscheduleProposal.id}/accept`, { method: 'POST', body: {} })).json();
  assert.equal(afterUnschedule.plans.find((p) => p.id === planId).status, 'draft');
  assert.ok(!afterUnschedule.sessions.some((s) => s.source?.plan?.planId === planId), 'future sessions removed');
});

/** A tools/call function inside an initialized MCP session. */
async function openSession(base) {
  const post = (body, sessionId) => fetch(`${base}/mcp`, {
    method: 'POST',
    headers: {
      authorization: 'Bearer plans-mcp-token', 'content-type': 'application/json', accept: 'application/json, text/event-stream',
      ...(sessionId ? { 'mcp-session-id': sessionId } : {}),
    },
    body: JSON.stringify({ jsonrpc: '2.0', ...body }),
  });
  const opened = await post({ id: 1, method: 'initialize', params: { protocolVersion: '2025-03-26', capabilities: {}, clientInfo: { name: 'claude-ai', version: '1' } } });
  const sessionId = opened.headers.get('mcp-session-id');
  assert.ok(sessionId);
  await opened.text();
  await post({ method: 'notifications/initialized' }, sessionId);
  return async (name, args) => {
    const text = await (await post({ id: 2, method: 'tools/call', params: { name, arguments: args } }, sessionId)).text();
    const { result, error } = JSON.parse(text.split('\n').find((line) => line.startsWith('data: ')).slice(6));
    return result ?? { isError: true, content: [{ text: error.message }] };
  };
}

async function waitUntilHealthy(port, server, output) {
  const deadline = Date.now() + 5_000;
  while (Date.now() < deadline) {
    if (server.exitCode !== null) throw new Error(`Server exited early:\n${output()}`);
    try {
      const response = await fetch(`http://127.0.0.1:${port}/healthz`);
      if (response.ok) return;
    } catch {
      // The child process may still be binding its socket.
    }
    await new Promise((resolve) => setTimeout(resolve, 25));
  }
  throw new Error(`Server did not become healthy:\n${output()}`);
}

function postJson(url, body) {
  return fetch(url, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body) });
}

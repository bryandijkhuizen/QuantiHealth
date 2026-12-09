import assert from 'node:assert/strict';
import test from 'node:test';
import { execFileSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { createClient } from '@supabase/supabase-js';
import {
  createProgressaWorkoutWithClient,
  addProgressaExerciseWithClient,
  addProgressaSetWithClient,
  updateProgressaWorkoutWithClient,
  findActiveProgressaWorkoutWithClient,
  deleteProgressaWorkoutWithClient,
} from '../src/shared-db.js';

// Real-database integration tests for fix/logging-flow: exercises the actual Supabase REST
// API shared-db.js talks to (not the fake query-builder client shared-db.test.js uses), the
// only way to genuinely prove the workout_exercise_blocks 23502 bug is fixed end to end. Off
// by default — opt in locally with QUANTIVITA_INTEGRATION_TEST=1, SUPABASE_URL and
// SUPABASE_SERVICE_ROLE_KEY set (same values the homeserver's own .env carries), plus SSH
// access to the homeserver (setup/teardown of the throwaway test user go through psql there,
// since auth.users isn't exposed over the REST API this client uses). Deliberately never
// runs in CI: no workflow sets QUANTIVITA_INTEGRATION_TEST, and these secrets aren't in this
// repo's GitHub Actions config, so `npm test` is unaffected either way.
const canRun = process.env.QUANTIVITA_INTEGRATION_TEST === '1' && process.env.SUPABASE_URL && process.env.SUPABASE_SERVICE_ROLE_KEY;

function psql(sql) {
  execFileSync('ssh', ['192.168.178.20', 'docker exec -i supabase-db psql -U postgres -d postgres'], { input: sql, stdio: ['pipe', 'pipe', 'inherit'] });
}

test('addProgressaExerciseWithClient never hits the workout_exercise_blocks id NOT NULL bug, against the real DB', { skip: !canRun }, async (t) => {
  const client = createClient(process.env.SUPABASE_URL, process.env.SUPABASE_SERVICE_ROLE_KEY, { auth: { persistSession: false } });
  const testUserId = randomUUID();
  const exerciseId = randomUUID();
  psql(`
    insert into auth.users (id) values ('${testUserId}');
    insert into exercises (id, user_id, name, weight_type, is_active) values ('${exerciseId}', '${testUserId}', 'Integration Test Exercise', 'standard', true);
  `);
  t.after(() => psql(`delete from auth.users where id = '${testUserId}';`)); // cascades: workouts -> blocks/sets; exercises row too

  const workout = await createProgressaWorkoutWithClient(client, testUserId, { title: 'Integration test workout' });
  assert.ok(workout.id);

  // The bug this branch fixes: this used to throw 23502 "null value in column "id"".
  const result = await addProgressaExerciseWithClient(client, testUserId, { workoutId: workout.id, exerciseId, sortOrder: 0, sets: [] });
  assert.ok(result.block.id);
  assert.equal(result.block.sort_order, 0);

  // Idempotency: retrying the SAME logical add (client-supplied id repeated) upserts onto
  // the same row instead of creating a second block.
  const blockId = randomUUID();
  const first = await addProgressaExerciseWithClient(client, testUserId, { id: blockId, workoutId: workout.id, exerciseId, sortOrder: 1, sets: [] });
  const retried = await addProgressaExerciseWithClient(client, testUserId, { id: blockId, workoutId: workout.id, exerciseId, sortOrder: 1, sets: [] });
  assert.equal(first.block.id, retried.block.id);
  assert.equal(first.block.id, blockId);
});

test('addProgressaSetWithClient never hits the sets.base_weight_kg NOT NULL bug, against the real DB', { skip: !canRun }, async (t) => {
  const client = createClient(process.env.SUPABASE_URL, process.env.SUPABASE_SERVICE_ROLE_KEY, { auth: { persistSession: false } });
  const testUserId = randomUUID();
  const exerciseId = randomUUID();
  psql(`
    insert into auth.users (id) values ('${testUserId}');
    insert into exercises (id, user_id, name, weight_type, is_active) values ('${exerciseId}', '${testUserId}', 'Integration Test Exercise', 'standard', true);
  `);
  t.after(() => psql(`delete from auth.users where id = '${testUserId}';`));

  const workout = await createProgressaWorkoutWithClient(client, testUserId, { title: 'Set insert test workout' });
  const { block } = await addProgressaExerciseWithClient(client, testUserId, { workoutId: workout.id, exerciseId, sortOrder: 0, sets: [] });

  // The bug this fixes: buildProgressaSetRow used to send an explicit base_weight_kg: null,
  // which violates that column's NOT NULL constraint (23502) — undiscovered until a real set
  // insert, with real values, actually ran against production.
  const saved = await addProgressaSetWithClient(client, testUserId, {
    workoutId: workout.id, exerciseId, exerciseBlockId: block.id,
    set: { weightKg: 60, reps: 8, rir: 2, side: null, isWarmup: false },
  });
  assert.ok(saved.id);
  assert.equal(saved.base_weight_kg, 0); // the column's own default, not a sent value
  assert.equal(saved.weight_kg, 60);
  assert.equal(saved.reps, 8);
});

test('finishing a workout sets end_time on the same row; findActive sees it before and not after', { skip: !canRun }, async (t) => {
  const client = createClient(process.env.SUPABASE_URL, process.env.SUPABASE_SERVICE_ROLE_KEY, { auth: { persistSession: false } });
  const testUserId = randomUUID();
  psql(`insert into auth.users (id) values ('${testUserId}');`);
  t.after(() => psql(`delete from auth.users where id = '${testUserId}';`));

  const workout = await createProgressaWorkoutWithClient(client, testUserId, { title: 'Finish test workout' });

  const activeBefore = await findActiveProgressaWorkoutWithClient(client, testUserId);
  assert.equal(activeBefore?.id, workout.id);

  const finished = await updateProgressaWorkoutWithClient(client, testUserId, workout.id, {});
  assert.ok(finished.end_time, 'end_time must be set by the one write that stops Progressa showing it as running');
  assert.equal(finished.id, workout.id); // same row, never a second insert

  const activeAfter = await findActiveProgressaWorkoutWithClient(client, testUserId);
  assert.equal(activeAfter, null);

  await deleteProgressaWorkoutWithClient(client, testUserId, workout.id);
});

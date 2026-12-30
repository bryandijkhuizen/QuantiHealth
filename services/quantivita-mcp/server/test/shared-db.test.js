import assert from 'node:assert/strict';
import { normalizeProgressaWorkouts } from '../src/progressa-normalize.js';
import test from 'node:test';
import {
  ID_CHUNK,
  isProgressaLinked,
  selectLinkedWorkouts,
  buildNormalizeInputRows,
  buildWorkoutUpsertRow,
  buildHealthMetadataRow,
  shouldSkipWorkout,
  readSharedWorkouts,
  readSharedWorkoutsWithClient,
  writeHealthOriginatedWorkoutWithClient,
  backfillOnLink,
  isSharedDbConfigured,
  buildIntegrationUpsertRow,
  writeIntegrationTokensWithClient,
  deleteIntegrationTokensWithClient,
  buildProgressaWorkoutRow,
  createProgressaWorkoutWithClient,
  finishProgressaWorkoutWithClient,
  buildManualHealthLinkRow,
  linkProgressaWorkoutHealthWithClient,
  unlinkProgressaWorkoutHealthWithClient,
  deleteProgressaWorkoutWithClient,
  searchProgressaExercisesWithClient,
  buildProgressaCustomExerciseRow,
  createProgressaCustomExerciseWithClient,
  buildProgressaSetRow,
  addProgressaExerciseWithClient,
  addProgressaSetWithClient,
  updateProgressaSetWithClient,
  deleteProgressaSetWithClient,
  updateProgressaWorkoutWithClient,
  deleteProgressaExerciseBlockWithClient,
  reorderProgressaExerciseBlocksWithClient,
  replaceProgressaExerciseWithClient,
  readProgressaWorkoutDetailWithClient,
  safeError,
} from '../src/shared-db.js';

// A minimal fake Supabase-js query builder: records every chained call and resolves
// through a test-supplied responder, so these tests exercise the real query-assembly code
// in shared-db.js without a network connection or a live database.
function createFakeClient(responder) {
  const calls = [];
  function from(table) {
    const state = { table, ops: [] };
    const builder = {
      select(cols) { state.ops.push(['select', cols]); return builder; },
      eq(col, val) { state.ops.push(['eq', col, val]); return builder; },
      in(col, vals) { state.ops.push(['in', col, vals]); return builder; },
      gte(col, val) { state.ops.push(['gte', col, val]); return builder; },
      lte(col, val) { state.ops.push(['lte', col, val]); return builder; },
      ilike(col, val) { state.ops.push(['ilike', col, val]); return builder; },
      not(col, op, val) { state.ops.push(['not', col, op, val]); return builder; },
      is(col, val) { state.ops.push(['is', col, val]); return builder; },
      or(expr) { state.ops.push(['or', expr]); return builder; },
      order(col, opt) { state.ops.push(['order', col, opt]); return builder; },
      limit(n) { state.ops.push(['limit', n]); return builder; },
      insert(row) { state.ops.push(['insert', row]); return builder; },
      update(row) { state.ops.push(['update', row]); return builder; },
      upsert(row, opt) { state.ops.push(['upsert', row, opt]); return builder; },
      delete() { state.ops.push(['delete']); return builder; },
      maybeSingle() { state.ops.push(['maybeSingle']); return builder; },
      single() { state.ops.push(['single']); return builder; },
      then(resolve, reject) {
        calls.push(state);
        Promise.resolve(responder(state)).then(resolve, reject);
      },
    };
    return builder;
  }
  return { from, calls };
}

test('isProgressaLinked / isSharedDbConfigured', () => {
  assert.equal(isProgressaLinked(null), false);
  assert.equal(isProgressaLinked(undefined), false);
  assert.equal(isProgressaLinked('progressa-uuid'), true);
  // No SUPABASE_URL/SUPABASE_SERVICE_ROLE_KEY set in this test environment.
  assert.equal(isSharedDbConfigured(), false);
});

test('readSharedWorkouts returns null for an unlinked account without touching the client', async () => {
  const result = await readSharedWorkouts(null, { limit: 5 });
  assert.equal(result, null);
});

test('readSharedWorkouts throws a clear error when linked but the shared DB is not configured', async () => {
  await assert.rejects(() => readSharedWorkouts('progressa-uuid', {}), /not configured/);
});

test('selectLinkedWorkouts filters to workouts with a health link only when linkedOnly is true', () => {
  const workouts = [{ id: 'a' }, { id: 'b' }];
  const links = new Map([['a', { workout_id: 'a' }]]);
  assert.deepEqual(selectLinkedWorkouts(workouts, links, true), [{ id: 'a' }]);
  assert.deepEqual(selectLinkedWorkouts(workouts, links, false), workouts);
});

test('buildNormalizeInputRows attaches health_activity and synthesizes rows for workouts with no sets', () => {
  const setRows = [{ workout_id: 'a', weight_kg: 100, reps: 5 }];
  const selectedWorkouts = [{ id: 'a', title: 'Leg day' }, { id: 'b', title: 'Cardio' }];
  const links = new Map([['b', { workout_id: 'b', activity_type: 'Running' }]]);
  const rows = buildNormalizeInputRows(setRows, selectedWorkouts, links);
  assert.equal(rows.length, 2);
  assert.equal(rows[0].total_weight_kg, 100);
  assert.equal(rows[0].health_activity, null);
  assert.deepEqual(rows[1], { workouts: selectedWorkouts[1], workout_id: 'b', health_activity: links.get('b') });
});

test('shouldSkipWorkout matches the Phase 4 dry-run script rules', () => {
  assert.equal(shouldSkipWorkout(null), true);
  assert.equal(shouldSkipWorkout({ id: '' }), true);
  assert.equal(shouldSkipWorkout({ id: 'p1', source: 'progressa' }), true);
  assert.equal(shouldSkipWorkout({ id: 'm1', merge: {} }), true);
  assert.equal(shouldSkipWorkout({ id: 'd1', duplicateSources: [{}, {}] }), true);
  assert.equal(shouldSkipWorkout({ id: 'h1', title: 'Run' }), false);
});

test('buildWorkoutUpsertRow / buildHealthMetadataRow shape', () => {
  const workout = {
    id: 'health-1',
    title: 'Evening lift',
    startTime: '2026-12-05T18:00:00.000Z',
    durationMinutes: 30,
    energyKcal: 250,
    averageHeartRate: 120,
    maxHeartRate: 150,
    distanceMeters: 0,
    typeCode: 5,
  };
  const row = buildWorkoutUpsertRow('progressa-uuid', 'qv_acct1', workout);
  assert.equal(row.user_id, 'progressa-uuid');
  assert.equal('quantivita_account_id' in row, false);
  assert.equal(row.quantivita_workout_id, 'health-1');
  assert.equal(row.source, 'quantivita');
  assert.equal(row.apple_health_workout_id, null, 'not a UUID-shaped id');
  assert.equal(row.strava_activity_id, null);

  const metadata = buildHealthMetadataRow('workout-uuid-1', workout);
  assert.equal(metadata.workout_id, 'workout-uuid-1');
  assert.equal(metadata.duration_secs, 1800);
  assert.equal(metadata.health_start, workout.startTime);
  assert.equal(metadata.health_end, new Date(Date.parse(workout.startTime) + 30 * 60_000).toISOString());
});

test('buildWorkoutUpsertRow recognizes a HealthKit UUID id and a numeric Strava externalWorkoutId', () => {
  const healthKitRow = buildWorkoutUpsertRow('progressa-uuid', 'qv_acct1', {
    id: '3B1E2C0A-9F4D-4E2B-8C3A-1D5E6F7A8B9C',
    title: 'Run',
    startTime: '2026-12-05T18:00:00.000Z',
  });
  assert.equal(healthKitRow.apple_health_workout_id, '3B1E2C0A-9F4D-4E2B-8C3A-1D5E6F7A8B9C');
  assert.equal(healthKitRow.strava_activity_id, null);

  const stravaRow = buildWorkoutUpsertRow('progressa-uuid', 'qv_acct1', {
    id: 'merge:abc',
    externalWorkoutId: '9876543210',
    title: 'Ride',
    startTime: '2026-12-05T18:00:00.000Z',
  });
  assert.equal(stravaRow.apple_health_workout_id, null);
  assert.equal(stravaRow.strava_activity_id, '9876543210');
});

test('readSharedWorkoutsWithClient assembles workouts, health metadata and sets into the normalized shape', async () => {
  const client = createFakeClient((state) => {
    if (state.table === 'workouts') {
      return { data: [{ id: 'w1', user_id: 'u1', title: 'Leg day', created_at: '2026-12-01T00:00:00Z', source: 'manual' }], error: null };
    }
    if (state.table === 'workout_health_metadata') {
      return { data: [{ workout_id: 'w1', activity_type: 'Strength Training', health_start: '2026-12-01T00:00:00Z', health_end: '2026-12-01T01:00:00Z' }], error: null };
    }
    if (state.table === 'sets') {
      return {
        data: [{ workout_id: 'w1', exercise_id: 'e1', weight_kg: 100, reps: 8, exercises: { id: 'e1', name: 'Squat' }, workouts: { id: 'w1', title: 'Leg day' } }],
        error: null,
      };
    }
    throw new Error(`unexpected table ${state.table}`);
  });

  const result = await readSharedWorkoutsWithClient(client, 'u1', { limit: 10 });
  assert.equal(result.length, 1);
  assert.equal(result[0].id, 'progressa:w1');
  assert.equal(result[0].progressaDetails.exercises[0].name, 'Squat');

  const workoutsCall = client.calls.find((c) => c.table === 'workouts');
  assert.deepEqual(workoutsCall.ops.find((op) => op[0] === 'eq'), ['eq', 'user_id', 'u1']);
  assert.deepEqual(workoutsCall.ops.find((op) => op[0] === 'is'), ['is', 'quantivita_workout_id', null], 'own workouts left out');
});

test('readSharedWorkoutsWithClient reads a long history in groups small enough for the proxy', async () => {
  const ids = Array.from({ length: ID_CHUNK * 2 + 32 }, (_, index) => `w${index}`);
  const client = createFakeClient(({ table, ops }) => {
    if (table === 'workouts') {
      return { data: ids.map((id) => ({ id, title: id, created_at: '2026-07-01T10:00:00Z' })), error: null };
    }
    const group = ops.find(([op]) => op === 'in')[2];
    assert.ok(group.length <= ID_CHUNK);
    if (table !== 'sets') return { data: [], error: null };
    return {
      data: group.flatMap((id) => [1, 2].map((reps) => ({
        id: `${id}-${reps}`, workout_id: id, exercise_id: 'e1', weight_kg: 50, reps, exercises: { id: 'e1', name: 'Bench Press' },
      }))),
      error: null,
    };
  });
  const result = await readSharedWorkoutsWithClient(client, 'u1', { limit: 200, linkedOnly: false });
  assert.deepEqual(new Set(result.map((workout) => workout.id)), new Set(ids.map((id) => `progressa:${id}`)));
  for (const workout of result) assert.deepEqual(workout.progressaDetails.exercises[0].sets.map((set) => set.reps), [1, 2]);
});

test('readSharedWorkoutsWithClient fails when one group cannot be read', async () => {
  const ids = Array.from({ length: ID_CHUNK + 1 }, (_, index) => `w${index}`);
  const client = createFakeClient(({ table, ops }) => {
    if (table === 'workouts') return { data: ids.map((id) => ({ id })), error: null };
    const last = ops.find(([op]) => op === 'in')[2].includes(ids.at(-1));
    return last ? { data: null, error: { message: '502 Bad Gateway' } } : { data: [], error: null };
  });
  await assert.rejects(readSharedWorkoutsWithClient(client, 'u1', { limit: 200, linkedOnly: false }), { status: 500 });
});

test('readSharedWorkoutsWithClient returns [] when there are no workouts at all', async () => {
  const client = createFakeClient(() => ({ data: [], error: null }));
  const result = await readSharedWorkoutsWithClient(client, 'u1', {});
  assert.deepEqual(result, []);
});

test('readSharedWorkoutsWithClient surfaces a wrapped, status-coded error on query failure', async () => {
  const client = createFakeClient(() => ({ data: null, error: { message: 'JWT expired', code: 'PGRST301' } }));
  await assert.rejects(
    () => readSharedWorkoutsWithClient(client, 'u1', {}),
    (error) => {
      assert.equal(error.status, 401);
      // Classified correctly (401, reconnect message) without leaking the raw "JWT expired"
      // Postgres/PostgREST text to the client — dec11 handoff problem 3.
      assert.doesNotMatch(error.message, /JWT/);
      assert.match(error.message, /reconnect/i);
      return true;
    },
  );
});

test('writeHealthOriginatedWorkoutWithClient inserts a new row when none exists yet, and writes health metadata', async () => {
  const inserted = [];
  const client = createFakeClient((state) => {
    if (state.table === 'workouts' && state.ops.some((op) => op[0] === 'maybeSingle')) {
      return { data: null, error: null }; // no existing row
    }
    if (state.table === 'workouts' && state.ops.some((op) => op[0] === 'insert')) {
      inserted.push(state.ops.find((op) => op[0] === 'insert')[1]);
      return { data: { id: 'pg-workout-1' }, error: null };
    }
    if (state.table === 'workout_health_metadata') {
      return { data: null, error: null };
    }
    throw new Error(`unexpected call: ${state.table} ${JSON.stringify(state.ops)}`);
  });

  const workout = { id: 'health-1', title: 'Evening lift', startTime: '2026-12-05T18:00:00.000Z', durationMinutes: 30 };
  const result = await writeHealthOriginatedWorkoutWithClient(client, 'progressa-uuid', 'qv_acct1', workout);
  assert.equal(result.workoutId, 'pg-workout-1');
  assert.equal(inserted.length, 1);
  assert.equal(inserted[0].quantivita_workout_id, 'health-1');
});

test('writeHealthOriginatedWorkoutWithClient updates the existing row instead of inserting a duplicate', async () => {
  const updates = [];
  const client = createFakeClient((state) => {
    if (state.table === 'workouts' && state.ops.some((op) => op[0] === 'maybeSingle')) {
      return { data: { id: 'pg-workout-existing' }, error: null };
    }
    if (state.table === 'workouts' && state.ops.some((op) => op[0] === 'update')) {
      updates.push(state.ops.find((op) => op[0] === 'update')[1]);
      return { data: null, error: null };
    }
    if (state.table === 'workout_health_metadata') {
      return { data: null, error: null };
    }
    throw new Error(`unexpected call: ${state.table} ${JSON.stringify(state.ops)}`);
  });

  const workout = { id: 'health-1', title: 'Evening lift (retitled)', startTime: '2026-12-05T18:00:00.000Z' };
  const result = await writeHealthOriginatedWorkoutWithClient(client, 'progressa-uuid', 'qv_acct1', workout);
  assert.equal(result.workoutId, 'pg-workout-existing');
  assert.equal(updates.length, 1, 're-running on the same workout updates rather than inserts a second row');
});

test('writeHealthOriginatedWorkoutWithClient skips the health-metadata write when there is no start time', async () => {
  let metadataWriteCount = 0;
  const client = createFakeClient((state) => {
    if (state.table === 'workouts' && state.ops.some((op) => op[0] === 'maybeSingle')) {
      return { data: null, error: null };
    }
    if (state.table === 'workouts' && state.ops.some((op) => op[0] === 'insert')) {
      return { data: { id: 'pg-workout-2' }, error: null };
    }
    if (state.table === 'workout_health_metadata') {
      metadataWriteCount += 1;
      return { data: null, error: null };
    }
    throw new Error(`unexpected call: ${state.table}`);
  });

  await writeHealthOriginatedWorkoutWithClient(client, 'progressa-uuid', 'qv_acct1', { id: 'manual-1', title: 'No timestamp' });
  assert.equal(metadataWriteCount, 0);
});

test('backfillOnLink is a no-op for an unlinked account; its skip rules match Phase 4', async () => {
  // backfillOnLink's own client creation isn't injectable (isSharedDbConfigured() is false
  // in this test env, by design — no real credentials here), so its linked path is covered
  // below by exercising the same shouldSkipWorkout + writeHealthOriginatedWorkoutWithClient
  // composition it uses internally, against the fake client.
  const unlinkedResult = await backfillOnLink('qv_acct1', null, [{ id: 'x' }]);
  assert.deepEqual(unlinkedResult, { migrated: 0, skipped: 0 });

  const migratedIds = [];
  const client = createFakeClient((state) => {
    if (state.table === 'workouts' && state.ops.some((op) => op[0] === 'maybeSingle')) {
      return { data: null, error: null };
    }
    if (state.table === 'workouts' && state.ops.some((op) => op[0] === 'insert')) {
      const row = state.ops.find((op) => op[0] === 'insert')[1];
      migratedIds.push(row.quantivita_workout_id);
      return { data: { id: `pg-${row.quantivita_workout_id}` }, error: null };
    }
    if (state.table === 'workout_health_metadata') {
      return { data: null, error: null };
    }
    throw new Error('unexpected call');
  });

  const workouts = [
    { id: 'progressa:native-1', source: 'progressa' },
    { id: 'ambiguous-1', merge: { sourceWorkoutIds: ['a', 'b'] } },
    { id: 'dup-1', duplicateSources: [{}, {}] },
    { id: 'health-1', title: 'Run' },
    { id: 'health-2', title: 'Lift' },
  ];
  let migrated = 0;
  let skipped = 0;
  for (const workout of workouts) {
    if (shouldSkipWorkout(workout)) { skipped += 1; continue; }
    await writeHealthOriginatedWorkoutWithClient(client, 'progressa-uuid', 'qv_acct1', workout);
    migrated += 1;
  }
  assert.equal(migrated, 2);
  assert.equal(skipped, 3);
  assert.deepEqual(migratedIds.sort(), ['health-1', 'health-2']);
});

test('buildIntegrationUpsertRow converts epoch-seconds expiresAt and defaults metadata', () => {
  const row = buildIntegrationUpsertRow('user-uuid', 'strava', {
    accessToken: 'enc-access', refreshToken: 'enc-refresh', expiresAt: 1_780_000_000, metadata: { athleteId: 42 },
  });
  assert.equal(row.user_id, 'user-uuid');
  assert.equal(row.provider, 'strava');
  assert.equal(row.access_token_encrypted, 'enc-access');
  assert.equal(row.refresh_token_encrypted, 'enc-refresh');
  assert.equal(row.expires_at, new Date(1_780_000_000 * 1000).toISOString());
  assert.deepEqual(row.metadata, { athleteId: 42 });

  const bare = buildIntegrationUpsertRow('qv_acct1', 'strava', {});
  assert.equal(bare.access_token_encrypted, null);
  assert.equal(bare.expires_at, null);
  assert.deepEqual(bare.metadata, {});
});

test('writeIntegrationTokensWithClient upserts on the (user, provider) composite key', async () => {
  const upserts = [];
  const client = createFakeClient((state) => {
    if (state.table === 'quantivita_integrations') {
      upserts.push(state.ops.find((op) => op[0] === 'upsert'));
      return { data: null, error: null };
    }
    throw new Error(`unexpected table ${state.table}`);
  });
  const result = await writeIntegrationTokensWithClient(client, 'user-uuid', 'strava', { accessToken: 'enc-a', expiresAt: 1_780_000_000 });
  assert.deepEqual(result, { userId: 'user-uuid', provider: 'strava' });
  assert.equal(upserts.length, 1);
  assert.deepEqual(upserts[0][2], { onConflict: 'user_id,provider' });
  assert.equal(upserts[0][1].provider, 'strava');
});

test('deleteIntegrationTokensWithClient scopes the delete to user + provider', async () => {
  const client = createFakeClient((state) => {
    if (state.table === 'quantivita_integrations') return { data: null, error: null };
    throw new Error(`unexpected table ${state.table}`);
  });
  const result = await deleteIntegrationTokensWithClient(client, 'user-uuid', 'strava');
  assert.deepEqual(result, { userId: 'user-uuid', provider: 'strava' });
  const call = client.calls.find((c) => c.table === 'quantivita_integrations');
  assert.ok(call.ops.some((op) => op[0] === 'eq' && op[1] === 'user_id' && op[2] === 'user-uuid'));
  assert.ok(call.ops.some((op) => op[0] === 'eq' && op[1] === 'provider' && op[2] === 'strava'));
});

// --- Training-tab write parity (§2.10): direct writes to Progressa's live tables ---

test('buildProgressaWorkoutRow trims the title and defaults it, and defaults start/created time', () => {
  const row = buildProgressaWorkoutRow('prog-user', { title: '  Leg day  ', startTime: '2026-01-01T00:00:00.000Z' });
  assert.equal(row.user_id, 'prog-user');
  assert.equal(row.title, 'Leg day');
  assert.equal(row.start_time, '2026-01-01T00:00:00.000Z');
  assert.equal(row.created_at, '2026-01-01T00:00:00.000Z');

  const bare = buildProgressaWorkoutRow('prog-user', {});
  assert.equal(bare.title, 'Workout');
  assert.ok(bare.start_time);
});

test('createProgressaWorkoutWithClient inserts into workouts scoped to the Progressa user', async () => {
  const client = createFakeClient((state) => {
    if (state.table === 'workouts') {
      const row = state.ops.find((op) => op[0] === 'insert')[1];
      return { data: { id: 'w1', ...row }, error: null };
    }
    throw new Error(`unexpected table ${state.table}`);
  });
  const workout = await createProgressaWorkoutWithClient(client, 'prog-user', { title: 'Push day' });
  assert.equal(workout.id, 'w1');
  assert.equal(workout.user_id, 'prog-user');
  assert.equal(workout.title, 'Push day');
});

test('createProgressaWorkoutWithClient surfaces a clean 409 with the stuck workout, not the raw constraint error', async () => {
  const client = createFakeClient((state) => {
    if (state.ops.some((op) => op[0] === 'insert')) {
      return { data: null, error: { code: '23505', message: 'duplicate key value violates unique constraint "workouts_one_active_per_user"' } };
    }
    if (state.ops.some((op) => op[0] === 'select')) {
      return { data: { id: 'stuck-1', title: 'Push day', start_time: '2026-12-01T10:00:00Z' }, error: null };
    }
    throw new Error(`unexpected ops ${JSON.stringify(state.ops)}`);
  });
  await assert.rejects(
    () => createProgressaWorkoutWithClient(client, 'prog-user', { title: 'Leg day' }),
    (error) => {
      assert.equal(error.status, 409);
      assert.equal(error.code, 'active_workout_exists');
      assert.equal(error.activeWorkout.id, 'stuck-1');
      assert.match(error.message, /Push day/);
      return true;
    },
  );
});

// dec11 handoff problem 3: "nergens in de app ruwe database- of serverteksten tonen" — only
// the one specific 23505/workouts_one_active_per_user case was ever turned into a clean
// message; every other Postgres error (a different constraint, a missing column, a
// permissions error, etc.) still passed error.message/details/hint straight through to the
// client via safeError(). This must come back sanitized instead.
test('safeError never leaks raw Postgres error detail for an unmapped failure', () => {
  const rawPostgresError = {
    message: 'duplicate key value violates unique constraint "sets_workout_exercise_block_id_sort_order_key"',
    details: 'Key (workout_exercise_block_id, sort_order)=(abc-123, 2) already exists.',
    hint: null,
    code: '23505',
  };
  const message = safeError(rawPostgresError);
  assert.ok(!message.includes('workout_exercise_block_id'));
  assert.ok(!message.includes('abc-123'));
  assert.ok(!message.includes('sets_workout_exercise_block_id_sort_order_key'));
});

test('finishProgressaWorkoutWithClient surfaces a failed Supabase update as a safe message, not raw Postgres text', async () => {
  const client = createFakeClient((state) => {
    if (state.ops.some((op) => op[0] === 'update')) {
      return {
        data: null,
        error: {
          message: 'column "end_time" of relation "workouts" does not exist',
          details: null, hint: 'Perhaps you meant to reference the column "workouts.start_time".', code: '42703',
        },
      };
    }
    if (state.ops.some((op) => op[0] === 'select')) return { data: { id: 'w1' }, error: null };
    throw new Error(`unexpected ops ${JSON.stringify(state.ops)}`);
  });
  await assert.rejects(
    () => finishProgressaWorkoutWithClient(client, 'prog-user', 'w1', {}),
    (error) => {
      assert.ok(!error.message.includes('relation "workouts"'));
      assert.ok(!error.message.includes('42703'));
      return true;
    },
  );
});

test('finishProgressaWorkoutWithClient sets end_time, scoped to id + user_id', async () => {
  const client = createFakeClient((state) => {
    // Order matters: the update call also chains .select(...).single() to return the
    // updated row, so it must be checked before the plain ownership-check select.
    if (state.ops.some((op) => op[0] === 'update')) {
      const update = state.ops.find((op) => op[0] === 'update')[1];
      return { data: { id: 'w1', user_id: 'prog-user', end_time: update.end_time }, error: null };
    }
    if (state.ops.some((op) => op[0] === 'select')) return { data: { id: 'w1' }, error: null };
    throw new Error(`unexpected ops ${JSON.stringify(state.ops)}`);
  });
  const finished = await finishProgressaWorkoutWithClient(client, 'prog-user', 'w1', { endTime: '2026-12-10T18:00:00Z' });
  assert.equal(finished.end_time, '2026-12-10T18:00:00Z');
  const updateCall = client.calls.find((c) => c.ops.some((op) => op[0] === 'update'));
  assert.ok(updateCall.ops.some((op) => op[0] === 'eq' && op[1] === 'id' && op[2] === 'w1'));
  assert.ok(updateCall.ops.some((op) => op[0] === 'eq' && op[1] === 'user_id' && op[2] === 'prog-user'));
});

test('finishProgressaWorkoutWithClient rejects a workout that is not the caller\'s', async () => {
  const client = createFakeClient((state) => {
    if (state.ops.some((op) => op[0] === 'select')) return { data: null, error: null };
    throw new Error(`unexpected ops ${JSON.stringify(state.ops)}`);
  });
  await assert.rejects(
    () => finishProgressaWorkoutWithClient(client, 'prog-user', 'not-mine', {}),
    (error) => { assert.equal(error.status, 404); return true; },
  );
});

test('deleteProgressaWorkoutWithClient scopes the delete to id + user_id', async () => {
  const client = createFakeClient((state) => {
    if (state.table === 'workouts') return { data: null, error: null };
    throw new Error(`unexpected table ${state.table}`);
  });
  await deleteProgressaWorkoutWithClient(client, 'prog-user', 'w1');
  const call = client.calls.find((c) => c.table === 'workouts');
  assert.ok(call.ops.some((op) => op[0] === 'eq' && op[1] === 'id' && op[2] === 'w1'));
  assert.ok(call.ops.some((op) => op[0] === 'eq' && op[1] === 'user_id' && op[2] === 'prog-user'));
});

test('searchProgressaExercisesWithClient mirrors ProgressaClient.fetchExercises\'s filters', async () => {
  const client = createFakeClient((state) => {
    if (state.table === 'exercises_visible_for_me') return { data: [{ id: 'e1', name: 'Bench Press' }], error: null };
    throw new Error(`unexpected table ${state.table}`);
  });
  const results = await searchProgressaExercisesWithClient(client, 'prog-user', 'bench');
  assert.deepEqual(results, [{ id: 'e1', name: 'Bench Press' }]);
  const call = client.calls.find((c) => c.table === 'exercises_visible_for_me');
  assert.ok(call.ops.some((op) => op[0] === 'eq' && op[1] === 'is_active' && op[2] === true));
  assert.ok(call.ops.some((op) => op[0] === 'or' && op[1].includes('prog-user')));
  assert.ok(call.ops.some((op) => op[0] === 'ilike' && op[1] === 'name' && op[2] === '%bench%'));

  const unfiltered = createFakeClient(() => ({ data: [], error: null }));
  await searchProgressaExercisesWithClient(unfiltered, 'prog-user', '  ');
  assert.ok(!unfiltered.calls[0].ops.some((op) => op[0] === 'ilike'));
});

test('buildProgressaCustomExerciseRow trims the name and defaults weight type', () => {
  const row = buildProgressaCustomExerciseRow('prog-user', { name: '  Cable Fly  ' });
  assert.equal(row.name, 'Cable Fly');
  assert.equal(row.user_id, 'prog-user');
  assert.equal(row.is_builtin, false);
  assert.equal(row.weight_type, 'standard');
});

test('createProgressaCustomExerciseWithClient rejects a blank name without touching the client', async () => {
  const client = createFakeClient(() => { throw new Error('should not be called'); });
  await assert.rejects(() => createProgressaCustomExerciseWithClient(client, 'prog-user', { name: '   ' }), /name is required/);
});

test('createProgressaCustomExerciseWithClient inserts a non-builtin exercise for this user', async () => {
  const client = createFakeClient((state) => {
    if (state.table === 'exercises') return { data: { id: 'ex1', name: 'Cable Fly', is_builtin: false, weight_type: 'standard' }, error: null };
    throw new Error(`unexpected table ${state.table}`);
  });
  const exercise = await createProgressaCustomExerciseWithClient(client, 'prog-user', { name: 'Cable Fly' });
  assert.equal(exercise.id, 'ex1');
});

test('buildProgressaSetRow carries the set input through with base_weight_kg left null', () => {
  const row = buildProgressaSetRow('prog-user', {
    workoutId: 'w1', exerciseId: 'e1', exerciseBlockId: 'b1',
    set: { weightKg: 60, reps: 8, rir: 2, side: null, isWarmup: false },
  });
  assert.equal(row.user_id, 'prog-user');
  assert.equal(row.workout_id, 'w1');
  assert.equal(row.exercise_block_id, 'b1');
  assert.equal(row.base_weight_kg, null);
  assert.equal(row.weight_kg, 60);
  assert.equal(row.is_warmup, false);
});

test('addProgressaExerciseWithClient refuses to add to a workout owned by another account', async () => {
  const client = createFakeClient((state) => {
    if (state.table === 'workouts') return { data: null, error: null };
    throw new Error('should not reach another table once ownership fails');
  });
  await assert.rejects(
    () => addProgressaExerciseWithClient(client, 'prog-user', { workoutId: 'not-mine', exerciseId: 'e1', sets: [] }),
    /not found/,
  );
});

test('addProgressaExerciseWithClient adds the block then each set, in order', async () => {
  const inserts = [];
  const client = createFakeClient((state) => {
    if (state.table === 'workouts') return { data: { id: 'w1' }, error: null };
    if (state.table === 'workout_exercise_blocks' && state.ops.some((op) => op[0] === 'insert')) {
      return { data: { id: 'b1', workout_id: 'w1', exercise_id: 'e1', sort_order: 0 }, error: null };
    }
    if (state.table === 'workout_exercise_blocks') return { data: null, error: null };
    if (state.table === 'workout_exercise_block_order') return { data: null, error: null };
    if (state.table === 'sets') {
      const row = state.ops.find((op) => op[0] === 'insert')[1];
      inserts.push(row);
      return { data: { id: `set${inserts.length}`, ...row }, error: null };
    }
    throw new Error(`unexpected table ${state.table}`);
  });
  const result = await addProgressaExerciseWithClient(client, 'prog-user', {
    workoutId: 'w1', exerciseId: 'e1', sortOrder: 0,
    sets: [{ weightKg: 40, reps: 10 }, { weightKg: 40, reps: 8 }],
  });
  assert.equal(result.block.id, 'b1');
  assert.equal(result.sets.length, 2);
  assert.equal(inserts.length, 2);
  assert.ok(inserts.every((row) => row.exercise_block_id === 'b1' && row.workout_id === 'w1'));
});

test('addProgressaExerciseWithClient never reuses the position of an exercise the workout already has', async () => {
  const positions = [];
  const run = async (lastPosition, requested) => {
    const client = createFakeClient((state) => {
      if (state.table === 'workouts') return { data: { id: 'w1' }, error: null };
      if (state.table === 'workout_exercise_blocks') {
        const insert = state.ops.find((op) => op[0] === 'insert');
        if (!insert) return { data: lastPosition === null ? null : { sort_order: lastPosition }, error: null };
        positions.push(insert[1].sort_order);
        return { data: { id: 'b1', ...insert[1] }, error: null };
      }
      if (state.table === 'workout_exercise_block_order') {
        positions.push(state.ops.find((op) => op[0] === 'upsert')[1].sort_order);
        return { data: null, error: null };
      }
      throw new Error(`unexpected table ${state.table}`);
    });
    await addProgressaExerciseWithClient(client, 'prog-user', { workoutId: 'w1', exerciseId: 'e1', sortOrder: requested, sets: [] });
  };
  await run(2, 0); // resumed on another device: the app knows no exercises, the workout has three
  await run(1, 2); // the usual case: the app's own count is already the next position
  await run(null, undefined); // first exercise, no position sent
  assert.deepEqual(positions, [3, 3, 2, 2, 0, 0]);
});

test('addProgressaExerciseWithClient rolls the exercise block back if a set insert fails', async () => {
  let blockDeleted = false;
  const client = createFakeClient((state) => {
    if (state.table === 'workouts') return { data: { id: 'w1' }, error: null };
    if (state.table === 'workout_exercise_blocks') {
      if (state.ops.some((op) => op[0] === 'insert')) return { data: { id: 'b1', workout_id: 'w1', exercise_id: 'e1' }, error: null };
      if (state.ops.some((op) => op[0] === 'delete')) { blockDeleted = true; return { data: null, error: null }; }
      return { data: null, error: null };
    }
    if (state.table === 'workout_exercise_block_order') return { data: null, error: null };
    if (state.table === 'sets') return { data: null, error: { message: 'insert failed' } };
    throw new Error(`unexpected table ${state.table}`);
  });
  // The rejection's own message is now always the generic safe text (dec11 handoff problem
  // 3) — what this test actually verifies is that the failed write still triggers rollback.
  await assert.rejects(
    () => addProgressaExerciseWithClient(client, 'prog-user', { workoutId: 'w1', exerciseId: 'e1', sets: [{ reps: 5 }] }),
  );
  assert.equal(blockDeleted, true);
});

test('updateProgressaSetWithClient scopes the update to id + user_id', async () => {
  const client = createFakeClient((state) => {
    if (state.table === 'sets') return { data: { id: 'set1', weight_kg: 50, reps: 8 }, error: null };
    throw new Error(`unexpected table ${state.table}`);
  });
  const set = await updateProgressaSetWithClient(client, 'prog-user', 'set1', { weightKg: 50, reps: 8 });
  assert.equal(set.id, 'set1');
  const call = client.calls.find((c) => c.table === 'sets');
  assert.ok(call.ops.some((op) => op[0] === 'eq' && op[1] === 'id' && op[2] === 'set1'));
  assert.ok(call.ops.some((op) => op[0] === 'eq' && op[1] === 'user_id' && op[2] === 'prog-user'));
});

test('deleteProgressaSetWithClient scopes the delete to id + user_id', async () => {
  const client = createFakeClient((state) => {
    if (state.table === 'sets') return { data: null, error: null };
    throw new Error(`unexpected table ${state.table}`);
  });
  const result = await deleteProgressaSetWithClient(client, 'prog-user', 'set1');
  assert.deepEqual(result, { setId: 'set1' });
});

test('updateProgressaWorkoutWithClient rejects a workout that is not the caller\'s', async () => {
  const client = createFakeClient((state) => {
    if (state.ops.some((op) => op[0] === 'maybeSingle')) return { data: null, error: null };
    throw new Error(`unexpected ops ${JSON.stringify(state.ops)}`);
  });
  await assert.rejects(
    () => updateProgressaWorkoutWithClient(client, 'prog-user', 'not-mine', { title: 'New' }),
    (error) => { assert.equal(error.status, 404); return true; },
  );
});

test('updateProgressaWorkoutWithClient only sends the fields that were actually passed', async () => {
  const client = createFakeClient((state) => {
    if (state.ops.some((op) => op[0] === 'maybeSingle')) return { data: { id: 'w1' }, error: null };
    if (state.ops.some((op) => op[0] === 'update')) {
      const update = state.ops.find((op) => op[0] === 'update')[1];
      return { data: { id: 'w1', user_id: 'prog-user', ...update }, error: null };
    }
    throw new Error(`unexpected ops ${JSON.stringify(state.ops)}`);
  });
  const updated = await updateProgressaWorkoutWithClient(client, 'prog-user', 'w1', { title: '  Evening run  ' });
  assert.equal(updated.title, 'Evening run');
  const updateCall = client.calls.find((c) => c.ops.some((op) => op[0] === 'update'));
  const update = updateCall.ops.find((op) => op[0] === 'update')[1];
  assert.deepEqual(Object.keys(update), ['title']);
  assert.ok(updateCall.ops.some((op) => op[0] === 'eq' && op[1] === 'id' && op[2] === 'w1'));
  assert.ok(updateCall.ops.some((op) => op[0] === 'eq' && op[1] === 'user_id' && op[2] === 'prog-user'));
});

test('updateProgressaWorkoutWithClient sends start/end time fields when passed', async () => {
  const client = createFakeClient((state) => {
    if (state.ops.some((op) => op[0] === 'maybeSingle')) return { data: { id: 'w1' }, error: null };
    if (state.ops.some((op) => op[0] === 'update')) {
      const update = state.ops.find((op) => op[0] === 'update')[1];
      return { data: { id: 'w1', ...update }, error: null };
    }
    throw new Error(`unexpected ops ${JSON.stringify(state.ops)}`);
  });
  const updated = await updateProgressaWorkoutWithClient(client, 'prog-user', 'w1', {
    startTime: '2026-12-10T18:00:00Z', endTime: '2026-12-10T19:00:00Z',
  });
  assert.equal(updated.start_time, '2026-12-10T18:00:00Z');
  assert.equal(updated.end_time, '2026-12-10T19:00:00Z');
});

test('deleteProgressaExerciseBlockWithClient deletes the block\'s sets, its order row, then the block itself', async () => {
  const deletedTables = [];
  const client = createFakeClient((state) => {
    if (state.ops.some((op) => op[0] === 'maybeSingle')) return { data: { id: 'w1' }, error: null };
    if (state.ops.some((op) => op[0] === 'delete')) { deletedTables.push(state.table); return { data: null, error: null }; }
    throw new Error(`unexpected ops ${JSON.stringify(state.ops)}`);
  });
  const result = await deleteProgressaExerciseBlockWithClient(client, 'prog-user', 'w1', 'b1');
  assert.deepEqual(result, { blockId: 'b1' });
  assert.deepEqual(deletedTables, ['sets', 'workout_exercise_block_order', 'workout_exercise_blocks']);
  const setsCall = client.calls.find((c) => c.table === 'sets' && c.ops.some((op) => op[0] === 'delete'));
  assert.ok(setsCall.ops.some((op) => op[0] === 'eq' && op[1] === 'exercise_block_id' && op[2] === 'b1'));
  assert.ok(setsCall.ops.some((op) => op[0] === 'eq' && op[1] === 'user_id' && op[2] === 'prog-user'));
});

test('deleteProgressaExerciseBlockWithClient rejects a workout that is not the caller\'s', async () => {
  const client = createFakeClient((state) => {
    if (state.ops.some((op) => op[0] === 'maybeSingle')) return { data: null, error: null };
    throw new Error('should not reach any table once ownership fails');
  });
  await assert.rejects(
    () => deleteProgressaExerciseBlockWithClient(client, 'prog-user', 'not-mine', 'b1'),
    (error) => { assert.equal(error.status, 404); return true; },
  );
});

test('reorderProgressaExerciseBlocksWithClient writes sort_order on each block and its order row, in the given order', async () => {
  const blockUpdates = [];
  const orderUpserts = [];
  const client = createFakeClient((state) => {
    if (state.ops.some((op) => op[0] === 'maybeSingle')) return { data: { id: 'w1' }, error: null };
    if (state.table === 'workout_exercise_blocks' && state.ops.some((op) => op[0] === 'update')) {
      blockUpdates.push(state.ops.find((op) => op[0] === 'update')[1]);
      return { data: null, error: null };
    }
    if (state.table === 'workout_exercise_block_order') {
      orderUpserts.push(state.ops.find((op) => op[0] === 'upsert')[1]);
      return { data: null, error: null };
    }
    throw new Error(`unexpected ops ${JSON.stringify(state.ops)}`);
  });
  const result = await reorderProgressaExerciseBlocksWithClient(client, 'prog-user', 'w1', ['b2', 'b1']);
  assert.deepEqual(result, { workoutId: 'w1', blockIds: ['b2', 'b1'] });
  assert.deepEqual(blockUpdates, [{ sort_order: 0 }, { sort_order: 1 }]);
  assert.deepEqual(orderUpserts, [
    { workout_id: 'w1', exercise_block_id: 'b2', sort_order: 0 },
    { workout_id: 'w1', exercise_block_id: 'b1', sort_order: 1 },
  ]);
});

test('readProgressaWorkoutDetailWithClient rejects a workout that is not the caller\'s', async () => {
  const client = createFakeClient((state) => {
    if (state.table === 'workouts') return { data: null, error: null };
    throw new Error('should not reach any other table once the workout lookup fails');
  });
  await assert.rejects(
    () => readProgressaWorkoutDetailWithClient(client, 'prog-user', 'not-mine'),
    (error) => { assert.equal(error.status, 404); return true; },
  );
});

test('readProgressaWorkoutDetailWithClient groups sets under their exercise block, each carrying its real id', async () => {
  const client = createFakeClient((state) => {
    if (state.table === 'workouts') return { data: { id: 'w1', title: 'Push day' }, error: null };
    if (state.table === 'workout_exercise_blocks') {
      return {
        data: [
          { id: 'b1', exercise_id: 'e1', sort_order: 0, exercises: { id: 'e1', name: 'Bench Press' } },
          { id: 'b2', exercise_id: 'e2', sort_order: 1, exercises: { id: 'e2', name: 'Shoulder Press' } },
        ],
        error: null,
      };
    }
    if (state.table === 'sets') {
      return {
        data: [
          { id: 'set1', exercise_block_id: 'b1', weight_kg: 80, reps: 10, rir: 2, side: null, is_warmup: false },
          { id: 'set2', exercise_block_id: 'b1', weight_kg: 80, reps: 8, rir: 1, side: null, is_warmup: false },
          { id: 'set3', exercise_block_id: 'b2', weight_kg: 20, reps: 12, rir: 3, side: null, is_warmup: false },
        ],
        error: null,
      };
    }
    throw new Error(`unexpected table ${state.table}`);
  });
  const detail = await readProgressaWorkoutDetailWithClient(client, 'prog-user', 'w1');
  assert.equal(detail.workout.title, 'Push day');
  assert.equal(detail.exercises.length, 2);
  assert.equal(detail.exercises[0].blockId, 'b1');
  assert.equal(detail.exercises[0].exerciseName, 'Bench Press');
  assert.deepEqual(detail.exercises[0].sets.map((s) => s.id), ['set1', 'set2']);
  assert.equal(detail.exercises[1].sets.length, 1);
  assert.equal(detail.exercises[1].sets[0].id, 'set3');
});

test('replaceProgressaExerciseWithClient updates the block and its sets to the new exercise', async () => {
  const setsUpdates = [];
  const client = createFakeClient((state) => {
    if (state.ops.some((op) => op[0] === 'maybeSingle')) return { data: { id: 'w1' }, error: null };
    if (state.table === 'workout_exercise_blocks' && state.ops.some((op) => op[0] === 'update')) {
      return { data: { id: 'b1', workout_id: 'w1', exercise_id: 'e2', sort_order: 0 }, error: null };
    }
    if (state.table === 'sets' && state.ops.some((op) => op[0] === 'update')) {
      setsUpdates.push(state.ops.find((op) => op[0] === 'update')[1]);
      return { data: null, error: null };
    }
    throw new Error(`unexpected ops ${JSON.stringify(state.ops)}`);
  });
  const block = await replaceProgressaExerciseWithClient(client, 'prog-user', 'w1', 'b1', 'e2');
  assert.equal(block.exercise_id, 'e2');
  assert.deepEqual(setsUpdates, [{ exercise_id: 'e2' }]);
  const setsCall = client.calls.find((c) => c.table === 'sets');
  assert.ok(setsCall.ops.some((op) => op[0] === 'eq' && op[1] === 'exercise_block_id' && op[2] === 'b1'));
});

test('buildManualHealthLinkRow uses the Health workout\'s exact times and metrics', () => {
  const row = buildManualHealthLinkRow('w1', {
    typeCode: 20, startTime: '2026-12-21T07:00:00Z', endTime: '2026-12-21T07:45:30Z',
    energyKcal: 310, averageHeartRate: 118, maxHeartRate: 162, distanceMeters: '',
  });
  assert.equal(row.workout_id, 'w1');
  assert.equal(row.activity_type, '20');
  assert.equal(row.health_start, '2026-12-21T07:00:00.000Z');
  assert.equal(row.health_end, '2026-12-21T07:45:30.000Z');
  assert.equal(row.duration_secs, 2730);
  assert.equal(row.calories, 310);
  assert.equal(row.avg_heart_rate, 118);
  assert.equal(row.distance_m, null);
});

test('buildManualHealthLinkRow rejects missing or reversed times with a 400', () => {
  assert.throws(() => buildManualHealthLinkRow('w1', {}), (error) => error.status === 400);
  assert.throws(
    () => buildManualHealthLinkRow('w1', { startTime: '2026-12-21T08:00:00Z', endTime: '2026-12-21T07:00:00Z' }),
    (error) => error.status === 400,
  );
});

test('linkProgressaWorkoutHealthWithClient checks ownership, then upserts the link', async () => {
  const client = createFakeClient((state) => {
    if (state.table === 'workouts') return { data: { id: 'w1' }, error: null };
    if (state.table === 'workout_health_metadata') return { data: null, error: null };
    throw new Error(`unexpected ${state.table}`);
  });
  await linkProgressaWorkoutHealthWithClient(client, 'prog-user', 'w1', {
    startTime: '2026-12-21T07:00:00Z', endTime: '2026-12-21T07:45:00Z',
  });
  assert.deepEqual(client.calls.map((call) => call.table), ['workouts', 'workout_health_metadata']);
  assert.ok(client.calls[0].ops.some((op) => op[0] === 'eq' && op[1] === 'user_id' && op[2] === 'prog-user'));
  const upsert = client.calls[1].ops.find((op) => op[0] === 'upsert');
  assert.equal(upsert[1].workout_id, 'w1');
  assert.deepEqual(upsert[2], { onConflict: 'workout_id' });
});

test('linkProgressaWorkoutHealthWithClient refuses another user\'s workout', async () => {
  const client = createFakeClient(() => ({ data: null, error: null }));
  await assert.rejects(
    () => linkProgressaWorkoutHealthWithClient(client, 'prog-user', 'w2', {
      startTime: '2026-12-21T07:00:00Z', endTime: '2026-12-21T07:45:00Z',
    }),
    (error) => error.status === 404,
  );
  assert.equal(client.calls.some((call) => call.table === 'workout_health_metadata'), false);
});

test('unlinkProgressaWorkoutHealthWithClient deletes only that workout\'s link', async () => {
  const client = createFakeClient((state) => (state.table === 'workouts' ? { data: { id: 'w1' }, error: null } : { data: null, error: null }));
  await unlinkProgressaWorkoutHealthWithClient(client, 'prog-user', 'w1');
  const remove = client.calls.find((call) => call.table === 'workout_health_metadata');
  assert.ok(remove.ops.some((op) => op[0] === 'delete'));
  assert.ok(remove.ops.some((op) => op[0] === 'eq' && op[1] === 'workout_id' && op[2] === 'w1'));
});

test('a workout without sets comes back with no exercises and its real duration', () => {
  const workout = {
    id: 'empty-1', title: 'Workout', created_at: '2026-12-21T10:05:00Z',
    start_time: '2026-12-21T10:05:00Z', end_time: '2026-12-21T10:47:30Z',
  };
  const [result] = normalizeProgressaWorkouts(buildNormalizeInputRows([], [workout], new Map()));
  assert.equal(result.id, 'progressa:empty-1');
  assert.equal(result.durationMinutes, 42);
  assert.equal(result.progressaDetails.exerciseCount, 0);
  assert.equal(result.progressaDetails.totalSets, 0);
});

// 29-12-2026: 28 sets over 10 exercises in 53 minutes came back without a duration, so the
// app fell back on its sets-based estimate and showed 110 min.
test('a finished workout with sets comes back with its real duration', () => {
  const workout = {
    id: 'w1', title: 'Hip Thrust', created_at: '2026-12-29T09:55:20Z',
    start_time: '2026-12-29T09:55:24Z', end_time: '2026-12-29T10:49:04Z',
  };
  // The set query embeds the workout without its times.
  const embedded = { id: 'w1', title: 'Hip Thrust', created_at: workout.created_at };
  const setRows = [1, 2].map((n) => ({
    workout_id: 'w1', exercise_id: 'e1', weight_kg: 80, reps: 10, workouts: embedded, exercises: { id: 'e1', name: `Hip Thrust ${n}` },
  }));
  const [finished] = normalizeProgressaWorkouts(buildNormalizeInputRows(setRows, [workout], new Map()));
  assert.equal(finished.durationMinutes, 53);
  assert.equal(finished.progressaDetails.totalSets, 2);

  const [open] = normalizeProgressaWorkouts(buildNormalizeInputRows(setRows, [{ ...workout, end_time: null }], new Map()));
  assert.equal(open.durationMinutes, 0, 'an open workout has no duration yet');
});

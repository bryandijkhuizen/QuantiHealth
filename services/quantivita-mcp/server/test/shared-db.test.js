import assert from 'node:assert/strict';
import test from 'node:test';
import {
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
  assert.equal(row.quantivita_account_id, 'qv_acct1');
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
      assert.match(error.message, /JWT expired/);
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
  const row = buildIntegrationUpsertRow('qv_acct1', 'strava', {
    accessToken: 'enc-access', refreshToken: 'enc-refresh', expiresAt: 1_780_000_000, metadata: { athleteId: 42 },
  });
  assert.equal(row.quantivita_account_id, 'qv_acct1');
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

test('writeIntegrationTokensWithClient upserts on the (account, provider) composite key', async () => {
  const upserts = [];
  const client = createFakeClient((state) => {
    if (state.table === 'quantivita_integrations') {
      upserts.push(state.ops.find((op) => op[0] === 'upsert'));
      return { data: null, error: null };
    }
    throw new Error(`unexpected table ${state.table}`);
  });
  const result = await writeIntegrationTokensWithClient(client, 'qv_acct1', 'strava', { accessToken: 'enc-a', expiresAt: 1_780_000_000 });
  assert.deepEqual(result, { accountId: 'qv_acct1', provider: 'strava' });
  assert.equal(upserts.length, 1);
  assert.deepEqual(upserts[0][2], { onConflict: 'quantivita_account_id,provider' });
  assert.equal(upserts[0][1].provider, 'strava');
});

test('deleteIntegrationTokensWithClient scopes the delete to account + provider', async () => {
  const client = createFakeClient((state) => {
    if (state.table === 'quantivita_integrations') return { data: null, error: null };
    throw new Error(`unexpected table ${state.table}`);
  });
  const result = await deleteIntegrationTokensWithClient(client, 'qv_acct1', 'strava');
  assert.deepEqual(result, { accountId: 'qv_acct1', provider: 'strava' });
  const call = client.calls.find((c) => c.table === 'quantivita_integrations');
  assert.ok(call.ops.some((op) => op[0] === 'eq' && op[1] === 'quantivita_account_id' && op[2] === 'qv_acct1'));
  assert.ok(call.ops.some((op) => op[0] === 'eq' && op[1] === 'provider' && op[2] === 'strava'));
});

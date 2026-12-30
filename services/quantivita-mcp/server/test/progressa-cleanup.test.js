import assert from 'node:assert/strict';
import test from 'node:test';
import { cleanUpProgressa, startProgressaCleanup } from '../src/progressa-cleanup.js';

function fakeClient({ photos = [], removeError = null, claimError = null } = {}) {
  const calls = [];
  return {
    calls,
    rpc: async (name) => {
      calls.push(name);
      return name === 'progressa_claim_unused_photos' ? { data: photos, error: claimError } : { data: 2, error: null };
    },
    storage: { from: (bucket) => ({ remove: async (paths) => { calls.push([bucket, paths]); return { data: [], error: removeError }; } }) },
  };
}

test('only the photos that the database names are deleted, and only from post-photos', async () => {
  const client = fakeClient({ photos: ['u/a.jpg', 'u/b.jpg'] });
  assert.deepEqual(await cleanUpProgressa({ client }), { photos: 2, reports: 2 });
  assert.deepEqual(client.calls, ['progressa_claim_unused_photos', ['post-photos', ['u/a.jpg', 'u/b.jpg']], 'progressa_purge_reports']);
});

test('without unused photos the storage is left alone', async () => {
  const client = fakeClient();
  await cleanUpProgressa({ client });
  assert.deepEqual(client.calls, ['progressa_claim_unused_photos', 'progressa_purge_reports']);
});

test('nothing is deleted when the database does not answer, and a failure is reported once', async () => {
  const client = fakeClient({ photos: ['u/a.jpg'], claimError: new Error('down') });
  const failures = [];
  const stop = startProgressaCleanup({ client: () => client, onFailure: (error) => failures.push(error.message), intervalMs: 1 });
  while (client.calls.length < 3) await new Promise((resolve) => { setTimeout(resolve, 2); });
  stop();
  assert.deepEqual(failures, ['down']);
  assert.ok(client.calls.every((call) => call === 'progressa_claim_unused_photos'));
  await assert.rejects(cleanUpProgressa({ client: fakeClient({ photos: ['u/a.jpg'], removeError: new Error('storage') }) }), /storage/);
});

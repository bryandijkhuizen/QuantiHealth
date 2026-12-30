// Deletes what Progressa no longer needs. The database decides what that is, with its waiting times
// (migration 20270103): photos that no post uses, and reports that were handled long ago.

const PHOTOS = 'post-photos';

/** One round. Files go through the storage API, so the file itself goes too and not only its row. */
export async function cleanUpProgressa({ client, limit = 50 }) {
  const { data: photos, error } = await client.rpc('progressa_claim_unused_photos', { p_limit: limit });
  if (error) throw error;
  if (photos?.length) {
    const { error: failed } = await client.storage.from(PHOTOS).remove(photos);
    if (failed) throw failed; // the database hands them out again later
  }
  const { data: reports, error: purgeFailed } = await client.rpc('progressa_purge_reports');
  if (purgeFailed) throw purgeFailed;
  return { photos: photos?.length || 0, reports: reports || 0 };
}

export function startProgressaCleanup({ client, onFailure = () => {}, intervalMs = 10 * 60_000 }) {
  let timer;
  let stopped = false;
  let failing = false;
  const round = async () => {
    try {
      await cleanUpProgressa({ client: client() });
      failing = false;
    } catch (error) {
      if (!failing) onFailure(error); // once per outage
      failing = true;
    }
    if (stopped) return;
    timer = setTimeout(round, intervalMs);
    timer.unref();
  };
  round();
  return () => { stopped = true; clearTimeout(timer); };
}

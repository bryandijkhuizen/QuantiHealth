// Push messages for Progressa. The database makes the notifications and decides who may get a push
// (settings, blocks, mutes: progressa_claim_pushes in migration 20270102). This only delivers them.

const ACTIONS = {
  post_like: 'liked your post',
  comment_like: 'liked your comment',
  post_comment: 'commented on your post',
  comment_reply: 'replied to your comment',
  mention: 'mentioned you',
  follow_request: 'wants to follow you',
  follow_accepted: 'started following you', // of a public account; the old app reads it this way too
  follow_approved: 'accepted your follow request',
};

// From Progressa itself. The reason is in the app, not on a lock screen.
const NOTICES = {
  moderation_report: 'New report to review',
  moderation_hidden: 'We made a decision about something of yours. Open Progressa to read it.',
  moderation_restored: 'Something of yours is visible again',
  report_handled: 'We looked at your report',
};

function alertFor(row) {
  if (NOTICES[row.type]) return { body: NOTICES[row.type] };
  const action = ACTIONS[row.type];
  if (!action) return null;
  const line = `${(row.actor_name || '').trim() || 'Someone'} ${action}`;
  const preview = (row.preview || '').trim();
  return preview ? { title: line, body: preview } : { body: line };
}

export function pushPayload(row) {
  const alert = alertFor(row);
  if (!alert) return null;
  return {
    aps: {
      alert,
      badge: Math.max(0, Number(row.unread) || 0),
      sound: 'default',
      'thread-id': row.post_id || row.type,
    },
    notification_id: row.notification_id,
    type: row.type,
    ...(row.post_id ? { post_id: row.post_id } : {}),
    ...(row.comment_id ? { comment_id: row.comment_id } : {}),
    ...(row.actor_id ? { actor_id: row.actor_id } : {}),
  };
}

/** Delivers what is waiting, once. Several servers can do this at the same time: a claim is for one. */
export async function deliverPushes({ client, sender, limit = 50, now = Date.now }) {
  const { data, error } = await client.rpc('progressa_claim_pushes', { p_limit: limit });
  if (error) throw error;
  const counts = { claimed: (data || []).length, sent: 0, dead: 0, retry: 0, refused: 0 };
  const reasons = new Set();
  await Promise.all((data || []).map(async (row) => {
    const payload = pushPayload(row);
    const devices = payload ? row.devices || [] : [];
    const results = await Promise.all(devices.map(async (device) => {
      const outcome = await sender.send({
        token: device.token, environment: device.environment, payload,
        collapseId: row.notification_id, expiresAt: now() + 24 * 60 * 60 * 1000,
      });
      counts[outcome.result] += 1;
      if (outcome.reason) reasons.add(outcome.reason);
      return { ...outcome, token: device.token };
    }));
    const { error: failed } = await client.rpc('progressa_finish_push', {
      p_notification_id: row.notification_id,
      p_done: !results.some(({ result }) => result === 'retry'),
      p_dead_tokens: results.filter(({ result }) => result === 'dead').map(({ token }) => token),
    });
    if (failed) throw failed;
  }));
  return { ...counts, reasons: [...reasons] };
}

export function startPushDelivery({ client, sender, onResult = () => {}, onFailure = () => {}, intervalMs = 10_000 }) {
  let timer;
  let stopped = false;
  let failures = 0;
  const round = async () => {
    try {
      const result = await deliverPushes({ client: client(), sender });
      failures = 0;
      if (result.refused || result.retry) onResult(result);
    } catch (error) {
      failures += 1;
      if (failures === 1) onFailure(error); // once per outage, not every ten seconds
    }
    if (stopped) return;
    timer = setTimeout(round, intervalMs * Math.min(2 ** failures, 60));
    timer.unref();
  };
  round();
  return () => { stopped = true; clearTimeout(timer); };
}

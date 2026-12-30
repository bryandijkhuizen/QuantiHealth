// Sends one push message to Apple (APNs over HTTP/2), signed with the team's .p8 key.
import http2 from 'node:http2';
import { importPKCS8, SignJWT } from 'jose';

const ORIGINS = { production: 'https://api.push.apple.com', sandbox: 'https://api.sandbox.push.apple.com' };
// Apple refuses a token older than an hour, and one that is renewed more than once in 20 minutes.
const TOKEN_LIFETIME_MS = 45 * 60 * 1000;
const DEAD_TOKEN_REASONS = new Set(['BadDeviceToken', 'Unregistered', 'DeviceTokenNotForTopic', 'ExpiredToken']);

export function apnsConfig(env = process.env) {
  const config = {
    // A .env file holds the key on one line, with \n for each line break.
    key: (env.PROGRESSA_APNS_KEY || '').replaceAll('\\n', '\n').trim(),
    keyId: env.PROGRESSA_APNS_KEY_ID || '',
    teamId: env.PROGRESSA_APNS_TEAM_ID || '',
    topic: env.PROGRESSA_APNS_TOPIC || 'com.bryandijkh.progressa',
  };
  return config.key && config.keyId && config.teamId ? config : null;
}

export function createApnsSender({ key, keyId, teamId, topic, origins = ORIGINS, timeoutMs = 10_000, now = Date.now }) {
  const sessions = new Map();
  let signingKey;
  let bearer;

  async function authorization() {
    if (bearer && now() - bearer.madeAt < TOKEN_LIFETIME_MS) return bearer.value;
    signingKey ||= await importPKCS8(key, 'ES256');
    const madeAt = now();
    const token = await new SignJWT({}).setProtectedHeader({ alg: 'ES256', kid: keyId })
      .setIssuer(teamId).setIssuedAt(Math.floor(madeAt / 1000)).sign(signingKey);
    bearer = { value: `bearer ${token}`, madeAt };
    return bearer.value;
  }

  function sessionFor(environment) {
    const open = sessions.get(environment);
    if (open && !open.closed && !open.destroyed) return open;
    const session = http2.connect(origins[environment] || origins.production);
    const forget = () => { if (sessions.get(environment) === session) sessions.delete(environment); };
    session.on('error', forget);
    session.on('close', forget);
    session.on('goaway', forget);
    session.unref(); // an idle connection to Apple must not keep the server alive
    sessions.set(environment, session);
    return session;
  }

  /** Resolves to { result: 'sent' | 'dead' | 'retry' | 'refused', reason }. Never throws. */
  async function send({ token, environment, payload, collapseId, expiresAt }) {
    if (!/^[0-9a-f]{64,200}$/i.test(token || '')) return { result: 'dead', reason: 'BadDeviceToken' };
    try {
      const headers = {
        ':method': 'POST', ':path': `/3/device/${token}`, authorization: await authorization(),
        'apns-topic': topic, 'apns-push-type': 'alert', 'apns-priority': '10',
        'apns-expiration': String(Math.floor(expiresAt / 1000)), 'content-type': 'application/json',
        // A repeated delivery replaces the first one on the phone.
        ...(collapseId ? { 'apns-collapse-id': collapseId } : {}),
      };
      const { status, reason } = await post(sessionFor(environment), headers, JSON.stringify(payload));
      if (status === 200) return { result: 'sent' };
      if (reason === 'ExpiredProviderToken') bearer = undefined;
      if (status === 410 || DEAD_TOKEN_REASONS.has(reason)) return { result: 'dead', reason };
      const temporary = status === 429 || status >= 500 || reason === 'ExpiredProviderToken';
      return { result: temporary ? 'retry' : 'refused', reason: reason || String(status) };
    } catch (error) {
      return { result: 'retry', reason: error.code || error.message };
    }
  }

  function post(session, headers, body) {
    return new Promise((resolve, reject) => {
      const stream = session.request(headers);
      let status = 0;
      let text = '';
      stream.setEncoding('utf8');
      stream.setTimeout(timeoutMs, () => {
        stream.close(http2.constants.NGHTTP2_CANCEL);
        session.destroy(); // a connection that hangs is not used again
        reject(Object.assign(new Error('APNs did not answer'), { code: 'APNS_TIMEOUT' }));
      });
      stream.on('response', (response) => { status = response[':status']; });
      stream.on('data', (chunk) => { text += chunk; });
      stream.on('error', reject);
      stream.on('close', () => {
        if (!status) { reject(Object.assign(new Error('APNs closed the connection'), { code: 'APNS_CLOSED' })); return; }
        let reason;
        try { reason = JSON.parse(text || '{}').reason; } catch { /* the status says enough */ }
        resolve({ status, reason });
      });
      stream.end(body);
    });
  }

  return { send, close: () => { for (const session of sessions.values()) session.close(); sessions.clear(); } };
}

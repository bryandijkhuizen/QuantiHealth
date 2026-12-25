// The Vita apps (Vitaskate, Vitaplate, …) sign in with Apple and share one profile here.
// They have no Quantivita sync token, so an app proves who it is with Apple's identity token
// and gets an app token back. That token only opens /api/users/:accountId/vita/* (the shared
// profile) and /api/users/:accountId/<app>/* (that app's own data).
import crypto from 'node:crypto';
import { mkdir, readFile, rm, writeFile } from 'node:fs/promises';
import path from 'node:path';

const MAX_TOKENS_PER_APP = 5;
const MAX_SESSIONS = 5000;
const SESSION_ID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const APP_NAME = /^[a-z][a-z0-9]{2,30}$/;

/** "vitaskate=com.example.a,vitaplate=com.example.b" → { vitaskate: 'com.example.a', … } */
export function parseAppBundles(value) {
  const apps = {};
  for (const pair of String(value || '').split(',')) {
    const [app, bundle] = pair.split('=').map((part) => part.trim());
    if (APP_NAME.test(app || '') && bundle && app !== 'vita') apps[app] = bundle;
  }
  return apps;
}

export function vitaDirs(dataDir, safeId, apps) {
  return ['vita', ...apps].map((name) => path.join(dataDir, `${safeId}.${name}`));
}

/** Adds a token for one app and keeps the newest few, so a new phone does not sign the old one out. */
export function withAppToken(account, app, tokenHash, now = new Date()) {
  const previous = (account?.appTokens?.[app] || []).filter((entry) => entry?.hash && entry.hash !== tokenHash);
  const tokens = [...previous, { hash: tokenHash, createdAt: now.toISOString() }].slice(-MAX_TOKENS_PER_APP);
  return { ...account, appTokens: { ...(account?.appTokens || {}), [app]: tokens } };
}

export function withoutAppToken(account, tokenHash) {
  if (!account?.appTokens) return account;
  const appTokens = Object.fromEntries(Object.entries(account.appTokens)
    .map(([app, tokens]) => [app, (tokens || []).filter((entry) => entry.hash !== tokenHash)]));
  return { ...account, appTokens };
}

/** The app a token was given to, or null. */
export function appForToken(account, tokenHash) {
  for (const [app, tokens] of Object.entries(account?.appTokens || {})) {
    if ((tokens || []).some((entry) => entry.hash === tokenHash)) return app;
  }
  return null;
}

/** True when a request made with an app's token stays inside what that token may touch. */
export function appTokenMayAccess(app, subPath) {
  return ['/vita', `/${app}`].some((scope) => subPath === scope || String(subPath).startsWith(`${scope}/`));
}

const sharedFields = {
  name: (value) => (typeof value === 'string' && value.trim() ? value.trim().slice(0, 60) : null),
  weightKg: (value) => inRange(value, 20, 300),
  heightCm: (value) => inRange(value, 80, 250),
  birthYear: (value) => (Number.isInteger(Number(value)) ? inRange(value, 1900, new Date().getUTCFullYear()) : null),
  sex: (value) => (['female', 'male', 'other'].includes(value) ? value : null),
};

function inRange(value, min, max) {
  const n = Number(value);
  return value !== null && value !== '' && typeof value !== 'boolean' && Number.isFinite(n) && n >= min && n <= max ? n : null;
}

function isoTime(value, fallback) {
  return Number.isFinite(Date.parse(value)) ? new Date(value).toISOString() : fallback.toISOString();
}

/**
 * The shared profile is one entry per field: { value, updatedAt, by }. The newest change to a
 * field wins, whichever app made it. A null value clears the field. weightKg may carry measuredAt.
 * sex can be 'other': an app that needs female or male then asks its user itself.
 */
export function mergeSharedProfile(stored, incoming, app, now = new Date()) {
  const result = { ...(stored || {}) };
  for (const [field, clean] of Object.entries(sharedFields)) {
    const entry = incoming?.[field];
    if (!entry || typeof entry !== 'object') continue;
    const value = entry.value === null ? null : clean(entry.value);
    if (entry.value !== null && value === null) continue;
    // A phone with a clock running ahead must not win forever.
    const updatedAt = [isoTime(entry.updatedAt, now), now.toISOString()].sort()[0];
    if (result[field] && result[field].updatedAt >= updatedAt) continue;
    result[field] = { value, updatedAt, by: app };
    // When the weight was measured, which can be earlier than when it was typed in.
    if (field === 'weightKg' && value !== null && Number.isFinite(Date.parse(entry.measuredAt))) {
      result[field].measuredAt = [new Date(entry.measuredAt).toISOString(), now.toISOString()].sort()[0];
    }
  }
  return result;
}

export function normalizeSkatePrefs(input, now = new Date()) {
  const text = (value, max) => (typeof value === 'string' ? value.trim().slice(0, max) : '');
  return {
    sport: ['ice', 'inline'].includes(input?.sport) ? input.sport : null,
    homeRink: text(input?.homeRink, 80),
    lapLength: inRange(input?.lapLength, 50, 2000),
    updatedAt: isoTime(input?.updatedAt, now),
  };
}

// Open live connections one account may hold, and how often a quiet one gets a line.
const MAX_LISTENERS = 8;
const EVENT_HEARTBEAT_MS = 25_000;

async function readJson(file, fallback) {
  try {
    return JSON.parse(await readFile(file, 'utf8'));
  } catch {
    return fallback;
  }
}

async function writeJson(file, value) {
  await mkdir(path.dirname(file), { recursive: true });
  await writeFile(file, `${JSON.stringify(value)}\n`);
}

export function registerVitaAppRoutes(app, deps) {
  const {
    dataDir, apps, readAccounts, writeAccounts, safeAccountId, hashToken, bearerToken,
    verifyAppleIdentityToken, accountIdForAppleSubject, quantivitaProfile,
    // Per app: removes what that app keeps outside its folder (a database, for instance).
    appDataDeleters = {},
    onSkateSessionChange = () => {},
  } = deps;
  const dirFor = (accountId, name) => path.join(dataDir, `${safeAccountId(accountId)}.${name}`);
  const sharedFile = (accountId) => path.join(dirFor(accountId, 'vita'), 'profile.json');
  const sessionFile = (accountId, sessionId) => path.join(dirFor(accountId, 'vitaskate'), `session-${sessionId}.json`);
  const indexFile = (accountId) => path.join(dirFor(accountId, 'vitaskate'), 'sessions.json');
  const prefsFile = (accountId) => path.join(dirFor(accountId, 'vitaskate'), 'prefs.json');
  // Who is asking: the app its token belongs to, or Quantivita for the account's own sync token.
  const callerApp = async (request) => {
    const accounts = await readAccounts();
    return appForToken(accounts[safeAccountId(request.params.accountId)], hashToken(bearerToken(request))) || 'quantivita';
  };

  // Live updates: a phone keeps one request open and hears at once that something changed for
  // its account, so it fetches right away instead of waiting for the next time the app opens.
  // Only kept in memory: after a restart the phones reconnect and sync once.
  const listeners = new Map();
  const notify = (accountId, what) => {
    for (const response of listeners.get(safeAccountId(accountId)) || []) response.write(`data: ${what}\n\n`);
  };

  app.get('/api/users/:accountId/vita/events', (request, response) => {
    const key = safeAccountId(request.params.accountId);
    const open = listeners.get(key) || new Set();
    if (open.size >= MAX_LISTENERS) {
      response.status(429).json({ error: 'Too many open connections for this account' });
      return;
    }
    response.writeHead(200, {
      'Content-Type': 'text/event-stream', 'Cache-Control': 'no-cache, no-transform', Connection: 'keep-alive',
      // Tells a proxy in front not to hold the lines back.
      'X-Accel-Buffering': 'no',
    });
    response.write(': connected\n\n');
    listeners.set(key, open.add(response));
    // A line every so often keeps proxies from closing a quiet connection.
    const beat = setInterval(() => response.write(': still here\n\n'), EVENT_HEARTBEAT_MS);
    request.on('close', () => {
      clearInterval(beat);
      open.delete(response);
      if (open.size === 0) listeners.delete(key);
    });
  });

  // Public: the proof is Apple's signature on the identity token, made out to that app.
  app.post('/api/auth/apple/app-session', async (request, response) => {
    const { app: appName, identityToken, nonce } = request.body || {};
    if (!Object.hasOwn(apps, String(appName)) || typeof identityToken !== 'string' || !identityToken) {
      response.status(400).json({ error: 'A known app and its identityToken are required' });
      return;
    }
    let subject;
    try {
      const payload = await verifyAppleIdentityToken(identityToken, apps[appName]);
      if (payload.nonce) {
        const expected = crypto.createHash('sha256').update(String(nonce || '')).digest('hex');
        if (payload.nonce !== expected && payload.nonce !== nonce) throw new Error('nonce mismatch');
      }
      subject = payload.sub;
      if (!subject) throw new Error('no subject');
    } catch {
      response.status(401).json({ error: 'Apple did not confirm this sign-in' });
      return;
    }
    const accountId = accountIdForAppleSubject(subject);
    const token = crypto.randomBytes(32).toString('hex');
    const accounts = await readAccounts();
    const existing = accounts[safeAccountId(accountId)];
    accounts[safeAccountId(accountId)] = withAppToken(
      { ...(existing || { accountId, appleLinked: true }), updatedAt: new Date().toISOString() },
      appName, hashToken(token),
    );
    await writeAccounts(accounts);
    response.json({ accountId, token, hasQuantivita: Boolean(existing?.tokenHash) });
  });

  // The profile every Vita app shares, plus what Quantivita already knows about the body.
  app.get('/api/users/:accountId/vita/profile', async (request, response) => {
    const { accountId } = request.params;
    response.json({ fields: await readJson(sharedFile(accountId), {}), quantivita: await quantivitaProfile(accountId) });
  });

  app.put('/api/users/:accountId/vita/profile', async (request, response) => {
    const { accountId } = request.params;
    const stored = await readJson(sharedFile(accountId), {});
    const fields = mergeSharedProfile(stored, request.body?.fields, await callerApp(request));
    await writeJson(sharedFile(accountId), fields);
    // Every sync sends the profile; only a real change is worth telling the other phones.
    if (JSON.stringify(fields) !== JSON.stringify(stored)) notify(accountId, 'profile');
    response.json({ fields, quantivita: await quantivitaProfile(accountId) });
  });

  // Signs this phone out: only the token that made the request stops working.
  app.post('/api/users/:accountId/vita/sign-out', async (request, response) => {
    const accounts = await readAccounts();
    const key = safeAccountId(request.params.accountId);
    accounts[key] = withoutAppToken(accounts[key], hashToken(bearerToken(request)));
    await writeAccounts(accounts);
    response.status(204).end();
  });

  // Removes what one app keeps here and signs it out everywhere. The shared profile stays while
  // Quantivita or another Vita app still uses the account; otherwise the account goes completely.
  app.delete('/api/users/:accountId/vita/apps/:app', async (request, response) => {
    const { accountId, app: appName } = request.params;
    const caller = await callerApp(request);
    if (!Object.hasOwn(apps, appName) || (caller !== 'quantivita' && caller !== appName)) {
      response.status(403).json({ error: 'An app can only remove its own data' });
      return;
    }
    await appDataDeleters[appName]?.(accountId);
    await rm(dirFor(accountId, appName), { recursive: true, force: true });
    const accounts = await readAccounts();
    const key = safeAccountId(accountId);
    const account = accounts[key];
    if (account) {
      const { [appName]: _removed, ...otherApps } = account.appTokens || {};
      const stillUsed = Boolean(account.tokenHash) || Object.values(otherApps).some((tokens) => (tokens || []).length > 0);
      if (stillUsed) accounts[key] = { ...account, appTokens: otherApps };
      else {
        delete accounts[key];
        await rm(dirFor(accountId, 'vita'), { recursive: true, force: true });
      }
      await writeAccounts(accounts);
    }
    response.status(204).end();
  });

  // --- Vitaskate: skating preferences and sessions ---

  app.get('/api/users/:accountId/vitaskate', async (request, response) => {
    const { accountId } = request.params;
    const index = await readJson(indexFile(accountId), {});
    response.json({
      prefs: await readJson(prefsFile(accountId), null),
      sessions: Object.entries(index).map(([id, meta]) => ({ id, ...meta })),
    });
  });

  // Last writer wins, by the time the phone made the change.
  app.put('/api/users/:accountId/vitaskate/prefs', async (request, response) => {
    const { accountId } = request.params;
    const incoming = normalizeSkatePrefs(request.body);
    const stored = await readJson(prefsFile(accountId), null);
    if (stored && stored.updatedAt > incoming.updatedAt) {
      response.json({ prefs: stored, kept: 'server' });
      return;
    }
    await writeJson(prefsFile(accountId), incoming);
    if (JSON.stringify(incoming) !== JSON.stringify(stored)) notify(accountId, 'vitaskate');
    response.json({ prefs: incoming, kept: 'client' });
  });

  app.get('/api/users/:accountId/vitaskate/sessions/:sessionId', async (request, response) => {
    const { accountId, sessionId } = request.params;
    const stored = SESSION_ID.test(sessionId) ? await readJson(sessionFile(accountId, sessionId), null) : null;
    if (!stored) {
      response.status(404).json({ error: 'Session not found' });
      return;
    }
    response.json(stored);
  });

  app.put('/api/users/:accountId/vitaskate/sessions/:sessionId', async (request, response) => {
    const { accountId, sessionId } = request.params;
    const { revision, session } = request.body || {};
    if (!SESSION_ID.test(sessionId) || !session || typeof session !== 'object' || Array.isArray(session)
        || String(session.id || '').toLowerCase() !== sessionId || typeof revision !== 'string' || !revision || revision.length > 80) {
      response.status(400).json({ error: 'A lowercase session id, a revision and the session are required' });
      return;
    }
    const index = await readJson(indexFile(accountId), {});
    if (!index[sessionId] && Object.keys(index).length >= MAX_SESSIONS) {
      response.status(413).json({ error: 'Too many sessions' });
      return;
    }
    await writeJson(sessionFile(accountId, sessionId), { revision, session });
    index[sessionId] = { revision, deleted: false, updatedAt: new Date().toISOString() };
    await writeJson(indexFile(accountId), index);
    notify(accountId, 'vitaskate');
    onSkateSessionChange(accountId);
    response.json({ id: sessionId, ...index[sessionId] });
  });

  // Keeps a marker, so another phone removes its copy instead of uploading it again.
  app.delete('/api/users/:accountId/vitaskate/sessions/:sessionId', async (request, response) => {
    const { accountId, sessionId } = request.params;
    if (!SESSION_ID.test(sessionId)) {
      response.status(400).json({ error: 'Invalid session id' });
      return;
    }
    const index = await readJson(indexFile(accountId), {});
    await rm(sessionFile(accountId, sessionId), { force: true });
    index[sessionId] = { revision: null, deleted: true, updatedAt: new Date().toISOString() };
    await writeJson(indexFile(accountId), index);
    notify(accountId, 'vitaskate');
    onSkateSessionChange(accountId);
    response.status(204).end();
  });

  return { notify };
}

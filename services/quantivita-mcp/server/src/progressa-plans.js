// Training plans for the Progressa app: the same library as /api/users/:accountId/training-plans,
// for the signed-in Progressa user. Progressa has no Quantivita account id or sync token; it sends
// its Supabase access token. The user comes from that token alone, so no request can name another
// one, and someone without a Quantivita account simply has a library of their own.
import { accountIdForAppleSubject, appleSubjectsOf, bindAccountWithClient, bindingProblem, verifySupabaseUser } from './identity.js';

export function registerProgressaPlanRoutes(app, deps) {
  const {
    client, bearerToken, sendPlanError, libraryForApp, normalizeLibrary, emptyLibrary, mergeProgressaChanges,
    proposalActions, readAccounts, writeAccounts, withPlanLock, store, importAccount, onChange = () => {},
  } = deps;

  /**
   * The Quantivita accounts of this user. An Apple account that Quantivita never linked still has
   * its plans in files; the verified Apple identity proves whose it is, so it is linked here (the
   * rule of scripts/migrate-to-postgres.js). An account of another user is never touched.
   */
  async function accountsOf(user) {
    const accounts = await readAccounts();
    const appleIds = new Set(appleSubjectsOf(user).map(accountIdForAppleSubject));
    const unlinked = Object.entries(accounts).filter(([, account]) => appleIds.has(account?.accountId)
      && !account.userId && !bindingProblem({ accountId: account.accountId, account, user }));
    for (const [key, account] of unlinked) {
      await bindAccountWithClient(client(), {
        accountId: account.accountId, userId: user.id, appleLinked: account.appleLinked, tokenHash: account.tokenHash,
      });
      const latest = await readAccounts();
      if (!latest[key] || latest[key].userId) continue;
      latest[key] = { ...latest[key], userId: user.id, boundAt: new Date().toISOString() };
      await writeAccounts(latest);
    }
    const current = unlinked.length ? await readAccounts() : accounts;
    return Object.values(current).filter((account) => account?.userId === user.id && account.accountId);
  }

  // Wraps a handler: verified user first, then their library under the user's plan lock.
  const forUser = (handler) => async (request, response) => {
    response.set('Cache-Control', 'no-store');
    const database = store();
    if (!client() || !database) {
      response.status(503).json({ error: 'Training plans are not available on this server', code: 'plans_disabled' });
      return;
    }
    let user;
    try {
      user = await verifySupabaseUser(client(), bearerToken(request));
    } catch {
      response.status(503).json({ error: 'Your sign-in could not be checked right now. Try again later.', code: 'sign_in_unavailable' });
      return;
    }
    if (!user?.id) {
      response.status(401).json({ error: 'Unauthorized', code: 'invalid_session' });
      return;
    }
    try {
      const accounts = await accountsOf(user);
      for (const account of accounts) await importAccount(account.accountId);
      const read = async () => {
        const library = await database.readPlanLibrary(user.id);
        return library ? normalizeLibrary(library) : emptyLibrary();
      };
      const mutate = (change) => withPlanLock(`user:${user.id}`, async () => {
        const result = change(await read());
        await database.writePlanLibrary(user.id, result.library);
        for (const account of accounts) onChange(account.accountId);
        return result;
      });
      response.json(await handler({ request, read, mutate }));
    } catch (error) {
      sendPlanError(response, error);
    }
  };

  app.get('/api/progressa/training-plans', forUser(async ({ read }) => libraryForApp(await read())));

  app.put('/api/progressa/training-plans', forUser(async ({ request, mutate }) => {
    const { library, conflicts } = await mutate((current) => mergeProgressaChanges(current, request.body || {}));
    return { ...libraryForApp(library), conflicts };
  }));

  for (const [action, apply] of Object.entries(proposalActions)) {
    app.post(`/api/progressa/training-plans/proposals/:proposalId/${action}`, forUser(async ({ request, mutate }) => {
      const { library } = await mutate((current) => apply(current, request.params.proposalId, { changeIndexes: request.body?.changeIndexes }));
      return libraryForApp(library);
    }));
  }
}

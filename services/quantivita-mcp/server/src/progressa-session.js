// Who is asking, for every /api/progressa route: the Supabase access token of the Progressa app.
// The user comes from that token alone, so no request can name another user or account.
import { accountIdForAppleSubject, appleSubjectsOf, bindAccountWithClient, bindingProblem, verifySupabaseUser } from './identity.js';

export function createProgressaSession({ client, bearerToken, readAccounts, writeAccounts, importAccount, store }) {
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

  /** Wraps a handler: `run({ user, accounts, request, database })` for the verified user only. */
  return ({ unavailable, onError }) => (run) => async (request, response) => {
    response.set('Cache-Control', 'no-store');
    const database = store();
    if (!client() || !database) {
      response.status(503).json(unavailable);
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
      response.json(await run({ user, accounts, request, database }));
    } catch (error) {
      onError(response, error);
    }
  };
}

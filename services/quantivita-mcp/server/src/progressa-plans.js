// Training plans for the Progressa app: the same library as /api/users/:accountId/training-plans,
// for the signed-in Progressa user. Progressa has no Quantivita account id or sync token; it sends
// its Supabase access token. The user comes from that token alone, so no request can name another
// one, and someone without a Quantivita account simply has a library of their own.

export function registerProgressaPlanRoutes(app, deps) {
  const {
    progressaSession, sendPlanError, libraryForApp, normalizeLibrary, emptyLibrary, mergeProgressaChanges,
    proposalActions, withPlanLock, onChange = () => {},
  } = deps;

  // Wraps a handler: verified user first, then their library under the user's plan lock.
  const verified = progressaSession({
    unavailable: { error: 'Training plans are not available on this server', code: 'plans_disabled' }, onError: sendPlanError,
  });
  const forUser = (handler) => verified(async ({ user, accounts, request, database }) => {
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
    return handler({ request, read, mutate });
  });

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

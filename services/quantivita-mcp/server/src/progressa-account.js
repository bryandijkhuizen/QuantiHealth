// "Delete account" in Progressa. Both apps share one user, so this deletes everything of that user:
// photos, all rows in the shared database, the sign-in itself and what this server keeps in files.
// The user comes from the access token alone (progressa-session.js).

const PAGE = 100;

/** Deletes a user's own folder, `<user id>/…`, from every bucket. */
async function emptyUserFolders(client, userId) {
  const { data: buckets, error } = await client.storage.listBuckets();
  if (error) throw error;
  for (const { id } of buckets || []) await emptyFolder(client.storage.from(id), userId);
}

async function emptyFolder(bucket, folder) {
  for (;;) {
    const { data: entries, error } = await bucket.list(folder, { limit: PAGE });
    if (error) throw error;
    if (!entries?.length) return;
    // A folder has no id.
    for (const entry of entries.filter((item) => item.id == null)) await emptyFolder(bucket, `${folder}/${entry.name}`);
    const files = entries.filter((item) => item.id != null).map((item) => `${folder}/${item.name}`);
    if (!files.length) return;
    const { data: removed, error: removeError } = await bucket.remove(files);
    if (removeError) throw removeError;
    if (!removed?.length) throw new Error('stored files could not be deleted');
  }
}

export function registerProgressaAccountRoutes(app, {
  progressaSession, client, readAccounts, writeAccounts, removeAccountFiles, withPlanLock, onFailure = () => {},
}) {
  const verified = progressaSession({
    unavailable: { error: 'Deleting an account is not available on this server', code: 'account_delete_disabled' },
    onError: (response, error) => {
      onFailure(error);
      response.status(500).json({ error: 'Your account could not be deleted. Try again later.', code: 'account_delete_failed' });
    },
  });

  app.delete('/api/progressa/account', verified(({ user, database }) => withPlanLock(`user:${user.id}`, async () => {
    // Files first: when something fails after this, the user still exists and can try again.
    await emptyUserFolders(client(), user.id);
    const { error } = await client().rpc('progressa_delete_user', { p_user_id: user.id });
    if (error) throw new Error(error.message);

    database.forget(user.id);
    const accounts = await readAccounts();
    const own = Object.entries(accounts).filter(([, account]) => account?.userId === user.id);
    for (const [key] of own) delete accounts[key];
    if (own.length) await writeAccounts(accounts);
    for (const [key, account] of own) await removeAccountFiles(account.accountId || key);
    return { deleted: true };
  })));
}

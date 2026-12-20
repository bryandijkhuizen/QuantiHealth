// Phase C of the Quantivita/Progressa hard link (docs/progressa-integration.md §10.8):
// binds a Quantivita account (legacy id + sync token, as the app has today) to the one
// Supabase user both apps share. Proof of both sides is required: the existing bearer sync
// token proves the Quantivita account, a Supabase access token proves the user.
//
// Invariant: an Apple-derived account (qv_<sha256(apple sub)[0..24]>) is only ever bound to
// the Supabase user that owns that Apple identity, so a later Apple sign-in on any device
// lands on the same user. Device accounts (qv_local_...) have no Apple sub and may bind to
// any user that proves itself.
//
// Inert until SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY / SUPABASE_ANON_KEY are configured
// for this service (Phase F): the routes in server.js answer 503 / enabled:false.
import crypto from 'node:crypto';
import { withTimeout, wrapError } from './shared-db.js';

const queryTimeoutMs = Number(process.env.QUANTIVITA_SHARED_DB_TIMEOUT_MS || 15000);

export function accountIdForAppleSubject(subject) {
  return `qv_${crypto.createHash('sha256').update(String(subject)).digest('hex').slice(0, 24)}`;
}

export function isAppleDerivedAccountId(accountId) {
  return /^qv_[0-9a-f]{24}$/.test(String(accountId || ''));
}

export function appleSubjectsOf(user) {
  return (user?.identities || [])
    .filter((identity) => identity?.provider === 'apple')
    .map((identity) => identity.identity_data?.sub || identity.id)
    .filter(Boolean)
    .map(String);
}

export function hasOnlyAppleIdentities(user) {
  const identities = user?.identities || [];
  return identities.length > 0 && identities.every((identity) => identity?.provider === 'apple');
}

// Returns null when the binding is allowed, otherwise { status, code, error }.
export function bindingProblem({ accountId, account, user }) {
  if (!user?.id) return { status: 401, code: 'invalid_supabase_token', error: 'Supabase session is not valid' };
  if (account?.userId && account.userId !== user.id) {
    return { status: 409, code: 'bound_to_other_user', error: 'This Quantivita account already belongs to another user' };
  }
  if (isAppleDerivedAccountId(accountId)
      && !appleSubjectsOf(user).some((subject) => accountIdForAppleSubject(subject) === accountId)) {
    return { status: 409, code: 'apple_identity_mismatch', error: 'Sign in with the same Apple ID as this Quantivita account' };
  }
  return null;
}

export async function verifySupabaseUser(client, accessToken) {
  if (!accessToken) return null;
  const { data, error } = await withTimeout(
    client.auth.getUser(String(accessToken)),
    queryTimeoutMs,
    'Supabase user lookup timed out',
  );
  if (error || !data?.user) return null;
  return data.user;
}

export async function bindAccountWithClient(client, { accountId, userId, appleLinked, tokenHash }) {
  const { error } = await withTimeout(
    client.from('quantivita_accounts').upsert({
      id: accountId,
      user_id: userId,
      apple_linked: Boolean(appleLinked),
      legacy_token_hash: tokenHash || null,
    }, { onConflict: 'id' }),
    queryTimeoutMs,
    'Supabase account bind timed out',
  );
  if (error) throw wrapError(error);
  return { accountId, userId };
}

// A user with no rows anywhere (Quantivita's own legacy-id mapping excluded): a fresh
// Apple sign-in that may still be merged into an existing Progressa account.
export async function userIsEmptyWithClient(client, userId) {
  const { data, error } = await withTimeout(
    client.rpc('quantivita_user_is_empty', { p_user_id: userId }),
    queryTimeoutMs,
    'Supabase empty-user check timed out',
  );
  if (error) throw wrapError(error);
  return data === true;
}

// Moves the Apple identity (and the Quantivita account mapping) of the fresh user
// `fromUserId` onto the existing user `toUserId`, then deletes `fromUserId`. The database
// function re-checks every precondition inside one transaction.
export async function mergeAppleUserWithClient(client, fromUserId, toUserId) {
  const { error } = await withTimeout(
    client.rpc('quantivita_merge_apple_user', { p_from: fromUserId, p_to: toUserId }),
    queryTimeoutMs,
    'Supabase account merge timed out',
  );
  if (error) throw wrapError(error);
  return { userId: toUserId };
}

// Returns null when the merge may be attempted, otherwise { status, code, error }.
export function mergeProblem({ account, currentUser, targetUser }) {
  if (!currentUser?.id || !targetUser?.id) {
    return { status: 401, code: 'invalid_supabase_token', error: 'Supabase session is not valid' };
  }
  if (account?.userId !== currentUser.id) {
    return { status: 409, code: 'not_bound', error: 'Link this Quantivita account to your sign-in first' };
  }
  if (currentUser.id === targetUser.id) {
    return { status: 409, code: 'same_user', error: 'These accounts are already the same' };
  }
  if (!hasOnlyAppleIdentities(currentUser)) {
    return { status: 409, code: 'not_mergeable', error: 'Only a new Apple sign-in can be merged into an existing account' };
  }
  if (appleSubjectsOf(targetUser).length > 0) {
    return { status: 409, code: 'target_has_apple', error: 'That account already uses Sign in with Apple' };
  }
  return null;
}

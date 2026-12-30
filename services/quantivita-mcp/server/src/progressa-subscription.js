// Progressa Pro: what the signed-in user has, purchases the app presents, and Apple's notifications.
// Apple's signature is checked here; which purchase counts, whose it is and how it goes together with
// a manual grant is decided in one database transaction
// (ProgressaNative/Database/migrations/20270101_progressa_pro_subscriptions.sql).
import { withTimeout } from './shared-db.js';

const PRODUCTS = {
  progressa_pro_monthly_billing: 'monthly',
  progressa_pro_annual_billing: 'yearly',
};
const HANDLED = new Set([
  'SUBSCRIBED', 'DID_RENEW', 'DID_FAIL_TO_RENEW', 'EXPIRED', 'GRACE_PERIOD_EXPIRED', 'DID_CHANGE_RENEWAL_STATUS',
  'DID_CHANGE_RENEWAL_PREF', 'OFFER_REDEEMED', 'RENEWAL_EXTENDED', 'PRICE_INCREASE', 'REFUND', 'REFUND_REVERSED', 'REVOKE',
]);
const MINUTE_MS = 60_000;

const PROBLEMS = {
  invalid_transaction: [400, 'This purchase could not be verified with Apple.'],
  unsupported_product: [400, 'This purchase is not a Progressa Pro subscription.'],
  transaction_other_user: [409, 'This purchase belongs to another Progressa account.'],
  transaction_expired: [409, 'This subscription has ended.'],
  transaction_revoked: [409, 'This purchase was refunded or withdrawn.'],
  too_many_requests: [429, 'Too many attempts. Try again in a minute.'],
  verification_unavailable: [503, 'This purchase could not be checked with Apple right now. Try again later.'],
};
const RESULTS = { other_user: 'transaction_other_user', expired: 'transaction_expired', revoked: 'transaction_revoked' };

class SubscriptionProblem extends Error {
  constructor(code) {
    super(PROBLEMS[code][1]);
    this.code = code;
    this.status = PROBLEMS[code][0];
  }
}

/** At most `max` calls per key per minute. */
function minuteLimit(max) {
  let started = 0;
  let counts = new Map();
  return (key) => {
    if (Date.now() - started >= MINUTE_MS) { started = Date.now(); counts = new Map(); }
    counts.set(key, (counts.get(key) || 0) + 1);
    return counts.get(key) <= max;
  };
}

const iso = (ms) => (Number.isFinite(ms) ? new Date(ms).toISOString() : null);

/** One date format for the app; Postgres gives up to six decimals. */
const forApp = (subscription) => ({ ...subscription, currentPeriodEnd: iso(Date.parse(subscription.currentPeriodEnd)) });

/** The facts the database needs from a verified transaction, or null when it is not a Pro subscription. */
function subscriptionFacts(transaction) {
  const billingPeriod = Object.hasOwn(PRODUCTS, transaction.productId) ? PRODUCTS[transaction.productId] : null;
  if (!billingPeriod || transaction.type !== 'Auto-Renewable Subscription') return null;
  const facts = {
    originalTransactionId: transaction.originalTransactionId, transactionId: transaction.transactionId,
    productId: transaction.productId, billingPeriod, environment: transaction.environment,
    purchasedAt: iso(transaction.purchaseDate), expiresAt: iso(transaction.expiresDate), signedAt: iso(transaction.signedDate),
  };
  if (Object.values(facts).some((value) => !value)) return null;
  return { ...facts, revokedAt: iso(transaction.revocationDate), superseded: transaction.isUpgraded === true };
}

export function registerProgressaSubscriptionRoutes(app, {
  progressaSession, client, verifier, onFailure = () => {}, purchasesPerMinute = 30, notificationsPerMinute = 300,
}) {
  const purchaseAllowed = minuteLimit(purchasesPerMinute);
  const notificationAllowed = minuteLimit(notificationsPerMinute);

  async function call(name, args) {
    const { data, error } = await withTimeout(client().rpc(name, args), 15_000, 'Subscription query timed out');
    // The database's own text can hold ids, so only its code goes on.
    if (error) throw new Error(`${name} failed (${error.code || 'no code'})`);
    return data;
  }

  const verified = progressaSession({
    unavailable: { error: 'Subscriptions are not available on this server.', code: 'subscription_disabled' },
    onError: (response, error) => {
      if (error instanceof SubscriptionProblem) {
        response.status(error.status).json({ error: error.message, code: error.code });
        return;
      }
      onFailure(error);
      response.status(500).json({ error: 'Your subscription could not be loaded. Try again later.', code: 'subscription_failed' });
    },
  });

  app.get('/api/progressa/subscription', verified(async ({ user }) => forApp(await call('progressa_subscription', { p_user_id: user.id }))));

  app.post('/api/progressa/subscription', verified(async ({ user, request }) => {
    if (!purchaseAllowed(user.id)) throw new SubscriptionProblem('too_many_requests');
    let transaction;
    try {
      transaction = await verifier.transaction(request.body?.signedTransaction);
    } catch (error) {
      throw new SubscriptionProblem(error?.retryable ? 'verification_unavailable' : 'invalid_transaction');
    }
    const facts = subscriptionFacts(transaction);
    if (!facts) throw new SubscriptionProblem('unsupported_product');
    // Purchases from app version 1.6.2 have no token: whoever presents one first keeps it.
    if (transaction.appAccountToken && transaction.appAccountToken.toLowerCase() !== user.id.toLowerCase()) {
      throw new SubscriptionProblem('transaction_other_user');
    }
    const { result, subscription } = await call('progressa_apply_apple_subscription', { p_user_id: user.id, p_data: facts });
    if (RESULTS[result]) throw new SubscriptionProblem(RESULTS[result]);
    return forApp(subscription);
  }));

  // Apple sends a notification again when the answer is not 200, so only for a failure that can pass.
  app.post('/api/apple/app-store-notifications', async (request, response) => {
    response.set('Cache-Control', 'no-store');
    const refuse = (status, code, error) => response.status(status).json({ error, code });
    if (!notificationAllowed('all')) { refuse(429, 'too_many_requests', 'Too many notifications. Try again in a minute.'); return; }
    if (!client()) { refuse(503, 'subscription_disabled', 'Subscriptions are not available on this server.'); return; }
    let facts = null;
    try {
      const { notificationType: type, data } = await verifier.notification(request.body?.signedPayload);
      if (HANDLED.has(type) && data?.signedTransactionInfo) {
        const transaction = await verifier.transaction(data.signedTransactionInfo);
        facts = subscriptionFacts(transaction);
        if (facts && !facts.revokedAt && (type === 'REFUND' || type === 'REVOKE')) facts.revokedAt = facts.signedAt;
        if (facts && data.signedRenewalInfo) {
          const renewal = await verifier.renewalInfo(data.signedRenewalInfo);
          if (renewal.originalTransactionId === facts.originalTransactionId && Number.isFinite(renewal.signedDate)) {
            facts.renewal = {
              signedAt: iso(renewal.signedDate), willRenew: renewal.autoRenewStatus === 1, graceUntil: iso(renewal.gracePeriodExpiresDate),
            };
          }
        }
      }
    } catch (error) {
      if (error?.retryable) refuse(503, 'verification_unavailable', 'The notification could not be checked right now.');
      else refuse(400, 'invalid_notification', 'The notification could not be verified.');
      return;
    }
    try {
      if (facts) await call('progressa_apply_apple_subscription', { p_user_id: null, p_data: facts });
      response.json({ received: true });
    } catch (error) {
      onFailure(error);
      refuse(500, 'subscription_failed', 'The notification could not be stored.');
    }
  });
}

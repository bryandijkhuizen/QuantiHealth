// Checks what Apple signed for Progressa (StoreKit 2 transactions and App Store Server
// Notifications) with Apple's own library: signature, certificate chain up to Apple Root CA - G3,
// certificate revocation, bundle id and, in production, the App Store id.
import { X509Certificate } from 'node:crypto';
import { readFileSync } from 'node:fs';
import appStore from '@apple/app-store-server-library';

const { Environment, SignedDataVerifier, VerificationException, VerificationStatus } = appStore;
const BUNDLE_ID = 'com.bryandijkh.progressa';
const APP_APPLE_ID = 6757167718;
// Apple's signed data is a few thousand characters; a notification holds two of those.
const MAX_LENGTH = 64 * 1024;

export class AppleDataError extends Error {
  /** `retryable`: Apple's certificate check could not be reached, so the data may well be fine. */
  constructor(retryable = false) {
    super(retryable ? 'Apple could not be reached to check this' : 'Not signed by Apple for this app');
    this.retryable = retryable;
  }
}

/** Apple Root CA - G3, exported from the macOS system roots. Tests pass a root of their own. */
function appleRoots() {
  return [new X509Certificate(readFileSync(new URL('./apple-root-ca-g3.pem', import.meta.url))).raw];
}

export function createAppleVerifier({ roots = appleRoots(), onlineChecks = true } = {}) {
  // TestFlight and App Review buy in the Sandbox. The library's Xcode and LocalTesting environments
  // skip the signature, so they are not here.
  const verifiers = new Map([Environment.PRODUCTION, Environment.SANDBOX].map((environment) => [
    environment, new SignedDataVerifier(roots, onlineChecks, environment, BUNDLE_ID, APP_APPLE_ID),
  ]));

  async function verify(signed, environmentOf, method) {
    if (typeof signed !== 'string' || !signed || signed.length > MAX_LENGTH) throw new AppleDataError();
    let claimed;
    try {
      claimed = environmentOf(JSON.parse(Buffer.from(signed.split('.')[1] || '', 'base64url').toString('utf8')));
    } catch {
      throw new AppleDataError();
    }
    // Only picks the verifier, which then checks the environment itself.
    const verifier = verifiers.get(claimed);
    if (!verifier) throw new AppleDataError();
    try {
      return await verifier[method](signed);
    } catch (error) {
      throw new AppleDataError(error instanceof VerificationException
        && error.status === VerificationStatus.RETRYABLE_VERIFICATION_FAILURE);
    }
  }

  return {
    transaction: (signed) => verify(signed, (payload) => payload.environment, 'verifyAndDecodeTransaction'),
    renewalInfo: (signed) => verify(signed, (payload) => payload.environment, 'verifyAndDecodeRenewalInfo'),
    notification: (signed) => verify(signed, (payload) => (
      payload.data || payload.summary || payload.appData || payload.unclaimInfo)?.environment, 'verifyAndDecodeNotification'),
  };
}

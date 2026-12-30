// A certificate chain like Apple's (root, intermediate, leaf with Apple's marker extensions), made
// anew for every run, and a signer for StoreKit transactions and server notifications.
// Only a verifier that is given `root` accepts it; the server itself always uses Apple's root.
import { execFileSync } from 'node:child_process';
import { createPrivateKey, X509Certificate } from 'node:crypto';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { CompactSign } from 'jose';

/** `ocspUrl`: where the certificates say that revocation can be checked. */
export function createAppleSigner({ ocspUrl = 'http://127.0.0.1:9' } = {}) {
  const dir = mkdtempSync(path.join(os.tmpdir(), 'apple-signer-'));
  const file = (name) => path.join(dir, name);
  const openssl = (...args) => execFileSync('openssl', args, { stdio: 'pipe' });
  try {
    const issue = (name, issuer, extensions) => {
      openssl('ecparam', '-name', 'prime256v1', '-genkey', '-noout', '-out', file(`${name}.key`));
      openssl('req', '-new', '-key', file(`${name}.key`), '-subj', `/CN=Test ${name}`, '-out', file(`${name}.csr`));
      writeFileSync(file(`${name}.ext`), extensions.join('\n'));
      openssl('x509', '-req', '-sha256', '-days', '2', '-in', file(`${name}.csr`), '-extfile', file(`${name}.ext`), '-out', file(`${name}.pem`),
        ...(issuer ? ['-CA', file(`${issuer}.pem`), '-CAkey', file(`${issuer}.key`), '-set_serial', '2'] : ['-signkey', file(`${name}.key`)]));
      return new X509Certificate(readFileSync(file(`${name}.pem`))).raw;
    };
    const ocsp = `authorityInfoAccess=OCSP;URI:${ocspUrl}`;
    const root = issue('root', null, ['basicConstraints=critical,CA:TRUE']);
    const intermediate = issue('intermediate', 'root', ['basicConstraints=critical,CA:TRUE', '1.2.840.113635.100.6.2.1=DER:0500', ocsp]);
    const leaf = issue('leaf', 'intermediate', ['basicConstraints=critical,CA:FALSE', '1.2.840.113635.100.6.11.1=DER:0500', ocsp]);
    const key = createPrivateKey(readFileSync(file('leaf.key')));
    const x5c = [leaf, intermediate, root].map((certificate) => certificate.toString('base64'));
    const sign = (payload) => new CompactSign(Buffer.from(JSON.stringify(payload))).setProtectedHeader({ alg: 'ES256', x5c }).sign(key);
    return { root, sign };
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

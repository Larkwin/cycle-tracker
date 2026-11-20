import { generateKeyPairSync, randomBytes, randomUUID, sign } from 'node:crypto';
import { signedString } from '../src/auth';

/**
 * Smoke test against a deployed stack.
 *
 *   npx tsx scripts/smoke.ts https://<api id>.execute-api.us-east-1.amazonaws.com
 *
 * For now it runs the gate checks (build plan step 6) and the privacy page (step 8):
 * - `GET /health` answers 200;
 * - `GET /privacy` answers 200 with the privacy page;
 * - a signed `POST /invites` answers 204;
 * - the same call unsigned answers 401 with `{"error":"unauthorized"}`.
 *
 * It signs exactly as `SyncClient` will, with a throwaway key. The invite it
 * creates is `pending` and expires in 7 days, and TTL removes it after that.
 * Step 18 extends this to the whole happy path.
 */

const base = (process.argv[2] ?? process.env.SHARING_URL ?? '').replace(/\/+$/, '');
if (!/^https:\/\//.test(base)) {
  console.error('usage: npx tsx scripts/smoke.ts <https API URL>  (or set SHARING_URL)');
  process.exit(2);
}

const b64 = (bytes: Uint8Array) => Buffer.from(bytes).toString('base64url');
let failures = 0;

function check(name: string, ok: boolean, detail: string) {
  console.log(`${ok ? 'PASS' : 'FAIL'}  ${name}  (${detail})`);
  if (!ok) failures += 1;
}

async function main() {
  const health = await fetch(`${base}/health`);
  check('GET /health answers 200', health.status === 200, `${health.status} ${await health.text()}`);

  const privacy = await fetch(`${base}/privacy`);
  const privacyPage = await privacy.text();
  check(
    'GET /privacy answers 200 with the privacy page',
    privacy.status === 200 && (privacy.headers.get('content-type') ?? '').startsWith('text/html') && privacyPage.includes('<h1>Privacy</h1>'),
    `${privacy.status} ${privacy.headers.get('content-type')}, ${privacyPage.length} bytes`,
  );

  const signing = generateKeyPairSync('ed25519');
  const signingPub = Buffer.from(signing.publicKey.export({ format: 'jwk' }).x!, 'base64url');
  const path = '/invites';
  const body = JSON.stringify({ inviteId: randomUUID(), redeemHash: b64(randomBytes(32)) });

  const time = String(Math.floor(Date.now() / 1000));
  const signature = sign(null, Buffer.from(signedString('POST', path, time, Buffer.from(body, 'utf8')), 'utf8'), signing.privateKey);
  const signedResponse = await fetch(`${base}${path}`, {
    method: 'POST',
    headers: { 'content-type': 'application/json', 'x-key': b64(signingPub), 'x-time': time, 'x-sig': b64(signature) },
    body,
  });
  const signedText = await signedResponse.text();
  check('signed POST /invites answers 204', signedResponse.status === 204, `${signedResponse.status} ${signedText}`);

  const unsignedResponse = await fetch(`${base}${path}`, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ inviteId: randomUUID(), redeemHash: b64(randomBytes(32)) }),
  });
  const unsignedText = await unsignedResponse.text();
  check(
    'unsigned POST /invites answers 401 unauthorized',
    unsignedResponse.status === 401 && unsignedText === '{"error":"unauthorized"}',
    `${unsignedResponse.status} ${unsignedText}`,
  );

  if (failures > 0) {
    console.error(`${failures} check(s) failed`);
    process.exit(1);
  }
  console.log('all checks passed');
}

main().catch((error: unknown) => {
  console.error(error instanceof Error ? error.message : error);
  process.exit(1);
});

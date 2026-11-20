import { createHash, createPublicKey, verify, type KeyObject } from 'node:crypto';
import { ApiError, decodeBase64url, encodeBase64url, sha256 } from './http';

/**
 * Request signing (design.md, "Request signing"). Every call except the public
 * routes carries:
 *
 * - `X-Key`: the Ed25519 signing public key, 32 raw bytes, base64url;
 * - `X-Time`: Unix seconds;
 * - `X-Sig`: the Ed25519 signature, base64url, over
 *   `METHOD\nPATH\nX-Time\nhex(SHA-256(body))`.
 *
 * `PATH` is checked exactly as received, before any id in it is lower-cased.
 * The account id is `base64url(SHA-256(signingPub))`, so a signature is
 * checked without looking anything up. There are no sessions.
 */

/** A time more than this far from the service's clock gets `clockSkew`. */
export const MAX_CLOCK_SKEW_SECONDS = 5 * 60;

export interface Caller {
  readonly accountId: string;
  readonly signingPub: Uint8Array;
}

export interface SignedRequest {
  readonly method: string;
  /** The raw path, with no query string. */
  readonly path: string;
  /** Header names in lower case, as API Gateway passes them. */
  readonly headers: Readonly<Record<string, string | undefined>>;
  readonly body: Uint8Array;
  /** The service's clock, in Unix seconds. */
  readonly now: number;
}

const SIGNATURE_BYTES = 64;
const UNIX_SECONDS = /^[0-9]{1,12}$/;

export function signedString(method: string, path: string, time: string, body: Uint8Array): string {
  const bodyHash = createHash('sha256').update(body).digest('hex'); // lower-case hex
  return `${method}\n${path}\n${time}\n${bodyHash}`;
}

export function accountIdFor(signingPub: Uint8Array): string {
  return encodeBase64url(sha256(signingPub));
}

/**
 * Checks the signature first, then the time. A missing or malformed header,
 * or a signature that does not verify, is `unauthorized`. A good signature
 * with a time more than 5 minutes off is `clockSkew`.
 */
export function authenticate(request: SignedRequest): Caller {
  const key = request.headers['x-key'];
  const time = request.headers['x-time'];
  const sig = request.headers['x-sig'];
  if (key === undefined || time === undefined || sig === undefined) throw new ApiError('unauthorized');

  const signingPub = decodeBase64url(key);
  const signature = decodeBase64url(sig);
  if (signingPub?.length !== 32 || signature?.length !== SIGNATURE_BYTES || !UNIX_SECONDS.test(time)) {
    throw new ApiError('unauthorized');
  }

  const message = Buffer.from(signedString(request.method, request.path, time, request.body), 'utf8');
  let valid = false;
  try {
    valid = verify(null, message, ed25519PublicKey(key), signature);
  } catch {
    valid = false;
  }
  if (!valid) throw new ApiError('unauthorized');

  if (Math.abs(request.now - Number(time)) > MAX_CLOCK_SKEW_SECONDS) throw new ApiError('clockSkew');

  return { accountId: accountIdFor(signingPub), signingPub };
}

function ed25519PublicKey(base64urlKey: string): KeyObject {
  return createPublicKey({ key: { kty: 'OKP', crv: 'Ed25519', x: base64urlKey }, format: 'jwk' });
}

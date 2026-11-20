import { KEY_BYTES, noContent, readBytes } from '../http';
import type { RouteContext } from './context';

/**
 * `POST /accounts`: registers the signing key from `X-Key` and `agreementPub`
 * from the body. Idempotent: a repeat changes nothing, so the keys from the
 * first registration stay.
 */
export async function registerAccount({ caller, body, store }: RouteContext) {
  const agreementPub = readBytes(body, 'agreementPub', { exactly: KEY_BYTES });
  await store.createAccount(caller.accountId, caller.signingPub, agreementPub);
  return noContent();
}

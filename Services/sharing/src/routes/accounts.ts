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

/**
 * `DELETE /account`, staged so that every step is safe to repeat (design.md,
 * "Delete everything"):
 *
 * 1. set `status = deleting`, which kills every read of the account's grants;
 * 2. delete the invites, grants and copies found through `byOwner` and
 *    `byViewer`, including grants made to the account and invites it redeemed
 *    that were never approved, then query both indexes again and delete
 *    anything new, until both come back empty, for up to 3 more passes;
 * 3. delete the account, after the last pass regardless.
 *
 * It answers `204` only once the purge is complete. A retry after a fault
 * part-way through continues the purge. A call that finds no account has
 * already had its signature checked against the key in `X-Key`. It still runs
 * the purge, which deletes anything left linked to that key, such as an
 * invite created or redeemed before the key registered, and answers `204`.
 */
export async function deleteAccount({ caller, store }: RouteContext) {
  await store.markAccountDeleting(caller.accountId);
  await store.purgeAccount(caller.accountId);
  await store.deleteAccount(caller.accountId);
  return noContent();
}

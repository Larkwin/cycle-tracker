import { ApiError, encodeBase64url, json, noContent, notModified, readBlob, readSeq } from '../http';
import type { AccountItem, GrantItem, Store } from '../store';
import type { RouteContext } from './context';

/**
 * The grant and copy endpoints (design.md, "Sharing Service API", "The writes
 * that carry the rules" and "Revocation and offline Viewers"). Only a grant's
 * owner writes its copy; only its Viewer reads it; and every read that fails
 * `canRead` gets the one empty result.
 */

/**
 * Whether `viewerId` may read the grant's copy now:
 *
 *     grant exists AND grant.viewer == viewer
 *     AND NOT grant.revoked
 *     AND grant.generation == ownerAccount.generation
 *     AND ownerAccount.status == ACTIVE
 */
export function canRead(viewerId: string, grant: GrantItem | undefined, owner: AccountItem | undefined): boolean {
  return (
    grant !== undefined &&
    grant.viewerId === viewerId &&
    !grant.revoked &&
    owner !== undefined &&
    grant.generation === owner.generation &&
    owner.status === 'active'
  );
}

/** A copy's ETag: its `seq` in quotes, for example `"42"`. */
export const etagFor = (seq: number): string => `"${seq}"`;

/**
 * `PUT /grants/{id}/snapshot`: stores the owner's sealed copy. `204` stored;
 * `403 notOwner` for anyone but the grant's owner; `410 grantGone` when the
 * grant is revoked, ended by stop all sharing, its owner is being deleted, or
 * it no longer exists; `409 staleSeq` with `current` when the service holds a
 * `seq` at least as high; `413 tooLarge` over the size limit.
 */
export async function putSnapshot({ caller, body, now, store }: RouteContext, grantId: string) {
  const seq = readSeq(body, 'seq');
  const blob = readBlob(body);

  const generation = await uploadGeneration(store, grantId, caller.accountId, seq);
  if (await store.putCopy({ grantId, ownerId: caller.accountId, generation, seq, blob, now })) return noContent();

  // The transaction was cancelled: the state now says why.
  await uploadGeneration(store, grantId, caller.accountId, seq);
  // Nothing in the state explains it, for example a write that conflicted with
  // this one. The phone retries a 5xx with backoff.
  throw new ApiError('internal');
}

/**
 * `GET /grants/{id}/snapshot`: the Viewer's read. `200` with `blob` and an
 * ETag, or `304` when `If-None-Match` still matches. Every other case is the
 * empty result, `204` with no body and no ETag: revoked, removed, sharing
 * stopped, owner being deleted, nothing uploaded, or not this caller's grant.
 */
export async function getSnapshot({ caller, headers, store }: RouteContext, grantId: string) {
  const { grant, copy } = await store.getGrantWithCopy(grantId);
  if (grant === undefined) return noContent();
  const owner = await store.getAccount(grant.ownerId);
  if (!canRead(caller.accountId, grant, owner) || copy === undefined) return noContent();

  const etag = etagFor(copy.seq);
  if (ifNoneMatch(headers['if-none-match'], etag)) return notModified(etag);
  return json(200, { blob: encodeBase64url(copy.blob) }, { etag });
}

/**
 * `DELETE /grants/{id}`: removes one person. Sets `revoked` on the grant, which
 * ends its reads at once, then deletes its copy. `204` whatever the grant's
 * state, so a retry is safe; a caller who is not the grant's owner changes
 * nothing.
 */
export async function removeGrant({ caller, store }: RouteContext, grantId: string) {
  if (await store.revokeGrant(grantId, caller.accountId)) await store.deleteCopy(grantId);
  return noContent();
}

/**
 * `DELETE /grants`: stop all sharing. Adds one to the account's generation,
 * which ends every grant it made at once, then deletes their copies. `204`.
 */
export async function stopAllSharing({ caller, store }: RouteContext) {
  const generation = await store.bumpGeneration(caller.accountId);
  if (generation !== undefined) await store.deleteCopiesBefore(caller.accountId, generation);
  return noContent();
}

/**
 * Throws the refusal an upload of `seq` gets in the grant's current state. A
 * grant that no longer exists is `grantGone` for any caller; otherwise the
 * order is `notOwner`, `grantGone`, `staleSeq`. Otherwise returns the
 * owner's generation, which the write's conditions require to be unchanged.
 */
async function uploadGeneration(store: Store, grantId: string, callerId: string, seq: number): Promise<number> {
  const grant = await store.getGrant(grantId);
  // Deleting a Viewer's account deletes the grants made to it, so a grant that
  // no longer exists is gone for its owner too.
  if (grant === undefined) throw new ApiError('grantGone');
  if (grant.ownerId !== callerId) throw new ApiError('notOwner');
  const owner = await store.getAccount(grant.ownerId);
  if (grant.revoked || owner === undefined || owner.status !== 'active' || owner.generation !== grant.generation) {
    throw new ApiError('grantGone');
  }
  if (grant.seq >= seq) throw new ApiError('staleSeq', { current: grant.seq });
  return owner.generation;
}

/** `If-None-Match` matches: `*`, the ETag, or its weak form, alone or in a list. */
function ifNoneMatch(header: string | undefined, etag: string): boolean {
  if (header === undefined) return false;
  return header.split(',').some((candidate) => {
    const tag = candidate.trim();
    return tag === '*' || tag === etag || tag === `W/${etag}`;
  });
}

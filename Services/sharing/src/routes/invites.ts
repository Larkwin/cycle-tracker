import {
  ApiError,
  KEY_BYTES,
  MAC_BYTES,
  MAX_BLOB_BYTES,
  WRAPPED_KEY_BYTES,
  decodeBase64url,
  encodeBase64url,
  inviteUnavailable,
  isSealedNameLength,
  json,
  noContent,
  readBytes,
  readId,
  readSeq,
  sameBytes,
  sha256,
  type Body,
} from '../http';
import type { InviteItem } from '../store';
import type { RouteContext } from './context';

/** The service sets this expiry from its own clock when the invite is created. */
export const INVITE_LIFETIME_SECONDS = 7 * 24 * 60 * 60;
/** How long the recipient can read an active invite after approval. */
export const PICK_UP_SECONDS = 30 * 24 * 60 * 60;
/** The third rejected bind makes the invite dead. */
export const MAX_FAILED_BINDS = 3;

/**
 * `POST /invites`: stores a `pending` invite. An exact repeat from the same
 * owner with the same `redeemHash` answers `204`; any other request for a taken
 * id gets `duplicateId`.
 */
export async function createInvite({ caller, body, now, store }: RouteContext) {
  const inviteId = readId(body, 'inviteId');
  const redeemHash = readBytes(body, 'redeemHash', { exactly: KEY_BYTES });

  if (await store.createInvite(inviteId, caller.accountId, redeemHash, now + INVITE_LIFETIME_SECONDS)) {
    return noContent();
  }
  const existing = await store.getInvite(inviteId);
  if (existing?.ownerId === caller.accountId && sameBytes(existing.redeemHash, redeemHash)) return noContent();
  throw new ApiError('duplicateId');
}

/**
 * `POST /invites/{id}/redeem`: binds a `pending` invite to the caller. The
 * service checks `SHA-256(redeemKey)` against `redeemHash`; the invite token
 * itself never reaches it.
 */
export async function redeemInvite({ caller, body, now, store }: RouteContext, inviteId: string) {
  const redeemKey = readBytes(body, 'redeemKey', { exactly: KEY_BYTES });
  const recipientPub = readBytes(body, 'agreementPub', { exactly: KEY_BYTES });
  const bindMac = readBytes(body, 'bindMac', { exactly: MAC_BYTES });
  const sealedName = readBytes(body, 'sealedName', { check: isSealedNameLength });

  const bound = await store.redeemInvite({
    inviteId,
    redeemHash: sha256(redeemKey),
    recipientId: caller.accountId,
    recipientPub,
    bindMac,
    sealedName,
    now,
  });
  if (bound) return noContent();

  const invite = await store.getInvite(inviteId);
  if (invite !== undefined && isRepeatRedeem(invite, caller.accountId, bindMac, now)) return noContent();
  throw inviteUnavailable();
}

/**
 * `POST /invites/{id}/approve`: one transaction that activates the invite and
 * stores the grant and its first copy, only for the bind whose `bindMac` the
 * owner checked.
 */
export async function approveInvite({ caller, body, now, store }: RouteContext, inviteId: string) {
  const bindMac = readBytes(body, 'bindMac', { exactly: MAC_BYTES });
  const grantId = readId(body, 'grantId');
  const wrappedKey = readBytes(body, 'wrappedKey', { exactly: WRAPPED_KEY_BYTES });
  const grantKeyMac = readBytes(body, 'grantKeyMac', { exactly: MAC_BYTES });
  const seq = readSeq(body, 'seq');
  const blob = readBlob(body);

  const invite = await store.getInvite(inviteId);
  if (invite === undefined || invite.ownerId !== caller.accountId) throw inviteUnavailable();
  if (isRepeatApprove(invite, caller.accountId, grantId, bindMac)) return noContent();
  if (invite.state !== 'bound' || invite.recipientId === undefined) throw inviteUnavailable();

  const account = await store.getAccount(caller.accountId);
  if (account?.status !== 'active') throw inviteUnavailable();

  const refusal = await store.approveInvite({
    inviteId,
    ownerId: caller.accountId,
    recipientId: invite.recipientId,
    bindMac,
    grantId,
    wrappedKey,
    grantKeyMac,
    blob,
    seq,
    generation: account.generation,
    now,
    pickUpUntil: now + PICK_UP_SECONDS,
  });
  if (refusal === undefined) return noContent();

  // A concurrent identical approve may have won the race.
  const after = await store.getInvite(inviteId);
  if (after !== undefined && isRepeatApprove(after, caller.accountId, grantId, bindMac)) return noContent();
  // The invite's own conditions are checked first, so a changed bind gets the
  // generic invite error even when the grant id is also taken.
  if (refusal === 'grant') throw new ApiError('duplicateId');
  if (refusal === 'conflict') throw new ApiError('internal');
  throw inviteUnavailable();
}

/**
 * `GET /invites/{id}`: the caller's own view of the invite. Anyone who is not
 * its owner or its current recipient, and every invite that can no longer be
 * used, gets the generic invite error.
 *
 * - The owner sees `state` while the invite is `pending` or `bound` and
 *   unexpired, plus the recipient's `agreementPub`, `bindMac` and `sealedName`
 *   while it is `bound`.
 * - The recipient sees `state` while the invite is `bound` and unexpired, and
 *   once it is `active` also `grantId`, `wrappedKey` and `grantKeyMac`, for 30
 *   days after approval whatever `expiresAt` says. The read checks that limit
 *   itself against `ttl`, because TTL deletes items only some time later.
 * - The owner also sees `active` for those 30 days. A rejected recipient is no
 *   longer a party, so its next poll gets the generic invite error.
 */
export async function readInvite({ caller, now, store }: RouteContext, inviteId: string) {
  const invite = await store.getInvite(inviteId);
  if (invite === undefined) throw inviteUnavailable();

  const usable =
    ((invite.state === 'pending' || invite.state === 'bound') && now < invite.expiresAt) ||
    (invite.state === 'active' && now < invite.ttl);
  if (!usable) throw inviteUnavailable();

  if (invite.ownerId === caller.accountId) {
    if (invite.state !== 'bound') return json(200, { state: invite.state });
    if (invite.recipientPub === undefined || invite.bindMac === undefined || invite.sealedName === undefined) {
      throw new ApiError('internal');
    }
    return json(200, {
      state: 'bound',
      agreementPub: encodeBase64url(invite.recipientPub),
      bindMac: encodeBase64url(invite.bindMac),
      sealedName: encodeBase64url(invite.sealedName),
    });
  }

  if (invite.recipientId !== undefined && invite.recipientId === caller.accountId) {
    if (invite.state !== 'active') return json(200, { state: invite.state });
    const grant = invite.grantId === undefined ? undefined : await store.getGrant(invite.grantId);
    if (grant === undefined || invite.grantId === undefined) throw inviteUnavailable();
    return json(200, {
      state: 'active',
      grantId: invite.grantId,
      wrappedKey: encodeBase64url(grant.wrappedKey),
      grantKeyMac: encodeBase64url(grant.grantKeyMac),
    });
  }

  throw inviteUnavailable();
}

/**
 * `POST /invites/{id}/reject`: rejects the bind whose `bindMac` the body names,
 * so a reject retried after a lost response can never reject a newer bind the
 * owner never checked. A repeated reject is not recognised and gets the
 * generic invite error.
 */
export async function rejectInvite({ caller, body, now, store }: RouteContext, inviteId: string) {
  const bindMac = readBytes(body, 'bindMac', { exactly: MAC_BYTES });

  const invite = await store.getInvite(inviteId);
  if (
    invite === undefined ||
    invite.ownerId !== caller.accountId ||
    invite.state !== 'bound' ||
    now >= invite.expiresAt ||
    !sameBytes(invite.bindMac, bindMac)
  ) {
    throw inviteUnavailable();
  }

  const failedAfter = invite.failedBinds + 1;
  const rejected = await store.rejectInvite({
    inviteId,
    ownerId: caller.accountId,
    bindMac,
    // The write's condition requires the value read here, so two rejects racing can't both count once.
    failedBinds: invite.failedBinds,
    next: failedAfter >= MAX_FAILED_BINDS ? 'dead' : 'pending',
    now,
  });
  if (!rejected) throw inviteUnavailable();
  return noContent();
}

/**
 * `DELETE /invites/{id}`: "Decline". Ends a `pending` or `bound` invite at once.
 * The owner can add the person again with a new invite.
 */
export async function declineInvite({ caller, now, store }: RouteContext, inviteId: string) {
  if (!(await store.declineInvite(inviteId, caller.accountId, now))) throw inviteUnavailable();
  return noContent();
}

/**
 * An exact repeat of a redeem that succeeded: the same recipient with the same
 * `bindMac`, while the invite is `bound` and before `expiresAt`, or while it is
 * `active` and within the 30 days after approval.
 */
function isRepeatRedeem(invite: InviteItem, recipientId: string, bindMac: Uint8Array, now: number): boolean {
  if (invite.recipientId !== recipientId || !sameBytes(invite.bindMac, bindMac)) return false;
  if (invite.state === 'bound') return now < invite.expiresAt;
  if (invite.state === 'active') return now < invite.ttl;
  return false;
}

/** An exact repeat of an approve that succeeded: active, same owner, same `grantId` and `bindMac`. */
function isRepeatApprove(invite: InviteItem, ownerId: string, grantId: string, bindMac: Uint8Array): boolean {
  return (
    invite.state === 'active' &&
    invite.ownerId === ownerId &&
    invite.grantId === grantId &&
    sameBytes(invite.bindMac, bindMac)
  );
}

/** The first copy: `badRequest` when malformed or empty, `tooLarge` over the size limit. */
function readBlob(body: Body): Uint8Array {
  const value = body.blob;
  const blob = typeof value === 'string' ? decodeBase64url(value) : undefined;
  if (blob === undefined || blob.length === 0) throw new ApiError('badRequest');
  if (blob.length > MAX_BLOB_BYTES) throw new ApiError('tooLarge');
  return blob;
}

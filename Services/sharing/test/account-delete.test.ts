import { randomUUID } from 'node:crypto';
import { beforeAll, describe, expect, it } from 'vitest';
import {
  b64,
  bytes,
  inviteSecrets,
  newFaultyService,
  newParty,
  redeemBody,
  registered,
  share,
  signed,
  type Call,
  type FaultyStore,
  type Party,
} from './support/harness';

// DELETE /account (design.md, "Delete everything" and "The writes that carry the rules").
// The store is the fault-injecting one; with no fault armed it behaves exactly as the deployed store.

const NOW = 1_795_000_000;

let call: Call;
let store: FaultyStore;

beforeAll(async () => {
  ({ call, store } = await newFaultyService());
});

type Result = Awaited<ReturnType<Call>>;

const deleteAccount = (by: Party, now = NOW + 60) => call(signed(by, { method: 'DELETE', path: '/account', now }));

const read = (viewer: Party, grantId: string, now = NOW + 60) =>
  call(signed(viewer, { method: 'GET', path: `/grants/${grantId}/snapshot`, now }));

const upload = (by: Party, grantId: string, seq: number, now = NOW + 60) =>
  call(signed(by, { method: 'PUT', path: `/grants/${grantId}/snapshot`, body: { blob: b64(bytes(12 + 4096 + 16)), seq }, now }));

async function expectEmpty(result: Result, viewer: Party) {
  expect(result).toEqual(await read(viewer, randomUUID()));
  expect(result.statusCode).toBe(204);
  expect(result.body).toBe('');
}

/** A `pending` invite from `owner`. */
async function pendingInvite(owner: Party, now = NOW) {
  const secrets = inviteSecrets();
  const result = await call(signed(owner, { path: '/invites', body: { inviteId: secrets.inviteId, redeemHash: b64(secrets.redeemHash) }, now }));
  expect(result.statusCode).toBe(204);
  return secrets;
}

/** An invite from `owner` that `recipient` redeemed and the owner never approved. */
async function boundInvite(owner: Party, recipient: Party, now = NOW) {
  const secrets = await pendingInvite(owner, now);
  const result = await call(signed(recipient, { path: `/invites/${secrets.inviteId}/redeem`, body: redeemBody(secrets.redeemKey, recipient).body, now }));
  expect(result.statusCode).toBe(204);
  return secrets;
}

describe('DELETE /account', () => {
  it('deletes the account, everything it owns, the grants made to it and the invites it redeemed', async () => {
    const a = await registered(call, NOW);
    const b = await registered(call, NOW);
    const c = await registered(call, NOW);
    const fromA = await share(call, a, b, NOW);
    const toA = await share(call, c, a, NOW);
    const pending = await pendingInvite(a);
    const redeemedByA = await boundInvite(c, a);
    const unrelated = await share(call, b, c, NOW);

    const result = await deleteAccount(a);
    expect(result.statusCode).toBe(204);
    expect(result.body).toBe('');

    expect(await store.getAccount(a.accountId)).toBeUndefined();
    for (const grantId of [fromA.grantId, toA.grantId]) {
      expect(await store.getGrant(grantId), grantId).toBeUndefined();
      expect(await store.getCopy(grantId), grantId).toBeUndefined();
    }
    for (const inviteId of [fromA.inviteId, toA.inviteId, pending.inviteId, redeemedByA.inviteId]) {
      expect(await store.getInvite(inviteId), inviteId).toBeUndefined();
    }

    // A's Viewer reads the empty result, and C's uploads to the grant it made to A are refused.
    await expectEmpty(await read(b, fromA.grantId), b);
    expect((await upload(c, toA.grantId, 2)).body).toBe('{"error":"grantGone"}');

    // Nothing that isn't linked to A changes.
    expect((await read(c, unrelated.grantId)).statusCode).toBe(200);
    expect(await store.getAccount(b.accountId)).toMatchObject({ status: 'active' });
    expect(await store.getAccount(c.accountId)).toMatchObject({ status: 'active' });
  });

  it('answers 204 to a retry after the purge, and to a key that never registered', async () => {
    const a = await registered(call, NOW);
    await share(call, a, await registered(call, NOW), NOW);
    expect((await deleteAccount(a)).statusCode).toBe(204);
    expect((await deleteAccount(a, NOW + 120)).statusCode).toBe(204);
    expect(await store.getAccount(a.accountId)).toBeUndefined();

    expect((await deleteAccount(newParty())).statusCode).toBe(204);
  });

  it('deletes an invite made by a key that never registered', async () => {
    const unregistered = newParty();
    const { inviteId } = await pendingInvite(unregistered);
    expect((await deleteAccount(unregistered)).statusCode).toBe(204);
    expect(await store.getInvite(inviteId)).toBeUndefined();
  });

  it('takes no body: a DELETE with one is badRequest, and deletes nothing', async () => {
    const a = await registered(call, NOW);
    const result = await call(signed(a, { method: 'DELETE', path: '/account', body: {}, now: NOW + 60 }));
    expect(result.body).toBe('{"error":"badRequest"}');
    expect(await store.getAccount(a.accountId)).toMatchObject({ status: 'active' });
  });
});

describe('DELETE /account with a fault part-way through the purge', () => {
  it('kills reads at once, ignores the account in the meantime, and a retry finishes the purge', async () => {
    const owner = await registered(call, NOW);
    const viewer = await registered(call, NOW);
    const fromOwner = await share(call, owner, viewer, NOW);
    const toOwner = await share(call, viewer, owner, NOW);

    // The copies are deleted, then the call that deletes the grants and invites fails.
    store.failDeletesAfter = 1;
    const failed = await deleteAccount(owner);
    expect(failed.statusCode).toBe(500);
    expect(failed.body).toBe('{"error":"internal"}');

    expect(await store.getAccount(owner.accountId)).toMatchObject({ status: 'deleting', generation: 0 });
    expect(await store.getGrant(fromOwner.grantId)).toBeDefined();
    expect(await store.getCopy(fromOwner.grantId)).toBeUndefined();
    expect(await store.getCopy(toOwner.grantId)).toBeUndefined();

    // While the account is being deleted, its grants read empty, refuse uploads,
    // and stop all sharing and remove change nothing.
    await expectEmpty(await read(viewer, fromOwner.grantId), viewer);
    expect((await upload(owner, fromOwner.grantId, 2)).body).toBe('{"error":"grantGone"}');
    expect((await call(signed(owner, { method: 'DELETE', path: '/grants', now: NOW + 60 }))).statusCode).toBe(204);
    expect((await call(signed(owner, { method: 'DELETE', path: `/grants/${fromOwner.grantId}`, now: NOW + 60 }))).statusCode).toBe(204);
    expect(await store.getAccount(owner.accountId)).toMatchObject({ status: 'deleting', generation: 0 });
    expect(await store.getGrant(fromOwner.grantId)).toMatchObject({ revoked: false });

    const retry = await deleteAccount(owner, NOW + 120);
    expect(retry.statusCode).toBe(204);
    expect(await store.getAccount(owner.accountId)).toBeUndefined();
    for (const grantId of [fromOwner.grantId, toOwner.grantId]) expect(await store.getGrant(grantId), grantId).toBeUndefined();
    for (const inviteId of [fromOwner.inviteId, toOwner.inviteId]) expect(await store.getInvite(inviteId), inviteId).toBeUndefined();

    expect((await deleteAccount(owner, NOW + 180)).statusCode).toBe(204);
  });
});

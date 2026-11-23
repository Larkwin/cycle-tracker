import { randomUUID } from 'node:crypto';
import { afterEach, beforeAll, describe, expect, it } from 'vitest';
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

afterEach(() => store.reset());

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

/** Every grant named here, its copy, and every invite named here are gone. */
async function expectGone(grantIds: readonly string[], inviteIds: readonly string[]) {
  for (const grantId of grantIds) {
    expect(await store.getGrant(grantId), grantId).toBeUndefined();
    expect(await store.getCopy(grantId), grantId).toBeUndefined();
  }
  for (const inviteId of inviteIds) expect(await store.getInvite(inviteId), inviteId).toBeUndefined();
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

  it('deletes an invite redeemed by a key that never registered', async () => {
    const owner = await registered(call, NOW);
    const unregistered = newParty();
    const { inviteId } = await boundInvite(owner, unregistered);
    expect((await deleteAccount(unregistered)).statusCode).toBe(204);
    expect(await store.getInvite(inviteId)).toBeUndefined();
    expect(await store.getAccount(owner.accountId)).toMatchObject({ status: 'active' });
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

describe("DELETE /account's extra passes", () => {
  it('deletes a grant made to the account after the main pass in the next pass, and stops at the first empty pass', async () => {
    const a = await registered(call, NOW);
    const b = await registered(call, NOW);
    const c = await registered(call, NOW);
    const fromA = await share(call, a, b, NOW);

    // C approves a grant to A just after the main pass has queried and deleted.
    const found: boolean[] = [];
    let late = '';
    store.afterPurgePass = async (passFound) => {
      found.push(passFound);
      if (found.length === 1) late = await store.writeGrant(c.accountId, a.accountId);
    };

    const result = await deleteAccount(a);
    expect(result.statusCode).toBe(204);
    // The main pass found A's grant, the next found the late one, and the one after that found nothing.
    expect(found).toEqual([true, true, false]);
    await expectGone([fromA.grantId, late], [fromA.inviteId]);
    expect(await store.getAccount(a.accountId)).toBeUndefined();
    expect(await store.getAccount(c.accountId)).toMatchObject({ status: 'active' });
  });

  it('runs 3 passes after the main one at most, then deletes the account and answers 204, leaving the last late grant', async () => {
    const a = await registered(call, NOW);
    const b = await registered(call, NOW);
    const c = await registered(call, NOW);
    const fromA = await share(call, a, b, NOW);

    // A new grant to A appears after every pass, so no pass ever comes back empty.
    const found: boolean[] = [];
    const late: string[] = [];
    store.afterPurgePass = async (passFound) => {
      found.push(passFound);
      late.push(await store.writeGrant(c.accountId, a.accountId));
    };

    const result = await deleteAccount(a);
    expect(result.statusCode).toBe(204);
    expect(result.body).toBe('');
    // Exactly 4 passes: the main one and 3 more, each finding the grant written after the pass before it.
    expect(found).toEqual([true, true, true, true]);
    expect(late).toHaveLength(4);
    await expectGone([fromA.grantId, ...late.slice(0, 3)], [fromA.inviteId]);

    // The grant written after the last pass escapes, and the account is deleted regardless.
    const leftBehind = late[3]!;
    expect(await store.getGrant(leftBehind)).toMatchObject({ ownerId: c.accountId, viewerId: a.accountId });
    expect(await store.getCopy(leftBehind)).toBeDefined();
    expect(await store.getAccount(a.accountId)).toBeUndefined();
  });
});

describe('DELETE /account across index pages and delete batches', () => {
  it('follows byOwner across pages and deletes in more than one batch of 25', async () => {
    const a = await registered(call, NOW);
    const b = await registered(call, NOW);
    const fromA = [await share(call, a, b, NOW), await share(call, a, b, NOW)];
    const toA = await share(call, b, a, NOW);
    const pending = await Promise.all(Array.from({ length: 30 }, () => pendingInvite(a)));

    store.pageLimit = 4;
    const result = await deleteAccount(a);
    expect(result.statusCode).toBe(204);

    // byOwner holds 34 items for A: 30 pending invites, and 2 grants with their 2 invites. In pages of 4
    // that is at least 9 pages, plus byViewer's page and the extra pass's two.
    expect(store.seen.indexPages).toBeGreaterThanOrEqual(Math.ceil(34 / 4) + 3);
    // The 3 copies first, then the 36 linked items (34 through byOwner, toA's invite and grant through byViewer).
    expect(store.seen.batchSizes).toEqual([3, 25, 11]);

    await expectGone(
      [...fromA.map((grant) => grant.grantId), toA.grantId],
      [...fromA.map((grant) => grant.inviteId), toA.inviteId, ...pending.map((invite) => invite.inviteId)],
    );
    expect(await store.getAccount(a.accountId)).toBeUndefined();
  });
});

describe('DELETE /account when DynamoDB leaves deletes unprocessed', () => {
  it('retries them, deletes everything and answers 204', async () => {
    const a = await registered(call, NOW);
    const b = await registered(call, NOW);
    const fromA = await share(call, a, b, NOW);
    const toA = await share(call, b, a, NOW);

    store.unprocessedBatches = 1;
    const result = await deleteAccount(a);
    expect(result.statusCode).toBe(204);
    // The first batch, the 2 copies, handed one back; it went through on the retry after 50 ms.
    expect(store.seen.batchSizes).toEqual([2, 1, 4]);
    expect(store.seen.waits).toEqual([50]);

    await expectGone([fromA.grantId, toA.grantId], [fromA.inviteId, toA.inviteId]);
    expect(await store.getAccount(a.accountId)).toBeUndefined();
  });

  it('answers 500 internal once the retries run out, and a later call with no fault finishes the purge', async () => {
    const a = await registered(call, NOW);
    const b = await registered(call, NOW);
    const fromA = await share(call, a, b, NOW);
    const toA = await share(call, b, a, NOW);

    store.unprocessedBatches = Infinity;
    const failed = await deleteAccount(a);
    expect(failed.statusCode).toBe(500);
    expect(failed.body).toBe('{"error":"internal"}');
    // 6 attempts at the copies, with backoff between them, then the call gave up.
    expect(store.seen.waits).toEqual([50, 100, 200, 400, 800]);
    expect(await store.getAccount(a.accountId)).toMatchObject({ status: 'deleting' });
    expect(await store.getGrant(fromA.grantId)).toBeDefined();
    expect(await store.getGrant(toA.grantId)).toBeDefined();

    store.reset();
    const retry = await deleteAccount(a, NOW + 120);
    expect(retry.statusCode).toBe(204);
    await expectGone([fromA.grantId, toA.grantId], [fromA.inviteId, toA.inviteId]);
    expect(await store.getAccount(a.accountId)).toBeUndefined();
  });
});

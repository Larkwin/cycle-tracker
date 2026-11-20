import { randomUUID } from 'node:crypto';
import { beforeAll, describe, expect, it } from 'vitest';
import type { Store } from '../src/store';
import {
  MAX_BLOB_BYTES,
  approveBody,
  b64,
  bytes,
  genericInviteError,
  inviteSecrets,
  newParty,
  newService,
  redeemBody,
  signed,
  type Call,
  type Party,
} from './support/harness';

// The invite endpoints (design.md, "Sharing Service API", "The writes that carry the rules" and "Repeated writes").

const NOW = 1_795_000_000;
const WEEK = 7 * 24 * 60 * 60;
const MONTH = 30 * 24 * 60 * 60;

let call: Call;
let store: Store;
let owner: Party;
let recipient: Party;

beforeAll(async () => {
  ({ call, store } = await newService());
  owner = newParty();
  recipient = newParty();
  for (const party of [owner, recipient]) {
    await call(signed(party, { path: '/accounts', body: { agreementPub: b64(party.agreementPub) }, now: NOW }));
  }
});

async function create(now = NOW, by = owner) {
  const secrets = inviteSecrets();
  const result = await call(
    signed(by, { path: '/invites', body: { inviteId: secrets.inviteId, redeemHash: b64(secrets.redeemHash) }, now }),
  );
  expect(result.statusCode).toBe(204);
  return secrets;
}

async function redeem(inviteId: string, redeemKey: Uint8Array, now: number, by = recipient, bindMac?: Uint8Array) {
  const request = redeemBody(redeemKey, by, bindMac);
  const result = await call(signed(by, { path: `/invites/${inviteId}/redeem`, body: request.body, now }));
  return { result, bindMac: request.bindMac };
}

async function expectGeneric(result: Awaited<ReturnType<Call>>, now: number) {
  const reference = await genericInviteError(call, recipient, now);
  expect(result).toEqual(reference);
  expect(result.statusCode).toBe(404);
  expect(result.body).toBe('{"error":"inviteUnavailable"}');
}

describe('POST /invites', () => {
  it('stores a pending invite with the service clock setting expiresAt and ttl', async () => {
    const { inviteId, redeemHash } = await create();
    const invite = await store.getInvite(inviteId);
    expect(invite).toMatchObject({ ownerId: owner.accountId, state: 'pending', failedBinds: 0, expiresAt: NOW + WEEK, ttl: NOW + WEEK });
    expect(Buffer.from(invite!.redeemHash)).toEqual(Buffer.from(redeemHash));
    expect(Object.keys(invite!).sort()).toEqual(
      ['GSI1PK', 'PK', 'SK', 'expiresAt', 'failedBinds', 'ownerId', 'redeemHash', 'state', 'ttl'].sort(),
    );
  });

  it('answers 204 for an exact repeat, and duplicateId for anything else with the same id', async () => {
    const { inviteId, redeemHash } = await create();
    const repeat = await call(signed(owner, { path: '/invites', body: { inviteId, redeemHash: b64(redeemHash) }, now: NOW + 5 }));
    expect(repeat.statusCode).toBe(204);

    const otherHash = await call(signed(owner, { path: '/invites', body: { inviteId, redeemHash: b64(bytes(32)) }, now: NOW }));
    expect(otherHash.statusCode).toBe(409);
    expect(otherHash.body).toBe('{"error":"duplicateId"}');

    const otherOwner = await call(signed(recipient, { path: '/invites', body: { inviteId, redeemHash: b64(redeemHash) }, now: NOW }));
    expect(otherOwner.body).toBe('{"error":"duplicateId"}');
  });

  it('lower-cases the invite id', async () => {
    const secrets = inviteSecrets();
    const upper = secrets.inviteId.toUpperCase();
    await call(signed(owner, { path: '/invites', body: { inviteId: upper, redeemHash: b64(secrets.redeemHash) }, now: NOW }));
    expect(await store.getInvite(secrets.inviteId)).toBeDefined();
  });

  it('answers badRequest for an id that is not a UUID or a hash of the wrong length', async () => {
    const notUuid = await call(signed(owner, { path: '/invites', body: { inviteId: 'i1', redeemHash: b64(bytes(32)) }, now: NOW }));
    expect(notUuid.body).toBe('{"error":"badRequest"}');
    const shortHash = await call(signed(owner, { path: '/invites', body: { inviteId: randomUUID(), redeemHash: b64(bytes(31)) }, now: NOW }));
    expect(shortHash.body).toBe('{"error":"badRequest"}');
  });
});

describe('POST /invites/{id}/redeem', () => {
  it('binds the invite to the caller with redeemKey, never the token', async () => {
    const { inviteId, redeemKey } = await create();
    const { result, bindMac } = await redeem(inviteId, redeemKey, NOW + 60);
    expect(result.statusCode).toBe(204);

    const invite = await store.getInvite(inviteId);
    expect(invite).toMatchObject({ state: 'bound', recipientId: recipient.accountId, GSI2PK: `VIEWER#${recipient.accountId}` });
    expect(Buffer.from(invite!.recipientPub!)).toEqual(Buffer.from(recipient.agreementPub));
    expect(Buffer.from(invite!.bindMac!)).toEqual(Buffer.from(bindMac));
    expect(invite!.sealedName).toHaveLength(12 + 256 + 16);
  });

  it('gives a wrong redeemKey the generic invite error, identical to an unknown invite', async () => {
    const { inviteId } = await create();
    const { result } = await redeem(inviteId, bytes(32), NOW + 60);
    await expectGeneric(result, NOW + 60);
    expect((await store.getInvite(inviteId))?.state).toBe('pending');
  });

  it('works one second before expiry and is refused at the expiry instant', async () => {
    const early = await create();
    expect((await redeem(early.inviteId, early.redeemKey, NOW + WEEK - 1)).result.statusCode).toBe(204);

    const late = await create();
    await expectGeneric((await redeem(late.inviteId, late.redeemKey, NOW + WEEK)).result, NOW + WEEK);
  });

  it('has one winner: a second recipient gets the generic invite error', async () => {
    const { inviteId, redeemKey } = await create();
    await redeem(inviteId, redeemKey, NOW + 60);
    const second = await redeem(inviteId, redeemKey, NOW + 61, newParty());
    await expectGeneric(second.result, NOW + 61);
    expect((await store.getInvite(inviteId))?.recipientId).toBe(recipient.accountId);
  });

  it("refuses the invite's own owner with the generic invite error", async () => {
    const { inviteId, redeemKey } = await create();
    const { result } = await redeem(inviteId, redeemKey, NOW + 60, owner);
    await expectGeneric(result, NOW + 60);
    expect(await store.getInvite(inviteId)).toMatchObject({ state: 'pending' });
    expect((await store.getInvite(inviteId))?.recipientId).toBeUndefined();
  });

  it('answers 204 for an exact repeat while bound and before expiry only', async () => {
    const { inviteId, redeemKey } = await create();
    const { bindMac } = await redeem(inviteId, redeemKey, NOW + 60);
    expect((await redeem(inviteId, redeemKey, NOW + 120, recipient, bindMac)).result.statusCode).toBe(204);
    await expectGeneric((await redeem(inviteId, redeemKey, NOW + 120, recipient, bytes(32))).result, NOW + 120);
    await expectGeneric((await redeem(inviteId, redeemKey, NOW + WEEK, recipient, bindMac)).result, NOW + WEEK);
  });

  it('checks the signature against the path as received, then lower-cases the id', async () => {
    const { inviteId, redeemKey } = await create();
    const request = redeemBody(redeemKey, recipient);
    const path = `/invites/${inviteId.toUpperCase()}/redeem`;
    const result = await call(signed(recipient, { path, body: request.body, now: NOW + 60 }));
    expect(result.statusCode).toBe(204);
    expect((await store.getInvite(inviteId))?.state).toBe('bound');

    const mismatched = await call(
      signed(recipient, { path, signedPath: `/invites/${inviteId}/redeem`, body: request.body, now: NOW + 60 }),
    );
    expect(mismatched.body).toBe('{"error":"unauthorized"}');
  });

  it('gives a path id that is not a UUID the generic invite error', async () => {
    const result = await call(signed(recipient, { path: '/invites/i1/redeem', body: redeemBody(bytes(32), recipient).body, now: NOW }));
    await expectGeneric(result, NOW);
  });

  it('answers badRequest for a sealed name that is not a whole number of 256-byte buckets', async () => {
    const { inviteId, redeemKey } = await create();
    const body = { ...redeemBody(redeemKey, recipient).body, sealedName: b64(bytes(100)) };
    const result = await call(signed(recipient, { path: `/invites/${inviteId}/redeem`, body, now: NOW + 60 }));
    expect(result.body).toBe('{"error":"badRequest"}');
  });
});

describe('POST /invites/{id}/approve', () => {
  async function bound(now = NOW) {
    const secrets = await create(now);
    const { bindMac } = await redeem(secrets.inviteId, secrets.redeemKey, now + 60);
    return { ...secrets, bindMac };
  }

  it('activates the invite and stores the grant and its first copy in one transaction', async () => {
    const { inviteId, bindMac } = await bound();
    const approve = approveBody(bindMac);
    const result = await call(signed(owner, { path: `/invites/${inviteId}/approve`, body: approve.body, now: NOW + 120 }));
    expect(result.statusCode).toBe(204);

    const invite = await store.getInvite(inviteId);
    expect(invite).toMatchObject({ state: 'active', grantId: approve.grantId, ttl: NOW + 120 + MONTH });
    expect(await store.getGrant(approve.grantId)).toMatchObject({
      ownerId: owner.accountId,
      viewerId: recipient.accountId,
      revoked: false,
      generation: 0,
      seq: 1,
      etag: '"1"',
    });
    expect(await store.getCopy(approve.grantId)).toMatchObject({ seq: 1, updatedAt: NOW + 120 });
  });

  it('answers 204 for an exact repeat', async () => {
    const { inviteId, bindMac } = await bound();
    const approve = approveBody(bindMac);
    await call(signed(owner, { path: `/invites/${inviteId}/approve`, body: approve.body, now: NOW + 120 }));
    const repeat = await call(signed(owner, { path: `/invites/${inviteId}/approve`, body: approve.body, now: NOW + 180 }));
    expect(repeat.statusCode).toBe(204);
  });

  it('acts only on the bind the owner checked', async () => {
    const { inviteId } = await bound();
    const approve = approveBody(bytes(32));
    const result = await call(signed(owner, { path: `/invites/${inviteId}/approve`, body: approve.body, now: NOW + 120 }));
    await expectGeneric(result, NOW + 120);
    expect((await store.getInvite(inviteId))?.state).toBe('bound');
    expect(await store.getGrant(approve.grantId)).toBeUndefined();
  });

  it('refuses anyone but the owner', async () => {
    const { inviteId, bindMac } = await bound();
    const result = await call(signed(recipient, { path: `/invites/${inviteId}/approve`, body: approveBody(bindMac).body, now: NOW + 120 }));
    await expectGeneric(result, NOW + 120);
  });

  it('answers duplicateId for a grant id already in use', async () => {
    const first = await bound();
    const approve = approveBody(first.bindMac);
    await call(signed(owner, { path: `/invites/${first.inviteId}/approve`, body: approve.body, now: NOW + 120 }));

    const second = await bound();
    const reuse = approveBody(second.bindMac, approve.grantId);
    const result = await call(signed(owner, { path: `/invites/${second.inviteId}/approve`, body: reuse.body, now: NOW + 120 }));
    expect(result.statusCode).toBe(409);
    expect(result.body).toBe('{"error":"duplicateId"}');
    expect((await store.getInvite(second.inviteId))?.state).toBe('bound');
  });

  it('accepts a first copy at the size limit and answers tooLarge one byte over it', async () => {
    const atLimit = await bound();
    const fits = approveBody(atLimit.bindMac, randomUUID(), MAX_BLOB_BYTES);
    expect((await call(signed(owner, { path: `/invites/${atLimit.inviteId}/approve`, body: fits.body, now: NOW + 120 }))).statusCode).toBe(204);

    const over = await bound();
    const tooBig = approveBody(over.bindMac, randomUUID(), MAX_BLOB_BYTES + 1);
    const result = await call(signed(owner, { path: `/invites/${over.inviteId}/approve`, body: tooBig.body, now: NOW + 120 }));
    expect(result.statusCode).toBe(413);
    expect(result.body).toBe('{"error":"tooLarge"}');
    expect((await store.getInvite(over.inviteId))?.state).toBe('bound');
  });

  it('lets the recipient repeat its redeem while active, within the 30 days after approval only', async () => {
    const { inviteId, redeemKey, bindMac } = await bound();
    await call(signed(owner, { path: `/invites/${inviteId}/approve`, body: approveBody(bindMac).body, now: NOW + 120 }));
    expect((await redeem(inviteId, redeemKey, NOW + 120 + MONTH - 1, recipient, bindMac)).result.statusCode).toBe(204);
    await expectGeneric((await redeem(inviteId, redeemKey, NOW + 120 + MONTH, recipient, bindMac)).result, NOW + 120 + MONTH);
  });
});

// GET /invites/{id}, reject and decline (design.md, "Sharing Service API").

const RECIPIENT_FIELDS = ['recipientId', 'recipientPub', 'bindMac', 'sealedName', 'GSI2PK'];

async function boundInvite(now = NOW, by = recipient) {
  const secrets = await create(now);
  const request = redeemBody(secrets.redeemKey, by);
  const result = await call(signed(by, { path: `/invites/${secrets.inviteId}/redeem`, body: request.body, now: now + 60 }));
  expect(result.statusCode).toBe(204);
  return { ...secrets, bindMac: request.bindMac, sealedName: request.body.sealedName };
}

const view = (party: Party, inviteId: string, now: number) =>
  call(signed(party, { method: 'GET', path: `/invites/${inviteId}`, now }));

const reject = (inviteId: string, bindMac: Uint8Array, now: number, by = owner) =>
  call(signed(by, { path: `/invites/${inviteId}/reject`, body: { bindMac: b64(bindMac) }, now }));

const decline = (inviteId: string, now: number, by = owner) =>
  call(signed(by, { method: 'DELETE', path: `/invites/${inviteId}`, now }));

const bodyOf = (result: Awaited<ReturnType<Call>>) => JSON.parse(result.body ?? '');

describe('GET /invites/{id}', () => {
  it('shows the owner only the state while pending', async () => {
    const { inviteId } = await create();
    const result = await view(owner, inviteId, NOW + 10);
    expect(result.statusCode).toBe(200);
    expect(result.headers?.['content-type']).toBe('application/json');
    expect(result.body).toBe('{"state":"pending"}');
  });

  it("shows the owner the recipient's agreementPub, bindMac and sealedName while bound", async () => {
    const { inviteId, bindMac, sealedName } = await boundInvite();
    const result = await view(owner, inviteId, NOW + 120);
    expect(bodyOf(result)).toEqual({ state: 'bound', agreementPub: b64(recipient.agreementPub), bindMac: b64(bindMac), sealedName });
  });

  it('shows the recipient only the state while bound', async () => {
    const { inviteId } = await boundInvite();
    expect((await view(recipient, inviteId, NOW + 120)).body).toBe('{"state":"bound"}');
  });

  it("shows the recipient the grant id, wrapped key and grantKeyMac once active, and the owner only the state", async () => {
    const { inviteId, bindMac } = await boundInvite();
    const approve = approveBody(bindMac);
    await call(signed(owner, { path: `/invites/${inviteId}/approve`, body: approve.body, now: NOW + 120 }));

    expect(bodyOf(await view(recipient, inviteId, NOW + 180))).toEqual({
      state: 'active',
      grantId: approve.grantId,
      wrappedKey: approve.body.wrappedKey,
      grantKeyMac: approve.body.grantKeyMac,
    });
    expect((await view(owner, inviteId, NOW + 180)).body).toBe('{"state":"active"}');
  });

  it('lets the recipient read an active invite for 30 days after approval, past the 7-day expiry', async () => {
    const { inviteId, bindMac } = await boundInvite();
    const approvedAt = NOW + 120;
    await call(signed(owner, { path: `/invites/${inviteId}/approve`, body: approveBody(bindMac).body, now: approvedAt }));

    expect((await view(recipient, inviteId, NOW + WEEK + 1)).statusCode).toBe(200);
    expect((await view(recipient, inviteId, approvedAt + MONTH - 1)).statusCode).toBe(200);
    await expectGeneric(await view(recipient, inviteId, approvedAt + MONTH), approvedAt + MONTH);
    await expectGeneric(await view(owner, inviteId, approvedAt + MONTH), approvedAt + MONTH);
  });

  it('gives a pending or bound invite the generic invite error at the expiry instant', async () => {
    const pending = await create();
    expect((await view(owner, pending.inviteId, NOW + WEEK - 1)).statusCode).toBe(200);
    await expectGeneric(await view(owner, pending.inviteId, NOW + WEEK), NOW + WEEK);

    const bound = await boundInvite();
    await expectGeneric(await view(owner, bound.inviteId, NOW + WEEK), NOW + WEEK);
    await expectGeneric(await view(recipient, bound.inviteId, NOW + WEEK), NOW + WEEK);
  });

  it('gives anyone who is not a party, an unknown id and a malformed id the generic invite error', async () => {
    const { inviteId } = await boundInvite();
    await expectGeneric(await view(newParty(), inviteId, NOW + 120), NOW + 120);
    await expectGeneric(await view(owner, randomUUID(), NOW + 120), NOW + 120);
    await expectGeneric(await view(owner, 'i1', NOW + 120), NOW + 120);
  });

  it('gives a declined invite the generic invite error', async () => {
    const { inviteId } = await boundInvite();
    await decline(inviteId, NOW + 120);
    await expectGeneric(await view(owner, inviteId, NOW + 180), NOW + 180);
    await expectGeneric(await view(recipient, inviteId, NOW + 180), NOW + 180);
  });

  it('takes no body: a GET with one is badRequest', async () => {
    const { inviteId } = await create();
    const result = await call(signed(owner, { method: 'GET', path: `/invites/${inviteId}`, body: {}, now: NOW + 10 }));
    expect(result.statusCode).toBe(400);
    expect(result.body).toBe('{"error":"badRequest"}');
  });

  it('accepts an upper-case id in the path and answers with lower-case ids', async () => {
    const { inviteId, bindMac } = await boundInvite();
    const upperGrantId = randomUUID().toUpperCase();
    await call(signed(owner, { path: `/invites/${inviteId}/approve`, body: approveBody(bindMac, upperGrantId).body, now: NOW + 120 }));
    const result = await call(signed(recipient, { method: 'GET', path: `/invites/${inviteId.toUpperCase()}`, now: NOW + 180 }));
    expect(result.statusCode).toBe(200);
    expect(bodyOf(result).grantId).toBe(upperGrantId.toLowerCase());
  });
});

describe('POST /invites/{id}/reject', () => {
  it("adds one to failedBinds, returns the invite to pending and removes all of the recipient's data", async () => {
    const { inviteId, bindMac } = await boundInvite();
    const result = await reject(inviteId, bindMac, NOW + 120);
    expect(result.statusCode).toBe(204);

    const invite = await store.getInvite(inviteId);
    expect(invite).toMatchObject({ state: 'pending', failedBinds: 1 });
    for (const field of RECIPIENT_FIELDS) expect(invite, field).not.toHaveProperty(field);
  });

  it('gives the rejected recipient the generic invite error, and lets a new redeem bind again', async () => {
    const { inviteId, redeemKey, bindMac } = await boundInvite();
    await reject(inviteId, bindMac, NOW + 120);
    await expectGeneric(await view(recipient, inviteId, NOW + 180), NOW + 180);
    expect((await view(owner, inviteId, NOW + 180)).body).toBe('{"state":"pending"}');

    const again = redeemBody(redeemKey, recipient);
    const result = await call(signed(recipient, { path: `/invites/${inviteId}/redeem`, body: again.body, now: NOW + 240 }));
    expect(result.statusCode).toBe(204);
    expect((await store.getInvite(inviteId))?.state).toBe('bound');
  });

  it('makes the invite dead on the third rejected bind', async () => {
    const { inviteId, redeemKey } = await create();
    for (let round = 1; round <= 3; round += 1) {
      const attempt = redeemBody(redeemKey, recipient);
      const at = NOW + round * 100;
      expect((await call(signed(recipient, { path: `/invites/${inviteId}/redeem`, body: attempt.body, now: at }))).statusCode).toBe(204);
      expect((await reject(inviteId, attempt.bindMac, at + 10)).statusCode).toBe(204);
    }
    const invite = await store.getInvite(inviteId);
    expect(invite).toMatchObject({ state: 'dead', failedBinds: 3 });
    for (const field of RECIPIENT_FIELDS) expect(invite, field).not.toHaveProperty(field);

    const late = redeemBody(redeemKey, recipient);
    await expectGeneric(
      await call(signed(recipient, { path: `/invites/${inviteId}/redeem`, body: late.body, now: NOW + 500 })),
      NOW + 500,
    );
  });

  it('gives a bindMac that does not match the generic invite error and changes nothing', async () => {
    const { inviteId, bindMac } = await boundInvite();
    await expectGeneric(await reject(inviteId, bytes(32), NOW + 120), NOW + 120);
    const invite = await store.getInvite(inviteId);
    expect(invite).toMatchObject({ state: 'bound', failedBinds: 0 });
    expect(Buffer.from(invite!.bindMac!)).toEqual(Buffer.from(bindMac));
  });

  it('cannot reject a newer bind when a reject is retried after a lost response', async () => {
    const { inviteId, redeemKey, bindMac: firstBind } = await boundInvite();
    await reject(inviteId, firstBind, NOW + 120);
    const second = redeemBody(redeemKey, recipient);
    await call(signed(recipient, { path: `/invites/${inviteId}/redeem`, body: second.body, now: NOW + 180 }));

    // The owner's phone never saw the first reject's 204, so it sends the same reject again.
    await expectGeneric(await reject(inviteId, firstBind, NOW + 240), NOW + 240);
    const invite = await store.getInvite(inviteId);
    expect(invite).toMatchObject({ state: 'bound', failedBinds: 1 });
    expect(Buffer.from(invite!.bindMac!)).toEqual(Buffer.from(second.bindMac));
  });

  it('gives a pending invite, anyone but the owner, an expired invite and an active invite the generic invite error', async () => {
    const pending = await create();
    await expectGeneric(await reject(pending.inviteId, bytes(32), NOW + 60), NOW + 60);

    const bound = await boundInvite();
    await expectGeneric(await reject(bound.inviteId, bound.bindMac, NOW + 120, recipient), NOW + 120);
    await expectGeneric(await reject(bound.inviteId, bound.bindMac, NOW + WEEK), NOW + WEEK);
    expect((await store.getInvite(bound.inviteId))?.state).toBe('bound');

    const active = await boundInvite();
    await call(signed(owner, { path: `/invites/${active.inviteId}/approve`, body: approveBody(active.bindMac).body, now: NOW + 120 }));
    await expectGeneric(await reject(active.inviteId, active.bindMac, NOW + 180), NOW + 180);
    expect((await store.getInvite(active.inviteId))?.state).toBe('active');
  });

  it('answers badRequest without a bindMac', async () => {
    const { inviteId } = await boundInvite();
    const result = await call(signed(owner, { path: `/invites/${inviteId}/reject`, body: {}, now: NOW + 120 }));
    expect(result.body).toBe('{"error":"badRequest"}');
  });
});

describe('DELETE /invites/{id}', () => {
  it('ends a pending invite at once, so the link stops working', async () => {
    const { inviteId, redeemKey } = await create();
    const result = await decline(inviteId, NOW + 60);
    expect(result.statusCode).toBe(204);
    expect(result.body).toBe('');
    expect((await store.getInvite(inviteId))?.state).toBe('dead');
    await expectGeneric((await redeem(inviteId, redeemKey, NOW + 120)).result, NOW + 120);
  });

  it("ends a bound invite and removes all of the recipient's data", async () => {
    const { inviteId } = await boundInvite();
    expect((await decline(inviteId, NOW + 120)).statusCode).toBe(204);
    const invite = await store.getInvite(inviteId);
    expect(invite).toMatchObject({ state: 'dead' });
    for (const field of RECIPIENT_FIELDS) expect(invite, field).not.toHaveProperty(field);
  });

  it('gives a second decline, anyone but the owner, an expired invite and an active invite the generic invite error', async () => {
    const declined = await create();
    await decline(declined.inviteId, NOW + 60);
    await expectGeneric(await decline(declined.inviteId, NOW + 120), NOW + 120);

    const other = await create();
    await expectGeneric(await decline(other.inviteId, NOW + 60, recipient), NOW + 60);
    await expectGeneric(await decline(other.inviteId, NOW + WEEK), NOW + WEEK);
    expect((await store.getInvite(other.inviteId))?.state).toBe('pending');

    const active = await boundInvite();
    await call(signed(owner, { path: `/invites/${active.inviteId}/approve`, body: approveBody(active.bindMac).body, now: NOW + 120 }));
    await expectGeneric(await decline(active.inviteId, NOW + 180), NOW + 180);
    expect((await store.getInvite(active.inviteId))?.state).toBe('active');

    await expectGeneric(await decline(randomUUID(), NOW), NOW);
  });

  it('takes no body: a DELETE with one is badRequest', async () => {
    const { inviteId } = await create();
    const result = await call(signed(owner, { method: 'DELETE', path: `/invites/${inviteId}`, body: {}, now: NOW + 10 }));
    expect(result.body).toBe('{"error":"badRequest"}');
    expect((await store.getInvite(inviteId))?.state).toBe('pending');
  });
});

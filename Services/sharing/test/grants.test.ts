import { randomUUID } from 'node:crypto';
import { afterEach, beforeAll, describe, expect, it } from 'vitest';
import type { Store } from '../src/store';
import {
  MAX_BLOB_BYTES,
  b64,
  bytes,
  newFaultyService,
  newParty,
  newService,
  registered,
  share,
  signed,
  type Call,
  type FaultyStore,
  type Party,
} from './support/harness';

// The grant and copy endpoints (design.md, "Sharing Service API", "Size limit",
// "The writes that carry the rules" and "Revocation and offline Viewers").

const NOW = 1_795_000_000;
/** One 4 KiB bucket plus the seal overhead, as `approveBody` sends. */
const ONE_BUCKET = 12 + 4096 + 16;

let call: Call;
let store: Store;

beforeAll(async () => {
  ({ call, store } = await newService());
});

type Result = Awaited<ReturnType<Call>>;

const read = (viewer: Party, grantId: string, ifNoneMatch?: string, now = NOW + 60) => {
  const event = signed(viewer, { method: 'GET', path: `/grants/${grantId}/snapshot`, now });
  if (ifNoneMatch !== undefined) event.headers['if-none-match'] = ifNoneMatch;
  return call(event);
};

const copyBody = (seq: number, blobBytes = ONE_BUCKET) => ({ blob: b64(bytes(blobBytes)), seq });

const upload = (by: Party, grantId: string, body: unknown, now = NOW + 60) =>
  call(signed(by, { method: 'PUT', path: `/grants/${grantId}/snapshot`, body, now }));

const remove = (by: Party, grantId: string, now = NOW + 60) =>
  call(signed(by, { method: 'DELETE', path: `/grants/${grantId}`, now }));

const stopAll = (by: Party, now = NOW + 60) => call(signed(by, { method: 'DELETE', path: '/grants', now }));

const bodyOf = (result: Result) => JSON.parse(result.body ?? '');

/** The empty result, as a read of an unknown grant gets it. Every empty read must match it exactly. */
async function expectEmpty(result: Result, viewer: Party) {
  expect(result).toEqual(await read(viewer, randomUUID()));
  expect(result.statusCode).toBe(204);
  expect(result.body).toBe('');
  expect(result.headers).not.toHaveProperty('etag');
}

/** A registered owner and Viewer with one grant between them, whose first copy has `seq` 1. */
async function pair() {
  const owner = await registered(call, NOW);
  const viewer = await registered(call, NOW);
  return { owner, viewer, ...(await share(call, owner, viewer, NOW)) };
}

describe('GET /grants/{id}/snapshot', () => {
  it('gives the Viewer the copy with its seq in quotes as the ETag', async () => {
    const { viewer, grantId, blob } = await pair();
    const result = await read(viewer, grantId);
    expect(result.statusCode).toBe(200);
    expect(result.headers?.etag).toBe('"1"');
    expect(result.headers?.['content-type']).toBe('application/json');
    expect(bodyOf(result)).toEqual({ blob });
  });

  it('answers 304 while If-None-Match still matches, and 200 with the new copy once it changes', async () => {
    const { owner, viewer, grantId } = await pair();
    const unchanged = await read(viewer, grantId, '"1"');
    expect(unchanged.statusCode).toBe(304);
    expect(unchanged.body).toBe('');

    const next = copyBody(2);
    expect((await upload(owner, grantId, next)).statusCode).toBe(204);
    const changed = await read(viewer, grantId, '"1"');
    expect(changed.statusCode).toBe(200);
    expect(changed.headers?.etag).toBe('"2"');
    expect(bodyOf(changed)).toEqual({ blob: next.blob });
  });

  it("gives the grant's owner, anyone else and a malformed id the empty result", async () => {
    const { owner, viewer, grantId } = await pair();
    await expectEmpty(await read(owner, grantId), viewer);
    await expectEmpty(await read(await registered(call, NOW), grantId), viewer);
    await expectEmpty(await read(newParty(), grantId), viewer);
    await expectEmpty(await read(viewer, 'g1'), viewer);
  });

  it('gives the empty result, not 304, once the grant is removed, even when If-None-Match matches', async () => {
    const { owner, viewer, grantId } = await pair();
    expect((await remove(owner, grantId)).statusCode).toBe(204);
    await expectEmpty(await read(viewer, grantId, '"1"'), viewer);
  });

  it('accepts an upper-case id in the path', async () => {
    const { viewer, grantId } = await pair();
    expect((await read(viewer, grantId.toUpperCase())).statusCode).toBe(200);
  });

  it('answers 304 with the ETag when If-None-Match is *, the ETag, its weak form or a list holding one', async () => {
    const { viewer, grantId } = await pair();
    for (const header of ['"1"', '*', 'W/"1"', '"7", "1"', '"7",W/"1"', 'W/"7" , *']) {
      const result = await read(viewer, grantId, header);
      expect(result.statusCode, header).toBe(304);
      expect(result.headers?.etag, header).toBe('"1"');
      expect(result.body, header).toBe('');
    }
    for (const header of ['"2"', 'W/"2", "7"', '1', '']) {
      const result = await read(viewer, grantId, header);
      expect(result.statusCode, header).toBe(200);
      expect(result.headers?.etag, header).toBe('"1"');
    }
  });

  it('gives the empty result, not 304, for a live grant that holds no copy', async () => {
    const { viewer, grantId } = await pair();
    await store.deleteCopy(grantId);
    await expectEmpty(await read(viewer, grantId), viewer);
    await expectEmpty(await read(viewer, grantId, '*'), viewer);
  });
});

describe('PUT /grants/{id}/snapshot', () => {
  it("stores a newer copy and moves the grant's seq and etag", async () => {
    const { owner, grantId } = await pair();
    const next = copyBody(5);
    const result = await upload(owner, grantId, next, NOW + 120);
    expect(result.statusCode).toBe(204);
    expect(result.body).toBe('');

    expect(await store.getGrant(grantId)).toMatchObject({ seq: 5, etag: '"5"' });
    const copy = await store.getCopy(grantId);
    expect(copy).toMatchObject({ seq: 5, updatedAt: NOW + 120 });
    expect(b64(copy!.blob)).toBe(next.blob);
  });

  it('answers staleSeq with the seq it holds for a seq that is not higher, and keeps the copy', async () => {
    const { owner, viewer, grantId, blob } = await pair();
    for (const seq of [0, 1]) {
      const result = await upload(owner, grantId, copyBody(seq));
      expect(result.statusCode).toBe(409);
      expect(result.body).toBe('{"error":"staleSeq","current":1}');
    }
    expect(bodyOf(await read(viewer, grantId))).toEqual({ blob });
  });

  it("answers notOwner to the grant's Viewer and to anyone else, and keeps the copy", async () => {
    const { viewer, grantId, blob } = await pair();
    for (const by of [viewer, await registered(call, NOW)]) {
      const result = await upload(by, grantId, copyBody(2));
      expect(result.statusCode).toBe(403);
      expect(result.body).toBe('{"error":"notOwner"}');
    }
    expect(await store.getGrant(grantId)).toMatchObject({ seq: 1 });
    expect(bodyOf(await read(viewer, grantId))).toEqual({ blob });
  });

  it('accepts a copy at the size limit and answers tooLarge one byte over it', async () => {
    const { owner, grantId } = await pair();
    expect((await upload(owner, grantId, copyBody(2, MAX_BLOB_BYTES))).statusCode).toBe(204);

    const over = await upload(owner, grantId, copyBody(3, MAX_BLOB_BYTES + 1));
    expect(over.statusCode).toBe(413);
    expect(over.body).toBe('{"error":"tooLarge"}');
    expect(await store.getGrant(grantId)).toMatchObject({ seq: 2 });
  });

  it('answers grantGone after remove and after stop all sharing, and for an unknown or malformed id', async () => {
    const removed = await pair();
    await remove(removed.owner, removed.grantId);
    const stopped = await pair();
    await stopAll(stopped.owner);

    for (const [by, grantId] of [
      [removed.owner, removed.grantId],
      [stopped.owner, stopped.grantId],
      [removed.owner, randomUUID()],
      [removed.owner, 'g1'],
    ] as const) {
      const result = await upload(by, grantId, copyBody(2));
      expect(result.statusCode, grantId).toBe(410);
      expect(result.body).toBe('{"error":"grantGone"}');
    }
    expect(await store.getCopy(removed.grantId)).toBeUndefined();
    expect(await store.getCopy(stopped.grantId)).toBeUndefined();
  });

  it('answers badRequest without a seq or with an empty blob', async () => {
    const { owner, grantId } = await pair();
    expect((await upload(owner, grantId, { blob: b64(bytes(ONE_BUCKET)) })).body).toBe('{"error":"badRequest"}');
    expect((await upload(owner, grantId, { blob: '', seq: 2 })).body).toBe('{"error":"badRequest"}');
  });
});

describe('PUT /grants/{id}/snapshot refusal order: the body, then notOwner, then grantGone, then staleSeq', () => {
  it('refuses a bad body before checking the caller or the grant', async () => {
    const { owner, viewer, grantId } = await pair();
    const noSeq = { blob: b64(bytes(ONE_BUCKET)) };
    const tooBig = copyBody(2, MAX_BLOB_BYTES + 1);
    const revoked = await pair();
    await remove(revoked.owner, revoked.grantId);

    for (const [by, id] of [
      [viewer, grantId],
      [owner, randomUUID()],
      [revoked.owner, revoked.grantId],
    ] as const) {
      const malformed = await upload(by, id, noSeq);
      expect(malformed.statusCode, id).toBe(400);
      expect(malformed.body).toBe('{"error":"badRequest"}');
      const large = await upload(by, id, tooBig);
      expect(large.statusCode, id).toBe(413);
      expect(large.body).toBe('{"error":"tooLarge"}');
    }
    expect(await store.getGrant(grantId)).toMatchObject({ seq: 1 });
  });

  it('answers notOwner before grantGone and staleSeq', async () => {
    const { owner, viewer, grantId } = await pair();
    const stranger = await registered(call, NOW);
    // A seq that isn't higher, on a live grant.
    expect((await upload(viewer, grantId, copyBody(1))).body).toBe('{"error":"notOwner"}');

    await remove(owner, grantId);
    for (const by of [viewer, stranger]) {
      const result = await upload(by, grantId, copyBody(2));
      expect(result.statusCode).toBe(403);
      expect(result.body).toBe('{"error":"notOwner"}');
    }

    const stopped = await pair();
    await stopAll(stopped.owner);
    expect((await upload(stopped.viewer, stopped.grantId, copyBody(2))).body).toBe('{"error":"notOwner"}');
  });

  it('answers grantGone before staleSeq', async () => {
    const removed = await pair();
    await remove(removed.owner, removed.grantId);
    const stopped = await pair();
    await stopAll(stopped.owner);

    for (const { owner, grantId } of [removed, stopped]) {
      const result = await upload(owner, grantId, copyBody(1));
      expect(result.statusCode).toBe(410);
      expect(result.body).toBe('{"error":"grantGone"}');
    }
  });

  it('answers grantGone to an id that is not a UUID before reading the body', async () => {
    const owner = await registered(call, NOW);
    for (const body of [{ blob: b64(bytes(ONE_BUCKET)) }, 'not json', copyBody(2, MAX_BLOB_BYTES + 1)]) {
      const result = await upload(owner, 'g1', body);
      expect(result.statusCode).toBe(410);
      expect(result.body).toBe('{"error":"grantGone"}');
    }
  });
});

describe('DELETE /grants/{id}', () => {
  it("revokes the grant, deletes its copy and ends the Viewer's reads", async () => {
    const { owner, viewer, grantId } = await pair();
    const result = await remove(owner, grantId);
    expect(result.statusCode).toBe(204);
    expect(result.body).toBe('');

    expect(await store.getGrant(grantId)).toMatchObject({ revoked: true });
    expect(await store.getCopy(grantId)).toBeUndefined();
    await expectEmpty(await read(viewer, grantId), viewer);
  });

  it("leaves the owner's other grants and the other direction readable", async () => {
    const owner = await registered(call, NOW);
    const b = await registered(call, NOW);
    const c = await registered(call, NOW);
    const toB = await share(call, owner, b, NOW);
    const toC = await share(call, owner, c, NOW);
    const fromB = await share(call, b, owner, NOW);

    await remove(owner, toB.grantId);
    await expectEmpty(await read(b, toB.grantId), b);
    expect((await read(c, toC.grantId)).statusCode).toBe(200);
    expect((await read(owner, fromB.grantId)).statusCode).toBe(200);
  });

  it('answers 204 to anyone but the owner and changes nothing, and 204 to a repeat or an unknown id', async () => {
    const { owner, viewer, grantId } = await pair();
    for (const by of [viewer, await registered(call, NOW)]) {
      expect((await remove(by, grantId)).statusCode).toBe(204);
    }
    expect(await store.getGrant(grantId)).toMatchObject({ revoked: false });
    expect((await read(viewer, grantId)).statusCode).toBe(200);

    expect((await remove(owner, grantId)).statusCode).toBe(204);
    expect((await remove(owner, grantId)).statusCode).toBe(204);
    expect((await remove(owner, randomUUID())).statusCode).toBe(204);
    expect((await remove(owner, 'g1')).statusCode).toBe(204);
  });

  it("finishes, on a repeat from the owner, a removal whose copy delete didn't happen", async () => {
    const { owner, viewer, grantId } = await pair();
    // The first call's transaction set revoked, and its copy delete never ran.
    expect(await store.revokeGrant(grantId, owner.accountId)).toBe(true);
    expect(await store.getCopy(grantId)).toBeDefined();

    expect((await remove(owner, grantId)).statusCode).toBe(204);
    expect(await store.getGrant(grantId)).toMatchObject({ revoked: true });
    expect(await store.getCopy(grantId)).toBeUndefined();
    await expectEmpty(await read(viewer, grantId), viewer);
  });

  it("answers 204 and changes nothing while the owner's account is being deleted", async () => {
    const { owner, grantId } = await pair();
    expect(await store.markAccountDeleting(owner.accountId)).toBe(true);

    const result = await remove(owner, grantId);
    expect(result.statusCode).toBe(204);
    expect(result.body).toBe('');
    expect(await store.getGrant(grantId)).toMatchObject({ revoked: false });
    expect(await store.getCopy(grantId)).toBeDefined();
  });
});

describe('DELETE /grants', () => {
  it('ends every grant of the owner at once and deletes their copies, leaving the other direction alone', async () => {
    const owner = await registered(call, NOW);
    const b = await registered(call, NOW);
    const c = await registered(call, NOW);
    const toB = await share(call, owner, b, NOW);
    const toC = await share(call, owner, c, NOW);
    const fromB = await share(call, b, owner, NOW);

    const result = await stopAll(owner);
    expect(result.statusCode).toBe(204);
    expect(result.body).toBe('');
    expect(await store.getAccount(owner.accountId)).toMatchObject({ status: 'active', generation: 1 });

    await expectEmpty(await read(b, toB.grantId), b);
    await expectEmpty(await read(c, toC.grantId), c);
    expect(await store.getCopy(toB.grantId)).toBeUndefined();
    expect(await store.getCopy(toC.grantId)).toBeUndefined();
    expect((await read(owner, fromB.grantId)).statusCode).toBe(200);
  });

  it('lets the owner share again afterwards, and the next stop ends that grant too', async () => {
    const { owner, viewer, grantId } = await pair();
    await stopAll(owner);
    const again = await share(call, owner, viewer, NOW + 120);
    expect(await store.getGrant(again.grantId)).toMatchObject({ generation: 1 });
    expect((await read(viewer, again.grantId, undefined, NOW + 180)).statusCode).toBe(200);
    await expectEmpty(await read(viewer, grantId, undefined, NOW + 180), viewer);

    await stopAll(owner, NOW + 240);
    expect(await store.getAccount(owner.accountId)).toMatchObject({ generation: 2 });
    await expectEmpty(await read(viewer, again.grantId, undefined, NOW + 300), viewer);
  });

  it('purges only the copies of grants made before the new generation', async () => {
    const { owner, viewer } = await pair();
    await stopAll(owner);
    const later = await share(call, owner, viewer, NOW + 120);
    await store.deleteCopiesBefore(owner.accountId, 1);
    expect(await store.getCopy(later.grantId)).toBeDefined();
  });

  it('purges the copy of a revoked grant made at the current generation', async () => {
    const { owner, viewer } = await pair();
    await stopAll(owner);
    const revoked = await share(call, owner, viewer, NOW + 120);
    const live = await share(call, owner, viewer, NOW + 120);
    // A remove whose copy delete never ran leaves a revoked grant with its copy.
    expect(await store.revokeGrant(revoked.grantId, owner.accountId)).toBe(true);
    await store.deleteCopiesBefore(owner.accountId, 1);
    expect(await store.getCopy(revoked.grantId)).toBeUndefined();
    expect(await store.getCopy(live.grantId)).toBeDefined();
  });

  it('answers 204 for a key with no account', async () => {
    expect((await stopAll(newParty())).statusCode).toBe(204);
  });

  it("answers 204 and changes nothing while the owner's account is being deleted", async () => {
    const { owner, viewer, grantId } = await pair();
    expect(await store.markAccountDeleting(owner.accountId)).toBe(true);

    const result = await stopAll(owner);
    expect(result.statusCode).toBe(204);
    expect(result.body).toBe('');
    expect(await store.getAccount(owner.accountId)).toMatchObject({ status: 'deleting', generation: 0 });
    expect(await store.getGrant(grantId)).toMatchObject({ revoked: false, generation: 0 });
    expect(await store.getCopy(grantId)).toBeDefined();
    // Reads stopped when the account was marked, not because of this call.
    await expectEmpty(await read(viewer, grantId), viewer);
  });
});

describe('DELETE /grants when DynamoDB leaves deletes unprocessed', () => {
  let faultyCall: Call;
  let faulty: FaultyStore;

  beforeAll(async () => {
    ({ call: faultyCall, store: faulty } = await newFaultyService());
  });

  afterEach(() => faulty.reset());

  const stopAllOn = (by: Party, now = NOW + 60) => faultyCall(signed(by, { method: 'DELETE', path: '/grants', now }));

  /** An owner with grants to two Viewers, on the faulty store. */
  async function ownerWithTwoGrants() {
    const owner = await registered(faultyCall, NOW);
    const grants = [
      await share(faultyCall, owner, await registered(faultyCall, NOW), NOW),
      await share(faultyCall, owner, await registered(faultyCall, NOW), NOW),
    ];
    return { owner, grantIds: grants.map((grant) => grant.grantId) };
  }

  it('retries them and answers 204 with every dead copy deleted', async () => {
    const { owner, grantIds } = await ownerWithTwoGrants();

    faulty.unprocessedBatches = 1;
    const result = await stopAllOn(owner);
    expect(result.statusCode).toBe(204);
    // The batch of 2 copies handed one back; it went through on the retry after 50 ms.
    expect(faulty.seen.batchSizes).toEqual([2, 1]);
    expect(faulty.seen.waits).toEqual([50]);
    for (const grantId of grantIds) expect(await faulty.getCopy(grantId), grantId).toBeUndefined();
  });

  it('answers 500 internal once the retries run out, and a later call finishes deleting the dead copies', async () => {
    const { owner, grantIds } = await ownerWithTwoGrants();

    faulty.unprocessedBatches = Infinity;
    const failed = await stopAllOn(owner);
    expect(failed.statusCode).toBe(500);
    expect(failed.body).toBe('{"error":"internal"}');
    expect(faulty.seen.waits).toEqual([50, 100, 200, 400, 800]);
    // The generation moved, so every read stopped, but one dead copy is still stored.
    expect(await faulty.getAccount(owner.accountId)).toMatchObject({ status: 'active', generation: 1 });
    const copies = await Promise.all(grantIds.map((grantId) => faulty.getCopy(grantId)));
    expect(copies.filter((copy) => copy !== undefined)).toHaveLength(1);

    faulty.reset();
    const retry = await stopAllOn(owner, NOW + 120);
    expect(retry.statusCode).toBe(204);
    expect(await faulty.getAccount(owner.accountId)).toMatchObject({ generation: 2 });
    for (const grantId of grantIds) expect(await faulty.getCopy(grantId), grantId).toBeUndefined();
  });
});

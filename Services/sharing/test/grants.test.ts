import { randomUUID } from 'node:crypto';
import { beforeAll, describe, expect, it } from 'vitest';
import type { Store } from '../src/store';
import { MAX_BLOB_BYTES, b64, bytes, newParty, newService, registered, share, signed, type Call, type Party } from './support/harness';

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

  it('answers 204 for a key with no account', async () => {
    expect((await stopAll(newParty())).statusCode).toBe(204);
  });
});

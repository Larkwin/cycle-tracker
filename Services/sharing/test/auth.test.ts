import { beforeAll, describe, expect, it } from 'vitest';
import { systemClock } from '../src/handler';
import { b64, newParty, newService, signed, unsigned, type Call } from './support/harness';
import type { Store } from '../src/store';

// Request signing and POST /accounts (design.md, "Request signing" and the call table).

const NOW = 1_795_000_000;

let call: Call;
let store: Store;

beforeAll(async () => {
  ({ call, store } = await newService());
});

const errorOf = (result: { body?: string }) => JSON.parse(result.body ?? '{}');

describe('request signing', () => {
  it('accepts a correctly signed call and registers the account', async () => {
    const party = newParty();
    const result = await call(signed(party, { path: '/accounts', body: { agreementPub: b64(party.agreementPub) }, now: NOW }));
    expect(result.statusCode).toBe(204);
    expect(result.body).toBe('');

    const account = await store.getAccount(party.accountId);
    expect(account).toMatchObject({ status: 'active', generation: 0 });
    expect(Buffer.from(account!.signingPub)).toEqual(Buffer.from(party.signingPub));
    expect(Buffer.from(account!.agreementPub)).toEqual(Buffer.from(party.agreementPub));
    // The account id is base64url(SHA-256(signingPub)): 43 characters, no padding.
    expect(party.accountId).toMatch(/^[A-Za-z0-9_-]{43}$/);
  });

  it('refuses a call with no signature headers', async () => {
    const result = await call(unsigned({ path: '/accounts', body: { agreementPub: b64(newParty().agreementPub) }, now: NOW }));
    expect(result.statusCode).toBe(401);
    expect(result.body).toBe('{"error":"unauthorized"}');
  });

  it('refuses a signature made with a different key', async () => {
    const party = newParty();
    const result = await call(
      signed(party, { path: '/accounts', body: { agreementPub: b64(party.agreementPub) }, now: NOW, signWith: newParty() }),
    );
    expect(result.statusCode).toBe(401);
    expect(errorOf(result)).toEqual({ error: 'unauthorized' });
  });

  it('refuses a body changed after signing', async () => {
    const party = newParty();
    const result = await call(
      signed(party, {
        path: '/accounts',
        body: { agreementPub: b64(party.agreementPub) },
        sentBody: JSON.stringify({ agreementPub: b64(newParty().agreementPub) }),
        now: NOW,
      }),
    );
    expect(errorOf(result)).toEqual({ error: 'unauthorized' });
  });

  it('refuses a path other than the one signed', async () => {
    const party = newParty();
    const result = await call(
      signed(party, { path: '/accounts', signedPath: '/invites', body: { agreementPub: b64(party.agreementPub) }, now: NOW }),
    );
    expect(errorOf(result)).toEqual({ error: 'unauthorized' });
  });

  it('allows a clock 5 minutes off, and answers clockSkew past that', async () => {
    const party = newParty();
    const body = { agreementPub: b64(party.agreementPub) };
    expect((await call(signed(party, { path: '/accounts', body, now: NOW, time: NOW - 300 }))).statusCode).toBe(204);
    expect((await call(signed(party, { path: '/accounts', body, now: NOW, time: NOW + 300 }))).statusCode).toBe(204);

    const late = await call(signed(party, { path: '/accounts', body, now: NOW, time: NOW - 301 }));
    expect(late.statusCode).toBe(401);
    expect(late.body).toBe('{"error":"clockSkew"}');
    const early = await call(signed(party, { path: '/accounts', body, now: NOW, time: NOW + 301 }));
    expect(errorOf(early)).toEqual({ error: 'clockSkew' });
  });

  it('checks the signature before the time', async () => {
    const party = newParty();
    const result = await call(
      signed(party, { path: '/accounts', body: { agreementPub: b64(party.agreementPub) }, now: NOW, time: NOW - 3600, signWith: newParty() }),
    );
    expect(errorOf(result)).toEqual({ error: 'unauthorized' });
  });

  it('refuses a key sent with base64 padding', async () => {
    const party = newParty();
    const event = signed(party, { path: '/accounts', body: { agreementPub: b64(party.agreementPub) }, now: NOW });
    event.headers['x-key'] = `${event.headers['x-key']}=`;
    expect(errorOf(await call(event))).toEqual({ error: 'unauthorized' });
  });
});

describe('POST /accounts', () => {
  it('is idempotent and keeps the keys from the first registration', async () => {
    const party = newParty();
    const first = party.agreementPub;
    await call(signed(party, { path: '/accounts', body: { agreementPub: b64(first) }, now: NOW }));
    const repeat = await call(signed(party, { path: '/accounts', body: { agreementPub: b64(newParty().agreementPub) }, now: NOW + 10 }));
    expect(repeat.statusCode).toBe(204);
    expect(Buffer.from((await store.getAccount(party.accountId))!.agreementPub)).toEqual(Buffer.from(first));
  });

  it('answers badRequest for an agreement key of the wrong length or a body that is not JSON', async () => {
    const party = newParty();
    const short = await call(signed(party, { path: '/accounts', body: { agreementPub: b64(new Uint8Array(31)) }, now: NOW }));
    expect(short.statusCode).toBe(400);
    expect(short.body).toBe('{"error":"badRequest"}');
    const notJson = await call(signed(party, { path: '/accounts', body: 'not json', now: NOW }));
    expect(errorOf(notJson)).toEqual({ error: 'badRequest' });
    expect(await store.getAccount(party.accountId)).toBeUndefined();
  });
});

describe('the deployed clock', () => {
  it('uses the system time and ignores X-Test-Now', async () => {
    const deployed = (await newService(systemClock)).call;
    const party = newParty();
    const body = { agreementPub: b64(party.agreementPub) };
    const realNow = Math.floor(Date.now() / 1000);

    const longAgo = 1_000_000_000; // September 2001
    // Signed with the real time while the header claims 2001: the header is ignored, so this passes.
    expect((await deployed(signed(party, { path: '/accounts', body, now: longAgo, time: realNow }))).statusCode).toBe(204);
    // Signed in 2001 and the header claims 2001: the header is ignored, so this is clockSkew.
    const old = await deployed(signed(party, { path: '/accounts', body, now: longAgo, time: longAgo }));
    expect(old.body).toBe('{"error":"clockSkew"}');
  });
});

describe('routing', () => {
  it('answers the health check without a signature', async () => {
    const result = await call(unsigned({ method: 'GET', path: '/health', now: NOW }));
    expect(result.statusCode).toBe(200);
    expect(result.body).toBe('ok');
  });

  it('answers notFound for an unknown route', async () => {
    const result = await call(signed(newParty(), { path: '/nowhere', body: {}, now: NOW }));
    expect(result.statusCode).toBe(404);
    expect(result.body).toBe('{"error":"notFound"}');
  });
});

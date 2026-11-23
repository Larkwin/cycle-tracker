import { generateKeyPairSync, hkdfSync, randomBytes, randomUUID, sign, type KeyObject } from 'node:crypto';
import { signedString } from '../src/auth';
import {
  KEY_BYTES,
  MAC_BYTES,
  MAX_BLOB_BYTES,
  NAME_BUCKET_BYTES,
  SEAL_OVERHEAD_BYTES,
  WRAPPED_KEY_BYTES,
  decodeBase64url,
  encodeBase64url as b64,
  sha256,
} from '../src/http';
import { etagFor } from '../src/routes/grants';
import { INVITE_TITLE } from '../src/routes/public';

/**
 * Smoke test against a deployed stack: the whole happy path, as two phones
 * walk it, then a cleanup that leaves nothing behind.
 *
 *   npx tsx scripts/smoke.ts https://<api id>.execute-api.us-east-1.amazonaws.com
 *
 * The checks, in order:
 * - the gate checks (build plan step 6) and the privacy page (step 8):
 *   `GET /health`, `GET /privacy`, a signed `POST /invites` from a throwaway
 *   key answering `204`, and the same call unsigned answering `401`
 *   `unauthorized`;
 * - the invite landing page `GET /i`, and the universal-links file, whose one
 *   component must be `{"/": "/i"}`;
 * - the happy path between two new throwaway parties, owner A and Viewer B:
 *   both register; A creates an invite and B redeems it; A sees it `bound` with
 *   B's `bindMac` and approves that bind with the first copy; B sees it
 *   `active` with the grant; B reads the copy (`200`, then `304` with its
 *   ETag); A uploads `seq` 2 and B reads it; B's own upload gets `403
 *   notOwner`; A removes B, whose next read is empty; A stops all sharing;
 * - the cleanup: `DELETE /account` as A, as B and as the throwaway key, which
 *   deletes everything each of them made. It runs even when a check failed.
 *
 * It signs exactly as `SyncClient` will, and builds every body with the field
 * names and sizes in `src/`. Every copy it sends is at the size limit
 * (`MAX_BLOB_BYTES`), so a run also shows that the largest copy fits through
 * the API and into a table item. Together the calls use every DynamoDB action
 * the function's policy allows (`TABLE_ACTIONS` and `INDEX_ACTIONS` in
 * `infra/sharing-stack.ts`), so a missing permission shows up here as a `500`.
 *
 * It prints one PASS or FAIL line per check, and exits 1 if any check failed
 * or anything threw. It prints statuses, error bodies, states, field names and
 * sizes, and never a key, a secret or an account id.
 *
 * Plain `http://` is accepted only for this machine: `test/smoke.test.ts` runs
 * the script against the real handler and DynamoDB Local that way.
 */

const LOOPBACK_HOSTS = new Set(['127.0.0.1', 'localhost', '[::1]']);

/** HTTPS, or plain HTTP to this machine. An origin only: the signature covers the path, so a base path would break it. */
function apiBase(value: string): string | undefined {
  let url: URL;
  try {
    url = new URL(value);
  } catch {
    return undefined;
  }
  const secure = url.protocol === 'https:' || (url.protocol === 'http:' && LOOPBACK_HOSTS.has(url.hostname));
  if (!secure || url.pathname !== '/' || url.search !== '' || url.hash !== '') return undefined;
  return url.origin;
}

function usage(): never {
  console.error('usage: npx tsx scripts/smoke.ts <https API URL, with no path>  (or set SHARING_URL)');
  process.exit(2);
}

const base: string = apiBase((process.argv[2] ?? process.env.SHARING_URL ?? '').trim()) ?? usage();

/** The invite token is 128 bits (design.md, "Invite flow"). */
const TOKEN_BYTES = 16;
/** The HKDF info `ShareCrypto.redeemKey(token:)` uses, as the test harness does. */
const REDEEM_KEY_INFO = 'CycleCore.ShareCrypto.inviteRedeem.v1';

const random = (count: number): Uint8Array => new Uint8Array(randomBytes(count));
const newId = (): string => randomUUID().toLowerCase();

// MARK: Parties and requests

/** One phone's identity: an Ed25519 signing key and an X25519 agreement key. */
interface Party {
  readonly signingKey: KeyObject;
  readonly signingPub: Uint8Array;
  readonly agreementPub: Uint8Array;
}

function newParty(): Party {
  const signing = generateKeyPairSync('ed25519');
  const agreement = generateKeyPairSync('x25519');
  return { signingKey: signing.privateKey, signingPub: rawPublicKey(signing.publicKey), agreementPub: rawPublicKey(agreement.publicKey) };
}

function rawPublicKey(key: KeyObject): Uint8Array {
  return new Uint8Array(Buffer.from(key.export({ format: 'jwk' }).x!, 'base64url'));
}

interface Answer {
  readonly status: number;
  readonly headers: Headers;
  readonly text: string;
}

/** One call. With a party, signed as `SyncClient` signs it; without one, unsigned. Redirects are not followed. */
async function send(party: Party | undefined, method: string, path: string, options: { body?: unknown; headers?: Record<string, string> } = {}): Promise<Answer> {
  const body = options.body === undefined ? '' : JSON.stringify(options.body);
  const headers: Record<string, string> = { ...options.headers };
  if (body !== '') headers['content-type'] = 'application/json';
  if (party !== undefined) {
    const time = String(Math.floor(Date.now() / 1000));
    const message = signedString(method, path, time, Buffer.from(body, 'utf8'));
    headers['x-key'] = b64(party.signingPub);
    headers['x-time'] = time;
    headers['x-sig'] = b64(sign(null, Buffer.from(message, 'utf8'), party.signingKey));
  }
  const response = await fetch(`${base}${path}`, { method, headers, body: body === '' ? undefined : body, redirect: 'manual' });
  return { status: response.status, headers: response.headers, text: await response.text() };
}

/** What the owner's phone makes for an invite: HKDF-SHA256 of a new token, then SHA-256 of that key. */
function inviteSecrets() {
  const redeemKey = new Uint8Array(hkdfSync('sha256', random(TOKEN_BYTES), new Uint8Array(), REDEEM_KEY_INFO, KEY_BYTES));
  return { redeemKey, redeemHash: sha256(redeemKey) };
}

// MARK: Reporting

let failures = 0;

function report(name: string, ok: boolean, detail: string): void {
  console.log(`${ok ? 'PASS' : 'FAIL'}  ${name}  (${detail})`);
  if (!ok) failures += 1;
}

/** Runs one check. A check that throws is a FAIL. */
async function check(name: string, run: () => Promise<{ ok: boolean; detail: string }>): Promise<void> {
  try {
    const { ok, detail } = await run();
    report(name, ok, detail);
  } catch (error) {
    report(name, false, `threw ${describeError(error)}`);
  }
}

function describeError(error: unknown): string {
  if (!(error instanceof Error)) return typeof error;
  const cause = error.cause instanceof Error ? `: ${error.cause.message}` : '';
  return `${error.name}: ${error.message}${cause}`;
}

/** A JSON object body, or undefined. Never throws, so no body ends up in an error message. */
function jsonObject(text: string): Record<string, unknown> | undefined {
  try {
    const value: unknown = JSON.parse(text);
    return typeof value === 'object' && value !== null && !Array.isArray(value) ? (value as Record<string, unknown>) : undefined;
  } catch {
    return undefined;
  }
}

/** An error body, `{"error": "<code>"}` with `current` for `staleSeq`, holds nothing secret. */
function isErrorBody(body: Record<string, unknown> | undefined): boolean {
  return body !== undefined && typeof body.error === 'string' && Object.keys(body).every((key) => key === 'error' || key === 'current');
}

/** The status, and the body only when it is an error body. Any other body is shown by its size. */
function statusOf(answer: Answer): string {
  if (answer.text === '') return `${answer.status}, no body`;
  if (isErrorBody(jsonObject(answer.text))) return `${answer.status} ${answer.text}`;
  return `${answer.status}, ${Buffer.byteLength(answer.text)}-byte body`;
}

/** An invite view: its `state` and the names of its fields, never their values. */
function viewOf(answer: Answer, view: Record<string, unknown> | undefined): string {
  if (view === undefined || isErrorBody(view)) return statusOf(answer);
  return `${answer.status}, state ${String(view.state)}, fields ${Object.keys(view).sort().join(', ')}`;
}

/** A snapshot read: the status, the ETag and the blob's size. */
function readOf(answer: Answer, body: Record<string, unknown> | undefined): string {
  const blob = typeof body?.blob === 'string' ? decodeBase64url(body.blob) : undefined;
  const etag = answer.headers.get('etag');
  if (blob === undefined) return `${statusOf(answer)}, ETag ${etag ?? 'none'}`;
  return `${answer.status}, ETag ${etag ?? 'none'}, ${blob.length}-byte blob`;
}

const noContent = async (answer: Promise<Answer>) => {
  const result = await answer;
  return { ok: result.status === 204 && result.text === '', detail: statusOf(result) };
};

// MARK: Checks

/** The gate checks of build plan step 6, and the privacy page of step 8. */
async function gateChecks(gate: Party): Promise<void> {
  await check('GET /health answers 200', async () => {
    const health = await send(undefined, 'GET', '/health');
    return { ok: health.status === 200, detail: `${health.status} ${health.text}` };
  });

  await check('GET /privacy answers 200 with the privacy page', async () => {
    const privacy = await send(undefined, 'GET', '/privacy');
    const type = privacy.headers.get('content-type');
    return {
      ok: privacy.status === 200 && (type ?? '').startsWith('text/html') && privacy.text.includes('<h1>Privacy</h1>'),
      detail: `${privacy.status} ${type}, ${privacy.text.length} bytes`,
    };
  });

  await check('signed POST /invites answers 204', () =>
    noContent(send(gate, 'POST', '/invites', { body: { inviteId: newId(), redeemHash: b64(random(KEY_BYTES)) } })),
  );

  await check('unsigned POST /invites answers 401 unauthorized', async () => {
    const unsigned = await send(undefined, 'POST', '/invites', { body: { inviteId: newId(), redeemHash: b64(random(KEY_BYTES)) } });
    return { ok: unsigned.status === 401 && unsigned.text === '{"error":"unauthorized"}', detail: `${unsigned.status} ${unsigned.text}` };
  });
}

/** The invite landing page and the universal-links file. */
async function publicChecks(): Promise<void> {
  await check('GET /i answers 200 with HTML', async () => {
    const page = await send(undefined, 'GET', '/i');
    const type = page.headers.get('content-type');
    return {
      ok: page.status === 200 && (type ?? '').startsWith('text/html') && page.text.includes(INVITE_TITLE),
      detail: `${page.status} ${type}, ${page.text.length} bytes`,
    };
  });

  await check('GET /.well-known/apple-app-site-association answers 200 with JSON whose component is {"/": "/i"}', async () => {
    const file = await send(undefined, 'GET', '/.well-known/apple-app-site-association');
    const type = file.headers.get('content-type');
    const applinks = jsonObject(file.text)?.applinks as { details?: unknown } | undefined;
    const details = Array.isArray(applinks?.details) ? (applinks.details as { components?: unknown }[]) : [];
    const only = details.length === 1 ? details[0]?.components : undefined;
    const components = Array.isArray(only) ? (only as Record<string, unknown>[]) : [];
    return {
      ok: file.status === 200 && (type ?? '').startsWith('application/json') && components.length === 1 && components[0]?.['/'] === '/i',
      detail: `${file.status} ${type}, components ${JSON.stringify(components)}`,
    };
  });
}

/** Owner A shares with Viewer B, uploads once, removes B and stops all sharing. */
async function happyPath(a: Party, b: Party): Promise<void> {
  await check('POST /accounts answers 204 for A', () => noContent(send(a, 'POST', '/accounts', { body: { agreementPub: b64(a.agreementPub) } })));
  await check('POST /accounts answers 204 for B', () => noContent(send(b, 'POST', '/accounts', { body: { agreementPub: b64(b.agreementPub) } })));

  const inviteId = newId();
  const invitePath = `/invites/${inviteId}`;
  const { redeemKey, redeemHash } = inviteSecrets();
  await check('A creates an invite: POST /invites answers 204', () =>
    noContent(send(a, 'POST', '/invites', { body: { inviteId, redeemHash: b64(redeemHash) } })),
  );

  const redeem = {
    redeemKey: b64(redeemKey),
    agreementPub: b64(b.agreementPub),
    bindMac: b64(random(MAC_BYTES)),
    sealedName: b64(random(SEAL_OVERHEAD_BYTES + NAME_BUCKET_BYTES)),
  };
  await check('B redeems it: POST /invites/{id}/redeem answers 204', () => noContent(send(b, 'POST', `${invitePath}/redeem`, { body: redeem })));

  let checkedMac = '';
  await check("A's GET /invites/{id} answers 200: bound, with B's bindMac, agreementPub and sealedName", async () => {
    const answer = await send(a, 'GET', invitePath);
    const view = jsonObject(answer.text);
    if (typeof view?.bindMac === 'string') checkedMac = view.bindMac;
    return {
      ok:
        answer.status === 200 &&
        view?.state === 'bound' &&
        view.bindMac === redeem.bindMac &&
        view.agreementPub === redeem.agreementPub &&
        view.sealedName === redeem.sealedName,
      detail: viewOf(answer, view),
    };
  });

  const grantId = newId();
  const snapshotPath = `/grants/${grantId}/snapshot`;
  const approve = {
    bindMac: checkedMac,
    grantId,
    wrappedKey: b64(random(WRAPPED_KEY_BYTES)),
    grantKeyMac: b64(random(MAC_BYTES)),
    blob: b64(random(MAX_BLOB_BYTES)),
    seq: 1,
  };
  await check('A approves that bindMac with a new grant id and the first copy: POST /invites/{id}/approve answers 204', () =>
    noContent(send(a, 'POST', `${invitePath}/approve`, { body: approve })),
  );

  await check("B's GET /invites/{id} answers 200: active, with the grant id, wrappedKey and grantKeyMac", async () => {
    const answer = await send(b, 'GET', invitePath);
    const view = jsonObject(answer.text);
    return {
      ok:
        answer.status === 200 &&
        view?.state === 'active' &&
        view.grantId === grantId &&
        view.wrappedKey === approve.wrappedKey &&
        view.grantKeyMac === approve.grantKeyMac,
      detail: viewOf(answer, view),
    };
  });

  let firstEtag = '';
  await check("B's GET /grants/{id}/snapshot answers 200 with the first copy and an ETag", async () => {
    const answer = await send(b, 'GET', snapshotPath);
    const body = jsonObject(answer.text);
    firstEtag = answer.headers.get('etag') ?? '';
    return {
      ok: answer.status === 200 && body?.blob === approve.blob && Object.keys(body).length === 1 && firstEtag === etagFor(approve.seq),
      detail: readOf(answer, body),
    };
  });

  await check('the same read with If-None-Match set to that ETag answers 304', async () => {
    const answer = await send(b, 'GET', snapshotPath, { headers: { 'if-none-match': firstEtag } });
    return {
      ok: answer.status === 304 && answer.text === '' && firstEtag !== '' && answer.headers.get('etag') === firstEtag,
      detail: readOf(answer, undefined),
    };
  });

  const upload = { blob: b64(random(MAX_BLOB_BYTES)), seq: approve.seq + 1 };
  await check("A's PUT /grants/{id}/snapshot with seq 2 answers 204", () => noContent(send(a, 'PUT', snapshotPath, { body: upload })));

  await check("B's next read answers 200 with the new copy and a new ETag", async () => {
    const answer = await send(b, 'GET', snapshotPath);
    const body = jsonObject(answer.text);
    const etag = answer.headers.get('etag');
    return {
      ok: answer.status === 200 && body?.blob === upload.blob && etag === etagFor(upload.seq) && etag !== firstEtag,
      detail: readOf(answer, body),
    };
  });

  await check("B's own PUT /grants/{id}/snapshot answers 403 notOwner", async () => {
    const answer = await send(b, 'PUT', snapshotPath, { body: { blob: b64(random(MAX_BLOB_BYTES)), seq: upload.seq + 1 } });
    return { ok: answer.status === 403 && answer.text === '{"error":"notOwner"}', detail: statusOf(answer) };
  });

  await check("A's DELETE /grants/{id} answers 204", () => noContent(send(a, 'DELETE', `/grants/${grantId}`)));

  await check("B's next read answers 204 with no body", async () => {
    const answer = await send(b, 'GET', snapshotPath);
    return { ok: answer.status === 204 && answer.text === '' && answer.headers.get('etag') === null, detail: readOf(answer, undefined) };
  });

  await check("A's DELETE /grants answers 204", () => noContent(send(a, 'DELETE', '/grants')));
}

/** Deletes everything each party made. Each call answers `204` whether or not the party registered. */
async function cleanup(parties: readonly (readonly [name: string, party: Party])[]): Promise<void> {
  for (const [name, party] of parties) {
    await check(`cleanup: DELETE /account as ${name} answers 204`, () => noContent(send(party, 'DELETE', '/account')));
  }
}

async function main(): Promise<void> {
  const gate = newParty();
  const a = newParty();
  const b = newParty();
  try {
    await gateChecks(gate);
    await publicChecks();
    await happyPath(a, b);
  } catch (error) {
    report('the checks ran to the end', false, `threw ${describeError(error)}`);
  } finally {
    await cleanup([
      ['A', a],
      ['B', b],
      ['the key that made the first invite', gate],
    ]);
  }

  if (failures > 0) {
    console.error(`${failures} check(s) failed`);
    process.exit(1);
  }
  console.log('all checks passed');
}

main().catch((error: unknown) => {
  report('the smoke test ran', false, `threw ${describeError(error)}`);
  process.exit(1);
});

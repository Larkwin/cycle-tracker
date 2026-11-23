import { CreateTableCommand, DynamoDBClient } from '@aws-sdk/client-dynamodb';
import {
  createHash,
  generateKeyPairSync,
  hkdfSync,
  randomBytes,
  randomUUID,
  sign,
  type KeyObject,
} from 'node:crypto';
import type { APIGatewayProxyEventV2, APIGatewayProxyStructuredResultV2 } from 'aws-lambda';
import { inject } from 'vitest';
import { accountIdFor, signedString } from '../../src/auth';
import { createHandler, type Clock } from '../../src/handler';
import { MAX_BLOB_BYTES } from '../../src/http';
import { INDEXES, KEY } from '../../src/schema';
import { Store, type ItemKey } from '../../src/store';
import { LOCAL_CREDENTIALS } from './dynamodb-local';

/**
 * The tests' clock: the service's time for a call is its `X-Test-Now` header,
 * in Unix seconds. Only the tests read this header. The deployed handler uses
 * `systemClock`, which never looks at headers.
 */
export const headerClock: Clock = (headers) => {
  const value = headers['x-test-now'];
  if (value === undefined || !/^[0-9]{1,12}$/.test(value)) throw new Error('every test call needs an X-Test-Now header');
  return Number(value);
};

/**
 * A fresh table in DynamoDB Local, the store over it, and the real handler.
 * Pass `systemClock` to run the handler exactly as deployed.
 */
export async function newService(now: Clock = headerClock) {
  const { client, tableName } = await newTable();
  const store = new Store(client, tableName);
  return { store, call: createHandler({ store, now }) };
}

/** Like `newService`, with a store that can be told to fail part-way through a purge. */
export async function newFaultyService(now: Clock = headerClock) {
  const { client, tableName } = await newTable();
  const store = new FaultyStore(client, tableName);
  return { store, call: createHandler({ store, now }) };
}

/**
 * The fault-injecting store: the real store, except that one of its calls
 * that delete items can be made to fail, as a Lambda that times out part-way
 * through a purge (`failMidPurge`) would. Only the tests use it; the deployed
 * handler gets the plain `Store`.
 */
export class FaultyStore extends Store {
  /** How many calls that delete items to let through before the next one fails. Undefined: no fault. */
  failDeletesAfter: number | undefined = undefined;

  protected override async deleteKeys(itemKeys: readonly ItemKey[]): Promise<void> {
    if (this.failDeletesAfter !== undefined) {
      if (this.failDeletesAfter === 0) {
        this.failDeletesAfter = undefined;
        throw new Error('injected fault: failMidPurge');
      }
      this.failDeletesAfter -= 1;
    }
    await super.deleteKeys(itemKeys);
  }
}

async function newTable() {
  const client = new DynamoDBClient({ endpoint: inject('dynamoEndpoint'), region: 'us-east-1', credentials: LOCAL_CREDENTIALS });
  const tableName = `sharing-${randomUUID()}`;
  await client.send(
    new CreateTableCommand({
      TableName: tableName,
      BillingMode: 'PAY_PER_REQUEST',
      AttributeDefinitions: [
        { AttributeName: KEY.partition, AttributeType: 'S' },
        { AttributeName: KEY.sort, AttributeType: 'S' },
        ...INDEXES.map((index) => ({ AttributeName: index.key, AttributeType: 'S' as const })),
      ],
      KeySchema: [
        { AttributeName: KEY.partition, KeyType: 'HASH' },
        { AttributeName: KEY.sort, KeyType: 'RANGE' },
      ],
      GlobalSecondaryIndexes: INDEXES.map((index) => ({
        IndexName: index.name,
        KeySchema: [{ AttributeName: index.key, KeyType: 'HASH' as const }],
        Projection: { ProjectionType: 'KEYS_ONLY' as const },
      })),
    }),
  );
  return { client, tableName };
}

export type Call = (event: APIGatewayProxyEventV2) => Promise<APIGatewayProxyStructuredResultV2>;

// MARK: Parties

/** One phone's identity: an Ed25519 signing key and an X25519 agreement key. */
export interface Party {
  readonly signingKey: KeyObject;
  readonly signingPub: Uint8Array;
  readonly agreementPub: Uint8Array;
  readonly accountId: string;
}

export function newParty(): Party {
  const signing = generateKeyPairSync('ed25519');
  const agreement = generateKeyPairSync('x25519');
  const signingPub = rawPublicKey(signing.publicKey);
  return {
    signingKey: signing.privateKey,
    signingPub,
    agreementPub: rawPublicKey(agreement.publicKey),
    accountId: accountIdFor(signingPub),
  };
}

function rawPublicKey(key: KeyObject): Uint8Array {
  const jwk = key.export({ format: 'jwk' });
  return new Uint8Array(Buffer.from(jwk.x!, 'base64url'));
}

// MARK: Requests

export interface RequestOptions {
  readonly method?: string;
  readonly path: string;
  readonly body?: unknown;
  /** The service's clock for this call, read by `headerClock` from `X-Test-Now`. */
  readonly now: number;
  /** `X-Time`; defaults to `now`. */
  readonly time?: number;
  /** The path the signature covers; defaults to `path`. */
  readonly signedPath?: string;
  /** Sign with this other party's key, while `X-Key` still names the first party. */
  readonly signWith?: Party;
  /** Send this body instead of the one that was signed. */
  readonly sentBody?: string;
}

/** An HTTP API (payload 2.0) event, signed as `SyncClient` signs it. */
export function signed(party: Party, options: RequestOptions): APIGatewayProxyEventV2 {
  const method = options.method ?? 'POST';
  const body = options.body === undefined ? '' : typeof options.body === 'string' ? options.body : JSON.stringify(options.body);
  const time = String(options.time ?? options.now);
  const message = signedString(method, options.signedPath ?? options.path, time, Buffer.from(body, 'utf8'));
  const signature = sign(null, Buffer.from(message, 'utf8'), (options.signWith ?? party).signingKey);
  return event(method, options.path, options.sentBody ?? body, {
    'x-key': b64(party.signingPub),
    'x-time': time,
    'x-sig': b64(signature),
    'x-test-now': String(options.now),
  });
}

export function unsigned(options: RequestOptions & { headers?: Record<string, string> }): APIGatewayProxyEventV2 {
  const body = options.body === undefined ? '' : JSON.stringify(options.body);
  return event(options.method ?? 'POST', options.path, body, { 'x-test-now': String(options.now), ...options.headers });
}

function event(method: string, path: string, body: string, headers: Record<string, string>): APIGatewayProxyEventV2 {
  return {
    version: '2.0',
    routeKey: '$default',
    rawPath: path,
    rawQueryString: '',
    headers: { 'content-type': 'application/json', ...headers },
    requestContext: { http: { method, path, protocol: 'HTTP/1.1', sourceIp: '192.0.2.1', userAgent: 'test' } },
    body: body === '' ? undefined : body,
    isBase64Encoded: false,
  } as unknown as APIGatewayProxyEventV2;
}

// MARK: Values

export const b64 = (bytes: Uint8Array): string => Buffer.from(bytes).toString('base64url');
export const bytes = (count: number): Uint8Array => new Uint8Array(randomBytes(count));
export const seconds = (iso: string): number => Date.parse(iso) / 1000;

/** What the owner's phone makes for an invite. The service only ever sees `redeemHash` and `redeemKey`. */
export function inviteSecrets() {
  const token = bytes(16);
  const redeemKey = new Uint8Array(hkdfSync('sha256', token, new Uint8Array(), 'CycleCore.ShareCrypto.inviteRedeem.v1', 32));
  const redeemHash = new Uint8Array(createHash('sha256').update(redeemKey).digest());
  return { inviteId: randomUUID(), token, redeemKey, redeemHash };
}

/** A redeem body. `bindMac` and `sealedName` are opaque to the service, so random bytes of the right length do. */
export function redeemBody(redeemKey: Uint8Array, recipient: Party, bindMac = bytes(32)) {
  return {
    bindMac,
    body: { redeemKey: b64(redeemKey), agreementPub: b64(recipient.agreementPub), bindMac: b64(bindMac), sealedName: b64(bytes(12 + 256 + 16)) },
  };
}

/** An approve body with a first copy of one 4 KiB bucket, or `blobBytes` long. */
export function approveBody(bindMac: Uint8Array, grantId: string = randomUUID(), blobBytes = 12 + 4096 + 16) {
  return {
    grantId,
    body: {
      bindMac: b64(bindMac),
      grantId,
      wrappedKey: b64(bytes(80)),
      grantKeyMac: b64(bytes(32)),
      blob: b64(bytes(blobBytes)),
      seq: 1,
    },
  };
}

export { MAX_BLOB_BYTES };

/** Registers a new party's account. */
export async function registered(call: Call, now: number): Promise<Party> {
  const party = newParty();
  const result = await call(signed(party, { path: '/accounts', body: { agreementPub: b64(party.agreementPub) }, now }));
  if (result.statusCode !== 204) throw new Error(`POST /accounts answered ${result.statusCode}`);
  return party;
}

/**
 * Makes a grant from `owner` to `viewer` through the API: create, redeem and
 * approve. Returns its ids and the first copy's `blob`, as sent, with `seq` 1.
 */
export async function share(call: Call, owner: Party, viewer: Party, now: number) {
  const { inviteId, redeemKey, redeemHash } = inviteSecrets();
  const redeem = redeemBody(redeemKey, viewer);
  const approve = approveBody(redeem.bindMac);
  const steps = [
    signed(owner, { path: '/invites', body: { inviteId, redeemHash: b64(redeemHash) }, now }),
    signed(viewer, { path: `/invites/${inviteId}/redeem`, body: redeem.body, now }),
    signed(owner, { path: `/invites/${inviteId}/approve`, body: approve.body, now }),
  ];
  for (const step of steps) {
    const result = await call(step);
    if (result.statusCode !== 204) throw new Error(`${step.rawPath} answered ${result.statusCode} ${result.body}`);
  }
  return { inviteId, grantId: approve.grantId, blob: approve.body.blob };
}

/** The generic invite error, as an unknown invite gets it. Every refused invite call must match it exactly. */
export async function genericInviteError(call: Call, party: Party, now: number) {
  const { redeemKey } = inviteSecrets();
  return call(signed(party, { path: `/invites/${randomUUID()}/redeem`, body: redeemBody(redeemKey, party).body, now }));
}

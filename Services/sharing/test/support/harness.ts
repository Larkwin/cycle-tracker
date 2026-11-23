import { CreateTableCommand, DynamoDBClient } from '@aws-sdk/client-dynamodb';
import { DynamoDBDocumentClient, PutCommand } from '@aws-sdk/lib-dynamodb';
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
import { INDEXES, KEY, keys } from '../../src/schema';
import { Store, type CopyItem, type GrantItem, type ItemKey } from '../../src/store';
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
 * A fresh table in DynamoDB Local, the store over it, and the real handler,
 * with the client and table name for tests that look at the table itself.
 * Pass `systemClock` to run the handler exactly as deployed.
 */
export async function newService(now: Clock = headerClock) {
  const { client, tableName } = await newTable();
  const store = new Store(client, tableName);
  return { store, call: createHandler({ store, now }), client, tableName };
}

/** Like `newService`, with a store that can be told to fail part-way through a purge. */
export async function newFaultyService(now: Clock = headerClock) {
  const { client, tableName } = await newTable();
  const store = new FaultyStore(client, tableName);
  return { store, call: createHandler({ store, now }) };
}

/**
 * The fault-injecting store: the real store, with hooks on its protected
 * purge seams. Only the tests use it; the deployed handler gets the plain
 * `Store`. With nothing armed it behaves exactly as the deployed store, except
 * that it records what it did in `seen`.
 *
 * - `failBeforeAnyWrite` makes the next `DELETE /account` fail before it sets
 *   `status = deleting`, so nothing changes (`failBeforeAnyWrite`).
 * - `failDeletesAfter` makes one of its calls that delete items fail, as a
 *   Lambda that times out part-way through a purge (`failMidPurge`) would.
 * - `pageLimit` gives every index query page a small `Limit`, so a purge
 *   crosses pages with a few dozen items.
 * - `unprocessedBatches` makes `BatchWriteItem` hand back half of its keys,
 *   at least one, in `UnprocessedItems` without deleting them, as DynamoDB
 *   does when throttled.
 * - `afterPurgePass` runs after each pass of an account purge, for example to
 *   write a grant there, as another owner's late approve would.
 *
 * Retries of unprocessed deletes don't wait: `pause` records the backoff in
 * `seen.waits` and returns at once.
 */
export class FaultyStore extends Store {
  /** Whether the next `markAccountDeleting` fails before it writes anything. One-shot. */
  failBeforeAnyWrite = false;
  /** How many calls that delete items to let through before the next one fails. Undefined: no fault. */
  failDeletesAfter: number | undefined = undefined;
  /** The `Limit` on each index query page. Undefined: none, as deployed. */
  pageLimit: number | undefined = undefined;
  /** How many more `BatchWriteItem` calls hand keys back unprocessed. 0: none; `Infinity`: every one. */
  unprocessedBatches = 0;
  /** Runs after each pass of an account purge, with whether that pass found anything. */
  afterPurgePass: ((found: boolean) => Promise<void>) | undefined = undefined;

  /** What the store did since the last `reset`: index query pages read, the size of each `BatchWriteItem`, and each backoff in ms. */
  readonly seen = { indexPages: 0, batchSizes: [] as number[], waits: [] as number[] };

  private readonly raw: DynamoDBDocumentClient;

  constructor(
    client: DynamoDBClient,
    private readonly table: string,
  ) {
    super(client, table);
    this.raw = DynamoDBDocumentClient.from(client);
  }

  /** Disarms every fault and clears `seen`. */
  reset(): void {
    this.failBeforeAnyWrite = false;
    this.failDeletesAfter = undefined;
    this.pageLimit = undefined;
    this.unprocessedBatches = 0;
    this.afterPurgePass = undefined;
    this.seen.indexPages = 0;
    this.seen.batchSizes.length = 0;
    this.seen.waits.length = 0;
  }

  /**
   * Writes a grant from `ownerId` to `viewerId`, and its first copy, straight
   * to the table, as a late approve would: the grant at `GRANT#<id>` with
   * `GSI1PK = OWNER#<ownerId>` and `GSI2PK = VIEWER#<viewerId>`, and the copy
   * beside it. Returns the grant id.
   */
  async writeGrant(ownerId: string, viewerId: string, generation = 0): Promise<string> {
    const grantId = randomUUID();
    const grant: GrantItem = {
      ownerId,
      viewerId,
      wrappedKey: bytes(80),
      grantKeyMac: bytes(32),
      revoked: false,
      generation,
      seq: 1,
      etag: '"1"',
    };
    const copy: CopyItem = { blob: bytes(12 + 4096 + 16), seq: 1, updatedAt: 0 };
    await this.raw.send(
      new PutCommand({ TableName: this.table, Item: { ...keys.grant(grantId), ...grant, GSI1PK: keys.owner(ownerId), GSI2PK: keys.viewer(viewerId) } }),
    );
    await this.raw.send(new PutCommand({ TableName: this.table, Item: { ...keys.copy(grantId), ...copy } }));
    return grantId;
  }

  override async markAccountDeleting(accountId: string): Promise<boolean> {
    if (this.failBeforeAnyWrite) {
      this.failBeforeAnyWrite = false;
      throw new Error('injected fault: failBeforeAnyWrite');
    }
    return super.markAccountDeleting(accountId);
  }

  protected override async purgePass(accountId: string): Promise<boolean> {
    const found = await super.purgePass(accountId);
    await this.afterPurgePass?.(found);
    return found;
  }

  protected override indexPageLimit(): number | undefined {
    this.seen.indexPages += 1;
    return this.pageLimit;
  }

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

  protected override async writeDeleteBatch(batch: readonly ItemKey[]): Promise<ItemKey[]> {
    this.seen.batchSizes.push(batch.length);
    if (this.unprocessedBatches === 0) return super.writeDeleteBatch(batch);
    this.unprocessedBatches -= 1;
    const processed = batch.slice(0, Math.floor(batch.length / 2));
    const handedBack = batch.slice(processed.length);
    const left = processed.length > 0 ? await super.writeDeleteBatch(processed) : [];
    return [...left, ...handedBack];
  }

  protected override async pause(ms: number): Promise<void> {
    this.seen.waits.push(ms);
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

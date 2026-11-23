import {
  ConditionalCheckFailedException,
  TransactionCanceledException,
  type DynamoDBClient,
} from '@aws-sdk/client-dynamodb';
import {
  BatchWriteCommand,
  DeleteCommand,
  DynamoDBDocumentClient,
  GetCommand,
  PutCommand,
  QueryCommand,
  TransactWriteCommand,
  UpdateCommand,
  type QueryCommandOutput,
} from '@aws-sdk/lib-dynamodb';
import { INDEXES, keys } from './schema';

/**
 * Every DynamoDB read and write the service makes (design.md, "The writes that
 * carry the rules"). Binary values are stored as DynamoDB binary. Times are
 * Unix seconds, because DynamoDB TTL needs them. Reads that decide anything
 * are strongly consistent.
 */

export type InviteState = 'pending' | 'bound' | 'active' | 'dead';

export interface AccountItem {
  readonly signingPub: Uint8Array;
  readonly agreementPub: Uint8Array;
  readonly status: 'active' | 'deleting';
  readonly generation: number;
}

export interface InviteItem {
  readonly ownerId: string;
  readonly redeemHash: Uint8Array;
  readonly state: InviteState;
  readonly failedBinds: number;
  readonly expiresAt: number;
  readonly ttl: number;
  readonly recipientId?: string;
  readonly recipientPub?: Uint8Array;
  readonly bindMac?: Uint8Array;
  readonly sealedName?: Uint8Array;
  readonly grantId?: string;
}

export interface GrantItem {
  readonly ownerId: string;
  readonly viewerId: string;
  readonly wrappedKey: Uint8Array;
  readonly grantKeyMac: Uint8Array;
  readonly revoked: boolean;
  readonly generation: number;
  readonly seq: number;
  readonly etag: string;
}

export interface CopyItem {
  readonly blob: Uint8Array;
  readonly seq: number;
  readonly updatedAt: number;
}

export interface ApproveInput {
  readonly inviteId: string;
  readonly ownerId: string;
  readonly recipientId: string;
  readonly bindMac: Uint8Array;
  readonly grantId: string;
  readonly wrappedKey: Uint8Array;
  readonly grantKeyMac: Uint8Array;
  readonly blob: Uint8Array;
  readonly seq: number;
  readonly generation: number;
  readonly now: number;
  /** When the recipient's read of the active invite stops working. */
  readonly pickUpUntil: number;
}

/** Which part of the approve transaction refused, in the order it was written. */
export type ApproveRefusal = 'invite' | 'grant' | 'account' | 'conflict';

export interface PutCopyInput {
  readonly grantId: string;
  /** The caller, who must be the grant's owner. */
  readonly ownerId: string;
  /** The owner's account generation, which the grant must also record. */
  readonly generation: number;
  readonly seq: number;
  readonly blob: Uint8Array;
  readonly now: number;
}

/** A table item's primary key. */
export interface ItemKey {
  readonly PK: string;
  readonly SK: string;
}

const NAMES = { '#state': 'state', '#ttl': 'ttl', '#status': 'status', '#revoked': 'revoked', '#seq': 'seq' } as const;

const [BY_OWNER, BY_VIEWER] = INDEXES;
/** `GRANT#`, read from the schema so the purge cannot drift from it. */
const GRANT_PREFIX = keys.grant('').PK;

/**
 * After its main pass, an account purge queries both indexes again, and deletes
 * anything new, up to this many more times (design.md, "Delete everything").
 */
const EXTRA_PURGE_PASSES = 3;
/** BatchWriteItem takes at most 25 requests. */
const BATCH_SIZE = 25;
/** Unprocessed deletes are retried with exponential backoff from 50 ms, then the call fails and the phone retries. */
const DELETE_ATTEMPTS = 6;
const FIRST_BACKOFF_MS = 50;

/** A rejected bind, and a decline of a `bound` invite, remove all of these from the invite. */
const RECIPIENT_FIELDS = 'recipientId, recipientPub, bindMac, sealedName, GSI2PK';

export class Store {
  private readonly db: DynamoDBDocumentClient;

  constructor(
    client: DynamoDBClient,
    private readonly tableName: string,
  ) {
    this.db = DynamoDBDocumentClient.from(client, { marshallOptions: { removeUndefinedValues: true } });
  }

  // MARK: Accounts

  /** Registers an account. Returns false when it already exists, and changes nothing then. */
  async createAccount(accountId: string, signingPub: Uint8Array, agreementPub: Uint8Array): Promise<boolean> {
    return this.conditional(
      new PutCommand({
        TableName: this.tableName,
        Item: { ...keys.account(accountId), signingPub, agreementPub, status: 'active', generation: 0 },
        ConditionExpression: 'attribute_not_exists(PK)',
      }),
    );
  }

  async getAccount(accountId: string): Promise<AccountItem | undefined> {
    return this.get<AccountItem>(keys.account(accountId));
  }

  /**
   * Stop all sharing: adds one to the account's `generation` in one conditional
   * write, which ends every grant it made at once. Returns the new generation,
   * or undefined when the account does not exist or is being deleted, and
   * changes nothing then (`grant-ledger.json` ignores every op of a `deleting`
   * account except its deletion).
   */
  async bumpGeneration(accountId: string): Promise<number | undefined> {
    try {
      const result = await this.db.send(
        new UpdateCommand({
          TableName: this.tableName,
          Key: keys.account(accountId),
          ConditionExpression: '#status = :active',
          UpdateExpression: 'SET generation = generation + :one',
          ExpressionAttributeNames: { '#status': NAMES['#status'] },
          ExpressionAttributeValues: { ':active': 'active', ':one': 1 },
          ReturnValues: 'UPDATED_NEW',
        }),
      );
      const generation: unknown = result.Attributes?.generation;
      if (typeof generation !== 'number') throw new Error('generation missing from the update result');
      return generation;
    } catch (error) {
      if (error instanceof ConditionalCheckFailedException) return undefined;
      throw error;
    }
  }

  /**
   * `DELETE /account`, step 1: sets `status = deleting` in one conditional
   * write, which kills every read of the account's grants at once. Returns
   * false when there is no account, and creates nothing then.
   */
  async markAccountDeleting(accountId: string): Promise<boolean> {
    return this.conditional(
      new UpdateCommand({
        TableName: this.tableName,
        Key: keys.account(accountId),
        ConditionExpression: 'attribute_exists(PK)',
        UpdateExpression: 'SET #status = :deleting',
        ExpressionAttributeNames: { '#status': NAMES['#status'] },
        ExpressionAttributeValues: { ':deleting': 'deleting' },
      }),
    );
  }

  /**
   * `DELETE /account`, step 2: deletes every invite, grant and copy linked to
   * the account through `byOwner` and `byViewer`. That is what it owns, the
   * grants made to it, and the invites it redeemed, approved or not.
   *
   * Index reads are only eventually consistent, so after the main pass it
   * queries both indexes again and deletes anything new, until both come back
   * empty, for up to 3 more passes. After the last pass the caller deletes the
   * account regardless (design.md, "Delete everything", says what can still
   * escape).
   */
  async purgeAccount(accountId: string): Promise<void> {
    await this.purgePass(accountId);
    for (let pass = 1; pass <= EXTRA_PURGE_PASSES; pass += 1) {
      if (!(await this.purgePass(accountId))) return;
    }
  }

  /**
   * One pass of an account purge: queries `byOwner` and `byViewer`, then
   * deletes what they found. Copies go first: a copy has no index keys, so
   * deleting it before its grant means a fault part-way through still leaves
   * every grant for the retry to find. Returns false when both indexes came
   * back empty. The test harness overrides this to write items between passes.
   */
  protected async purgePass(accountId: string): Promise<boolean> {
    const linked = uniqueKeys([
      ...(await this.linkedKeys(BY_OWNER.name, BY_OWNER.key, keys.owner(accountId))),
      ...(await this.linkedKeys(BY_VIEWER.name, BY_VIEWER.key, keys.viewer(accountId))),
    ]);
    if (linked.length === 0) return false;
    await this.deleteKeys(grantIdsIn(linked).map((grantId) => keys.copy(grantId)));
    await this.deleteKeys(linked);
    return true;
  }

  /** `DELETE /account`, step 3: deletes the account item. Deleting an account that is already gone changes nothing. */
  async deleteAccount(accountId: string): Promise<void> {
    await this.db.send(new DeleteCommand({ TableName: this.tableName, Key: keys.account(accountId) }));
  }

  // MARK: Invites

  /** Stores a `pending` invite with `ttl` set to `expiresAt`. Returns false when the id is taken. */
  async createInvite(inviteId: string, ownerId: string, redeemHash: Uint8Array, expiresAt: number): Promise<boolean> {
    return this.conditional(
      new PutCommand({
        TableName: this.tableName,
        Item: {
          ...keys.invite(inviteId),
          ownerId,
          redeemHash,
          state: 'pending',
          failedBinds: 0,
          expiresAt,
          ttl: expiresAt,
          GSI1PK: keys.owner(ownerId),
        },
        ConditionExpression: 'attribute_not_exists(PK)',
      }),
    );
  }

  async getInvite(inviteId: string): Promise<InviteItem | undefined> {
    return this.get<InviteItem>(keys.invite(inviteId));
  }

  /**
   * Binds a `pending`, unexpired invite whose `redeemHash` matches, unless the
   * caller is the invite's owner: a grant never has the same account as its
   * owner and its Viewer. The first redeem wins. Returns false when the
   * condition fails.
   */
  async redeemInvite(input: {
    inviteId: string;
    redeemHash: Uint8Array;
    recipientId: string;
    recipientPub: Uint8Array;
    bindMac: Uint8Array;
    sealedName: Uint8Array;
    now: number;
  }): Promise<boolean> {
    return this.conditional(
      new UpdateCommand({
        TableName: this.tableName,
        Key: keys.invite(input.inviteId),
        ConditionExpression: '#state = :pending AND expiresAt > :now AND redeemHash = :hash AND ownerId <> :rid',
        UpdateExpression:
          'SET #state = :bound, recipientId = :rid, recipientPub = :rpub, bindMac = :mac, sealedName = :name, GSI2PK = :viewer',
        ExpressionAttributeNames: { '#state': NAMES['#state'] },
        ExpressionAttributeValues: {
          ':pending': 'pending',
          ':bound': 'bound',
          ':now': input.now,
          ':hash': input.redeemHash,
          ':rid': input.recipientId,
          ':rpub': input.recipientPub,
          ':mac': input.bindMac,
          ':name': input.sealedName,
          ':viewer': keys.viewer(input.recipientId),
        },
      }),
    );
  }

  /**
   * Rejects the bind the owner checked: only for the invite's owner, while it
   * is `bound` and unexpired, when `bindMac` matches, and when `failedBinds` is
   * still the value the caller read. Adds one to `failedBinds`, removes all of
   * the recipient's data, and moves the invite to `next` (`pending`, or `dead`
   * on the third rejection). Returns false when the condition fails.
   */
  async rejectInvite(input: {
    inviteId: string;
    ownerId: string;
    bindMac: Uint8Array;
    failedBinds: number;
    next: 'pending' | 'dead';
    now: number;
  }): Promise<boolean> {
    return this.conditional(
      new UpdateCommand({
        TableName: this.tableName,
        Key: keys.invite(input.inviteId),
        ConditionExpression:
          'ownerId = :owner AND #state = :bound AND expiresAt > :now AND bindMac = :mac AND failedBinds = :failed',
        UpdateExpression: `SET #state = :next, failedBinds = :failedAfter REMOVE ${RECIPIENT_FIELDS}`,
        ExpressionAttributeNames: { '#state': NAMES['#state'] },
        ExpressionAttributeValues: {
          ':owner': input.ownerId,
          ':bound': 'bound',
          ':now': input.now,
          ':mac': input.bindMac,
          ':failed': input.failedBinds,
          ':failedAfter': input.failedBinds + 1,
          ':next': input.next,
        },
      }),
    );
  }

  /**
   * Decline: ends a `pending` or `bound` invite at once, for its owner and
   * before expiry. Declining a `bound` invite also removes all of the
   * recipient's data. Returns false when the condition fails.
   */
  async declineInvite(inviteId: string, ownerId: string, now: number): Promise<boolean> {
    return this.conditional(
      new UpdateCommand({
        TableName: this.tableName,
        Key: keys.invite(inviteId),
        ConditionExpression: 'ownerId = :owner AND #state IN (:pending, :bound) AND expiresAt > :now',
        UpdateExpression: `SET #state = :dead REMOVE ${RECIPIENT_FIELDS}`,
        ExpressionAttributeNames: { '#state': NAMES['#state'] },
        ExpressionAttributeValues: {
          ':owner': ownerId,
          ':pending': 'pending',
          ':bound': 'bound',
          ':dead': 'dead',
          ':now': now,
        },
      }),
    );
  }

  /**
   * One transaction: the invite moves from `bound` to `active` (only for its
   * owner, before expiry, and for the bind the owner checked), the grant and its
   * first copy are stored, and the owner's account must be `active` at the
   * generation the grant records. Returns undefined on success, or which part
   * refused.
   */
  async approveInvite(input: ApproveInput): Promise<ApproveRefusal | undefined> {
    const grant: GrantItem = {
      ownerId: input.ownerId,
      viewerId: input.recipientId,
      wrappedKey: input.wrappedKey,
      grantKeyMac: input.grantKeyMac,
      revoked: false,
      generation: input.generation,
      seq: input.seq,
      etag: `"${input.seq}"`,
    };
    const copy: CopyItem = { blob: input.blob, seq: input.seq, updatedAt: input.now };
    try {
      await this.db.send(
        new TransactWriteCommand({
          TransactItems: [
            {
              Update: {
                TableName: this.tableName,
                Key: keys.invite(input.inviteId),
                ConditionExpression:
                  'ownerId = :owner AND #state = :bound AND expiresAt > :now AND bindMac = :mac AND recipientId = :rid',
                UpdateExpression: 'SET #state = :active, grantId = :gid, #ttl = :ttl',
                ExpressionAttributeNames: { '#state': NAMES['#state'], '#ttl': NAMES['#ttl'] },
                ExpressionAttributeValues: {
                  ':owner': input.ownerId,
                  ':bound': 'bound',
                  ':active': 'active',
                  ':now': input.now,
                  ':mac': input.bindMac,
                  ':rid': input.recipientId,
                  ':gid': input.grantId,
                  ':ttl': input.pickUpUntil,
                },
              },
            },
            {
              Put: {
                TableName: this.tableName,
                Item: {
                  ...keys.grant(input.grantId),
                  ...grant,
                  GSI1PK: keys.owner(input.ownerId),
                  GSI2PK: keys.viewer(input.recipientId),
                },
                ConditionExpression: 'attribute_not_exists(PK)',
              },
            },
            {
              Put: {
                TableName: this.tableName,
                Item: { ...keys.copy(input.grantId), ...copy },
                ConditionExpression: 'attribute_not_exists(PK)',
              },
            },
            {
              ConditionCheck: {
                TableName: this.tableName,
                Key: keys.account(input.ownerId),
                ConditionExpression: '#status = :active AND generation = :gen',
                ExpressionAttributeNames: { '#status': NAMES['#status'] },
                ExpressionAttributeValues: { ':active': 'active', ':gen': input.generation },
              },
            },
          ],
        }),
      );
      return undefined;
    } catch (error) {
      if (!(error instanceof TransactionCanceledException)) throw error;
      const reasons = (error.CancellationReasons ?? []).map((reason) => reason.Code);
      if (reasons[0] === 'ConditionalCheckFailed') return 'invite';
      if (reasons[1] === 'ConditionalCheckFailed' || reasons[2] === 'ConditionalCheckFailed') return 'grant';
      if (reasons[3] === 'ConditionalCheckFailed') return 'account';
      return 'conflict';
    }
  }

  // MARK: Grants

  async getGrant(grantId: string): Promise<GrantItem | undefined> {
    return this.get<GrantItem>(keys.grant(grantId));
  }

  async getCopy(grantId: string): Promise<CopyItem | undefined> {
    return this.get<CopyItem>(keys.copy(grantId));
  }

  /**
   * The grant and its copy together, from one strongly consistent `Query` on
   * `GRANT#<id>`. The partition holds two items at most, and a copy at the size
   * limit keeps them well under a query page's 1 MB.
   */
  async getGrantWithCopy(grantId: string): Promise<{ grant: GrantItem | undefined; copy: CopyItem | undefined }> {
    const result = await this.db.send(
      new QueryCommand({
        TableName: this.tableName,
        KeyConditionExpression: 'PK = :pk',
        ExpressionAttributeValues: { ':pk': keys.grant(grantId).PK },
        ConsistentRead: true,
      }),
    );
    const items = result.Items ?? [];
    return {
      grant: items.find((item) => item.SK === keys.grant(grantId).SK) as GrantItem | undefined,
      copy: items.find((item) => item.SK === keys.copy(grantId).SK) as CopyItem | undefined,
    };
  }

  /**
   * `PUT` a copy: one transaction. The grant's `seq` moves up on condition that
   * the caller is its owner, it is not revoked, its `seq` is lower than the new
   * one and its generation is the owner's; the copy is replaced; and the
   * owner's account must be `active` at that generation. Returns false when
   * the transaction is cancelled, and the caller re-reads to say why.
   */
  async putCopy(input: PutCopyInput): Promise<boolean> {
    const copy: CopyItem = { blob: input.blob, seq: input.seq, updatedAt: input.now };
    try {
      await this.db.send(
        new TransactWriteCommand({
          TransactItems: [
            {
              Update: {
                TableName: this.tableName,
                Key: keys.grant(input.grantId),
                ConditionExpression: 'ownerId = :owner AND #revoked = :false AND #seq < :seq AND generation = :gen',
                UpdateExpression: 'SET #seq = :seq, etag = :etag',
                ExpressionAttributeNames: { '#revoked': NAMES['#revoked'], '#seq': NAMES['#seq'] },
                ExpressionAttributeValues: {
                  ':owner': input.ownerId,
                  ':false': false,
                  ':seq': input.seq,
                  ':gen': input.generation,
                  ':etag': `"${input.seq}"`,
                },
              },
            },
            {
              Put: {
                TableName: this.tableName,
                Item: { ...keys.copy(input.grantId), ...copy },
              },
            },
            {
              ConditionCheck: {
                TableName: this.tableName,
                Key: keys.account(input.ownerId),
                ConditionExpression: '#status = :active AND generation = :gen',
                ExpressionAttributeNames: { '#status': NAMES['#status'] },
                ExpressionAttributeValues: { ':active': 'active', ':gen': input.generation },
              },
            },
          ],
        }),
      );
      return true;
    } catch (error) {
      if (error instanceof TransactionCanceledException) return false;
      throw error;
    }
  }

  /**
   * Remove one person: sets `revoked` on the grant, on condition that the
   * caller is its owner and the owner's account is `active`. Returns false when
   * either condition fails, and changes nothing then. Setting `revoked` again
   * on a revoked grant succeeds, so a retry also finishes the copy's purge.
   */
  async revokeGrant(grantId: string, ownerId: string): Promise<boolean> {
    try {
      await this.db.send(
        new TransactWriteCommand({
          TransactItems: [
            {
              Update: {
                TableName: this.tableName,
                Key: keys.grant(grantId),
                ConditionExpression: 'ownerId = :owner',
                UpdateExpression: 'SET #revoked = :true',
                ExpressionAttributeNames: { '#revoked': NAMES['#revoked'] },
                ExpressionAttributeValues: { ':owner': ownerId, ':true': true },
              },
            },
            {
              ConditionCheck: {
                TableName: this.tableName,
                Key: keys.account(ownerId),
                ConditionExpression: '#status = :active',
                ExpressionAttributeNames: { '#status': NAMES['#status'] },
                ExpressionAttributeValues: { ':active': 'active' },
              },
            },
          ],
        }),
      );
      return true;
    } catch (error) {
      if (!(error instanceof TransactionCanceledException)) throw error;
      const reasons = (error.CancellationReasons ?? []).map((reason) => reason.Code);
      if (reasons.includes('ConditionalCheckFailed')) return false;
      throw error;
    }
  }

  /** Deletes a grant's copy. Deleting a copy that is already gone changes nothing. */
  async deleteCopy(grantId: string): Promise<void> {
    await this.db.send(new DeleteCommand({ TableName: this.tableName, Key: keys.copy(grantId) }));
  }

  /**
   * After stop all sharing: deletes the copies of the owner's grants found
   * through `byOwner` that are revoked or made before `generation`. A grant's
   * generation never changes after approve, so a grant made after the bump
   * keeps its copy.
   */
  async deleteCopiesBefore(ownerId: string, generation: number): Promise<void> {
    const grantIds = grantIdsIn(await this.linkedKeys(BY_OWNER.name, BY_OWNER.key, keys.owner(ownerId)));
    const grants = await Promise.all(grantIds.map(async (grantId) => ({ grantId, grant: await this.getGrant(grantId) })));
    const dead = grants.filter(
      ({ grant }) => grant === undefined || (grant.ownerId === ownerId && (grant.revoked || grant.generation < generation)),
    );
    await this.deleteKeys(dead.map(({ grantId }) => keys.copy(grantId)));
  }

  // MARK: Purges

  /**
   * The primary keys of every item whose `indexKey` is `partition`, through
   * that index, every page. Index reads are only eventually consistent, so an
   * item written a moment earlier can be missed.
   */
  private async linkedKeys(indexName: string, indexKey: string, partition: string): Promise<ItemKey[]> {
    const found: ItemKey[] = [];
    let start: QueryCommandOutput['LastEvaluatedKey'] = undefined;
    do {
      const page: QueryCommandOutput = await this.db.send(
        new QueryCommand({
          TableName: this.tableName,
          IndexName: indexName,
          KeyConditionExpression: '#key = :partition',
          ExpressionAttributeNames: { '#key': indexKey },
          ExpressionAttributeValues: { ':partition': partition },
          ExclusiveStartKey: start,
          Limit: this.indexPageLimit(),
        }),
      );
      for (const item of page.Items ?? []) found.push({ PK: String(item.PK), SK: String(item.SK) });
      start = page.LastEvaluatedKey;
    } while (start !== undefined);
    return found;
  }

  /**
   * The `Limit` on each page of an index query. The deployed store sets none,
   * so DynamoDB's 1 MB page decides. The test harness sets a small one, so a
   * purge crosses pages without the tests writing megabytes of items.
   */
  protected indexPageLimit(): number | undefined {
    return undefined;
  }

  /**
   * Deletes the items in batches of 25, retrying unprocessed deletes with
   * backoff until none are left, and throws if some are still left after the
   * last attempt. The test harness overrides this to inject a fault part-way
   * through a purge.
   */
  protected async deleteKeys(itemKeys: readonly ItemKey[]): Promise<void> {
    for (let start = 0; start < itemKeys.length; start += BATCH_SIZE) {
      let pending: ItemKey[] = itemKeys.slice(start, start + BATCH_SIZE);
      for (let attempt = 1; pending.length > 0; attempt += 1) {
        if (attempt > 1) {
          if (attempt > DELETE_ATTEMPTS) throw new Error('unprocessed deletes remain');
          await this.pause(FIRST_BACKOFF_MS * 2 ** (attempt - 2));
        }
        pending = await this.writeDeleteBatch(pending);
      }
    }
  }

  /**
   * One `BatchWriteItem` of at most 25 deletes. Returns the keys DynamoDB left
   * in `UnprocessedItems`, which `deleteKeys` retries. The test harness
   * overrides this to hand some keys back unprocessed, as DynamoDB does when
   * it is throttled; DynamoDB Local never does.
   */
  protected async writeDeleteBatch(batch: readonly ItemKey[]): Promise<ItemKey[]> {
    const result = await this.db.send(
      new BatchWriteCommand({
        RequestItems: { [this.tableName]: batch.map((key) => ({ DeleteRequest: { Key: { PK: key.PK, SK: key.SK } } })) },
      }),
    );
    return (result.UnprocessedItems?.[this.tableName] ?? []).flatMap((request) => {
      const key = request.DeleteRequest?.Key;
      return key === undefined ? [] : [{ PK: String(key.PK), SK: String(key.SK) }];
    });
  }

  /** Waits before `deleteKeys` retries unprocessed deletes. The test harness overrides this so retries don't slow the tests. */
  protected async pause(ms: number): Promise<void> {
    await new Promise((resolve) => setTimeout(resolve, ms));
  }

  // MARK: Helpers

  private async get<T>(key: Record<string, string>): Promise<T | undefined> {
    const result = await this.db.send(new GetCommand({ TableName: this.tableName, Key: key, ConsistentRead: true }));
    return result.Item as T | undefined;
  }

  /** Runs a conditional write. True when it applied, false when its condition failed. */
  private async conditional(command: PutCommand | UpdateCommand): Promise<boolean> {
    try {
      if (command instanceof PutCommand) {
        await this.db.send(command);
      } else {
        await this.db.send(command);
      }
      return true;
    } catch (error) {
      if (error instanceof ConditionalCheckFailedException) return false;
      throw error;
    }
  }
}

/** The ids of the grants among `itemKeys`: `GRANT#<id>` with `META`. */
function grantIdsIn(itemKeys: readonly ItemKey[]): string[] {
  const meta = keys.grant('').SK;
  return itemKeys.filter((key) => key.PK.startsWith(GRANT_PREFIX) && key.SK === meta).map((key) => key.PK.slice(GRANT_PREFIX.length));
}

/** BatchWriteItem refuses a batch that names one item twice. */
function uniqueKeys(itemKeys: readonly ItemKey[]): ItemKey[] {
  const seen = new Map<string, ItemKey>();
  for (const key of itemKeys) seen.set(`${key.PK}\n${key.SK}`, key);
  return [...seen.values()];
}

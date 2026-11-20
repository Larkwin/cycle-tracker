import {
  ConditionalCheckFailedException,
  TransactionCanceledException,
  type DynamoDBClient,
} from '@aws-sdk/client-dynamodb';
import {
  DynamoDBDocumentClient,
  GetCommand,
  PutCommand,
  TransactWriteCommand,
  UpdateCommand,
} from '@aws-sdk/lib-dynamodb';
import { keys } from './schema';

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

const NAMES = { '#state': 'state', '#ttl': 'ttl', '#status': 'status' } as const;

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

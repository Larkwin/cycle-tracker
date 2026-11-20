/**
 * The single DynamoDB table's shape (design.md, "On the service"). The store,
 * the CDK stack and the tests all read it from here, so they cannot drift.
 */

export const KEY = { partition: 'PK', sort: 'SK' } as const;

/**
 * Both indexes exist only to find items to delete (stop all sharing and
 * `DELETE /account`), so they project keys only. That keeps a second copy of
 * invite and grant metadata out of the indexes.
 */
export const INDEXES = [
  { name: 'GSI1', key: 'GSI1PK', purpose: 'byOwner' },
  { name: 'GSI2', key: 'GSI2PK', purpose: 'byViewer' },
] as const;

/** DynamoDB TTL attribute, in Unix seconds. Expiry is enforced inside each write's condition; TTL only cleans up later. */
export const TTL_ATTRIBUTE = 'ttl';

export const keys = {
  account: (accountId: string) => ({ PK: `ACCOUNT#${accountId}`, SK: 'META' }),
  invite: (inviteId: string) => ({ PK: `INVITE#${inviteId}`, SK: 'META' }),
  grant: (grantId: string) => ({ PK: `GRANT#${grantId}`, SK: 'META' }),
  copy: (grantId: string) => ({ PK: `GRANT#${grantId}`, SK: 'SNAPSHOT' }),
  owner: (accountId: string) => `OWNER#${accountId}`,
  viewer: (accountId: string) => `VIEWER#${accountId}`,
};

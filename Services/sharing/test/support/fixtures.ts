import { readFileSync, readdirSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

/**
 * The shared transition fixtures in `fixtures/transitions/` at the repo root,
 * and the shapes this suite reads from them (fixtures/transitions/README.md).
 * The CycleCore reducer tests replay the same files.
 */

export const FIXTURES_DIR = fileURLToPath(new URL('../../../../fixtures/transitions/', import.meta.url));
export const SCHEMA_FILE = 'transition-fixture.schema.json';
export const FIXTURE_FILES = ['invite.json', 'grant-ledger.json', 'delete-saga.json'] as const;
export type FixtureFile = (typeof FIXTURE_FILES)[number];

/** Parses one JSON file from the fixtures folder. */
export function readFixture<T = unknown>(name: string): T {
  return JSON.parse(readFileSync(`${FIXTURES_DIR}${name}`, 'utf8')) as T;
}

/** Every JSON file in the fixtures folder except the schema. */
export function fixtureFilesOnDisk(): string[] {
  return readdirSync(FIXTURES_DIR)
    .filter((name) => name.endsWith('.json') && name !== SCHEMA_FILE)
    .sort();
}

export type Target = 'client' | 'service';

interface ScenarioBase {
  readonly id: string;
  readonly title: string;
  readonly appliesTo: readonly Target[];
}

export const forService = <T extends ScenarioBase>(scenarios: readonly T[]): T[] =>
  scenarios.filter((scenario) => scenario.appliesTo.includes('service'));

// MARK: invite.json

export type InviteFixtureState =
  | { readonly kind: 'pending' | 'bound'; readonly failedBinds: number }
  | { readonly kind: 'active' | 'dead' | 'absent' };

export interface InviteFixtureEvent {
  readonly type: 'redeem' | 'ownerReject' | 'ownerApprove' | 'ownerRevokeInvite' | 'ownerCreate' | 'read';
  readonly macValid?: boolean;
  /** Service only: the actor's last call of this kind again, byte for byte. */
  readonly repeat?: true;
  /** Service only: a bindMac the invite does not hold. */
  readonly bindMac?: 'mismatched';
}

export interface InviteStored {
  readonly recipient?: string | null;
  readonly ttl?: string;
}

export interface InviteStep {
  readonly now: string;
  readonly actor: string;
  readonly event: InviteFixtureEvent;
  readonly expect: {
    readonly state: InviteFixtureState;
    readonly outcome: 'applied' | 'refused';
    readonly stored?: InviteStored;
  };
}

export interface InviteScenario extends ScenarioBase {
  readonly context: { readonly owner: string; readonly createdAt: string; readonly expiresAt: string };
  readonly initial: InviteFixtureState;
  readonly concurrent?: { readonly steps: readonly number[]; readonly expectApplied: number };
  readonly steps: readonly InviteStep[];
}

export interface InviteFixture {
  readonly machine: 'invite';
  readonly constants: { readonly lifetimeSeconds: number; readonly maxFailedBinds: number; readonly pickUpSeconds: number };
  readonly scenarios: readonly InviteScenario[];
}

// MARK: grant-ledger.json

export interface LedgerAccount {
  readonly status: 'active' | 'deleting';
  readonly generation: number;
}

export interface SeedGrant {
  readonly owner: string;
  readonly viewer: string;
  readonly revoked: boolean;
  readonly generation: number;
  /** Ledger grants only. A delete-saga seed grant has no categories. */
  readonly categories?: readonly string[];
}

export interface LedgerState {
  readonly accounts: Readonly<Record<string, LedgerAccount>>;
  readonly grants: Readonly<Record<string, SeedGrant>>;
}

export type LedgerEvent =
  | { readonly type: 'add'; readonly grant: string; readonly owner: string; readonly viewer: string }
  | { readonly type: 'setCategories'; readonly grant: string; readonly categories: readonly string[] }
  | { readonly type: 'remove'; readonly grant: string }
  | { readonly type: 'stopAll'; readonly owner: string }
  | { readonly type: 'deleteAccount'; readonly account: string };

export interface FixtureRead {
  readonly viewer: string;
  readonly grant: string;
  readonly canRead: boolean;
  /** Ledger reads only: the categories the Viewer sees, compared as a set. */
  readonly categories?: readonly string[];
}

/** Whether `account` may upload the grant's copy. Only asserted on live grants. */
export interface LedgerWrite {
  readonly account: string;
  readonly grant: string;
  readonly allowed: boolean;
}

export interface LedgerStep {
  readonly event: LedgerEvent;
  readonly expect: {
    readonly state: LedgerState;
    readonly reads?: readonly FixtureRead[];
    readonly writes?: readonly LedgerWrite[];
  };
}

export interface LedgerScenario extends ScenarioBase {
  readonly initial: LedgerState;
  readonly steps: readonly LedgerStep[];
}

export interface LedgerFixture {
  readonly machine: 'grantLedger';
  readonly scenarios: readonly LedgerScenario[];
}

// MARK: delete-saga.json

export interface SeedInvite {
  readonly owner: string;
  readonly recipient?: string;
  readonly state: InviteFixtureState;
}

export interface ServerSeed {
  readonly accounts: Readonly<Record<string, LedgerAccount>>;
  readonly grants: Readonly<Record<string, SeedGrant>>;
  readonly invites: Readonly<Record<string, SeedInvite>>;
}

export type Fault = 'none' | 'failBeforeAnyWrite' | 'failMidPurge' | 'dropResponse';

export interface ServerStep {
  readonly request: null | 'DELETE /account';
  readonly fault?: Fault;
  readonly expect: {
    readonly response?: 'ok' | 'error' | 'noResponse';
    readonly accountStatus?: 'active' | 'deleting';
    readonly purgeComplete: boolean;
    readonly reads: readonly FixtureRead[];
  };
}

export interface SagaScenario extends ScenarioBase {
  readonly context?: { readonly account: string };
  readonly initial: { readonly saga: unknown; readonly server?: ServerSeed };
  readonly steps: readonly { readonly event: { readonly type: string }; readonly server?: ServerStep }[];
}

export interface SagaFixture {
  readonly machine: 'deleteSaga';
  readonly scenarios: readonly SagaScenario[];
}

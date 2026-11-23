import type { APIGatewayProxyEventV2 } from 'aws-lambda';
import { randomUUID } from 'node:crypto';
import { describe, expect, it } from 'vitest';
import { INVITE_LIFETIME_SECONDS, MAX_FAILED_BINDS, PICK_UP_SECONDS } from '../src/routes/invites';
import { keys } from '../src/schema';
import type { InviteItem } from '../src/store';
import {
  approveBody,
  b64,
  bytes,
  genericInviteError,
  inviteSecrets,
  newFaultyService,
  newParty,
  redeemBody,
  seconds,
  signed,
  type Call,
  type FaultyStore,
  type Party,
} from './support/harness';
import {
  FIXTURE_FILES,
  fixtureFilesOnDisk,
  forService,
  readFixture,
  type Fault,
  type FixtureRead,
  type InviteFixture,
  type InviteFixtureState,
  type InviteScenario,
  type InviteStep,
  type InviteStored,
  type LedgerAccount,
  type LedgerEvent,
  type LedgerFixture,
  type LedgerScenario,
  type LedgerState,
  type LedgerWrite,
  type SagaFixture,
  type SagaScenario,
  type SeedGrant,
  type SeedInvite,
} from './support/fixtures';

/**
 * Replays every scenario in fixtures/transitions/ whose `appliesTo` includes
 * `service` against the real handler and DynamoDB Local, each on a table of
 * its own (fixtures/transitions/README.md, "Replaying against the Sharing
 * Service"). The CycleCore reducer tests replay the same files, so both sides
 * agree on every listed transition.
 *
 * - Invites: each event is the call the README maps it to. An applied step
 *   answers 2xx, and a refused one matches the generic invite error byte for
 *   byte. The state compared is the stored invite at the step's time: a
 *   pending or bound invite past `expiresAt`, or an active one past its `ttl`,
 *   counts as dead, because the service never writes the expiry.
 * - Grant ledger: each op is a series of calls, and only the state, the writes
 *   and the reads are compared, not each op call's answer. Categories live
 *   inside the sealed copy, which the service never reads, so a copy's blob
 *   here is the category list's JSON.
 * - Delete saga: only each step's `server` part, with the faults injected
 *   through the fault store.
 *
 * Every initial state is reached through the API. Nothing is seeded straight
 * into the table.
 */

const invites = readFixture<InviteFixture>('invite.json');
const ledger = readFixture<LedgerFixture>('grant-ledger.json');
const saga = readFixture<SagaFixture>('delete-saga.json');

/** The scenarios this file defines a replay for, filled in as the tests are defined. */
const replayed = new Set<string>();

type Result = Awaited<ReturnType<Call>>;

/** The fixture's account aliases (`A`, `B`) and the parties standing in for them. */
class Cast {
  private readonly parties = new Map<string, Party>();

  party(alias: string): Party {
    let found = this.parties.get(alias);
    if (found === undefined) {
      found = newParty();
      this.parties.set(alias, found);
    }
    return found;
  }

  aliasOf(accountId: string | undefined): string | undefined {
    for (const [alias, party] of this.parties) if (party.accountId === accountId) return alias;
    return undefined;
  }
}

async function register(call: Call, party: Party, now: number): Promise<void> {
  const result = await call(signed(party, { path: '/accounts', body: { agreementPub: b64(party.agreementPub) }, now }));
  expect(result.statusCode, 'POST /accounts').toBe(204);
}

const encoded = (value: Uint8Array | undefined): string | undefined => (value === undefined ? undefined : b64(value));

function earlier<T>(value: T | undefined, what: string): T {
  if (value === undefined) throw new Error(`a repeat ${what} needs an earlier ${what}`);
  return value;
}

// MARK: invite.json

const INVITE_EVENTS = new Set(['redeem', 'ownerReject', 'ownerApprove', 'ownerRevokeInvite', 'ownerCreate', 'read']);
const RECIPIENT_FIELDS = ['recipientId', 'recipientPub', 'bindMac', 'sealedName', 'GSI2PK'] as const;

type RedeemRequest = ReturnType<typeof redeemBody>['body'];
type ApproveRequest = ReturnType<typeof approveBody>['body'];

interface InviteRun {
  readonly scenario: InviteScenario;
  readonly call: Call;
  readonly store: FaultyStore;
  readonly cast: Cast;
  readonly inviteId: string;
  readonly redeemKey: Uint8Array;
  readonly createBody: { readonly inviteId: string; readonly redeemHash: string };
  /** Each actor's last redeem, which a `repeat` sends again. */
  readonly redeems: Map<string, RedeemRequest>;
  lastReject?: { readonly bindMac: string };
  lastApprove?: ApproveRequest;
  /** The approve that made the invite active. */
  approved?: ApproveRequest;
}

/**
 * The stored invite in the fixture's terms at `now`. The service never writes
 * an expiry: a pending or bound invite at or after `expiresAt`, and an active
 * one at or after its `ttl`, are refused by every call, so they count as dead.
 */
function inviteView(invite: InviteItem | undefined, now: number): InviteFixtureState {
  if (invite === undefined) return { kind: 'absent' };
  const expired = (invite.state === 'pending' || invite.state === 'bound') && now >= invite.expiresAt;
  const pickUpOver = invite.state === 'active' && now >= invite.ttl;
  if (invite.state === 'dead' || expired || pickUpOver) return { kind: 'dead' };
  if (invite.state === 'active') return { kind: 'active' };
  return { kind: invite.state, failedBinds: invite.failedBinds };
}

/**
 * Registers every account the scenario names, then reaches the initial state
 * through the API: an absent invite is never created; a pending one is
 * created, then bound and rejected `failedBinds` times by someone the scenario
 * never names.
 */
async function startInvite(scenario: InviteScenario): Promise<InviteRun> {
  const { store, call } = await newFaultyService();
  const cast = new Cast();
  const createdAt = seconds(scenario.context.createdAt);
  for (const alias of new Set([scenario.context.owner, ...scenario.steps.map((step) => step.actor)])) {
    await register(call, cast.party(alias), createdAt);
  }
  const { inviteId, redeemKey, redeemHash } = inviteSecrets();
  const run: InviteRun = { scenario, call, store, cast, inviteId, redeemKey, createBody: { inviteId, redeemHash: b64(redeemHash) }, redeems: new Map() };

  const { initial } = scenario;
  if (initial.kind === 'absent') return run;
  if (initial.kind !== 'pending') throw new Error(`${scenario.id}: the replay reaches a pending or absent invite only`);

  const owner = cast.party(scenario.context.owner);
  expect((await call(signed(owner, { path: '/invites', body: run.createBody, now: createdAt }))).statusCode, 'create').toBe(204);
  for (let bind = 0; bind < initial.failedBinds; bind += 1) {
    const stranger = newParty();
    const redeem = redeemBody(redeemKey, stranger).body;
    expect((await call(signed(stranger, { path: `/invites/${inviteId}/redeem`, body: redeem, now: createdAt }))).statusCode, 'earlier bind').toBe(204);
    expect((await call(signed(owner, { path: `/invites/${inviteId}/reject`, body: { bindMac: redeem.bindMac }, now: createdAt }))).statusCode, 'earlier reject').toBe(204);
  }
  // The service sets the expiry from its own clock, and it matches the fixture's.
  const stored = await store.getInvite(inviteId);
  expect(stored?.expiresAt).toBe(seconds(scenario.context.expiresAt));
  expect(inviteView(stored, createdAt)).toEqual(initial);
  return run;
}

interface Prepared {
  readonly step: InviteStep;
  readonly request: APIGatewayProxyEventV2;
  /** A new approve, whose grant must not exist if it is refused. */
  readonly approve?: ApproveRequest;
}

/** The call a step's event maps to. `current` is the stored invite before the step, whose bindMac the owner's calls carry. */
function prepare(run: InviteRun, step: InviteStep, current: InviteItem | undefined): Prepared {
  const actor = run.cast.party(step.actor);
  const now = seconds(step.now);
  const path = `/invites/${run.inviteId}`;
  const { event } = step;
  /** The bindMac of the bind the owner checked: the one the invite holds, or one it doesn't for `mismatched`. */
  const checkedMac = () => (event.bindMac === 'mismatched' || current?.bindMac === undefined ? bytes(32) : current.bindMac);
  const reject = (): Prepared => {
    const body = event.repeat ? earlier(run.lastReject, 'reject') : { bindMac: b64(checkedMac()) };
    run.lastReject = body;
    return { step, request: signed(actor, { path: `${path}/reject`, body, now }) };
  };

  switch (event.type) {
    case 'redeem': {
      const body = event.repeat ? earlier(run.redeems.get(step.actor), 'redeem') : redeemBody(run.redeemKey, actor).body;
      run.redeems.set(step.actor, body);
      return { step, request: signed(actor, { path: `${path}/redeem`, body, now }) };
    }
    case 'ownerReject':
      return reject();
    case 'ownerApprove': {
      // The owner's phone turns an invalid MAC into a reject of the bind it checked.
      if (event.macValid !== true) return reject();
      if (event.repeat) return { step, request: signed(actor, { path: `${path}/approve`, body: earlier(run.lastApprove, 'approve'), now }) };
      const approve = approveBody(checkedMac()).body;
      run.lastApprove = approve;
      return { step, request: signed(actor, { path: `${path}/approve`, body: approve, now }), approve };
    }
    case 'ownerRevokeInvite':
      return { step, request: signed(actor, { method: 'DELETE', path, now }) };
    case 'ownerCreate':
      return { step, request: signed(actor, { path: '/invites', body: run.createBody, now }) };
    case 'read':
      return { step, request: signed(actor, { method: 'GET', path, now }) };
  }
}

/** What `GET /invites/{id}` shows this party, built from what the parties sent. */
function expectedView(run: InviteRun, alias: string, invite: InviteItem | undefined) {
  const state = invite?.state;
  if (alias === run.scenario.context.owner && state === 'bound') {
    const recipient = run.cast.aliasOf(invite?.recipientId);
    const redeem = recipient === undefined ? undefined : run.redeems.get(recipient);
    return { state, agreementPub: recipient && b64(run.cast.party(recipient).agreementPub), bindMac: redeem?.bindMac, sealedName: redeem?.sealedName };
  }
  if (alias !== run.scenario.context.owner && state === 'active') {
    return { state, grantId: run.approved?.grantId, wrappedKey: run.approved?.wrappedKey, grantKeyMac: run.approved?.grantKeyMac };
  }
  return { state };
}

/** `expect.stored`: which recipient's redeem the stored invite holds, and its `ttl`. */
function checkStored(run: InviteRun, invite: InviteItem | undefined, stored: InviteStored, label: string): void {
  expect(invite, label).toBeDefined();
  const item = (invite ?? {}) as unknown as Record<string, unknown>;
  if (stored.recipient === null) {
    for (const field of RECIPIENT_FIELDS) expect(item, `${label}: ${field}`).not.toHaveProperty(field);
  } else if (stored.recipient !== undefined) {
    const party = run.cast.party(stored.recipient);
    const redeem = run.redeems.get(stored.recipient);
    expect(redeem, `${label}: ${stored.recipient} never redeemed`).toBeDefined();
    expect(
      {
        recipientId: invite?.recipientId,
        recipientPub: encoded(invite?.recipientPub),
        bindMac: encoded(invite?.bindMac),
        sealedName: encoded(invite?.sealedName),
        GSI2PK: item.GSI2PK,
      },
      `${label}: the recipient's fields`,
    ).toEqual({
      recipientId: party.accountId,
      recipientPub: b64(party.agreementPub),
      bindMac: redeem?.bindMac,
      sealedName: redeem?.sealedName,
      GSI2PK: keys.viewer(party.accountId),
    });
  }
  if (stored.ttl !== undefined) expect(invite?.ttl, `${label}: ttl`).toBe(seconds(stored.ttl));
}

const describeEvent = ({ event, actor }: InviteStep): string =>
  `${event.type}${event.macValid === undefined ? '' : `(macValid: ${event.macValid})`}${event.repeat ? ' repeated' : ''}${
    event.bindMac ? ` with a ${event.bindMac} bindMac` : ''
  } by ${actor}`;

async function checkStep(run: InviteRun, prepared: Prepared, result: Result, index: number): Promise<void> {
  const { step } = prepared;
  const now = seconds(step.now);
  const label = `${run.scenario.id}, step ${index} (${describeEvent(step)})`;
  const invite = await run.store.getInvite(run.inviteId);
  if (step.expect.outcome === 'applied') {
    expect(result.statusCode, label).toBe(step.event.type === 'read' ? 200 : 204);
    if (step.event.type === 'read') expect(JSON.parse(result.body ?? ''), label).toEqual(expectedView(run, step.actor, invite));
    if (prepared.approve !== undefined) run.approved = prepared.approve;
  } else {
    // Every refused invite call matches the generic invite error exactly: status, headers and body.
    expect(result, label).toEqual(await genericInviteError(run.call, run.cast.party(step.actor), now));
    if (prepared.approve !== undefined) expect(await run.store.getGrant(prepared.approve.grantId), `${label}: grant`).toBeUndefined();
  }
  expect(inviteView(invite, now), label).toEqual(step.expect.state);
  if (step.expect.stored !== undefined) checkStored(run, invite, step.expect.stored, label);
}

/**
 * Replays an invite scenario. With `together`, the steps in `concurrent` are
 * sent at once with `Promise.all`: exactly `expectApplied` of them must answer
 * 2xx, every other one the generic invite error, and the state afterwards must
 * be the last listed step's.
 */
async function replayInvite(scenario: InviteScenario, { together }: { together: boolean }): Promise<void> {
  const run = await startInvite(scenario);
  const group = together ? scenario.concurrent : undefined;
  if (group !== undefined) {
    expect(group.steps, 'concurrent steps are consecutive').toEqual(group.steps.map((_, offset) => group.steps[0]! + offset));
  }
  for (let index = 0; index < scenario.steps.length; ) {
    const current = await run.store.getInvite(run.inviteId);
    if (group === undefined || index !== group.steps[0]) {
      const prepared = prepare(run, scenario.steps[index]!, current);
      await checkStep(run, prepared, await run.call(prepared.request), index);
      index += 1;
      continue;
    }
    const steps = group.steps.map((at) => scenario.steps[at]!);
    const label = `${scenario.id}, steps ${group.steps.join(' and ')} sent together`;
    const prepared = steps.map((step) => prepare(run, step, current));
    const results = await Promise.all(prepared.map(({ request }) => run.call(request)));
    const applied = results.filter(({ statusCode = 0 }) => statusCode >= 200 && statusCode < 300);
    expect(applied, label).toHaveLength(group.expectApplied);
    for (const [at, result] of results.entries()) {
      if (applied.includes(result)) continue;
      const step = steps[at]!;
      expect(result, label).toEqual(await genericInviteError(run.call, run.cast.party(step.actor), seconds(step.now)));
    }
    const last = steps[steps.length - 1]!;
    expect(inviteView(await run.store.getInvite(run.inviteId), seconds(last.now)), label).toEqual(last.expect.state);
    index += steps.length;
  }
}

describe('invite.json', () => {
  it('has the constants the service uses', () => {
    expect(invites.constants).toEqual({
      lifetimeSeconds: INVITE_LIFETIME_SECONDS,
      maxFailedBinds: MAX_FAILED_BINDS,
      pickUpSeconds: PICK_UP_SECONDS,
    });
  });

  for (const scenario of forService(invites.scenarios)) {
    replayed.add(scenario.id);
    it(`${scenario.id}: ${scenario.title}`, () => replayInvite(scenario, { together: false }));
    if (scenario.concurrent !== undefined) {
      it(`${scenario.id}: steps ${scenario.concurrent.steps.join(' and ')} sent together`, () => replayInvite(scenario, { together: true }));
    }
  }
});

// MARK: grant-ledger.json, and the delete saga's server seed

/** Ledger ops replayed as service calls. Each call gets the next second on the service's clock. */
interface LedgerRun {
  readonly call: Call;
  readonly store: FaultyStore;
  readonly cast: Cast;
  /** The scenario's accounts. The first one sends an op on a grant nobody added, which the service refuses. */
  readonly accounts: readonly string[];
  /** Each grant alias the replay added, with the owner and Viewer the first `add` gave it. */
  readonly grants: Map<string, { readonly owner: string; readonly viewer: string }>;
  /** A UUID for every grant alias the replay has named, added or not. */
  readonly ids: Map<string, string>;
  /** Every invite the replay created, for the delete saga's purge check. */
  readonly invites: { readonly id: string; readonly ownerId: string; readonly recipientId?: string }[];
  /** The last copy's `seq`. The first copy, sent with approve, has `seq` 1. */
  seq: number;
  clock: number;
}

const LEDGER_START = seconds('2026-11-13T12:00:00Z');

async function startLedger(accounts: readonly string[]): Promise<LedgerRun> {
  const { store, call } = await newFaultyService();
  return { call, store, cast: new Cast(), accounts, grants: new Map(), ids: new Map(), invites: [], seq: 1, clock: LEDGER_START };
}

const tick = (run: LedgerRun): number => (run.clock += 1);

function grantIdOf(run: LedgerRun, alias: string): string {
  let id = run.ids.get(alias);
  if (id === undefined) {
    id = randomUUID();
    run.ids.set(alias, id);
  }
  return id;
}

const ownerOf = (run: LedgerRun, alias: string): Party => run.cast.party(run.grants.get(alias)?.owner ?? run.accounts[0]!);

/** The stand-in for a sealed snapshot holding these categories: the list's JSON. The service never reads inside a blob. */
const categoryBlob = (categories: readonly string[]): string => b64(new Uint8Array(Buffer.from(JSON.stringify(categories), 'utf8')));

/**
 * `add`: an invite from the owner, redeemed by the Viewer, approved by the
 * owner with the grant's id. The first copy, sent with approve, stands for the
 * empty category list a new grant starts with.
 */
async function add(run: LedgerRun, alias: string, ownerAlias: string, viewerAlias: string): Promise<Result[]> {
  const owner = run.cast.party(ownerAlias);
  const viewer = run.cast.party(viewerAlias);
  if (!run.grants.has(alias)) run.grants.set(alias, { owner: ownerAlias, viewer: viewerAlias });
  const { inviteId, redeemKey, redeemHash } = inviteSecrets();
  run.invites.push({ id: inviteId, ownerId: owner.accountId, recipientId: viewer.accountId });
  const now = tick(run);
  const redeem = redeemBody(redeemKey, viewer);
  const approve = { ...approveBody(redeem.bindMac, grantIdOf(run, alias)).body, blob: categoryBlob([]) };
  return [
    await run.call(signed(owner, { path: '/invites', body: { inviteId, redeemHash: b64(redeemHash) }, now })),
    await run.call(signed(viewer, { path: `/invites/${inviteId}/redeem`, body: redeem.body, now })),
    await run.call(signed(owner, { path: `/invites/${inviteId}/approve`, body: approve, now })),
  ];
}

/** `setCategories`: the owner uploads a copy holding the list, with the next `seq`. */
async function setCategories(run: LedgerRun, alias: string, categories: readonly string[]): Promise<Result[]> {
  run.seq += 1;
  const body = { blob: categoryBlob(categories), seq: run.seq };
  return [await run.call(signed(ownerOf(run, alias), { method: 'PUT', path: `/grants/${grantIdOf(run, alias)}/snapshot`, body, now: tick(run) }))];
}

/** `remove`: `DELETE /grants/{id}` as the owner. */
async function remove(run: LedgerRun, alias: string): Promise<Result[]> {
  return [await run.call(signed(ownerOf(run, alias), { method: 'DELETE', path: `/grants/${grantIdOf(run, alias)}`, now: tick(run) }))];
}

/** `stopAll`: `DELETE /grants`. */
async function stopAll(run: LedgerRun, alias: string): Promise<Result[]> {
  return [await run.call(signed(run.cast.party(alias), { method: 'DELETE', path: '/grants', now: tick(run) }))];
}

/**
 * `deleteAccount`: `DELETE /account` with the purge's first delete failing, so
 * the account stays `deleting` with its grants, as the ledger models it. The
 * call answers `500`.
 */
async function deleteAccountMidway(run: LedgerRun, alias: string): Promise<Result[]> {
  run.store.failDeletesAfter = 0;
  const result = await run.call(signed(run.cast.party(alias), { method: 'DELETE', path: '/account', now: tick(run) })).finally(() => run.store.reset());
  return [result];
}

function applyLedgerOp(run: LedgerRun, event: LedgerEvent): Promise<Result[]> {
  switch (event.type) {
    case 'add':
      return add(run, event.grant, event.owner, event.viewer);
    case 'setCategories':
      return setCategories(run, event.grant, event.categories);
    case 'remove':
      return remove(run, event.grant);
    case 'stopAll':
      return stopAll(run, event.owner);
    case 'deleteAccount':
      return deleteAccountMidway(run, event.account);
  }
}

/**
 * Reaches a ledger state through the API, in an order that can make it:
 * register the accounts; add each grant, oldest generation first, once its
 * owner's stop-all count has reached it, and upload its categories while it is
 * live; then the removals, the rest of the stop-alls, and the deletions.
 */
async function seedLedger(run: LedgerRun, accounts: Readonly<Record<string, LedgerAccount>>, grants: Readonly<Record<string, SeedGrant>>): Promise<void> {
  const expectOk = (results: Result[], what: string) => {
    for (const result of results) expect(result.statusCode, `seeding: ${what}`).toBe(204);
  };
  for (const alias of Object.keys(accounts)) await register(run.call, run.cast.party(alias), tick(run));
  const generations = new Map(Object.keys(accounts).map((alias) => [alias, 0]));
  const stopAllUntil = async (alias: string, generation: number) => {
    while ((generations.get(alias) ?? 0) < generation) {
      expectOk(await stopAll(run, alias), `stop all sharing by ${alias}`);
      generations.set(alias, (generations.get(alias) ?? 0) + 1);
    }
  };
  for (const [alias, grant] of Object.entries(grants).sort(([, a], [, b]) => a.generation - b.generation)) {
    await stopAllUntil(grant.owner, grant.generation);
    expectOk(await add(run, alias, grant.owner, grant.viewer), `add ${alias}`);
    if (grant.categories !== undefined && grant.categories.length > 0) expectOk(await setCategories(run, alias, grant.categories), `categories of ${alias}`);
  }
  for (const [alias, grant] of Object.entries(grants)) if (grant.revoked) expectOk(await remove(run, alias), `remove ${alias}`);
  for (const [alias, account] of Object.entries(accounts)) await stopAllUntil(alias, account.generation);
  for (const [alias, account] of Object.entries(accounts)) {
    if (account.status === 'deleting') expect((await deleteAccountMidway(run, alias))[0]?.statusCode, `seeding: delete ${alias}`).toBe(500);
  }
}

/** Each account's `status` and `generation`, and each grant's owner, Viewer, `revoked` and `generation`, read from the store. */
async function checkLedgerState(
  run: LedgerRun,
  expected: { readonly accounts: Readonly<Record<string, LedgerAccount>>; readonly grants: Readonly<Record<string, SeedGrant>> },
  label: string,
): Promise<void> {
  for (const [alias, account] of Object.entries(expected.accounts)) {
    const stored = await run.store.getAccount(run.cast.party(alias).accountId);
    expect(stored && { status: stored.status, generation: stored.generation }, `${label}: account ${alias}`).toEqual(account);
  }
  for (const [alias, grant] of Object.entries(expected.grants)) {
    const stored = await run.store.getGrant(grantIdOf(run, alias));
    expect(
      stored && { owner: run.cast.aliasOf(stored.ownerId), viewer: run.cast.aliasOf(stored.viewerId), revoked: stored.revoked, generation: stored.generation },
      `${label}: grant ${alias}`,
    ).toEqual({ owner: grant.owner, viewer: grant.viewer, revoked: grant.revoked, generation: grant.generation });
  }
  // A grant the ledger doesn't hold, for example one whose add it ignored, doesn't exist on the service either.
  for (const [alias, grantId] of [...run.ids]) {
    if (!(alias in expected.grants)) expect(await run.store.getGrant(grantId), `${label}: grant ${alias}`).toBeUndefined();
  }
}

/**
 * `GET /grants/{id}/snapshot` as the Viewer. Readable: `200` with a blob,
 * holding the expected categories (as a set) when the read lists them. Not
 * readable: the empty result, `204` with no body and no ETag.
 */
async function checkRead(run: LedgerRun, read: FixtureRead, label: string): Promise<void> {
  const what = `${label}: ${read.viewer} reads ${read.grant}`;
  const result = await run.call(signed(run.cast.party(read.viewer), { method: 'GET', path: `/grants/${grantIdOf(run, read.grant)}/snapshot`, now: tick(run) }));
  if (!read.canRead) {
    expect({ statusCode: result.statusCode, body: result.body }, what).toEqual({ statusCode: 204, body: '' });
    expect(result.headers, what).not.toHaveProperty('etag');
    return;
  }
  expect(result.statusCode, what).toBe(200);
  const { blob } = JSON.parse(result.body ?? '') as { blob: unknown };
  expect(typeof blob, what).toBe('string');
  if (read.categories !== undefined) {
    const categories = JSON.parse(Buffer.from(String(blob), 'base64url').toString('utf8')) as string[];
    expect([...categories].sort(), what).toEqual([...read.categories].sort());
  }
}

/**
 * Whether the grant is live in the ledger state: it exists, isn't revoked, and
 * its owner is `active` at the grant's generation. `expect.writes` is only
 * asserted on live grants.
 */
function liveIn(state: LedgerState, alias: string): boolean {
  const grant = state.grants[alias];
  const owner = grant === undefined ? undefined : state.accounts[grant.owner];
  return grant !== undefined && !grant.revoked && owner?.status === 'active' && owner.generation === grant.generation;
}

/**
 * `expect.writes`: `PUT /grants/{id}/snapshot` as the write's account, with the
 * grant's current category list and a `seq` above every one sent so far.
 *
 * - `allowed: true`: `204`, the grant stores that `seq`, and its Viewer's read
 *   still decodes to the same categories.
 * - `allowed: false`: `403 notOwner`, and the stored `seq` and copy don't
 *   change.
 *
 * Writes are only asserted on live grants, so `grantGone` never comes up.
 */
async function checkWrite(run: LedgerRun, write: LedgerWrite, state: LedgerState, label: string): Promise<void> {
  const what = `${label}: ${write.account} writes ${write.grant}`;
  const grant = state.grants[write.grant];
  if (grant?.categories === undefined || !liveIn(state, write.grant)) throw new Error(`${what}: writes are replayed on live ledger grants only`);
  const grantId = grantIdOf(run, write.grant);
  const stored = async () => ({ seq: (await run.store.getGrant(grantId))?.seq, copy: await run.store.getCopy(grantId) });
  const before = await stored();
  const seq = run.seq + 1;
  const body = { blob: categoryBlob(grant.categories), seq };
  const result = await run.call(signed(run.cast.party(write.account), { method: 'PUT', path: `/grants/${grantId}/snapshot`, body, now: tick(run) }));

  if (!write.allowed) {
    expect({ statusCode: result.statusCode, body: result.body }, what).toEqual({ statusCode: 403, body: '{"error":"notOwner"}' });
    expect(await stored(), `${what}: the stored seq and copy`).toEqual(before);
    return;
  }
  expect({ statusCode: result.statusCode, body: result.body }, what).toEqual({ statusCode: 204, body: '' });
  run.seq = seq;
  expect((await stored()).seq, `${what}: the stored seq`).toBe(seq);
  await checkRead(run, { viewer: grant.viewer, grant: write.grant, canRead: true, categories: grant.categories }, `${what}, then`);
}

async function replayLedger(scenario: LedgerScenario): Promise<void> {
  const run = await startLedger(Object.keys(scenario.initial.accounts));
  await seedLedger(run, scenario.initial.accounts, scenario.initial.grants);
  await checkLedgerState(run, scenario.initial, `${scenario.id}, initial state`);
  for (const [index, step] of scenario.steps.entries()) {
    const label = `${scenario.id}, step ${index} (${step.event.type})`;
    // The op's own calls aren't compared, only what follows: an op the ledger
    // ignores is still a series of calls, and some of them succeed. Then each
    // listed write, then the reads, which see the state the writes left.
    await applyLedgerOp(run, step.event);
    await checkLedgerState(run, step.expect.state, label);
    for (const write of step.expect.writes ?? []) await checkWrite(run, write, step.expect.state, label);
    for (const read of step.expect.reads ?? []) await checkRead(run, read, label);
  }
}

describe('grant-ledger.json', () => {
  for (const scenario of forService(ledger.scenarios)) {
    replayed.add(scenario.id);
    it(`${scenario.id}: ${scenario.title}`, () => replayLedger(scenario));
  }
});

// MARK: delete-saga.json

const FAULTS: Readonly<Record<Fault, (store: FaultyStore) => void>> = {
  none: () => {},
  // The status flip fails, so nothing changes.
  failBeforeAnyWrite: (store) => {
    store.failBeforeAnyWrite = true;
  },
  // The status flip and the copies' delete succeed, then the delete of the grants and invites fails.
  failMidPurge: (store) => {
    store.failDeletesAfter = 1;
  },
  // The purge completes, and the replay throws the answer away.
  dropResponse: () => {},
};

/**
 * Reaches the seed's invites through the API: create, then `failedBinds`
 * binds by someone the scenario never names, each rejected, then a redeem by
 * the recipient for a bound invite, or a decline for a dead one.
 */
async function seedInvites(run: LedgerRun, seed: Readonly<Record<string, SeedInvite>>): Promise<void> {
  for (const [alias, invite] of Object.entries(seed)) {
    const ok = (result: Result, what: string) => expect(result.statusCode, `seeding ${alias}: ${what}`).toBe(204);
    const owner = run.cast.party(invite.owner);
    const now = tick(run);
    const { inviteId, redeemKey, redeemHash } = inviteSecrets();
    ok(await run.call(signed(owner, { path: '/invites', body: { inviteId, redeemHash: b64(redeemHash) }, now })), 'create');
    const failedBinds = 'failedBinds' in invite.state ? invite.state.failedBinds : 0;
    for (let bind = 0; bind < failedBinds; bind += 1) {
      const stranger = newParty();
      const redeem = redeemBody(redeemKey, stranger).body;
      ok(await run.call(signed(stranger, { path: `/invites/${inviteId}/redeem`, body: redeem, now })), 'earlier bind');
      ok(await run.call(signed(owner, { path: `/invites/${inviteId}/reject`, body: { bindMac: redeem.bindMac }, now })), 'earlier reject');
    }
    let recipient: Party | undefined;
    if (invite.state.kind === 'bound') {
      recipient = invite.recipient === undefined ? newParty() : run.cast.party(invite.recipient);
      ok(await run.call(signed(recipient, { path: `/invites/${inviteId}/redeem`, body: redeemBody(redeemKey, recipient).body, now })), 'redeem');
    } else if (invite.state.kind === 'dead') {
      ok(await run.call(signed(owner, { method: 'DELETE', path: `/invites/${inviteId}`, now })), 'decline');
    } else if (invite.state.kind !== 'pending') {
      throw new Error(`seeding ${alias}: an ${invite.state.kind} invite comes with its grant`);
    }
    run.invites.push({ id: inviteId, ownerId: owner.accountId, recipientId: recipient?.accountId });
    expect(inviteView(await run.store.getInvite(inviteId), now), `seeding ${alias}`).toEqual(invite.state);
  }
}

/**
 * What is left of everything the purge must delete: the grants the account
 * owns or that were made to it, with their copies, and the invites it owns or
 * redeemed.
 */
async function leftOf(run: LedgerRun, accountId: string): Promise<string[]> {
  const left: string[] = [];
  for (const [alias, grant] of run.grants) {
    if (![grant.owner, grant.viewer].some((party) => run.cast.party(party).accountId === accountId)) continue;
    const grantId = grantIdOf(run, alias);
    if ((await run.store.getGrant(grantId)) !== undefined) left.push(`grant ${alias}`);
    if ((await run.store.getCopy(grantId)) !== undefined) left.push(`copy of ${alias}`);
  }
  for (const invite of run.invites) {
    if (invite.ownerId !== accountId && invite.recipientId !== accountId) continue;
    if ((await run.store.getInvite(invite.id)) !== undefined) left.push(`invite ${invite.id}`);
  }
  return left;
}

async function replaySaga(scenario: SagaScenario): Promise<void> {
  const seed = scenario.initial.server;
  const context = scenario.context;
  if (seed === undefined || context === undefined) throw new Error(`${scenario.id}: a service scenario needs context.account and initial.server`);
  const run = await startLedger(Object.keys(seed.accounts));
  await seedLedger(run, seed.accounts, seed.grants);
  await seedInvites(run, seed.invites);
  await checkLedgerState(run, seed, `${scenario.id}, initial state`);
  const account = run.cast.party(context.account);

  for (const [index, step] of scenario.steps.entries()) {
    const { server } = step;
    if (server === undefined) continue;
    const label = `${scenario.id}, step ${index} (${step.event.type})`;
    if (server.request === 'DELETE /account') {
      FAULTS[server.fault ?? 'none'](run.store);
      const result = await run.call(signed(account, { method: 'DELETE', path: '/account', now: tick(run) })).finally(() => run.store.reset());
      if (server.expect.response === 'ok') {
        expect({ statusCode: result.statusCode, body: result.body }, label).toEqual({ statusCode: 204, body: '' });
      } else if (server.expect.response === 'error') {
        expect({ statusCode: result.statusCode, body: result.body }, label).toEqual({ statusCode: 500, body: '{"error":"internal"}' });
      }
      // `noResponse`: the phone never gets the answer, so the replay doesn't look at it.
    }
    if (server.expect.accountStatus !== undefined) {
      expect((await run.store.getAccount(account.accountId))?.status, `${label}: account status`).toBe(server.expect.accountStatus);
    }
    const left = await leftOf(run, account.accountId);
    if (server.expect.purgeComplete) {
      expect(left, `${label}: left after the purge`).toEqual([]);
      expect(await run.store.getAccount(account.accountId), `${label}: account`).toBeUndefined();
    } else {
      expect(left.length, `${label}: the purge is incomplete`).toBeGreaterThan(0);
    }
    for (const read of server.expect.reads) await checkRead(run, read, label);
  }
}

describe('delete-saga.json, the server side of each step', () => {
  for (const scenario of forService(saga.scenarios)) {
    replayed.add(scenario.id);
    it(`${scenario.id}: ${scenario.title}`, () => replaySaga(scenario));
  }
});

// MARK: The guard

describe('the fixture replay', () => {
  it('replays every service scenario in every fixture file, with only events, faults, states and checks it supports', () => {
    expect(fixtureFilesOnDisk()).toEqual([...FIXTURE_FILES].sort());
    const serviceScenarios = FIXTURE_FILES.flatMap((file) => forService(readFixture<{ scenarios: SagaScenario[] }>(file).scenarios).map(({ id }) => id));
    expect([...replayed].sort()).toEqual(serviceScenarios.sort());

    const ledgerOps = new Set(['add', 'setCategories', 'remove', 'stopAll', 'deleteAccount']);
    const unsupported: string[] = [];
    for (const { id, initial, steps } of forService(invites.scenarios)) {
      if (initial.kind !== 'pending' && initial.kind !== 'absent') unsupported.push(`${id}: initial ${initial.kind}`);
      for (const { event } of steps) if (!INVITE_EVENTS.has(event.type)) unsupported.push(`${id}: event ${event.type}`);
    }
    const ledgerChecks = new Set(['state', 'reads', 'writes']);
    for (const { id, steps } of forService(ledger.scenarios)) {
      for (const [index, { event, expect: expected }] of steps.entries()) {
        if (!ledgerOps.has(event.type)) unsupported.push(`${id}: op ${event.type}`);
        // Every check a step lists is one the replay runs.
        for (const check of Object.keys(expected)) if (!ledgerChecks.has(check)) unsupported.push(`${id}, step ${index}: expect.${check}`);
        for (const write of expected.writes ?? []) {
          const grant = expected.state.grants[write.grant];
          if (grant?.categories === undefined || !liveIn(expected.state, write.grant)) {
            unsupported.push(`${id}, step ${index}: write by ${write.account} on ${write.grant}, which isn't a live grant of the state`);
          }
        }
      }
    }
    for (const { id, context, initial, steps } of forService(saga.scenarios)) {
      if (context === undefined || initial.server === undefined) unsupported.push(`${id}: no context or server seed`);
      for (const invite of Object.values(initial.server?.invites ?? {})) {
        if (!['pending', 'bound', 'dead'].includes(invite.state.kind)) unsupported.push(`${id}: seed invite ${invite.state.kind}`);
      }
      for (const { server } of steps) {
        if (server === undefined || server.request === null) continue;
        if (server.request !== 'DELETE /account') unsupported.push(`${id}: request ${String(server.request)}`);
        if (!((server.fault ?? 'none') in FAULTS)) unsupported.push(`${id}: fault ${server.fault}`);
      }
    }
    expect(unsupported).toEqual([]);
  });
});

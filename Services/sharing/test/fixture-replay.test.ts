import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';
import type { InviteItem } from '../src/store';
import {
  approveBody,
  b64,
  genericInviteError,
  inviteSecrets,
  newParty,
  newService,
  redeemBody,
  seconds,
  signed,
  type Call,
  type Party,
} from './support/harness';

/**
 * Replays the shared invite fixtures against the handler and DynamoDB Local
 * (fixtures/transitions/README.md, "Replaying against the Sharing Service").
 * The same file drives the CycleCore reducer tests, so both sides agree on
 * every listed transition.
 *
 * Only `invite-happy-path` runs so far. The other service scenarios are listed
 * as todo: replaying them all, with the fixture updates task 7.2 makes, is
 * build plan step 15.
 */

const IMPLEMENTED = new Set(['invite-happy-path']);

type FixtureState = { kind: 'pending' | 'bound'; failedBinds: number } | { kind: 'active' | 'dead' | 'absent' };
type FixtureEvent = { type: 'redeem' } | { type: 'ownerApprove'; macValid: boolean } | { type: string };

interface Scenario {
  id: string;
  title: string;
  appliesTo: string[];
  context: { owner: string; createdAt: string; expiresAt: string };
  initial: FixtureState;
  steps: { now: string; actor: string; event: FixtureEvent; expect: { state: FixtureState; outcome: 'applied' | 'refused' } }[];
}

const fixture = JSON.parse(
  readFileSync(fileURLToPath(new URL('../../../fixtures/transitions/invite.json', import.meta.url)), 'utf8'),
) as { constants: { lifetimeSeconds: number }; scenarios: Scenario[] };

const serviceScenarios = fixture.scenarios.filter((scenario) => scenario.appliesTo.includes('service'));

describe('invite fixtures', () => {
  it('has the service scenarios this suite expects', () => {
    expect(serviceScenarios.map((scenario) => scenario.id)).toContain('invite-happy-path');
  });

  for (const scenario of serviceScenarios) {
    if (IMPLEMENTED.has(scenario.id)) {
      it(`${scenario.id}: ${scenario.title}`, () => replay(scenario));
    } else {
      it.todo(`${scenario.id}: ${scenario.title}`);
    }
  }
});

async function replay(scenario: Scenario): Promise<void> {
  const { store, call } = await newService();
  const parties = new Map<string, Party>();
  const party = (alias: string): Party => {
    let found = parties.get(alias);
    if (found === undefined) {
      found = newParty();
      parties.set(alias, found);
    }
    return found;
  };

  // Reach the initial state through the API: register the accounts, then create the invite.
  const createdAt = seconds(scenario.context.createdAt);
  const aliases = new Set([scenario.context.owner, ...scenario.steps.map((step) => step.actor)]);
  for (const alias of aliases) {
    const result = await call(signed(party(alias), { path: '/accounts', body: { agreementPub: b64(party(alias).agreementPub) }, now: createdAt }));
    expect(result.statusCode).toBe(204);
  }
  expect(scenario.initial).toEqual({ kind: 'pending', failedBinds: 0 });
  const owner = party(scenario.context.owner);
  const { inviteId, redeemKey, redeemHash } = inviteSecrets();
  const created = await call(signed(owner, { path: '/invites', body: { inviteId, redeemHash: b64(redeemHash) }, now: createdAt }));
  expect(created.statusCode).toBe(204);
  // The service sets the expiry from its own clock, and it matches the fixture's.
  expect((await store.getInvite(inviteId))?.expiresAt).toBe(seconds(scenario.context.expiresAt));
  expect(seconds(scenario.context.expiresAt) - createdAt).toBe(fixture.constants.lifetimeSeconds);

  for (const [index, step] of scenario.steps.entries()) {
    const now = seconds(step.now);
    const actor = party(step.actor);
    const result = await send(call, step.event, { inviteId, redeemKey, actor, now, current: await store.getInvite(inviteId) });

    const label = `${scenario.id}, step ${index + 1} (${step.event.type})`;
    if (step.expect.outcome === 'applied') {
      expect(result.statusCode, label).toBe(204);
    } else {
      // Every refused invite call matches the generic invite error exactly.
      expect(result, label).toEqual(await genericInviteError(call, actor, now));
    }
    expect(fixtureState(await store.getInvite(inviteId)), label).toEqual(step.expect.state);
  }
}

interface SendContext {
  inviteId: string;
  redeemKey: Uint8Array;
  actor: Party;
  now: number;
  current: InviteItem | undefined;
}

async function send(call: Call, event: FixtureEvent, { inviteId, redeemKey, actor, now, current }: SendContext) {
  switch (event.type) {
    case 'redeem':
      return call(signed(actor, { path: `/invites/${inviteId}/redeem`, body: redeemBody(redeemKey, actor).body, now }));
    case 'ownerApprove':
      if ('macValid' in event && event.macValid) {
        // The owner's phone approves the bind it checked, read here from the stored invite.
        const bindMac = current?.bindMac ?? new Uint8Array(32);
        return call(signed(actor, { path: `/invites/${inviteId}/approve`, body: approveBody(bindMac).body, now }));
      }
      throw new Error('ownerApprove with an invalid MAC maps to reject, which is not built yet');
    default:
      throw new Error(`${event.type} is not built yet`);
  }
}

/** The stored invite in the fixture's terms. A missing item counts as dead. */
function fixtureState(invite: InviteItem | undefined): FixtureState {
  if (invite === undefined || invite.state === 'dead') return { kind: 'dead' };
  if (invite.state === 'active') return { kind: 'active' };
  return { kind: invite.state, failedBinds: invite.failedBinds };
}

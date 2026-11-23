import Ajv2020 from 'ajv/dist/2020';
import { describe, expect, it } from 'vitest';
import { FIXTURE_FILES, SCHEMA_FILE, readFixture, type FixtureFile } from './support/fixtures';

// The three transition fixtures against transition-fixture.schema.json, with
// Ajv's draft 2020-12 build (fixtures/transitions/README.md, "Changing the fixtures").

// Strict mode refuses unknown keywords, so a misspelt keyword can't silently
// match everything. Two of its checks are off: the schema refines objects in
// `allOf` and `if`/`then` subschemas without restating `type` (strictTypes),
// and says "no such field" with `not: {required: [...]}` (strictRequired).
const ajv = new Ajv2020({ allErrors: true, strict: true, strictTypes: false, strictRequired: false });
const validate = ajv.compile(readFixture<object>(SCHEMA_FILE));

type Json = Record<string, any>;

/** A copy of a fixture file with one change the schema must refuse. */
function broken(file: FixtureFile, change: (doc: Json) => void): Json {
  const doc = readFixture<Json>(file);
  change(doc);
  return doc;
}

const scenario = (doc: Json, id: string): Json => {
  const found = (doc.scenarios as Json[]).find((candidate) => candidate.id === id);
  if (found === undefined) throw new Error(`no scenario ${id}`);
  return found;
};

describe('transition fixtures', () => {
  for (const file of FIXTURE_FILES) {
    it(`${file} matches ${SCHEMA_FILE}`, () => {
      const valid = validate(readFixture(file));
      expect(validate.errors ?? []).toEqual([]);
      expect(valid).toBe(true);
    });
  }

  // Each copy differs from a valid file in one place, so a schema that accepts everything fails here.
  const refused: [string, Json][] = [
    ['an upper-case stored state', broken('invite.json', (doc) => (scenario(doc, 'invite-happy-path').initial = { kind: 'PENDING', failedBinds: 0 }))],
    [
      'a service-only event in a scenario the client replays',
      broken('invite.json', (doc) => (scenario(doc, 'invite-happy-path').steps[0].event = { type: 'redeem', repeat: true })),
    ],
    ['a stored check in a scenario the client replays', broken('invite.json', (doc) => (scenario(doc, 'invite-happy-path').steps[0].expect.stored = { recipient: 'B' }))],
    ['an empty stored check', broken('invite.json', (doc) => (scenario(doc, 'invite-service-ttl').steps[0].expect.stored = {}))],
    ['a mismatched bindMac on a redeem', broken('invite.json', (doc) => (scenario(doc, 'invite-service-ttl').steps[1].event = { type: 'redeem', bindMac: 'mismatched' }))],
    ['push tokens in a server seed', broken('delete-saga.json', (doc) => (scenario(doc, 'delete-online-happy-path').initial.server.pushTokens = ['A']))],
    ['an unknown fault', broken('delete-saga.json', (doc) => (scenario(doc, 'delete-online-happy-path').steps[2].server.fault = 'failSometimes'))],
    ['a ledger read without its categories', broken('grant-ledger.json', (doc) => delete scenario(doc, 'grant-categories-and-remove').steps[0].expect.reads[0].categories)],
  ];

  for (const [change, doc] of refused) {
    it(`refuses ${change}`, () => {
      expect(validate(doc)).toBe(false);
    });
  }
});

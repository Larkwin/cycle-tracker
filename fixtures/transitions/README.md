# Shared transition fixtures

These JSON files are the single source of truth for three state machines in the design: the invite, the grant ledger and the delete-everything saga. Two test suites replay them:

- the `CycleCore` reducer tests in Swift (tasks 4.7, 4.10 and 4.16, and their property tests), and
- the Sharing Service tests (task 7.2), in `Services/sharing/test/fixture-replay.test.ts`. The service is TypeScript on AWS Lambda with DynamoDB, as design.md "Architecture" and [`docs/sharing-service/sharing-service-aws-build-plan.md`](../../docs/sharing-service/sharing-service-aws-build-plan.md) record.

If both suites pass on the same files, the client reducers and the service agree on every listed transition.

Of the Swift reducers, only `DeleteSaga` runs in the app (`DeleteExecutor` in CycleStore drives it). `InviteState` and `step`, `GrantLedger` and `Authorizer.canWriteSnapshot` have no callers in the app. They are executable specifications: editing them changes no app behaviour. The service enforces the invite and grant rules with the conditional writes in `Services/sharing/src/store.ts`. See [`Packages/CycleCore/README.md`](../../Packages/CycleCore/README.md), "Runtime code and specifications".

## Files

| File | What it covers | Design section |
|---|---|---|
| `invite.json` | `InviteState`, `step(state, event, now, expiresAt)`. Full table plus scenarios, and service-only scenarios for the service's repeated writes, `bindMac` matching, reads and stored fields. | Invite flow; Property 24; Sharing Service API |
| `grant-ledger.json` | `GrantLedger.apply`, `canRead`, `Authorizer.canWriteSnapshot`. Scenarios only, because the state is not finite. | Revocation and offline Viewers; Properties 26 and 29 |
| `delete-saga.json` | `DeleteSaga.apply`, `phase`, `dataVisible`, plus the service side of `DELETE /account`. Full table plus scenarios. | Delete everything; Property 33 |
| `transition-fixture.schema.json` | JSON Schema (draft 2020-12) for all three files. | |
| `check_fixtures.py` | Lint for the fixtures: parses, validates against the schema when `jsonschema` is installed, checks the tables are complete and keep the design invariants, replays every client scenario through the tables and every service invite scenario through a small model of the service's invite writes. | |

Run the lint after any change:

```sh
python3 fixtures/transitions/check_fixtures.py
```

## Format

### Top level

| Field | Meaning |
|---|---|
| `formatVersion` | `1`. Bump it on any change that breaks existing readers. |
| `machine` | `invite`, `grantLedger` or `deleteSaga`. |
| `description`, `designRefs`, `requirements` | Where the rules come from. |
| `constants` | Machine constants, such as the invite lifetime (604,800 s), the bind limit (3) and, for the service, how long an active invite can still be read after approval (2,592,000 s, 30 days). |
| `rules` | The transition rules in plain sentences. The table and scenarios must agree with them. |
| `table` | Invite and delete saga only. One row per (state, event) pair, and per time class for invites. |
| `stateOutputs` | Delete saga only. The outputs (`dataVisible` and the key flags) for each state. |
| `scenarios` | Ordered sequences to replay. |

### Scenarios

| Field | Meaning |
|---|---|
| `id` | Unique across all files. Use it as the test name. |
| `title`, `tags`, `requirements` | Description. Tags are `happyPath`, `edgeCase`, `boundary` and `race`. |
| `appliesTo` | `client`, `service` or both. A suite skips scenarios not meant for it. |
| `context` | Fixed inputs for the whole scenario, such as the invite's `expiresAt` or the deleting account. |
| `initial` | The state before the first step. |
| `steps` | Ordered. Each step has an `event` and an `expect`. Invite steps also carry `now` and `actor`. |

After each step, compare the machine's state with `expect.state`, then the extra outputs the step lists. Then continue from that state.

A scenario shared by both suites stays as the client sees it. When the service models something the client doesn't, such as the `bindMac` match, repeated writes or the stored fields, that goes in a new scenario with `appliesTo: ["service"]`. The schema refuses service-only events and `expect.stored` in a scenario the client replays.

### Conventions

- Times are UTC ISO 8601 with whole seconds and a `Z` suffix, for example `2026-11-20T12:00:00Z`. Swift reads them with `JSONDecoder.DateDecodingStrategy.iso8601`.
- States carry a `kind` (invite) or `phase` (saga) discriminator. Events carry a `type` discriminator. Enum values are lower camel case.
- Accounts are single capital letters (`A`, `B`). Grants are `g1`, `g2`. Invites are `i1`. These are aliases; the service harness maps them to real ids.
- Share categories use these names, listed in this order wherever a list appears: `cycleAndPrediction`, `bleedDays`, `moodAndEnergy`, `painAndSymptoms`, `sexualActivityAndSexDrive`, `medicationAndHormones`, `notes`. Compare them as sets.

## Machine details

### Invite (`invite.json`)

- State: `{"kind": "pending", "failedBinds": 0..2}`, `{"kind": "bound", "failedBinds": 0..2}`, `{"kind": "active"}` or `{"kind": "dead"}`. `failedBinds` never reaches 3, because the third rejected bind makes the invite `dead`.
- Events: `redeem`, `ownerReject`, `ownerApprove` with `macValid`, and `ownerRevokeInvite`.
- Expiry: the invite is usable while `now < expiresAt`. At exactly `expiresAt` it is expired.
- `expect.outcome` is `applied` when the event was valid in that state, and `refused` otherwise. An event on `pending` or `bound` at or after expiry moves the invite to `dead` and is `refused`.
- Table: 80 rows, which are 8 states × 5 events × 2 time classes. To replay a row, call `step(row.from, row.event, now: table.probeTimes[row.time], expiresAt: table.expiresAt)`. The probe times are one second before expiry and the expiry instant itself.
- `actor` says who sends the event. The owner sends the owner events. A different account sends `redeem`. Client reducers ignore it.
- `concurrent` (service only): the listed steps, which are consecutive, may also be sent at the same time. Exactly `expectApplied` of them must succeed, and the final state must match the last listed step's.
- `{"kind": "absent"}` appears only in service-only scenarios. It means no invite with that id exists.

Service-only events and fields, used only in scenarios with `appliesTo: ["service"]` (the `rules` in `invite.json` give each one exactly):

| Event or field | Meaning |
|---|---|
| `redeem` with `"repeat": true` | The actor's last redeem again, byte for byte. Every other redeem carries a new `bindMac`. |
| `ownerReject` with `"repeat": true` | The owner's last reject again, byte for byte, for example after a lost response. |
| `ownerReject` with `"bindMac": "mismatched"` | A reject carrying a `bindMac` the invite doesn't hold. |
| `ownerApprove` (`macValid: true`) with `"repeat": true` | The last approve again, byte for byte. |
| `ownerApprove` (`macValid: true`) with `"bindMac": "mismatched"` | An approve carrying a `bindMac` the invite doesn't hold. |
| `{"type": "ownerCreate", "repeat": true}` | The owner's `POST /invites` again with the same `redeemHash`. |
| `{"type": "read"}` | `GET /invites/{id}` by the actor. |
| `expect.stored.recipient` | The account whose last redeem the stored invite holds, as `recipientId`, `recipientPub`, `bindMac`, `sealedName` and `GSI2PK = VIEWER#<recipientId>`. `null` means the invite holds none of the five. |
| `expect.stored.ttl` | The stored invite's `ttl`. Create sets it to `expiresAt`; approve sets it to the approval time plus `constants.pickUpSeconds`. |

On the service, `expect.state` is the stored invite as of the step's `now`. The service never writes an expiry, so a `pending` or `bound` invite at or after `expiresAt`, and an `active` invite at or after its `ttl`, count as `dead`: every call refuses them, and DynamoDB TTL removes the item later.

### Grant ledger (`grant-ledger.json`)

- State: `accounts` maps an account to `{status: active | deleting, generation}`. `grants` maps a grant to `{owner, viewer, revoked, generation, categories}`.
- Events: `add {grant, owner, viewer}`, `setCategories {grant, categories}`, `remove {grant}`, `stopAll {owner}` and `deleteAccount {account}`. A new grant starts with no categories (Req 8.6).
- `expect.reads`: `{viewer, grant, canRead, categories}`. `categories` is the grant's list when `canRead` is true, and empty when it is false.
- `expect.writes`: `{account, grant, allowed}`, whether that account may upload the grant's copy. On the phone it checks `Authorizer.canWriteSnapshot`; on the service, the rule that only the grant's owner may upload, and anyone else gets `403 notOwner`. Writes are only asserted on live grants.
- Categories are client-side state. The service never sees them (see "Replaying against the Sharing Service").

### Delete saga (`delete-saga.json`)

- State: `{phase: intact | localErased | awaitingServer | erased, hasAccount}`. `hasAccount` is fixed when the saga starts. `awaitingServer` occurs only with an account.
- Events: `confirm`, `localCleanupFailed`, `localCleanupDone`, `serverFailed` (offline or any server error), `serverConfirmed` and `relaunch` (the app was killed and started again).
- `expect.outputs`: `dataVisible`, `dbKeyExists`, `identityKeyExists` and `intentExists`. These are functions of the state, listed once in `stateOutputs`. The reducer can expose them as computed properties.
- Table: 42 rows, which are the 7 possible states × 6 events.
- `initial.server` (service only) seeds the service: `accounts`, `grants` (each with the active invite it was approved from), and `invites` that aren't behind a grant, each `pending`, `bound` or `dead`. A bound invite may name its `recipient`; without one, the recipient is an account the scenario names nowhere else.
- `server` on a step (service only) says what the service must do to produce the client event:
  - `request: null` means nothing reaches the service, for example because the phone is offline. The harness only checks `expect`.
  - `request: "DELETE /account"` with a `fault`:
    - `none`: the call succeeds.
    - `failBeforeAnyWrite`: the call fails before changing anything.
    - `failMidPurge`: the status flip to deleting succeeds, then the purge fails part-way.
    - `dropResponse`: the purge completes but the client never gets the response.
  - `expect.response` is `ok`, `error` or `noResponse`. `accountStatus` is `active` or `deleting`, and is given only while the purge is incomplete. `purgeComplete` means the account is gone, and no grant or copy it owns or that was made to it, and no invite it owns or redeemed, approved or not, is left. `reads` checks `GET /grants/{id}/snapshot` as each viewer. While a purge is incomplete, a read of a grant made to the deleting account isn't modelled, because the purge may already have deleted that grant's copy.

## Replaying in CycleCore (Swift)

1. Find the files from the test source with `#filePath`, for example `URL(fileURLWithPath: #filePath)` and then up to the repo root and into `fixtures/transitions/`. Do not copy them into the package. SwiftPM resources must sit inside the target folder, and a copy would drift.
2. Decode into small `Decodable` fixture types that live only in the test target, then map them to the domain types. The domain enums do not need to match this JSON shape. Service-only events and fields decode as plain strings and extra keys, and are never mapped, because only `client` scenarios are replayed.
3. For `invite.json` and `delete-saga.json`, replay every table row as a single step, then every scenario with `client` in `appliesTo`.
4. `step` returns only the next state, so client tests compare `state` and may skip `outcome`.
5. For `relaunch`, if the saga has a persisted form, encode and decode the saga through it before applying the event. That checks the state survives a restart.
6. Name each test case after the scenario `id` or the table row, so a failure points at the fixture.

## Replaying against the Sharing Service

`Services/sharing/test/fixture-replay.test.ts` does this against the real handler and DynamoDB Local, with one table per scenario. A guard test there fails if a service scenario has no replay, or uses an event, fault, state or check the replay doesn't support, including a write on a grant that isn't live.

1. Skip scenarios without `service` in `appliesTo`.
2. Inject the clock. Set it to `step.now` before each invite call. The service must read time only from that clock. Ledger and saga calls take one second each from a fixed start.
3. Reach `initial` through the API, and map the aliases (`A`, `g1`) to real ids. Nothing needs seeding straight into the store:
   - an invite is created by its owner; each failed bind is a redeem by an account the scenario names nowhere else, then a reject; a bound invite is then redeemed by its recipient, and a dead one declined;
   - an account's generation is that many `stopAll`s, and each grant is an `add` (below) made once its owner's count reaches the grant's generation, then a `setCategories` for its categories; a revoked grant is then a `remove`, and a deleting account a `deleteAccount`.
4. Map events to calls:

   | Fixture event | Service call |
   |---|---|
   | invite `redeem` (actor X) | `POST /invites/{id}/redeem` as X, with a new `bindMac`, or the same body as X's last redeem for `repeat` |
   | invite `ownerApprove`, `macValid: true` | `POST /invites/{id}/approve` as the owner, with the invite's `bindMac` (a random one for `mismatched`), a new grant id, a wrapped key, `grantKeyMac` and the first copy; or the same body as the last approve for `repeat` |
   | invite `ownerApprove`, `macValid: false` | `POST /invites/{id}/reject` as the owner, with the invite's `bindMac`. The owner app turns an invalid MAC into a reject. |
   | invite `ownerReject` | `POST /invites/{id}/reject` as the owner, with the invite's `bindMac` (a random one for `mismatched`), or the same body as the last reject for `repeat` |
   | invite `ownerRevokeInvite` | `DELETE /invites/{id}` as the owner ("Decline") |
   | invite `ownerCreate` with `repeat` | `POST /invites` as the owner, with the same `inviteId` and `redeemHash` |
   | invite `read` (actor X) | `GET /invites/{id}` as X |
   | grant `add` | an invite from the owner, redeemed by the Viewer, then approved by the owner with that grant id. Its first copy stands for the empty category list. |
   | grant `setCategories` | `PUT /grants/{id}/snapshot` as the owner with the next `seq`. The blob stands for a sealed snapshot holding the list: the list's JSON. |
   | grant `remove` | `DELETE /grants/{id}` as the owner |
   | grant `stopAll` | `DELETE /grants` |
   | grant `deleteAccount` | `DELETE /account`, with the purge's first delete failing, so the account stays `deleting` with its grants, as the ledger models it. The call answers `500`. |
   | delete saga step with `server.request` | `DELETE /account`, with the fault injected |

5. Map outcomes. An `applied` invite event returns 2xx: `204`, or `200` with the caller's view for `read`. Every `refused` invite call returns the generic invite error, with the same status, headers and body as a redeem of an unknown id. That keeps the service from being an oracle. A refused approve leaves no grant behind.
6. For the grant ledger, compare the state, then the writes, then the reads, but not the answers to the op's own calls: an op the ledger ignores is still a series of calls, and some of them succeed.
   - The state is each account's `status` and `generation`, and each grant's owner, Viewer, `revoked` and `generation`, read from the store; a grant the ledger doesn't hold must not exist.
   - Each of `expect.writes` is a `PUT /grants/{id}/snapshot` as the write's account, with the grant's current category list as the blob and a `seq` above every one sent so far. `allowed: true` answers `204`, the grant stores that `seq`, and the grant's Viewer still reads the same categories. `allowed: false` answers `403 notOwner`, and the stored `seq` and copy don't change.
   - `canRead: true` means `GET /grants/{id}/snapshot` as that viewer answers `200` with a blob, which for a ledger read decodes to the expected categories. `false` means `204` with no body and no ETag. The reads come after the writes, so they also show that an allowed write kept the categories.
7. Stored invite states are design.md's lower-case `pending`, `bound`, `active` and `dead`, with `failedBinds`. An absent item is `absent`. A `pending` or `bound` invite past `expiresAt`, and an `active` invite past its `ttl`, count as `dead` (see "Invite" above).
8. Fault injection for `DELETE /account` uses the fault store in `test/support/harness.ts`: `failBeforeAnyWrite` makes the status flip throw, `failMidPurge` lets the copies' delete through and fails the next delete, and for `dropResponse` the call completes and the replay throws the answer away.

## Changing the fixtures

Change the JSON, run `check_fixtures.py`, and run both suites. `check_fixtures.py` validates against the schema only where the `jsonschema` package is installed. The service suite always does, with Ajv's draft 2020-12 build, in `Services/sharing/test/fixture-schema.test.ts`, which also checks that the schema refuses a few broken copies. Add a scenario for each new edge case rather than editing an existing one, so earlier coverage stays.

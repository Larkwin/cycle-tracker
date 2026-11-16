# Shared transition fixtures

These JSON files are the single source of truth for three state machines in the design: the invite, the grant ledger and the delete-everything saga. Two test suites replay them:

- the `CycleCore` reducer tests in Swift (tasks 4.7, 4.10 and 4.16, and their property tests), and
- the Sharing Service tests (task 7.2). The service language is chosen in [`docs/sharing-service-decision.md`](../../docs/sharing-service-decision.md).

If both suites pass on the same files, the client reducers and the service agree on every listed transition.

## Files

| File | What it covers | Design section |
|---|---|---|
| `invite.json` | `InviteState`, `step(state, event, now, expiresAt)`. Full table plus scenarios. | Invite flow; Property 24 |
| `grant-ledger.json` | `GrantLedger.apply`, `canRead`, `Authorizer.canWriteSnapshot`. Scenarios only, because the state is not finite. | Revocation and offline Viewers; Properties 26 and 29 |
| `delete-saga.json` | `DeleteSaga.apply`, `phase`, `dataVisible`, plus the service side of `DELETE /account`. Full table plus scenarios. | Delete everything; Property 33 |
| `transition-fixture.schema.json` | JSON Schema (draft 2020-12) for all three files. | |
| `check_fixtures.py` | Lint for the fixtures: parses, validates against the schema when `jsonschema` is installed, checks the tables are complete and keep the design invariants, and replays every scenario. | |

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
| `constants` | Machine constants, such as the invite lifetime (604,800 s) and the bind limit (3). |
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
- `concurrent` (service only): the listed steps may also be sent at the same time. Exactly `expectApplied` of them must succeed, and the final state must match.
- `{"kind": "absent"}` appears only in service-only scenarios. It means no invite with that id exists.

### Grant ledger (`grant-ledger.json`)

- State: `accounts` maps an account to `{status: active | deleting, generation}`. `grants` maps a grant to `{owner, viewer, revoked, generation, categories}`.
- Events: `add {grant, owner, viewer}`, `setCategories {grant, categories}`, `remove {grant}`, `stopAll {owner}` and `deleteAccount {account}`. A new grant starts with no categories (Req 8.6).
- `expect.reads`: `{viewer, grant, canRead, categories}`. `categories` is the grant's list when `canRead` is true, and empty when it is false.
- `expect.writes`: `{account, grant, allowed}`, which checks `Authorizer.canWriteSnapshot`. Writes are only asserted on live grants.
- Categories are client-side state. The service never sees them (see "Replaying against the Sharing Service").

### Delete saga (`delete-saga.json`)

- State: `{phase: intact | localErased | awaitingServer | erased, hasAccount}`. `hasAccount` is fixed when the saga starts. `awaitingServer` occurs only with an account.
- Events: `confirm`, `localCleanupFailed`, `localCleanupDone`, `serverFailed` (offline or any server error), `serverConfirmed` and `relaunch` (the app was killed and started again).
- `expect.outputs`: `dataVisible`, `dbKeyExists`, `identityKeyExists` and `intentExists`. These are functions of the state, listed once in `stateOutputs`. The reducer can expose them as computed properties.
- Table: 42 rows, which are the 7 possible states × 6 events.
- `server` on a step (service only) says what the service must do to produce the client event:
  - `request: null` means nothing reaches the service, for example because the phone is offline. The harness only checks `expect`.
  - `request: "DELETE /account"` with a `fault`:
    - `none`: the call succeeds.
    - `failBeforeAnyWrite`: the call fails before changing anything.
    - `failMidPurge`: the status flip to deleting succeeds, then the purge fails part-way.
    - `dropResponse`: the purge completes but the client never gets the response.
  - `expect.response` is `ok`, `error` or `noResponse`. `accountStatus` is `active` or `deleting`, and is given only while the purge is incomplete. `purgeComplete` means no grant, snapshot, invite or push token owned by the account remains. `reads` checks `GET /grants/{id}/snapshot` as each viewer.

## Replaying in CycleCore (Swift)

1. Find the files from the test source with `#filePath`, for example `URL(fileURLWithPath: #filePath)` and then up to the repo root and into `fixtures/transitions/`. Do not copy them into the package. SwiftPM resources must sit inside the target folder, and a copy would drift.
2. Decode into small `Decodable` fixture types that live only in the test target, then map them to the domain types. The domain enums do not need to match this JSON shape.
3. For `invite.json` and `delete-saga.json`, replay every table row as a single step, then every scenario with `client` in `appliesTo`.
4. `step` returns only the next state, so client tests compare `state` and may skip `outcome`.
5. For `relaunch`, if the saga has a persisted form, encode and decode the saga through it before applying the event. That checks the state survives a restart.
6. Name each test case after the scenario `id` or the table row, so a failure points at the fixture.

## Replaying against the Sharing Service

1. Skip scenarios without `service` in `appliesTo`.
2. Inject the clock. Set it to `step.now` before each invite call. The service must read time only from that clock.
3. Seed `initial` straight into the store, or reach it through API calls. Map the aliases (`A`, `g1`) to real ids.
4. Map events to calls:

   | Fixture event | Service call |
   |---|---|
   | invite `redeem` (actor X) | `POST /invites/{id}/redeem` as X |
   | invite `ownerApprove`, `macValid: true` | `POST /invites/{id}/approve` as the owner, with a wrapped key and the first empty snapshot |
   | invite `ownerApprove`, `macValid: false` | `POST /invites/{id}/reject` as the owner. The owner app turns an invalid MAC into a reject. |
   | invite `ownerReject` | `POST /invites/{id}/reject` |
   | invite `ownerRevokeInvite` | `DELETE /invites/{id}` (not yet in the design's API table) |
   | grant `add` | the invite flow ending in approve, or a direct seed |
   | grant `setCategories` | `PUT /grants/{id}/snapshot` as the owner with `seq + 1` and a test blob |
   | grant `remove` | `DELETE /grants/{id}` |
   | grant `stopAll` | `DELETE /grants` |
   | grant `deleteAccount` | `DELETE /account` |
   | delete saga step with `server.request` | `DELETE /account`, with the fault injected |

5. Map outcomes. An `applied` invite event returns 2xx. Every `refused` invite call returns the generic invite error, with the same status and body as a redeem of an unknown id. That keeps the service from being an oracle. Ledger ops the model ignores must fail or change nothing; only `reads` and `writes` are compared.
6. Read state through the API. `canRead: true` means `GET /grants/{id}/snapshot` as that viewer returns a blob. `false` means it returns the empty result. The test blob is opaque to the service and simply encodes the category list, so the harness can compare `categories`. For `writes`, re-upload the current blob with `seq + 1`. Allowed means 2xx, and not allowed means 403.
7. An invite in `dead` may show as an absent item or as stored state `DEAD`. Other invite states map to the stored `state` (`PENDING`, `BOUND`, `ACTIVE`) and `failedBinds`.
8. Fault injection for `DELETE /account` needs a test seam in the service, such as a store wrapper that throws after the status flip, or drops the response after the purge.

## Changing the fixtures

Change the JSON, run `check_fixtures.py`, and run both suites. Validate against the schema too: run the script in an environment where `jsonschema` is installed, or use Ajv on the service side. Add a scenario for each new edge case rather than editing an existing one, so earlier coverage stays.

# Implementation Plan: Cycle Tracking App

## Overview

The design uses Swift, SwiftUI and iOS 17+, so all tasks use Swift. The plan builds the pure `CycleCore` package first (derivation, prediction, insights, language, reminders, projection, crypto and state machines), then persistence and view models, then the Sharing Service and sync, then the SwiftUI screens, then wiring.

Scope follows the design's first version:

- Custom trackers and their per-person sharing (Req 3.4, 8.19) are not built.
- The tracker-position insight (Req 6.2, design Property 13) is not built and has no test.
- CSV decoding is built last (task 11) and can slip past the deadline. CSV encoding and JSON encode/decode stay in the main plan.
- Each property test lives in its own file under the `CycleCore` test target and carries the tag `// Feature: we-want-to-build-an, Property N: <text>`. Use at least 100 iterations (500 for Properties 1, 2, 9 and 26).

## Tasks

- [x] 1. Project setup and spikes
  - [x] 1.1 Create the Xcode project and the `CycleCore` Swift package
    - Create the iOS 17 SwiftUI app target, the `CycleCore` package with no I/O and no clock access, and a test target
    - Add SwiftCheck and confirm a trivial property runs on the current Xcode and Swift version
    - _Requirements: 9.1, 12.1_
  - [x] 1.2 Spike GRDB with SQLCipher through Swift Package Manager
    - Install and open an encrypted database. If it fails, record the fallback of plain GRDB with iOS file protection
    - _Requirements: 9.1, 9.2_
  - [x] 1.3 Decide the Sharing Service language and the shared transition-table fixture format
    - Write the invite, grant and delete transition tables as JSON fixtures that both client reducers and the service can replay
    - _Requirements: 8.4, 8.9, 9.7_

- [x] 2. CycleCore: derivation, prediction, insights
  - [x] 2.1 Define core types and `derive` for cycles
    - `LocalDay`, `DayEntry`, `Cycle`, `CycleSettings`, `PauseSpan`, `CycleState`, `PredictionState`, `CalendarMark`
    - Cycle starts, lengths, bleed lengths, valid-cycle filter (10 to 90 days, not intersecting a pause), current cycle day
    - _Requirements: 2.2, 5.4, 11.1_
  - [ ]* 2.2 Write property test for cycle derivation
    - **Property 1: Cycle derivation matches the bleed-day set**
    - **Validates: Requirements 2.2, 5.4**
  - [ ]* 2.3 Write property test for edit confluence
    - **Property 2: Edits are confluent and atomic**
    - **Validates: Requirements 2.4, 2.6, 2.8**
  - [x] 2.4 Implement the prediction algorithm
    - No-prediction reasons, early and irregular labels, base and irregular ranges, clamping, `.later` state, pause handling
    - Seed bleed days with `origin = onboarding` never trigger a prediction
    - _Requirements: 1.5, 1.10, 4.1, 4.2, 4.3, 4.4, 4.5, 4.7, 4.8, 4.6_
  - [ ]* 2.5 Write property test for no prediction without a user bleed or while paused
    - **Property 5: No prediction without a user-logged bleed, or while paused**
    - **Validates: Requirements 1.5, 1.10, 4.7**
  - [ ]* 2.6 Write property test for well-formed ranges
    - **Property 6: Predictions are well-formed ranges**
    - **Validates: Requirements 4.1, 4.2**
  - [ ]* 2.7 Write property test for the early estimate label
    - **Property 7: Early estimate label**
    - **Validates: Requirements 4.3**
  - [ ]* 2.8 Write property test for irregular cycles
    - **Property 8: Irregular cycles widen the range**
    - **Validates: Requirements 4.4**
  - [ ]* 2.9 Write property test for pause exclusion
    - **Property 9: Paused spans do not affect cycle statistics**
    - **Validates: Requirements 4.8**
  - [ ]* 2.10 Write property test for the later-than-usual state
    - **Property 10: Later-than-usual state**
    - **Validates: Requirements 4.5**
  - [ ]* 2.11 Write property test for absence of error states
    - **Property 11: No error states for absent or irregular cycles**
    - **Validates: Requirements 7.6**
  - [x] 2.12 Implement insights, pause offer policy and calendar marks
    - `insights(from:)` with `remainingCyclesNeeded`, observation-style text templates only
    - `PauseOfferPolicy` that consumes the offer when presented
    - Calendar marks for logged, predicted and other-entry days
    - _Requirements: 5.1, 5.2, 6.1, 6.3, 6.4, 6.5, 7.7, 7.8_
  - [ ]* 2.13 Write property test for insight statistics
    - **Property 12: Insight statistics match a reference model**
    - **Validates: Requirements 6.1, 6.5**
  - [ ]* 2.14 Write property test for the pause offer
    - **Property 18: The pause offer appears at most once**
    - **Validates: Requirements 7.7, 7.8**
  - [ ]* 2.15 Write property test for calendar marks
    - **Property 19: Calendar marks reflect the state**
    - **Validates: Requirements 5.1**

- [x] 3. CycleCore: language and reminders
  - [x] 3.1 Implement `Lexicon`, `isReserved`, `render` and the copy catalogue
    - Placeholder `{bleed}`, default "bleed", reserved-word refusal in any letter case
    - Gender-neutral, plain copy with no streak or guilt wording; "pregnan" only in the "More reasons" list
    - _Requirements: 1.8, 1.9, 1.11, 4.6, 7.1, 7.2, 7.5, 11.9_
  - [ ]* 3.2 Write property test for the chosen word
    - **Property 15: Chosen word is used everywhere**
    - **Validates: Requirements 1.9, 7.2**
  - [x] 3.3 Implement `discreetReminderText` and `planReminders`
    - Neutral candidates with a symbol-only fallback, user text used verbatim, `k` clamped to 1...5, no "expected soon" while paused
    - _Requirements: 10.1, 10.2, 10.3, 10.4, 10.5, 10.6_
  - [ ]* 3.4 Write property test for discreet reminder text
    - **Property 16: Default notification text is discreet**
    - **Validates: Requirements 10.3**
  - [ ]* 3.5 Write property test for reminder planning
    - **Property 17: Reminder planning respects settings and pause**
    - **Validates: Requirements 10.1, 10.2, 10.5, 10.6**

- [x] 4. CycleCore: sharing logic, crypto and state machines
  - [x] 4.1 Implement `ViewerSnapshot`, `ShareCategory` mapping and `project`
    - All seven slots always present, notes only when shareable, disabled trackers not projected, no custom trackers
    - _Requirements: 8.1, 8.5, 8.6, 8.7, 8.10_
  - [x]* 4.2 Write property test for projection leakage
    - **Property 20: Projection leaks nothing outside enabled categories**
    - **Validates: Requirements 8.1, 8.5, 8.6, 8.7**
    - `Property20ProjectionLeakTests` (500 iterations): changes data the grant can't see, in switched-off trackers, in the pregnancy test and outside the 90-day window
  - [x]* 4.3 Write property test for withheld equals empty
    - **Property 21: Withheld looks the same as empty**
    - **Validates: Requirements 8.10**
    - `Property21WithheldLooksEmptyTests` (500 iterations): compares each category withheld with the same category shared empty, as values and as sealed sizes
  - [x] 4.4 Implement `ShareCrypto`
    - `seal` and `open` with padding to 4 KiB buckets, HPKE wrap and unwrap, `inviteMAC` using PBKDF2 and HKDF
    - _Requirements: 9.2, 8.17_
  - [x]* 4.5 Write property test for sealing and key wrapping
    - **Property 23: Sealing round-trips and fails closed**
    - **Validates: Requirements 9.2**
    - `Property23SealingTests` (500 iterations): random bytes around the 4 KiB bucket edges, random snapshots, keys, ids and Viewer key pairs
  - [x]* 4.6 Write property test for preview equals upload
    - **Property 22: Preview equals what the Viewer receives**
    - **Validates: Requirements 8.8**
    - `Property22PreviewEqualsUploadTests` (500 iterations): Unicode names, words, notes and tags, and sequence numbers past 2^53
  - [x] 4.7 Implement the invite state machine
    - `InviteState`, `InviteEvent`, `step` with 7-day expiry, three rejected binds, owner decline and approval
    - _Requirements: 8.4, 8.17, 8.18_
  - [x]* 4.8 Write property test for invite state
    - **Property 24: Invites are single-use, expiring and bounded**
    - **Validates: Requirements 8.4, 8.18**
    - `Property24InviteTests` (500 iterations, reference model): random events at random times, including one second either side of the deadline and a clock that goes back
  - [x]* 4.9 Write property test for invite binding
    - **Property 25: Invite binding requires the code**
    - **Validates: Requirements 8.17**
    - `Property25InviteBindingTests` (500 iterations, PBKDF2 at one iteration): each input changed alone, and the same code typed another way
  - [x] 4.10 Implement `GrantLedger` and `Authorizer`
    - Ops: add, setCategories, remove, stopAll, deleteAccount; `canRead`; owner-only snapshot write; no alert events on removal
    - _Requirements: 8.2, 8.9, 8.11, 8.13, 8.15, 8.16_
  - [x]* 4.11 Write property test for revocation
    - **Property 26: Revocation removes access**
    - **Validates: Requirements 8.2, 8.9, 8.13, 8.15**
    - `Property26RevocationTests` (500 iterations, reference model), with the op-sequence generators in the test target's `TestSupport.swift` for 4.12 and 4.13 to reuse
  - [x]* 4.12 Write property test for silent removal
    - **Property 27: Removal produces no notice**
    - **Validates: Requirements 8.16**
    - `Property27SilentRemovalTests` (500 iterations), on the ledger generators in `TestSupport.swift`
  - [x]* 4.13 Write property test for the write authorizer
    - **Property 29: Only the grant owner can write**
    - **Validates: Requirements 8.11**
    - `Property29WriteAuthorizerTests` (500 iterations): real-length account ids and near misses of the owner's
  - [x] 4.14 Implement `ViewerCache`
    - Events syncOK, syncEmpty, offline; keep connection and last known owner name after syncEmpty; ignore older `seq`
    - _Requirements: 8.9, 8.16, 12.3_
  - [x]* 4.15 Write property test for the viewer cache
    - **Property 28: Viewer cache follows the last sync**
    - **Validates: Requirements 8.9, 8.16, 12.3**
    - `Property28ViewerCacheTests` (500 iterations, reference model): small sequence numbers so replays are common, a clock that goes back, and the stored form reloaded after every event
  - [x] 4.16 Implement the `DeleteSaga` reducer
    - Phases Intact, LocalErased, AwaitingServer, Erased; `dataVisible`; identity key kept until server confirmation
    - _Requirements: 9.7, 9.10_
  - [x]* 4.17 Write property test for the delete saga
    - **Property 33: Delete hides data at once and always finishes**
    - **Validates: Requirements 9.7, 9.10**
    - `Property33DeleteSagaTests` (500 iterations): a finite schedule of failures, crashes with a stored-and-loaded saga, and stray events, then clean attempts
  - [x] 4.18 Implement `ExportCodec` encoding and JSON decoding
    - Versioned JSON encode and decode, CSV encode with RFC 4180 quoting; covers days, trackers, medications, notes, pauses, settings, Circle labels
    - _Requirements: 9.6_

- [x] 5. Checkpoint - Ensure all tests pass
  - Ensure all tests pass, ask the user if questions arise.

- [ ] 6. Persistence, view models and local services
  - [x] 6.1 Implement `LogStore` on GRDB and SQLCipher
    - Schema from the design (without custom tracker tables beyond built-in kinds), migrations, transactional writes, `observe()` stream, db key in Keychain with `ThisDeviceOnly`
    - Handle a missing key by starting fresh, and delete leftover Keychain items on first launch after install
    - _Requirements: 3.3, 3.6, 3.7, 9.1, 2.8_
  - [ ]* 6.2 Write property test for storage round-trips
    - **Property 14: Stored data round-trips and tracker toggling keeps data**
    - **Validates: Requirements 1.7, 3.3, 3.6, 3.7**
  - [x] 6.3 Implement `LogViewModel`
    - `logToday`, future-date rejection before any write, flow level, `UndoToken` with 6 s window as a compensating write, single published `CycleState` from `derive`
    - _Requirements: 2.1, 2.3, 2.4, 2.5, 2.6, 2.7, 2.8, 3.7_
  - [ ]* 6.4 Write property test for future-date rejection
    - **Property 3: Future bleed days are rejected**
    - **Validates: Requirements 2.5**
  - [ ]* 6.5 Write property test for log then undo
    - **Property 4: Log then undo restores state**
    - **Validates: Requirements 2.1, 2.7**
  - [x] 6.6 Implement `AppLock`
    - PBKDF2 passcode hash in Keychain, optional biometrics, escalating delay, view-model teardown while locked, task-switcher shield
    - _Requirements: 9.4, 9.5_
  - [ ]* 6.7 Write property test for the locked app
    - **Property 31: Locked app shows nothing**
    - **Validates: Requirements 9.5**
  - [x] 6.8 Implement `Outbox`, `ViewerStore` and the offline sync logic
    - Outbox coalesced per grant and flushed on `NWPathMonitor` and background task; read-only `ViewerStore`; sync-before-render with a checking state; 15 s foreground polling
    - _Requirements: 8.9, 8.11, 12.2, 12.3, 12.4_
  - [ ]* 6.9 Write property test for outbox convergence
    - **Property 30: Outbox converges to the latest state**
    - **Validates: Requirements 12.2**
  - [x] 6.10 Implement the delete-everything executor
    - Persist `delete_intent` outside the main database, destroy the db key, clean files and grant keys, retry from the intent on launch, call `DELETE /account` with backoff
    - _Requirements: 9.7, 9.8, 9.10_

- [ ] 7. Sharing Service and client sync
  - [x] 7.1 Implement the Sharing Service
    - TypeScript in `Services/sharing/` on Lambda (Node.js 24, arm64) behind an API Gateway HTTP API, with one DynamoDB table and the infrastructure in CDK as two stacks, `SharingDev` and `SharingProd`, in `us-east-1`. Exact versions in `package.json` with a lockfile, and Node 24 in `.nvmrc`
    - Every call and answer in design.md "Sharing Service API", with JSON bodies using the field names listed in "Bodies, ids and expiry", and the fixed error list in "Errors"
    - Request signing as design.md "Request signing" describes: `X-Key`, `X-Time` and `X-Sig`, the body hash in the signed string as lower-case hex, and `clockSkew` for a time more than 5 minutes off. The signature is checked against the path exactly as received, before any id in it is lower-cased
    - Ids are lower case on the wire: the service lower-cases every id it receives before using it as a key, and every response uses lower case
    - The single table, its `byOwner` and `byViewer` indexes and TTL, as design.md "On the service" describes. An invite carries `GSI2PK = VIEWER#<recipientId>` while it is `bound` or `active`
    - The invite writes in design.md "The writes that carry the rules": create sets `expiresAt` from the service's clock and `ttl` to `expiresAt`; redeem has a single winner, checked against `redeemHash`; approve is one transaction that stores `grantKeyMac` and moves the invite's `ttl` to 30 days after approval; the third rejected bind makes the invite dead
    - Reject and approve act only on the bind the owner checked: each body carries that bind's `bindMac`, each write's condition requires it to match the invite's `bindMac`, and a mismatch gets the generic invite error
    - A rejected bind, and a decline of a `bound` invite, remove `recipientId`, `recipientPub`, `bindMac`, `sealedName` and `GSI2PK` from the invite
    - The recipient can read an active invite through `GET /invites/{id}` for 30 days after approval. The read checks that limit itself against the invite's `ttl`, and does not rely on TTL having deleted the item
    - Exact repeats as design.md "Repeated writes" describes: `POST /invites`, redeem and approve answer `204` when they repeat a write that succeeded, from the same caller with the same content. A repeat redeem answers `204` while the invite is `bound` only before `expiresAt`, and while it is `active` with the same recipient and `bindMac` only within the 30 days after approval. A repeated reject is not recognised and gets the generic invite error
    - The grant and account writes in the same section: `PUT` of a copy with `seq` and generation checks; strongly consistent reads decided by `canRead`; a generation bump for stop all sharing; a staged, idempotent `DELETE /account` through `byOwner` and `byViewer`
    - The 393,244-byte size limit, with `413 tooLarge` on `PUT` and on approve; `204` with no body for every empty read; the public routes `/privacy`, `/i`, `/.well-known/apple-app-site-association` and `/health`
    - Stores only ciphertext and the metadata listed in design.md "Data Models", and never the invite token or the invite code. No push and no sessions
    - Operations in the stack: alarms on 5xx responses and Lambda errors to an SNS email topic whose address is passed at deploy time; a $10 monthly budget alert; stage throttling at 50 requests a second with a burst of 100; logs kept for 7 days; no API access logs, so no IP addresses are logged
    - The clock and fault seams live only in the test harness: `createHandler` takes the clock and the store as arguments, so the tests pass a clock that reads `X-Test-Now` and a store that injects faults, and the deployed code has no test-only path
    - Working rules: no install without Diya's go-ahead; AWS commands and deploys need none, because the account is a sandbox; AWS only through the `cycle` profile, passed as `--profile cycle`; nothing private in the repo (no keys, no AWS account id, no alarm email address, no `cdk.context.json`)
    - _Requirements: 8.4, 8.9, 8.11, 8.15, 8.16, 8.17, 8.18, 9.2, 9.7_
  - [x] 7.2 Update the transition fixtures and replay them against the service
    - Bring `fixtures/transitions/` in line with design.md: remove push tokens from the schema (`pushTokens` in `serverSeed`) and from `delete-saga.json`; the account delete also purges grants made to the account and invites it redeemed that were never approved; reject and approve carry the `bindMac` of the bind the owner checked; approve carries `grantKeyMac`; `DELETE /invites/{id}` is in the API; stored state names match design.md; update `README.md` to match
    - Add new scenarios with `appliesTo` set to `service` only, because the CycleCore invite reducer does not model the `bindMac` match, repeated writes, the stored recipient fields or `ttl`. That keeps the Swift client replay passing. Extend the schema and `check_fixtures.py` with the fields these scenarios need
    - The new scenarios cover exact repeats of create, redeem and approve, each answering `204`; a repeat redeem on a `bound` invite after `expiresAt`, and on an `active` invite more than 30 days after approval, each getting the generic invite error; and reject and approve with a `bindMac` that does not match the invite's, including a reject retried after a new bind, each getting the generic invite error and leaving the invite unchanged
    - They also cover `GSI2PK` set by a redeem, and `recipientId`, `recipientPub`, `bindMac`, `sealedName` and `GSI2PK` removed after a reject and after a decline of a `bound` invite; `ttl` set to `expiresAt` by create and moved to 30 days after approval by approve; and the recipient's `GET /invites/{id}` of an active invite inside the 30 days and after them
    - Keep `check_fixtures.py` passing, and keep the CycleCore fixture replay tests (invite, grant ledger, delete saga) passing
    - Validate the three fixture files with Ajv, and replay every scenario whose `appliesTo` includes `service` against the handler with DynamoDB Local, including the concurrent steps (run with `Promise.all`) and the `failMidPurge` and `dropResponse` faults
    - Test that a Viewer's `PUT /grants/{id}/snapshot` returns `403`, that the generic invite error is byte-for-byte identical in every case, and that a blob one byte over the size limit gets `413`
    - _Requirements: 8.4, 8.9, 8.11, 8.15, 8.17, 8.18, 9.7_
  - [x] 7.3 Implement `SyncClient`
    - In `Packages/CycleStore`, next to `SharingTransport.swift`. Identity keys (`Curve25519.Signing` and `Curve25519.KeyAgreement`) are created on first share and stored under the existing `SecretAccount.identitySigningKey` and `identityAgreementKey`. Sends `POST /accounts`, and a request signer adds `X-Key`, `X-Time` and `X-Sig` as design.md "Request signing" describes, signing the path exactly as sent and the body hash as lower-case hex. No sessions and no push tokens
    - Ids are lower case in paths and bodies: `SyncClient` lower-cases `UUID.uuidString` before sending. Bodies are JSON with the camelCase field names and base64url binary values in design.md "Bodies, ids and expiry"
    - Implements `SnapshotUploading`, `SnapshotFetching` (with the ETag) and `AccountDeleting`, with the status mapping from design.md "Sharing Service API": `409 staleSeq` with `current`, `403 notOwner`, `410 grantGone`, `413 tooLarge`, and `204` with no body as the empty result. Network failures, `429` and `5xx` throw so callers retry with backoff. `clockSkew` is reported so the app can ask the user to check the phone's date and time. A `409 staleSeq` whose `current` equals the `seq` it sent reads as stored, because only the owner's phone writes a grant's copies and its `seq` only goes up (design.md "Repeated writes")
    - Invite calls: create (with `inviteId` and `redeemHash`, and UUIDs made on the owner's phone); the owner's poll of `GET /invites/{id}` for a bound invite; redeem (with `redeemKey`, `agreementPub`, `bindMac` and `sealedName`); approve (with the `bindMac` the owner checked, `grantId`, `wrappedKey`, `grantKeyMac`, and the first all-empty copy as `blob` with its `seq` from `Outbox.nextSeq(for:)`); reject (with the `bindMac` the owner checked); decline (`DELETE /invites/{id}`); and the recipient's poll, which hands an active invite to the Viewer's grant key check (task 7.5). No approve goes out while a stop all sharing (`DELETE /grants`) is unconfirmed, that is, sent but not yet answered `204`. `SyncClient` holds any approve until then, and sends it once `DELETE /grants` answers `204`. Each account is one phone, so nothing else can approve in between. An unconfirmed `DELETE /grants` is stored before it is sent, in a new `settings.stop_all_pending_since` column added with a database migration, so after a relaunch the phone sends it again before any approve (design.md "Repeated writes")
    - Polls every 5 seconds while a waiting screen is open, and once at app open. After an error or timeout on create, redeem or approve, retries the same call, with no lookup first. An exact repeat of a write that succeeded answers `204`, which reads as success (design.md "Repeated writes"). The outbox sends at most one upload per grant at a time, and sends a retry only after the previous attempt has answered or timed out
    - Invite outcomes go to the invite secret rules from task 7.7. For the generic invite error: a redeem that gets it reports that the invite can't be used, and the invite secrets are deleted; the recipient's poll that gets it after an accepted redeem reports "couldn't connect yet", and the phone keeps the token and drops the entered code; the owner's reject that gets it keeps the invite secrets, and the next poll of `GET /invites/{id}` decides
    - The base URL comes from an Info.plist key that each build configuration sets through an xcconfig: Debug points at `SharingDev`, Release at `SharingProd`. Tests use a `URLProtocol` stub, so they need no network
    - Tests, with the stub, for lower-case ids in paths and bodies, the signed string, a retry of the same call after a timeout, each generic invite error outcome above, an approve held while `DELETE /grants` is unconfirmed and sent once it answers `204`, the same after a relaunch with `DELETE /grants` still unconfirmed, a `409 staleSeq` whose `current` equals the `seq` sent reading as stored, and a second upload to the same grant waiting until the first has answered or timed out
    - _Requirements: 8.4, 8.9, 8.11, 8.17, 8.18, 9.7, 12.2_
  - [x] 7.9 Open invite links on the phone
    - The Associated Domains entitlement `applinks:` with each build's `SHARING_SERVICE_HOST`, from `Config/Debug.xcconfig` and `Config/Release.xcconfig`, with `?mode=developer` in Debug only. The universal-links file and the `/i` landing page stay with the service (task 7.1)
    - One place that makes and reads the link `https://<host>/i#<inviteId>.<token>` (design.md "Invite link"). The owner's phone makes it from `SyncClient`'s `CreatedInvite`, with the id in lower case and the token in base64url. The recipient's phone reads it strictly: `https`, this build's host, exactly `/i`, no query, and a fragment of a UUID and a base64url token of at least 16 bytes, joined by one `.`. Anything else is ignored
    - `.onOpenURL` in `AppRootView` hands a valid link on to the app composition, where task 10.1 picks it up. Storing the invite and showing the recipient's screens belong to tasks 10.1 and 8.9. Nothing logs or stores the link here
    - The service is not changed unless the phone side cannot work without it
    - Unit tests for making and reading links, including malformed ones, and for the composition keeping only a valid link
    - _Requirements: 8.4, 8.12, 8.17_
  - [x] 7.4 Add the redeem key and the grant key MAC to `ShareCrypto`
    - `deriveInviteKeys` derives a third key, `grantKeyMacKey`, with the HKDF info `CycleCore.ShareCrypto.grantKeyMAC.v1`
    - Add `redeemKey(token:)`, `redeemHash(_:)`, `grantKeyMac(keys:inviteId:grantId:wrappedKey:)` and `verifyGrantKeyMac`, which compares in constant time, exactly as design.md "ShareCrypto" specifies (empty HKDF salt, 16-byte ids, the 80-byte wrapped key)
    - Update `InviteKeys` and its doc comment
    - Unit tests with fixed test vectors that pin the format, and failure cases for a changed id, a changed wrapped key and a different code
    - _Requirements: 8.17, 9.2_
  - [x] 7.5 Check the grant key on the Viewer's phone
    - The step that takes an active invite from `GET /invites/{id}` and checks `grantKeyMac` before it unwraps or stores the grant key. On success it unwraps the key, stores it and adds the connection to `ViewerStore`
    - A failed check is handled like any failed invite: nothing is stored, and the recipient sees the generic "This invite can't be used" screen
    - Once the check has run, pass or fail, the recipient's phone deletes the invite's Keychain item and `invite_local` row through the invite secret rules from task 7.7. After a passing check, that happens only once the grant key is stored
    - Pure enough to unit-test without a network, with unit tests for a passing and a failing check, each ending with the invite secrets deleted. `SyncClient` (task 7.3) calls it
    - _Requirements: 8.17, 8.18, 9.2_
  - [x] 7.6 Handle copies over the size limit and remove outdated sharing comments
    - Add `SnapshotUploadOutcome.tooLarge`. The outbox drops the job, as it does for `notOwner`, so it does not retry forever, and the next change to that person's view tries again. Nobody is told
    - Tests that the outbox drops a `tooLarge` job and that the next change to that person's view queues a new upload
    - Update the comments that no longer match design.md: `SharingTransport.swift` (no sessions, the service language is settled, the owner's phone makes grant ids), `SnapshotSealing.swift` (point the open-decision comment at the grant key check in design.md "Invite flow", and mark the grant-id note as settled), `GrantLedger.swift` (no "silent push") and `SecretInventory.swift` (no "session data")
    - _Requirements: 8.16, 12.2_
  - [x] 7.7 Store invite secrets as design.md "Invite secrets" describes
    - A new migration (never edit a shipped one) that changes `invite_local` to `invite_id`, `role` and `member_id`, with no secrets and no expiry
    - A Keychain item `invite.<invite id>` in `SecretInventory` that holds the token and the code. The code can be dropped while the token stays, so the recipient can enter a code again. Delete everything removes these items too
    - The owner's phone deletes the item and the `invite_local` row once approve answers `204`, including the `204` for an exact repeat, after a decline, or when a call on the invite gets the generic invite error. A reject that gets the generic invite error is the exception: the item and the row stay, and the next poll of `GET /invites/{id}` decides
    - The recipient's phone deletes the item and the row once the `grantKeyMac` check has run (after storing the grant key, if the check passed), when a redeem itself gets the generic invite error, or when the recipient taps "Remove this invite". A poll that gets the generic invite error keeps the token and drops only the entered code
    - These rules live in one place that `SyncClient` (task 7.3), the grant key check (task 7.5) and the recipient's screens (task 8.9) call, so each case can be tested without a network
    - Tests for the migration, for dropping the code while the token stays, and for each deletion case above, including the owner's reject that keeps the item and the recipient's poll that keeps the token
    - _Requirements: 8.4, 8.17, 9.7_
  - [x] 7.8 Make the Sharing Service build and test on any development machine
    - When `DYNAMODB_ENDPOINT` is set, the Vitest global setup uses the DynamoDB Local at that address, for example `amazon/dynamodb-local` in Docker, and starts no Java. The tests pass against an instance that still holds tables from earlier runs, run after run, without restarting it
    - Without `DYNAMODB_ENDPOINT`, find Java through `JAVA_HOME`, then `java` on `PATH`, with no pinned JDK version. Java counts as present only if `java -version` succeeds, because macOS has `/usr/bin/java` even with no JDK
    - With neither Java nor `DYNAMODB_ENDPOINT`, the test run stops with one message naming both ways to fix it (install a JDK, or run DynamoDB Local in Docker and set `DYNAMODB_ENDPOINT`), instead of a stack trace. A missing DynamoDB Local jar gets the same kind of message, naming `npm run ddb-local:install`
    - Keep Node 24 in `package.json` `engines` and in `.nvmrc`, because it matches the Lambda
    - A `README.md` in `Services/sharing/` that lists what to install (Node 24, then DynamoDB Local in Docker or a JDK) and the commands to set up, run the tests both ways and the type check, run the smoke check, and deploy with `--profile cycle` and the alarm email address passed at deploy time
    - No new dependencies, and nothing private in the repo. Windows, Linux and a TypeScript port of `scripts/ddb-local.sh` are out of scope, and the script stays as it is
    - _Requirements: 8.4, 8.9, 8.11, 8.15, 8.17, 8.18, 9.7_

- [ ] 8. SwiftUI app
  - [x] 8.1 Implement the theme system
    - Six neutral themes with the design's tokens, fixed tracker, category and bleed colours, Fraunces and DM Sans with Dynamic Type, SF Symbols allow-list, 600 ms animation cap and Reduce Motion
    - _Requirements: 7.3, 7.4, 11.4, 11.5, 11.6, 11.7_
  - [ ]* 8.2 Write unit tests for theme tokens
    - Contrast of text pairs at least 4.5:1, white on tracker colours at least 4.5:1, field and option borders at least 3:1, default theme not pink, allow-list has no heart, flower or figure
    - _Requirements: 7.3, 7.4, 11.7_
  - [x] 8.3 Build onboarding
    - Welcome, Your word, Your cycle, About you, each skippable, "Bleed" preselected, reserved-word refusal, privacy summary link, no account
    - _Requirements: 1.1, 1.2, 1.3, 1.4, 1.5, 1.6, 1.7, 1.8, 1.9, 1.10, 1.11, 9.9_
  - [x] 8.4 Build the Today screen and its states
    - Hero, chips, log button that stays visible, flow card, undo toast, early, irregular, later-than-usual, "More reasons" sheet, paused, one-time pause offer
    - _Requirements: 2.1, 2.3, 2.7, 4.2, 4.3, 4.4, 4.5, 4.7, 7.6, 7.7, 7.8, 11.1, 11.3_
  - [x] 8.5 Build the daily entry screen
    - Tracker cards for built-in trackers that are on, save on tap with "Saved", medication list, shareable note switch, sexual activity and sex drive off by default
    - _Requirements: 3.1, 3.2, 3.5, 3.6, 3.7, 3.8, 8.7, 11.2_
  - [x] 8.6 Build the Calendar and history
    - Month grid with shape-distinct marks, tap past days to edit, future days not tappable, past cycles list with bars, unlimited scroll back
    - _Requirements: 2.4, 2.5, 5.1, 5.2, 5.3, 5.4, 5.5_
  - [x] 8.7 Build the Insights screen
    - Statistics when three valid full cycles exist, otherwise "N more cycles needed", observational wording only
    - _Requirements: 6.1, 6.3, 6.4, 6.5_
  - [x] 8.8 Build Circle, Add a person, Preview, Invite and person detail
    - Circle list, category switches all off by default, preview before and after invite, remove person, "Stop all sharing" with confirmation
    - The approval card with the chosen name and the four-digit check code, shown once the owner's phone has checked the bind's `bindMac`, with Approve and Decline. Approve and reject send the `bindMac` of the bind the owner's phone checked, so they act only on that bind. Decline sends `DELETE /invites/{id}` and ends the invite at once. A bind that fails the check shows "Couldn't confirm this person" with a reject button
    - A reject that gets the generic invite error keeps the invite and its secrets, and the next poll of `GET /invites/{id}` decides what the card shows. After the third rejected bind, the owner is told to make a new invite
    - A person whose approved grant is never collected, because the recipient removed the invite or did not open the app within 30 days of approval, still shows as connected. This is accepted: the owner can remove the person and invite them again
    - _Requirements: 8.1, 8.2, 8.3, 8.4, 8.5, 8.6, 8.8, 8.9, 8.13, 8.14, 8.15, 8.16, 8.17, 8.18_
  - [x] 8.9 Build viewer-only mode and "Shared with me"
    - Invite link handling: a fresh install that opens an invite link skips cycle onboarding and runs in `.viewerOnly`. It does not save `.viewerOnly` as its app mode until its first connection is added, after a passing grant key check. Until then, "Remove this invite" leaves the phone exactly as a new install
    - The recipient's screens, as design.md "Invite flow" and "Viewer-only mode" describe: code entry, display name, the check code, and waiting for approval, which polls `GET /invites/{id}` every 5 seconds while open and once at app open
    - "Couldn't connect yet. Check the code with the person who invited you, then enter it again." when a poll gets the generic invite error after an accepted redeem, with code entry again. The phone keeps the token and drops the entered code, and the screen does not say the code was wrong
    - "This invite can't be used" when a redeem itself gets the generic invite error, or when the grant key check fails (task 7.5). The invite secrets are deleted
    - "Remove this invite" on both waiting screens, waiting for approval and "Couldn't connect yet". It deletes the invite's Keychain item and `invite_local` row, does not contact the service, and returns the recipient to where they started. On a phone with nothing else on it, such as a new install made only to accept this invite, that is the start screen a new install shows, and nothing else on the phone changes
    - Single-destination UI with no `LogStore`, offline banner, checking state, empty card, "Start tracking"
    - The new wording for these screens, including "Couldn't connect yet" and "Remove this invite", goes in `CopyCatalogue` with the other Viewer strings, and `CopyLintTests` pass
    - _Requirements: 8.4, 8.10, 8.11, 8.12, 8.16, 8.17, 8.18, 12.3, 12.4_
  - [x] 8.10 Build Settings
    - Word, themes, built-in tracker toggles, reminders, app lock, pause predictions, export, privacy summary of at most 200 words including the lost-phone statement, delete everything with "cannot be undone" and the offline "sharing has not ended" message
    - _Requirements: 1.8, 3.2, 4.7, 7.2, 9.4, 9.6, 9.8, 9.9, 9.10, 10.1, 10.2, 10.4, 10.5_
  - [x] 8.11 Build the lock screen and task-switcher shield
    - _Requirements: 9.4, 9.5_              
  - [x] 8.12 Schedule local notifications from `planReminders`
    - Request permission only when the user turns reminders on, reschedule on state changes
    - _Requirements: 10.1, 10.2, 10.3, 10.5, 10.6_
  - [x]* 8.13 Build the Kiroween costume theme
    - Build the Kiroween costume variants as full themes (the elevator first; slasher and gothic vampire to follow), each with its start-up animation and Today dressing. A Costume entry in the theme picker with Shuffle or a specific variant. Not selected by default, in the hackathon build too. Same allow-list, contrast, touch-target and Reduce Motion rules; no change to app icon, name or default reminder text.
    - _Requirements: 7.9, 7.4, 10.3, 11.5, 11.6, 11.7, 11.10_
  - [x]* 8.18 Build the shared start-up player (numbered 8.16 until 28 November, when the clash with the trackers task was found)
    - One `StartUpPlayer` overlay that plays any costume variant's start-up animation (`docs/costume-launch/README.md`, sections 3 and 4): 12 drawings a second from wall-clock time, a tap skips to the end, nothing plays with Reduce Motion on, and it is skipped while VoiceOver runs
    - Plays once per cold launch, after unlock, in tracker mode with Today as the destination; never during onboarding or in viewer-only mode. The "already played" flag lives above `AppLockGate` and is not persisted
    - Measures the Today hero, the tab bar and the screen with anchor preferences, so the animation lands on the real UI
    - _Requirements: 7.9, 11.5, 11.8, 11.10_
  - [ ]* 8.14 Write UI and copy unit tests
    - Copy lint for banned terms, four navigation destinations, Circle within two taps of Today, defaults (themes at least four, sexual trackers off), onboarding at most four screens with skips, calendar mark shapes distinct, 600 ms animation cap, with start-up animations checked against Req 11.10 instead
    - _Requirements: 1.1, 3.8, 5.2, 7.1, 7.3, 8.14, 11.3, 11.4, 11.5, 11.9_
  - [x] 8.15 Build "Shared with me" in tracker mode
    - A "Shared with me" section at the bottom of Circle, below "Stop all sharing", shown only while the phone has at least one connection. Its one row names who shares, for example "Alex and Jo share with you", and opens "Shared with me". Showing the row fetches nothing
    - The same "Shared with me" screen viewer-only mode uses, pushed from Circle with a back link to Circle, without its Settings button and without the "Start tracking" footer. It syncs only while it is open and the app is active, with the same checking state, offline banner and empty card as in viewer-only mode
    - Both ways in: a tracker who accepts an invite, and a Viewer who chooses "Start tracking", whose connections show there once onboarding is done
    - The new wording goes in `CopyCatalogue` with the other Circle strings, and `CopyLintTests` pass
    - _Requirements: 8.10, 8.11, 8.13, 8.16, 12.3, 12.4_
  - [x] 8.16 Add the symptoms, physical activity, digestion and stool, and pregnancy test trackers, and choosing several options
    - New built-in trackers: symptoms (on by default), physical activity, digestion and stool, and pregnancy test (off by default), with the options in design.md "Daily entry". All but the pregnancy test take several choices. Mood gets Confident, Stressed, Mood swings and Unmotivated; discharge takes several choices and gets Stretchy, Clumpy, Unusual colour and Unusual smell; sexual activity gets built-in choices beside the user's tags, recorded only with a yes
    - "No symptoms", "All normal", "Rest day" and discharge's "None" stand alone: picking one clears the tracker's other choices, and picking any other choice clears it
    - The daily entry and Settings > Trackers show the trackers in the order of Req 3.1. Each choice is a button with the selected trait, and the choices wrap at every text size
    - Storage: a new migration adds the four `tracker_def` rows with their defaults, and never edits an old one. Several-choice values are JSON arrays; a stored single discharge value still loads as a one-item selection
    - Sharing: no category is added or renamed, and `ShareCategory`'s raw values and the transition fixtures don't change. Pain and symptoms also carries symptoms and digestion, Mood and energy also carries physical activity, and sexual activity carries its choices. The pregnancy test is in no category and never reaches a projection, a shared copy or the Viewer card. The copy's schema goes to 2, and a Viewer still opens a schema 1 copy, whose missing fields read as empty
    - The export (version 2), the Calendar's other-entry mark and the regular sample history include the new trackers; the sample has no pregnancy test values. Delete everything removes them with the rest of the database. Insights don't change
    - Copy lint: "pregnan" only in the More reasons list and in the pregnancy test tracker's own strings, and nothing prompts anyone to take a test
    - Tests: the stand-alone rules, each new tracker saving and clearing, reading a store written in the old format, the v9 migration (named v8 on its branch until the 26 November merge), the export round trip, the projection (the pregnancy test never shared, schema 1 still opening), and render tests of the daily entry with the new trackers at the default and the largest text size
    - _Requirements: 3.1, 3.2, 3.3, 3.5, 3.7, 3.8, 3.9, 5.1, 7.5, 8.5, 8.10, 9.6, 9.7_

  - [x] 8.17 Add a Viewer's "expected soon" reminder about each owner
    - `planViewerReminder` in CycleCore: once, the chosen days before the shared range, never late; only from a non-empty cycle and prediction slot; default text avoids the owner's name and word and the Viewer's word
    - `viewer_reminder` (migration v10) in `ViewerStore`: forgotten when a sync shows the slot empty, on the empty result and with the connection
    - `ViewerReminderScheduler` in `SharingSession`, both modes: follows the store's updates, syncs connections with a reminder on when the app becomes active, `viewer-reminder.` identifiers that never touch the owner's `reminder.` ones, permission when turned on, `removeAll()` for delete everything in viewer-only mode
    - The "Reminder" row on "Shared with me" and its page; the owner's note under the category switches; taps open "Shared with me"; DEBUG `-ViewerReminderInSeconds`
    - Tests: planning, the store's forgetting rules, the scheduler (permission, revocation, the sync on becoming active, both kinds kept apart), and renders of the row, the page at the default and largest text size, and the owner's note
    - _Requirements: 10.1, 10.3, 10.4, 10.5, 10.7, 10.8, 10.9, 10.10, 10.11_

- [ ] 9. Checkpoint - Ensure all tests pass
  - Ensure all tests pass, ask the user if questions arise.

- [ ] 10. Wiring and integration
  - [x] 10.1 Wire the app together
    - App composition for `.tracker` and `.viewerOnly` modes, store to view models to screens, projection to outbox to `SyncClient`, delete executor to settings, notifications to state changes
    - Invite wiring: an invite link, which task 7.9 hands on to the app composition, opens the recipient's screens, each open invite in `invite_local` is polled once at app open, and `SyncClient` invite outcomes reach the owner's approval card, the recipient's waiting screens and the invite secret rules (task 7.7). Removing the only invite on a phone with nothing else on it returns the app to the start screen a new install shows. The stored app mode becomes `.viewerOnly` only when the first connection is added after a passing grant key check, so removing the invite before then leaves the phone exactly as a new install
    - Confirm the app contacts only the Sharing Service host and links no analytics or advertising SDK
    - _Requirements: 8.4, 8.12, 9.3, 12.1, 12.2_
  - [x]* 10.2 Write integration tests
    - A Swift test with two `SyncClient`s, each with its own keys, against the deployed dev stack `SharingDev`: invite, redeem and approve, with the same check code on both phones and the owner opening the sealed name; upload and fetch a snapshot; remove the person and expect the empty result; stop all sharing; and delete both accounts. Both accounts are deleted at the end even when a step fails, so nothing is left on `SharingDev`. It is skipped unless `SHARING_DEV_URL` is set, so routine `swift test` runs stay offline
    - The service's own tests replay every fixture scenario in `fixtures/transitions/` whose `appliesTo` includes `service` against the handler with DynamoDB Local, including the concurrent steps and the injected faults, and include the test that a Viewer's `PUT /grants/{id}/snapshot` returns `403`
    - Revocation of an offline Viewer: data stays visible with the last-synced time, then clears on reconnect. Revocation with the app in the background, through the background refresh task, is best effort and not a pass criterion
    - Delete in airplane mode makes the data unreadable at once and ends sharing after reconnecting; with a forced server failure it shows no data and retries; with a forced local cleanup failure it retries on relaunch; and a kill at each step resumes from the delete intent
    - Network allow-list: the app contacts only the Sharing Service host, and no analytics or advertising SDK is linked
    - A fresh install in viewer-only mode shows no tracking screens and creates no `LogStore`
    - Airplane mode: logging, calendar, insights and predictions all work
    - The two-simulator test on the Release build, and its real-phone follow-up, are one of design.md's "Manual checks", not part of this task
    - _Requirements: 8.4, 8.9, 8.11, 8.12, 9.3, 9.7, 9.10, 12.1, 12.3_

- [ ] 11. Deferrable: CSV decoding
  - [x] 11.1 Implement CSV decoding in `ExportCodec`
    - RFC 4180 parsing for commas, quotes, newlines and non-ASCII text in notes
    - _Requirements: 9.6_
  - [ ]* 11.2 Write property test for export round-trips
    - **Property 32: Export round-trips**
    - **Validates: Requirements 9.6**

- [ ] 12. Final checkpoint - Ensure all tests pass
  - Ensure all tests pass, ask the user if questions arise.

## Notes

- Tasks marked with `*` are optional and can be skipped for a faster MVP
- Each task references specific requirements for traceability
- Property 13 is deferred with Req 6.2 and has no task
- Property 32 depends on CSV decoding, so it sits in the deferrable task 11
- Manual checks remain outside this plan: a WCAG 2.2 AA audit with assistive technology, the 15-second daily entry timing test, and home screen fit at larger text sizes
- Open design items still needing design work before their screens are final, as listed in design.md "Not designed yet":
  - Insights, in both states: averages, and "N more cycles needed" (Req 6)
  - Settings: word, themes, trackers, reminders, app lock, pause predictions, export, privacy summary, delete everything (Req 3.2, 7.2, 9, 10)
  - Lock screen shield and the task-switcher snapshot (Req 9.4, 9.5)
  - Privacy summary screen (Req 9.9)
  - Delete everything: the confirmation and the offline "sharing has not ended yet" message (Req 9.7, 9.8, 9.10)
  - Person detail: switches, preview after the invite, and remove person (Req 8.8, 8.9, 8.16)
  - "Stop all sharing" confirmation (Req 8.15)
  - The Viewer's first run: open the link, enter the code, choose a display name, see the check code, wait for approval, and the "Couldn't connect yet" screen that lets the recipient enter the code again after a rejected bind. Both waiting screens have a "Remove this invite" button (Req 8.4, 8.12, 8.17)
  - Sex drive, sexual activity, symptoms, physical activity, digestion and stool, and pregnancy test cards, with their colours (Req 3.1, 3.5, 3.8, 3.9), and adding a medication item
  - Dark appearance for all six themes (Req 11.6)
  - The Kiroween costume theme, with and without blood imagery (Req 7.9)
  - Error states from the "Error Handling" table
  - Layout at the largest Dynamic Type sizes

## Task Dependency Graph

```json
{
  "waves": [
    { "id": 0, "tasks": ["1.1", "1.2", "1.3"] },
    { "id": 1, "tasks": ["2.1", "3.1", "4.4", "4.7", "4.10", "4.16", "7.1"] },
    { "id": 2, "tasks": ["2.2", "2.3", "2.4", "2.12", "3.2", "3.3", "4.1", "4.5", "4.8", "4.9", "4.11", "4.12", "4.13", "4.17", "4.18", "7.2", "7.4", "7.8"] },
    { "id": 3, "tasks": ["2.5", "2.6", "2.7", "2.8", "2.9", "2.10", "2.11", "2.13", "2.14", "2.15", "3.4", "3.5", "4.2", "4.3", "4.6", "4.14", "6.1", "8.1"] },
    { "id": 4, "tasks": ["4.15", "6.2", "6.3", "6.6", "6.10", "8.2"] },
    { "id": 5, "tasks": ["6.4", "6.5", "6.7", "6.8", "7.7", "8.3", "8.4", "8.5", "8.6", "8.7", "8.11", "8.12", "8.13", "8.18"] },
    { "id": 6, "tasks": ["6.9", "7.5", "7.6", "8.10"] },
    { "id": 7, "tasks": ["7.3"] },
    { "id": 8, "tasks": ["7.9"] },
    { "id": 9, "tasks": ["8.8", "8.9"] },
    { "id": 10, "tasks": ["8.14", "8.15"] },
    { "id": 11, "tasks": ["9"] },
    { "id": 12, "tasks": ["10.1", "11.1"] },
    { "id": 13, "tasks": ["10.2", "11.2"] },
    { "id": 14, "tasks": ["12"] }
  ]
}
```

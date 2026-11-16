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
  - [ ]* 4.2 Write property test for projection leakage
    - **Property 20: Projection leaks nothing outside enabled categories**
    - **Validates: Requirements 8.1, 8.5, 8.6, 8.7**
  - [ ]* 4.3 Write property test for withheld equals empty
    - **Property 21: Withheld looks the same as empty**
    - **Validates: Requirements 8.10**
  - [x] 4.4 Implement `ShareCrypto`
    - `seal` and `open` with padding to 4 KiB buckets, HPKE wrap and unwrap, `inviteMAC` using PBKDF2 and HKDF
    - _Requirements: 9.2, 8.17_
  - [ ]* 4.5 Write property test for sealing and key wrapping
    - **Property 23: Sealing round-trips and fails closed**
    - **Validates: Requirements 9.2**
  - [ ]* 4.6 Write property test for preview equals upload
    - **Property 22: Preview equals what the Viewer receives**
    - **Validates: Requirements 8.8**
  - [x] 4.7 Implement the invite state machine
    - `InviteState`, `InviteEvent`, `step` with 7-day expiry, three rejected binds, owner decline and approval
    - _Requirements: 8.4, 8.17, 8.18_
  - [ ]* 4.8 Write property test for invite state
    - **Property 24: Invites are single-use, expiring and bounded**
    - **Validates: Requirements 8.4, 8.18**
  - [ ]* 4.9 Write property test for invite binding
    - **Property 25: Invite binding requires the code**
    - **Validates: Requirements 8.17**
  - [x] 4.10 Implement `GrantLedger` and `Authorizer`
    - Ops: add, setCategories, remove, stopAll, deleteAccount; `canRead`; owner-only snapshot write; no alert events on removal
    - _Requirements: 8.2, 8.9, 8.11, 8.13, 8.15, 8.16_
  - [ ]* 4.11 Write property test for revocation
    - **Property 26: Revocation removes access**
    - **Validates: Requirements 8.2, 8.9, 8.13, 8.15**
  - [ ]* 4.12 Write property test for silent removal
    - **Property 27: Removal produces no notice**
    - **Validates: Requirements 8.16**
  - [ ]* 4.13 Write property test for the write authorizer
    - **Property 29: Only the grant owner can write**
    - **Validates: Requirements 8.11**
  - [x] 4.14 Implement `ViewerCache`
    - Events syncOK, syncEmpty, offline; keep connection and last known owner name after syncEmpty; ignore older `seq`
    - _Requirements: 8.9, 8.16, 12.3_
  - [ ]* 4.15 Write property test for the viewer cache
    - **Property 28: Viewer cache follows the last sync**
    - **Validates: Requirements 8.9, 8.16, 12.3**
  - [x] 4.16 Implement the `DeleteSaga` reducer
    - Phases Intact, LocalErased, AwaitingServer, Erased; `dataVisible`; identity key kept until server confirmation
    - _Requirements: 9.7, 9.10_
  - [ ]* 4.17 Write property test for the delete saga
    - **Property 33: Delete hides data at once and always finishes**
    - **Validates: Requirements 9.7, 9.10**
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
  - [ ] 7.1 Implement the Sharing Service
    - Endpoints from the design, conditional writes for invite binding, grant generation bump, idempotent staged `DELETE /account`, generic invite errors, 403 for non-owner snapshot writes, silent push without alert text
    - Stores only ciphertext and the listed metadata
    - _Requirements: 8.4, 8.9, 8.11, 8.15, 8.16, 8.17, 9.2, 9.7_
  - [ ]* 7.2 Write service tests and fixture replay
    - Replay the shared transition fixtures against the service, check the Viewer `PUT snapshot` returns 403
    - _Requirements: 8.4, 8.11_
  - [ ] 7.3 Implement `SyncClient`
    - Account creation and challenge login, invite create, redeem, approve, reject, snapshot upload and fetch with ETag, `seq` replay protection, push token registration with polling fallback
    - _Requirements: 8.4, 8.9, 8.17, 8.18, 12.2_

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
  - [ ] 8.8 Build Circle, Add a person, Preview, Invite and person detail
    - Circle list, approval card with name and four-digit check code, Decline, category switches all off by default, preview before and after invite, remove person, "Stop all sharing" with confirmation
    - _Requirements: 8.1, 8.2, 8.3, 8.5, 8.6, 8.8, 8.9, 8.13, 8.14, 8.15, 8.16, 8.17, 8.18_
  - [ ] 8.9 Build viewer-only mode and "Shared with me"
    - Invite link handling, code entry, display name, check code, waiting for approval, single-destination UI with no `LogStore`, offline banner, checking state, empty card, "Start tracking"
    - _Requirements: 8.10, 8.11, 8.12, 8.16, 12.3, 12.4_
  - [x] 8.10 Build Settings
    - Word, themes, built-in tracker toggles, reminders, app lock, pause predictions, export, privacy summary of at most 200 words including the lost-phone statement, delete everything with "cannot be undone" and the offline "sharing has not ended" message
    - _Requirements: 1.8, 3.2, 4.7, 7.2, 9.4, 9.6, 9.8, 9.9, 9.10, 10.1, 10.2, 10.4, 10.5_
  - [x] 8.11 Build the lock screen and task-switcher shield
    - _Requirements: 9.4, 9.5_              
  - [x] 8.12 Schedule local notifications from `planReminders`
    - Request permission only when the user turns reminders on, reschedule on state changes
    - _Requirements: 10.1, 10.2, 10.3, 10.5, 10.6_
  - [ ]* 8.13 Build the Kiroween costume theme
    - Selected by default in the hackathon build, inside-app look only, same allow-list, contrast, touch-target and Reduce Motion rules, no change to app icon, name or default reminder text
    - _Requirements: 7.9, 7.4, 10.3, 11.5, 11.6, 11.7_
  - [ ]* 8.14 Write UI and copy unit tests
    - Copy lint for banned terms, four navigation destinations, Circle within two taps of Today, defaults (themes at least four, sexual trackers off), onboarding at most four screens with skips, calendar mark shapes distinct, 600 ms animation cap
    - _Requirements: 1.1, 3.8, 5.2, 7.1, 7.3, 8.14, 11.3, 11.4, 11.5, 11.9_

- [ ] 9. Checkpoint - Ensure all tests pass
  - Ensure all tests pass, ask the user if questions arise.

- [ ] 10. Wiring and integration
  - [ ] 10.1 Wire the app together
    - App composition for `.tracker` and `.viewerOnly` modes, store to view models to screens, projection to outbox to `SyncClient`, delete executor to settings, notifications to state changes
    - Confirm the app contacts only the Sharing Service host and links no analytics or advertising SDK
    - _Requirements: 8.12, 9.3, 12.1, 12.2_
  - [ ]* 10.2 Write integration tests
    - Two simulators against a local service: invite, approve, share, remove, cache cleared within one minute in the foreground
    - Offline Viewer keeps data then clears on reconnect; delete in airplane mode, with server failure, with local failure and with kills at each step; viewer-only install creates no `LogStore`; airplane-mode logging, calendar, insights and predictions
    - _Requirements: 8.4, 8.9, 8.12, 9.7, 9.10, 12.1, 12.3_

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
- Open design items still needing design work before their screens are final: Insights and Settings layouts, dark appearance, error states, and the Kiroween costume artwork

## Task Dependency Graph

```json
{
  "waves": [
    { "id": 0, "tasks": ["1.1", "1.2", "1.3"] },
    { "id": 1, "tasks": ["2.1", "3.1", "4.4", "4.7", "4.10", "4.16"] },
    { "id": 2, "tasks": ["2.2", "2.3", "2.4", "2.12", "3.2", "3.3", "4.1", "4.5", "4.8", "4.9", "4.11", "4.12", "4.13", "4.17", "4.18"] },
    { "id": 3, "tasks": ["2.5", "2.6", "2.7", "2.8", "2.9", "2.10", "2.11", "2.13", "2.14", "2.15", "3.4", "3.5", "4.2", "4.3", "4.6", "4.14", "6.1", "8.1"] },
    { "id": 4, "tasks": ["4.15", "6.2", "6.3", "6.6", "6.10", "7.1", "8.2"] },
    { "id": 5, "tasks": ["6.4", "6.5", "6.7", "6.8", "7.2", "8.3", "8.4", "8.5", "8.6", "8.7", "8.11", "8.12", "8.13"] },
    { "id": 6, "tasks": ["6.9", "7.3", "8.10"] },
    { "id": 7, "tasks": ["8.8", "8.9"] },
    { "id": 8, "tasks": ["8.14", "10.1"] },
    { "id": 9, "tasks": ["10.2", "11.1"] },
    { "id": 10, "tasks": ["11.2"] }
  ]
}
```

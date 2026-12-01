# CycleCore

The app's pure logic: cycle derivation, prediction, insights, copy, reminders, sharing projection and crypto, export, and the sharing state machines. This page is for developers new to the package. It covers the rules every file follows, where things are, which types the app runs and which are only specifications, and the names that must never change.

As built on 28 November 2026. The design and its reasons are in [`.kiro/specs/we-want-to-build-an/design.md`](../../.kiro/specs/we-want-to-build-an/design.md), mostly under "CycleCore (pure)". Each source file names the design section it follows in its header comment.

## The purity rule

Every file in `Sources/CycleCore` follows three rules (`CycleCore.swift`):

- No UI frameworks: no UIKit, SwiftUI or AppKit.
- No I/O: no files, network, user defaults, Keychain or console output.
- No clock: today (`LocalDay`) and the current moment (`Date`) are always parameters.

`PurityTests` enforces this. It scans the library sources with comments removed and fails on a banned import (UIKit, SwiftUI, AppKit, WatchKit, Network, OSLog, os), a clock read (`Date()`, `Date.now`, `ContinuousClock` and others), file or network APIs, `UserDefaults`, `SecItem…`, `ProcessInfo` or `print`. If a new way to reach the clock or the outside world shows up, add a pattern there.

The library target has no dependencies. SwiftCheck 0.12.0 is used only by the tests (`Package.swift`).

## Where things are

| Area | Files |
|---|---|
| Derivation | `Derive.swift` (`derive`, cycles, current cycle day), `Prediction.swift`, `Insights.swift`, `CalendarMarks.swift`, `PauseOffer.swift` |
| Copy and wording | `Lexicon.swift` (the user's word, `render`, `isReserved`), `CopyCatalogue.swift` (every user-facing string), `Reminders.swift` (reminder plan and discreet default text), `ViewerReminders.swift` |
| Data | `CycleTypes.swift` (raw and derived value types), `Trackers.swift`, `LocalDay.swift`, `ExportCodec.swift` |
| Sharing | `ShareCategory.swift`, `Projection.swift` (`project`), `ViewerSnapshot.swift`, `ShareCrypto.swift`, `ViewerCache.swift` |
| Specifications only (see below) | `InviteStateMachine.swift`, `GrantLedger.swift`, `Authorizer.swift`, `SharingIdentifiers.swift` (`AccountID`; `GrantID` is also used by the app) |
| Delete everything | `DeleteSaga.swift` |

What goes over the wire, and how it is encrypted, is in [`docs/sharing-protocol.md`](../../docs/sharing-protocol.md).

## Runtime code and specifications

Most of CycleCore runs in the app. Three files don't.

**Specifications only.** `InviteStateMachine.swift` (`InviteState`, `step`), `GrantLedger.swift` (`GrantLedger`, `GrantOp`, `GrantEffect`) and `Authorizer.swift` (`Authorizer.canWriteSnapshot`) have no callers in the app. `AccountID` has none either.

- Editing them changes no app behaviour. They are executable specifications of rules that the Sharing Service enforces with DynamoDB conditional writes (`Services/sharing/src/store.ts`).
- The rules are also written down as JSON in [`fixtures/transitions/`](../../fixtures/transitions/README.md). The Swift tests replay the fixtures against these types (`InviteFixtureTests`, `GrantLedgerFixtureTests`). The service tests replay the same files against the real handler and DynamoDB Local (`Services/sharing/test/fixture-replay.test.ts`). If both pass, the model and the service agree.
- To change a rule, change the fixture first, then this model, then the service, and run both suites.
- `GrantEffect.silentDataChanged` is a model only. The service sends no push; a Viewer learns of a change on its next sync.

**Runtime reducers.** These are pure too, but the app runs them:

| Type | Driven by |
|---|---|
| `DeleteSaga` | `DeleteExecutor` and `DeleteIntentFile` in CycleStore. It is also replayed against `fixtures/transitions/delete-saga.json`. |
| `ViewerCache` | `ViewerStore` in CycleStore, and `SharedWithMeViewModel` in CycleFeatures. It has no shared fixture. |
| `PauseOfferPolicy` | `TodayViewModel` in CycleFeatures |
| `planReminders`, `planViewerReminder` | `ReminderScheduler` and `ViewerReminderScheduler` in CycleFeatures |
| `project` | `ShareProjection` in CycleStore |
| `ShareCrypto` | `SnapshotSealing.swift`, `SyncClient`, `GrantKeyCheck` in CycleStore |
| `ExportCodec` | `DataExport` in CycleFeatures |

## Names that must never change

These strings are stored, exported, sent to other phones or shared with the service tests. Renaming one breaks existing data or other people's phones.

| What | Why |
|---|---|
| `ShareCategory` raw values | The names in `fixtures/transitions/`, which the service tests read. Cases are declared in the fixtures' order. |
| `BuiltinTracker` raw values and every option's raw value (`FlowLevel` in `CycleTypes.swift`; `PainLevel`, `Symptom`, `Mood` and the rest in `Trackers.swift`) | Storage and export names. They also appear inside sealed snapshots. Reordering cases is safe; renaming is not. |
| `BleedOrigin`, `OfferState` and `DeletePhase` raw values | Stored on the device (`offer_state`, the delete intent's `{"phase", "hasAccount"}`). |
| `ExportSettings` property names, and `ReminderSettings` keys | The export's JSON keys and CSV setting names. |
| `ViewerSnapshot` and everything in it: property names, `CategoryPayload` case names and their associated-value labels, `CyclePhase` raw values | The JSON inside every sealed snapshot. An installed Viewer refuses a copy it can't decode. See "Bumping the snapshot schema" in `docs/sharing-protocol.md`. |
| The `CycleCore.ShareCrypto.*.v1` labels in `ShareCrypto` | HKDF, HPKE and check-code inputs. Both phones must derive the same keys. |
| `ReminderKind.notificationIdentifier` (`reminder.<kind>`) and `ViewerReminderRequest.identifierPrefix` (`viewer-reminder.`) | Identifiers of pending notifications already scheduled on phones. The Viewer prefix must not start with `reminder.`, so the owner's scheduler never removes a Viewer reminder. |

## Prediction in one page

This is what `predict` in `Prediction.swift` does. design.md, "CycleCore (pure)", has the reasons.

**History** (`deriveCycles` in `Derive.swift`):

- A bleed day is a day whose entry has a bleed, spotting and onboarding seed included.
- Each run of consecutive bleed days starts a cycle. A cycle's length is the gap to the next start. The newest cycle is in progress and has no length.
- A full cycle is **valid** when its length is 10 to 90 days (`Cycle.validLengths`) and it shares no day with any pause span, open or closed.

**Prediction.** Let `S` be the newest cycle's start, whatever its origin. A pause never moves `S`.

1. No bleed day with `origin == .user`: `.none(.noUserBleedYet)`. An onboarding seed alone never predicts.
2. Any open pause span, even one dated after today: `.none(.paused)`.
3. `L` is the lengths of the **six newest valid** full cycles (`predictionWindow`). Leaving out an invalid cycle brings in the next older valid one. `n = |L|`.
4. Centre `c`:
   - the mean of `L` rounded half up, in integers: `(2·sum + n) / (2·n)`, so 28.5 gives 29;
   - with `n == 0`, the onboarding typical length, but only if it is 10 to 90;
   - otherwise 28 (`fallbackCycleLength`).
5. Labels, independent of each other: `early = n < 3`, and `irregular = n ≥ 2 && max(L) − min(L) > 7`.
6. Range: `h = 4` when early, else 2. The range is `[S + c − h, S + c + h]`. When irregular it is `[S + min(L) − 1, S + max(L) + 1]` instead.
7. The low end is at least `S + 1`.
8. If today is after the high end: `.later(range, recentLengths: min(L)…max(L))`, with `recentLengths` nil when `n == 0`. Otherwise `.estimate(range, early, irregular)`.

**Insights** (`insights(from:)` in `Insights.swift`) use **every** valid full cycle, not only the six newest, and appear from three. The averages are exact (`Double(sum) / Double(count)`), and the text rounds them half up to whole days.

**Calendar marks** (`calendarMarks`): a bleed day gets `loggedBleed`; a day in the predicted range of `.estimate` or `.later` that is not a bleed day gets `predictedBleed`; any other value on the day, including one from a tracker that is switched off, gets `otherEntry`.

## Tests

From the repo root. If `xcode-select -p` points at the Command Line Tools, prefix with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.

```sh
cd Packages/CycleCore && swift test
cd Packages/CycleCore && xcodebuild test -scheme CycleCore -destination 'platform=iOS Simulator,name=iPhone 17'
python3 fixtures/transitions/check_fixtures.py   # after any change to the shared fixtures
```

- The fixture tests find `fixtures/transitions/` from their own path with `#filePath`. Don't copy the fixtures into the package.
- `CopyLintTests` checks every string in `CopyCatalogue.swift` for gendered wording, fertility and pregnancy wording, prompts to take a test, streak and guilt wording, norms and condition names, and that the period word is always a placeholder. Read the writing rules at the top of `CopyCatalogue.swift` before adding copy.
- The Sharing Service tests also read `CopyCatalogue.swift`: `Services/sharing/test/public.test.ts` checks the privacy page against `privacySummaryText` word for word.

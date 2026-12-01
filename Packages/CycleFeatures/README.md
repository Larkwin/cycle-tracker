# CycleFeatures

The app's view models, and the composition that builds and runs them from launch to delete everything. This is for developers working on screens, sharing, reminders or the app's start-up.

Each file opens with a header comment explaining its decisions. This README gives the parts that span files.

As built on 28 November 2026.

## Where it sits

- **Depends on:**
  - CycleCore: pure rules, no I/O, no clock;
  - CycleStore: the encrypted database, the Keychain, `SyncClient`, `ViewerStore` and `Outbox`.
- **Used by:** the app target, `CycleTracker/`. SwiftUI views live there, not here.
- **CycleTheme is not a dependency.** The app passes Shuffle's pick in as a `CostumeShuffler` (`CostumeShuffler.live` in CycleTracker/App/CostumeShuffler+Live.swift).
- **Why a package:** so its tests run with `swift test` on the Mac against a real encrypted store, with no simulator. macOS is listed in `Package.swift` only for that.
- SwiftCheck is used by the test target only.
- Every view model is a `@MainActor @Observable` class. "Today" comes from a `DayClock`, which tests replace.

## Files

| Group | File | What it holds |
|---|---|---|
| Composition | `AppComposition.swift` | `AppEnvironment`, `AppSession`, `ViewerOnlySession`, `TrackerModels`, `ViewerOnlyModels`, `AppPhase`, `AppComposition` |
| | `DeleteEverything.swift` | `DeleteEverythingPerforming`, `DeleteProgressViewModel` |
| | `CostumeShuffler.swift` | Shuffle's stored value and pick |
| | `DayClock.swift` | "Now" and the time zone |
| | `SampleHistory.swift` | DEBUG-only sample data for `-SampleHistory` |
| Sharing | `SharingSession.swift` | `SharingEnvironment`, `SharingSession` |
| | `CircleViewModel.swift` | The owner's Circle, invites, approval, remove, stop all |
| | `RecipientInviteViewModel.swift` | The recipient's code, name and waiting screens |
| | `SharedWithMeViewModel.swift` | "Shared with me", `ViewerSyncEngine` |
| | `ShareUploadCoordinator.swift` | `ShareChangeDetector`, `ShareUploadCoordinator` |
| | `BackgroundShareSync.swift` | The background refresh task, `SystemProtectedDataAvailability` |
| | `NetworkPathMonitor.swift` | `NetworkPathMonitoring`, `SystemNetworkPathMonitor` |
| Reminders | `ReminderScheduler.swift` | The owner's reminders and the "Turn on reminders" switch |
| | `ReminderCoordinator.swift` | Keeps the owner's reminders in step with the log and the clock |
| | `ViewerReminderScheduler.swift` | A Viewer's "expected soon" reminders |
| | `UserNotificationCenter.swift` | The notification centre protocol, the system one and an in-memory one |
| Screens | `LogViewModel.swift` | `LogState`, logging and undo |
| | `TodayViewModel.swift` | Today's state and actions |
| | `DailyEntryViewModel.swift` | Everything logged for one day |
| | `CalendarViewModel.swift`, `CalendarContent.swift` | The month grid and history |
| | `InsightsViewModel.swift` | Insights |
| | `SettingsViewModel.swift` | Settings, export and the start of delete everything |
| | `OnboardingViewModel.swift` | The four first-run screens |
| Data | `DataExport.swift` | JSON and CSV export files |

## Composition and environment

`AppComposition` is the launch state machine. `CycleTracker/ContentView.swift` makes one with `AppEnvironment.live(costumeShuffler:prepareStore:backgroundSync:viewerReminderTestDelay:)`. Tests make one with `AppEnvironment(...)` and fakes.

| `AppEnvironment` field | In the app | In tests (`Device` in AppCompositionTests.swift) |
|---|---|---|
| `makeDeleteExecutor` | `DeleteExecutor.live(server:)` with `SharingEnvironment.accountDeleter`, or `NoSharingAccount` without a service | A `DeleteExecutor` on the test folder, `NoSharingAccount`, no jitter |
| `openDatabase` | `StoreBootstrap.live().open()` | `StoreBootstrap` on the test folder, with an in-memory install marker |
| `makeAppLock` | `AppLock.live()` | `AppLock` with stub biometrics, a manual clock and a 1,000-iteration hasher |
| `makeStore` | `GRDBLogStore` | `GRDBLogStore`, counted |
| `makeNotificationCenter` | `SystemUserNotificationCenter` | `InMemoryUserNotificationCenter` |
| `clock` | `DayClock.system` | `TestClock`: 16 November 2026, 09:00, Europe/London |
| `notificationCenter` | `NotificationCenter.default` | Its own `NotificationCenter`, so tests post day and clock changes |
| `exportWriter` | `TemporaryExportFileWriter()` (`tmp/Export/`) | `TemporaryExportFileWriter` in the test folder |
| `prepareStore` | DEBUG: `DebugLaunchOptions.prepareStore` (sample history, `-Theme`). Release: nothing. | Nothing |
| `serviceHost` | The Sharing Service's host | `sharing.example`, or the fake service's host |
| `sharing` | `SharingEnvironment.live(backgroundSync:)` | nil, or a `SharingEnvironment` on a `SharingStubService` |
| `costumeShuffler` | `CostumeShuffler.live` | `CostumeShuffler.inOrder` |

`SharingEnvironment.live(backgroundSync:)`:

- reads the base URL from the Info.plist key `SharingServiceBaseURL`, set from `SHARING_SERVICE_HOST` in Config/*.xcconfig;
- uses `SharingServiceConfiguration.makeSession()`, `KeychainSecretStore`, `SystemNetworkPathMonitor` and `SystemProtectedDataAvailability`;
- schedules background runs with `BackgroundShareSync.schedule()`.

The tests' `Device.sharing(_:)` instead passes:

- the fake service's URL session;
- `FakePathMonitor`;
- `AlwaysAvailableProtectedData`;
- 1,000 PBKDF2 iterations;
- `ImmediateSleeper`.

**With `sharing == nil`** (no base URL in the Info.plist):

- there is no `SharingSession`;
- there is no viewer-only mode, even when `.viewerOnly` is the saved app mode;
- the Circle still shows people, but every service call fails;
- there is no "Shared with me" row.

In the app, `serviceHost` comes from `sharing`, so with no service every invite link is ignored. Tests can set a host without sharing, and then a link stays pending.

**Previews never build `AppComposition`.**

- Views render from content fixtures.
- Where a screen needs a view model, the `*PreviewSupport.swift` files make one directly, on a real encrypted store in a temporary folder with `InMemorySecretStore` and no Sharing Service (for example `CircleLivePreview`).

**Never make `SystemUserNotificationCenter` under `swift test`.** `UNUserNotificationCenter.current()` needs an app bundle and stops a process without one. Use `InMemoryUserNotificationCenter`.

## Launch phases and the app mode

The `AppComposition` header gives the full start-up order. The delete resume, the first-launch cleanup and the Keychain side are in [security-model.md](../../docs/security-model.md).

| `AppPhase` | Shows |
|---|---|
| `launching` | Nothing: resuming a delete, opening and reading the store |
| `unavailable` | A neutral retry screen. The Keychain couldn't be read, usually because the phone is locked. Retried when the scene becomes active. |
| `deleting` | The delete progress screen, until "Start again" |
| `onboarding` | First run in tracker mode |
| `tracker` | The four tabs |
| `viewerOnly` | "Shared with me" and the recipient's screens, with no `LogStore` |

The mode at launch comes from `AppComposition.openViewerOnlySessionIfNeeded(database:lock:)`. It reads `AppModeRecord` straight from `settings`:

| `settings.app_mode` | `onboarding_completed_day` set | Invite link opened, or a recipient's invite open | Result |
|---|---|---|---|
| `viewerOnly` | Any | Any | Viewer-only mode, saved |
| `tracker` | Yes | Any | Tracker mode. A link shows over the tabs. |
| `tracker` | No | Yes | Viewer-only mode, not saved |
| `tracker` | No | No | Onboarding |

- `.viewerOnly` is saved when the first connection is added, through `SharingSession.onConnectionAdded`.
- `.tracker` is saved by "Start tracking" (`AppComposition.startTracking()`).
- `OnboardingViewModel` writes `onboarding_completed_day` last, so a half-written onboarding is never read as finished.

**Costume with Shuffle:**

- `AppComposition.resolveCostumeShuffle(_:)` stores this launch's variant once per process, after the database opens and before any themed view draws.
- A failed read or write keeps the last pick and is retried at the next launch attempt.
- Settings makes the first pick when Shuffle is chosen with none stored (`SettingsViewModel.selectTheme(_:)`).
- The start-up animation's once-per-launch flag lives on `AppComposition` (`consumeStartUp()`), above the lock, and is not saved.

## The lock rule

**Anything that shows log data or another person's data is built inside an `UnlockedScope`'s `make` closure (Req 9.5).** That means:

- `OnboardingViewModel`;
- `TrackerModels`, which holds Log, Today, Calendar, Insights and Circle;
- `ViewerOnlyModels`.

When the app lock shuts they are dropped. Each unlock builds fresh ones. The daily entry, Settings, "Shared with me" and recipient view models are made from those models and held by screens under the lock gate, so they go too.

**Services with no screen state live on `AppSession` or `ViewerOnlySession` and keep running while the app is locked.** They are the `ReminderCoordinator`, the upload coordinator, the Viewer reminders and the background task's participants.

Sharing's view of this, including the phone lock, is in [sharing-lifecycle.md](../../docs/sharing-lifecycle.md), "What runs while the app is locked".

## One owner for the shared `LogViewModel`

- `TrackerModels` makes one `LogViewModel`. Today and the Calendar wrap it with `runsLog: false`, and `InsightsViewModel` never runs it.
- `TrackerModels` runs it from when the scope makes it until it is dropped (`startFollowing(changesOn:)`).
- It moves it to a new day on the system's time zone, clock and day change notifications, and on `AppComposition.sceneBecameActive()`.
- All three screens read one `LogState`, so they always change together (Req 2.6, 2.8).
- If you add a screen that reads the log, wrap the shared model. Don't run it a second time.

## Taps show at once: pending edits

Today, the daily entry, Settings and the Circle's category switches use the same pattern (Req 11.8):

- A tap records a pending edit laid over the store's latest value, so the screen changes before the write finishes.
- A failed write drops its edit, so the screen goes back to what is stored, and shows "Couldn't save, try again".
- The daily entry, Settings and the Circle run their writes one at a time, in tap order.

When a pending edit is dropped differs by screen:

| View model | A pending edit is dropped |
|---|---|
| `TodayViewModel` | At the first new store value after its write returned |
| `DailyEntryViewModel` | When a store value has it, or after more than 3 values that don't (`staleValueLimit`) |
| `SettingsViewModel` | When a store value has it, or after more than 3 values that don't (`staleValueLimit`) |
| `CircleViewModel` | When a store value has it, or at the third value that doesn't |

Other timers:

- the undo after logging: 6 s (`UndoToken.window`);
- the text autosave in Settings: 1 s after the last keystroke (`SettingsViewModel.defaultTextSaveDelay`);
- the note autosave in the daily entry: 1 s (`DailyEntryViewModel.defaultNoteSaveDelay`).

Each view model takes a `sleep` closure that tests end by hand.

## Owner reminders

- **Who:** `ReminderScheduler` schedules what CycleCore's `planReminders` plans, and `ReminderCoordinator` keeps it in step. Both exist in tracker mode and onboarding only; viewer-only mode makes neither.
- **One scheduler:** the app has one `ReminderScheduler`, on `AppSession`. The coordinator and Settings share it (`TrackerModels.makeSettings()`).
- **When it re-plans:**
  - for every value the store emits;
  - on `ReminderCoordinator.clockChangeNotifications` (time zone, clock and day changes);
  - when the app becomes active, which also catches notifications turned on or off in iOS Settings.
- **Permission:** asked only by `ReminderScheduler.turnOnReminders()`, from Settings' "Turn on reminders" switch. If the user declines, or notifications are off in iOS Settings, the switch stays off.
- **When reminders are pending:** only while the switch is on and iOS reports `.allowed`.
- **A pass:**
  - makes the pending requests whose identifiers start `reminder.` match the plan, and leaves other identifiers alone;
  - is skipped when the plan and the time zone equal the last complete pass;
  - runs one at a time; a call during a pass waits for one more pass.
- **Time zones:**
  - Daily reminders have an hour and minute and no calendar, so they fire at that wall-clock time in any zone.
  - "Expected soon" has a Gregorian date and time. iOS fixes its zone when the request is added, so a pass in a new zone adds it again.
- **Content:** the body only, with the default sound. No title, badge or user info.
- **Delete everything:** `ReminderScheduler.removeAllReminders()` removes every pending request, so the Viewer reminders go too. It never lists them first: where the app has never asked iOS anything about notifications, the list can go unanswered for more than 40 seconds (seen on a new simulator).
- **Viewer reminders:** see design.md, "Viewer reminders", and `ViewerReminderScheduler`. They use the prefix `viewer-reminder.`, run in both modes and belong to `SharingSession`.

## Delete everything

Settings and the composition share the work, in this order:

1. `SettingsViewModel.deleteEverything(passcode:)` checks the passcode when the app lock is on, using `AppLock.changePasscode(current:to:)` with the same code.
2. Settings stops pending text saves and removes every reminder.
3. `AppComposition.deleteEverything()` stops the services and the shared log, removes and suspends the Viewer reminders, shows the delete progress screen and calls `DeleteExecutor.confirm(closing:)`.
4. If `confirm` throws, the same session is started again and Settings schedules the reminders again.
5. Otherwise Settings removes every reminder once more.
6. "Start again", once everything is erased, launches with a new `AppLock` and shows onboarding.

Viewer-only mode does the same with no `LogStore` and no `ReminderScheduler`. For the executor's saga, see design.md, "Delete everything".

## Sharing

[sharing-lifecycle.md](../../docs/sharing-lifecycle.md) has:

- the whole flow, from invite to removal, with the type and method for each step;
- the rule that screens poll through `SharingSession.poll(_:)` and `SharingSession.watch(_:)`;
- every poll, timer and upload trigger;
- the known gaps.

## Tests

```sh
cd Packages/CycleFeatures && swift test
```

The tests need no network and no simulator.

| Helper | File | What it gives |
|---|---|---|
| `Device` | AppCompositionTests.swift | One simulated install kept across launches: a temporary folder for the database and delete intent, a Keychain in memory, a notification centre in memory, a fixed clock. `makeComposition(serviceHost:sharing:costumeShuffler:)` makes a composition on it. |
| `SharingStubService` | SharingStubService.swift | A fake Sharing Service behind a `URLProtocol`, with its own host per test. SharingWiringTests and ViewerOnlyFlowTests use it. |
| `FakePathMonitor`, `makeDatabase(_:)` | ShareSyncTestSupport.swift | A network path the test switches, and a database with no `LogStore` |
| `makeEncryptedStore(_:)`, `TestClock`, `CostumeShuffler.inOrder` | TestSupport.swift | A real `GRDBLogStore` on a temporary encrypted database, a clock the test moves, and a predictable Shuffle |
| `InMemoryUserNotificationCenter` | UserNotificationCenter.swift (in the library) | Notification permission and pending requests in memory |

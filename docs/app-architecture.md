# App architecture

This covers the iOS app target in `CycleTracker/`: how it launches, how it chooses what to show, how screens are reached, how the lock and privacy shield cover them, and how an invite link reaches the app. It is for developers who are new to the code. The rules for writing a screen are in [`ui-conventions.md`](ui-conventions.md).

As built on 28 November 2026.

Related documents:

- [`security-model.md`](security-model.md): the lock rules (passcode, lockout, biometrics, Keychain).
- [`sharing-protocol.md`](sharing-protocol.md) and [`sharing-lifecycle.md`](sharing-lifecycle.md): what the invite flow does once a link is open.
- `Packages/*/README.md`: the four Swift packages the app is built on.
- [`.kiro/specs/we-want-to-build-an/design.md`](../.kiro/specs/we-want-to-build-an/design.md): requirements-level design, screen by screen.
- `docs/architecture.txt` is a transcript of the 16 November 2026 scoping session. It is kept as a record. It does not describe the current architecture.

## Code map

The app target holds the views, plus a few models that only the app needs: the lock screen's, the passcode flow's, the delete confirmation's (`SettingsDeleteConfirmModel`), the start-up player's and `NotificationTaps`. The other view models, the store, crypto and themes live in the packages.

| Path | What it holds |
|---|---|
| `CycleTrackerApp.swift` | `@main`. Registers the background sync task and the notification delegate, and applies `Theme.default`. |
| `ContentView.swift` | Owns the `AppComposition` and calls `launch()`. Sits at the folder root. |
| `AppLockGate.swift` | The lock boundary at the app root. Sits at the folder root, not in `Lock/`. |
| `App/` | `AppRootView` (one screen per phase), `TrackerRootView` (the tabs, the navigation stack, the sheets, the start-up animation), `NotificationTaps`, `StartupUnavailableView`, `CostumeShuffler+Live.swift`, and `SampleHistoryLaunch.swift` (`DebugLaunchOptions`, DEBUG only). |
| `Lock/` | The lock screen (`LockScreenView`, `LockScreenModel`), the passcode flows (`PasscodeFlowView`, `PasscodeFlowModel`, `PasscodeEntry`), the shields (`LockShieldView`, `SceneShield`) and `LockText`. |
| `Onboarding/` | `OnboardingFlow` and its four steps, with their fields. |
| `Today/` | `TodayScreen`, `TodayView`, the hero, the flow card, the pause offer card and `MoreReasonsSheet`. |
| `DailyEntry/` | `DailyEntryScreen`, `DailyEntryView` and the tracker cards (`DailyEntryCards.swift`, `EntryCard.swift`, `EntryControls.swift`). |
| `Calendar/` | `CalendarScreen`, `CalendarView`, `CalendarMonthCard`, `CalendarDayMark` and `CalendarHistorySection`. |
| `Insights/` | `InsightsScreen`, `InsightsView`, the stat cards and the range strip. |
| `Circle/` | The Circle tab and the screens pushed from it: `CircleScreen`, `AddPersonScreen`, `CirclePreviewScreen`, `CircleInviteScreen` (in `CircleInviteView.swift`), `PersonDetailScreen`. `CircleComponents.swift` holds the back link, the page layout and `SheetShield`. |
| `Viewer/` | `ViewerOnlyRootView`, "Shared with me" (`SharedWithMeScreen`), the recipient's invite screens (`RecipientInviteScreen`, `RecipientInviteHost`) and `ViewerReminderPage`. |
| `Settings/` | `SettingsScreen` (a sheet with its own stack), `SettingsView`, the word, trackers and reminders pages, the theme picker, the delete confirmation and progress screens, and the export share sheet. |
| `Shared/` | Views used by more than one feature: `ViewerSnapshotCard` (Circle's preview and "Shared with me"), `WordPicker` (onboarding and Settings), `PrivacySummaryView` (onboarding and Settings). |
| `Components/` | Design-system pieces: cards, chips, pills, buttons, `ScreenHeader`, `FloatingTabBar` (with `AppTab`), `UndoToast`, `SavedIndicator`, `WrapLayout`, and others. Most files start with a usage example. |
| `StartUp/` | The costume start-up player and the Today dressing. `StartUpPreview.swift` and `StartUpTestSequence.swift` are DEBUG only. |
| `Assets.xcassets` | The app icon (light and dark) and the accent colour. |

Outside the folder:

- `Config/` holds the Info.plist keys that build settings can't generate, the entitlements, and `Debug.xcconfig` and `Release.xcconfig`. The plist sits outside `CycleTracker/` so it is not copied into the bundle as a resource.
- `CycleTrackerTests/` holds the app-hosted tests. See [`ui-conventions.md`](ui-conventions.md), "Testing the app".
- `CycleTracker/` and `CycleTrackerTests/` are file-system-synchronized groups in `CycleTracker.xcodeproj`. A new file in either folder joins its target without editing the project.

## Launch

1. `CycleTrackerApp` registers `BackgroundShareSync` in `init()`, because `BGTaskScheduler` requires registration before launch ends. It sets `NotificationTaps.shared` as the notification centre's delegate, and wraps everything in `.cycleTheme(.default)`.
2. `ContentView` builds the `AppComposition` with `AppEnvironment.live(...)`. In DEBUG it also passes `DebugLaunchOptions.prepareStore` and the Viewer reminder test delay. Its `.task` calls `composition.launch()`, except while the app hosts the unit tests (`DebugLaunchOptions.isHostingUnitTests`).
3. `AppRootView` switches on `composition.phase` (`AppPhase` in `Packages/CycleFeatures/Sources/CycleFeatures/AppComposition.swift`).

| Phase | What shows | Notes |
|---|---|---|
| `launching` | `LaunchingView`: the theme's ground, nothing else | Lasts while a delete resumes, the store opens and one read runs. |
| `unavailable` | `StartupUnavailableView`: "Can't open right now" and "Try again" | Usually the phone is locked and the Keychain can't be read. Nothing is deleted. The composition also retries when the scene becomes active. |
| `deleting` | `SettingsDeleteProgressScreen` | Replaces everything until "Start again". |
| `onboarding` | `OnboardingFlow` inside `AppLockGate` | First run in tracker mode. |
| `tracker` | `TrackerRootView` inside `AppLockGate` | The four tabs. |
| `viewerOnly` | `ViewerOnlyRootView` inside `AppLockGate` | "Shared with me" and the recipient's invite screens. No `LogStore`. |

```mermaid
flowchart TD
    App["CycleTrackerApp: cycleTheme default"] --> Content["ContentView: owns AppComposition"]
    Content --> Root["AppRootView: switch on phase"]
    Root -->|launching| Launching["LaunchingView"]
    Root -->|unavailable| Unavailable["StartupUnavailableView"]
    Root -->|deleting| Deleting["SettingsDeleteProgressScreen"]
    Root -->|onboarding| GateO["AppLockGate"]
    Root -->|tracker| GateT["AppLockGate"]
    Root -->|viewerOnly| GateV["AppLockGate"]
    GateO -->|unlocked| Onboarding["OnboardingFlow"]
    GateT -->|unlocked| Tracker["TrackerRootView: stored theme"]
    GateV -->|unlocked| Viewer["ViewerOnlyRootView: stored theme"]
    GateO -->|locked| Lock["LockScreenView"]
    GateT -->|locked| Lock
    GateV -->|locked| Lock
    Tracker --> Tabs["Today, Calendar, Insights, Circle"]
    Tracker -->|invite link| InviteSheet["RecipientInviteHost in a sheet"]
    Viewer -->|invite in progress| InviteFull["RecipientInviteHost, whole screen"]
    Viewer -->|otherwise| Shared["SharedWithMeScreen"]
```

## How the mode is chosen

`AppComposition.performLaunch` runs once, from `launching` or `unavailable`:

1. Builds the delete executor and calls `resume()`. Anything other than `.intact` moves to `deleting`.
2. Opens the database.
3. `resolveCostumeShuffle`: with Costume with Shuffle chosen, picks this launch's variant and stores it before anything themed is drawn. Once per process.
4. Makes the `AppLock`.
5. `openViewerOnlySessionIfNeeded` decides viewer-only mode. It returns nil, meaning tracker mode, when the app has no Sharing Service configured. Otherwise:
   - a saved app mode of `.viewerOnly` means viewer-only mode;
   - otherwise, finished onboarding means tracker mode;
   - otherwise ("a phone with nothing else on it"), an invite link opened before or during launch, or a recipient's invite in progress, means viewer-only mode.
6. Otherwise opens a tracker session. `OnboardingViewModel.needsOnboarding(settings:)` chooses between `onboarding` and `tracker`.
7. Any error on the way moves to `unavailable`.
8. Finally, `handlePendingInviteLink` stores and shows a link opened during launch.

```mermaid
flowchart TD
    Start["launch"] --> Delete{"delete in progress?"}
    Delete -->|yes| Deleting["deleting"]
    Delete -->|no| Saved{"saved app mode is viewerOnly?"}
    Saved -->|yes| ViewerOnly["viewerOnly"]
    Saved -->|no| Finished{"onboarding finished?"}
    Finished -->|yes| Tracker["tracker"]
    Finished -->|no| Invite{"invite link opened, or recipient invite in progress?"}
    Invite -->|yes| ViewerOnly
    Invite -->|no| Onboarding["onboarding"]
```

The mode can change after launch:

| Trigger | Change | Where |
|---|---|---|
| Onboarding stores its answers | `onboarding` to `tracker` | `AppComposition.finishOnboarding` |
| An invite link opens while onboarding is unfinished | `onboarding` to `viewerOnly` on the same database, without saving the mode. If the Keychain can't be read, the phone stays in onboarding and the next launch opens viewer-only mode. | `handlePendingInviteLink` |
| The first connection is added in viewer-only mode | `.viewerOnly` is saved as the app mode | `watchConnections`, `ViewerOnlySession.saveMode` |
| "Start tracking" | Saves `.tracker`, then shows onboarding, or the tabs if onboarding finished before. Connections stay. | `startTracking`, `leaveViewerOnly` |
| "Remove this invite" on a phone with nothing else on it | Shows the next recipient's invite if there is one; otherwise back to the new-install start screen | `removeRecipientInvite`, `leaveViewerOnly` |
| Delete everything | `deleting`, then "Start again" gives a fresh store, a new lock and onboarding | `deleteEverything`, `startAgain` |

## Model lifetimes

- Each locked phase carries an `UnlockedScope`. Its `make` closure builds the models only while the app is unlocked. When the lock shuts, the scope drops them and `AppLockGate` drops the view subtree, so `@State` view models go too.
- Tracker mode's `TrackerModels` holds the models that live as long as the scope: `log`, `today`, `calendar`, `insights` and `circle`.
- Screens opened on demand get a fresh model from a `make` method, held by the route or request that opened them and dropped with it:

| Factory | Held by | Dropped when |
|---|---|---|
| `TrackerModels.makeDailyEntry(for:)` | `DailyEntryRoute` | The entry is popped |
| `TrackerModels.makeSettings()` | `SettingsRequest` | The Settings sheet closes |
| `TrackerModels.makeSharedWithMe()` | `SharedWithMeRoute` | The screen is popped |
| `TrackerModels.makeRecipientInvite(_:)` / `ViewerOnlyModels.makeRecipientInvite(_:)` | `RecipientInviteHost` (`@State`, one per route through `.id(route)`) | The invite closes |
| `ViewerOnlyModels.makeSettings()` | `ViewerSettingsRequest` | The Settings sheet closes |

- `ViewerOnlyModels.sharedWithMe` lives as long as the scope.
- The lock screen's own models (`LockScreenModel`, `PasscodeFlowModel`) live in the app target. `LockScreenModel` holds only the `AppLock`.

## Scene phase

These places watch the scene phase:

- `AppLockGate` forwards every phase to `AppLock.scenePhaseChanged(to:)`, including the first (`initial: true`). An unknown future phase counts as inactive.
- `AppRootView` forwards `.active` to `AppComposition.sceneBecameActive()` and `.background` to `sceneEnteredBackground()`:
  - On `.active` in `unavailable`, it retries the launch.
  - On `.active` in `tracker`, it refreshes today, the reminders, the uploads and the Viewer reminders.
  - On `.active` in `viewerOnly`, it refreshes the Viewer reminders.
  - On `.active` in any phase, it stores a pending invite link if there is one.
  - On `.background`, it schedules the next background sharing run.
- Screens that poll do so only while the app is active (`scenePhase == .active`): Circle, the owner's invite screen, "Shared with me" and the recipient's waiting screen.
- Other screens react too:
  - `SettingsScreen` saves typed text when the app leaves active, and re-reads system state (notification permission) on `.active`.
  - `DailyEntryScreen` saves a note being typed when the app leaves active.
  - `LockScreenView` passes the phase to `LockScreenModel`.
  - `SettingsDeleteProgressView` retries the server step on `.active`.
  - `TrackerRootView` ends the start-up animation on `.background`.
  - `TodayScreen` and `CalendarScreen` refresh today only when they run the log themselves (`runsLog`), which they don't in the app.

## Navigation in tracker mode

`TrackerRootView` owns navigation. Screens never push by themselves; they call closures it passes in. A screen may present its own local sheets (see "Other sheets").

- **One `NavigationStack`** for the whole tab container. The system navigation bar is hidden everywhere, and each screen draws its own header or back link.
- **The four tabs are built once and kept.** Only the selected one shows; the others take no taps and are hidden from VoiceOver. Switching keeps each tab's scroll position and the Calendar's month.
- **The floating tab bar** is part of the stack's root, so pushed screens have none.
- **Pushed screens** are cases of the private `TrackerRoute` enum:

| Route | Screen | Opened from |
|---|---|---|
| `dailyEntry` | `DailyEntryScreen` | Today's "Fill in today" (back link "Today"), or a Calendar day (back link "Calendar") |
| `addPerson` | `AddPersonScreen` | Circle's "Add a person" |
| `preview(.draft)` / `preview(.person(id))` | `CirclePreviewScreen` | Add a person, or person detail |
| `invite(_, returnsToCircle:)` | `CircleInviteScreen` | Add a person or Preview (`true`: "Done" returns to Circle); a Circle card or person detail (`false`: "Done" returns to the screen below) |
| `person(id)` | `PersonDetailScreen` | A Circle card |
| `sharedWithMe` | `SharedWithMeScreen` with `.circle(onBack:)` | The "Shared with me" row at the bottom of Circle |

- **Settings is a sheet with its own `NavigationStack`** (`SettingsScreen`). It opens from Today with no page, and from the daily entry's "Manage trackers" on `SettingsPage.trackers`. Its pages (`word`, `trackers`, `reminders`, `privacySummary`) push inside it. "Play start-up" closes it, empties the stack and selects Today; the animation plays once the sheet has gone (`onDismiss`).
- **A tap on a Viewer reminder** sets `NotificationTaps.opensSharedWithMe`. The flag stays set until a screen takes it. `TrackerRootView` watches it with `initial: true`. When it takes the flag, it selects Circle, empties the stack and pushes "Shared with me".
- **An invite link in tracker mode** shows `RecipientInviteHost` in a sheet over the tabs, attached in `AppRootView`. Swiping it away is Close; the invite stays stored.

Other sheets:

| Sheet | Presented by |
|---|---|
| `MoreReasonsSheet` | `TodayView` |
| Stop all sharing confirmation | `CircleScreen` |
| Remove person confirmation | `PersonDetailScreen` |
| `ViewerReminderPage` | `SharedWithMeScreen` |
| `PasscodeFlowView`, `SettingsDeleteConfirmView`, `SettingsShareSheet` (export) | `SettingsScreen` |
| `PrivacySummaryView` | `OnboardingFlow` (Welcome's link) |
| `OnboardingDateSheet` | `OnboardingCycleView` |

## Navigation in viewer-only mode

`ViewerOnlyRootView` has no tab bar and no navigation stack:

- **With an invite in progress** (`AppComposition.recipientInvite`), `RecipientInviteHost` takes the whole screen. Close is offered only once the mode is saved (`ViewerOnlySession.isModeSaved`). Before that there is nothing to go back to.
- **Otherwise** it shows `SharedWithMeScreen` with `.viewerOnly(onOpenSettings:onStartTracking:)`, which adds a Settings button and the "Start tracking" footer.
- **Settings** is a sheet. It has the theme, the app lock, the privacy summary and delete everything, and no tracker sections or export.
- **A tap on a Viewer reminder** needs no navigation here: the screen takes the flag and stays.
- **No start-up animation** plays in this mode.

## App lock and privacy shield, as the UI sees them

The lock's rules (passcode, lockout, biometrics, Keychain) are in [`security-model.md`](security-model.md). This section covers only how the views follow them.

- **When the shield shows:** `AppLock` sets `isShielded` on `.inactive` and `.background`, whether or not a passcode is set, and clears it on `.active`. That covers the task switcher's card and its snapshot, and system prompts such as Face ID.
- **When the lock shuts:** on `.background` once the grace period has passed. The grace period defaults to 0. With no passcode set, `lock()` leaves the app unlocked.
- **`AppLockGate`:**
  - Shows `content(models)` while `UnlockedScope.content` exists, and `LockScreenView` otherwise.
  - While shielded, it hides that content from VoiceOver and draws `LockShieldView` over the whole screen, safe areas included.
  - `LockShieldView` is the theme's `ground` and nothing else: no app mark, no text.
- **`SceneShield`** (in `AppLockGate`'s background):
  - Sheets and full-screen covers sit above the root view, so the gate's own shield can't cover them. `SceneShield` puts `LockShieldView` in a separate `LockShieldWindow` at window level `.alert + 2`.
  - It shows that window while the scene is not active. The window never becomes the key window.
  - When the lock shuts, it dismisses everything the app's window presents, without animation, from inside `lock()`, before the gate drops the content. It keeps the shield up until the dismissal finishes, waiting at most 2 seconds.
  - It works in all three locked phases.
- **Themes:**
  - The lock screen, the shield window, onboarding, `StartupUnavailableView`, `LaunchingView` and `SettingsDeleteProgressScreen` use `Theme.default`. Only `TrackerRootView`, `ViewerOnlyRootView`, and `SettingsScreen` with the sheets it presents, apply the stored theme.
  - Nothing before unlock shows the chosen theme or any data. The lock screen names neither the app's purpose nor the user.
- **Sheets and VoiceOver:**
  - The shield window covers sheets visually. A sheet's own content also needs hiding from VoiceOver while the scene is inactive.
  - `TrackerRootView` and `ViewerOnlyRootView` set the `\.sheetShielded` environment value from `lock.isShielded`.
  - `SheetShield` (in `CircleComponents.swift`) reads that value, hides the sheet's content from VoiceOver and overlays `LockShieldView`.
  - The Settings sheet in `TrackerRootView`, and the invite sheet in `AppRootView`, do the same with an explicit overlay that reads `lock.isShielded` directly.
  - A new sheet in the unlocked tree should use one of the two.
- **Start-up animation:** the player lives inside the gate's unlocked content. Its once-per-launch flag lives above the gate, on `AppComposition`, so locking and unlocking never replays it.

## Invite links

**The URL** is `https://<host>/i#<invite id>.<token>`:

- The invite id is a lower-case UUID. The token is base64url without padding, at least 16 bytes.
- The part after `#` never reaches a server.
- `InviteLink` in `Packages/CycleStore/Sources/CycleStore/InviteLink.swift` is the only code that makes or reads it.
- The owner's phone builds it in `CircleViewModel.makeInvite`, and the invite screen shares it with `ShareLink` (`CircleInviteView.swift`).

**How the host flows through the build:**

| Step | File | What it does |
|---|---|---|
| 1 | `Config/Debug.xcconfig`, `Config/Release.xcconfig` | Set `SHARING_SERVICE_HOST`: SharingDev's API host in Debug, SharingProd's in Release. Set `ASSOCIATED_DOMAINS_MODE` to `?mode=developer` in Debug and empty in Release. |
| 2 | `Config/CycleTracker-Info.plist` | `SharingServiceBaseURL` is `https://$(SHARING_SERVICE_HOST)`. |
| 3 | `Config/CycleTracker.entitlements` | `applinks:$(SHARING_SERVICE_HOST)$(ASSOCIATED_DOMAINS_MODE)`. |
| 4 | `SharingServiceConfiguration.baseURL()` (CycleStore) | Reads the base URL from the Info.plist, in `SharingEnvironment.live`. Its host (`SharingEnvironment.host`) becomes `AppEnvironment.serviceHost`. |
| 5 | `Services/sharing/src/routes/public.ts`, `APPLE_APP_SITE_ASSOCIATION` | Served at `/.well-known/apple-app-site-association`. App id `5T9HH2XGH7.co.larkwin.cycletracker` (team id and bundle id from the Xcode project), path `/i`. |
| 6 | `Services/sharing/src/routes/public.ts`, `INVITE_PARAGRAPHS` | The page served at `/i` when the app isn't installed. It says to install from TestFlight and tap the link again. |

**What the app does with a link:**

- `AppRootView` receives it in `.onOpenURL` and calls `AppComposition.openInviteLink(_:)`. There is no custom URL scheme, and no other URL handler.
- `InviteLink(url:host:)` accepts only `https`, this build's host, no port or user, the path exactly `/i`, no query, and a fragment of a UUID and a token joined by one `.`.
- Anything else is ignored silently. That includes a link for the other build's host: a Debug phone ignores a production link, and the reverse.
- A valid link is held in `pendingInviteLink`, in memory only, never logged, until a session can store it in the Keychain and `invite_local`. A newer link replaces an older one.
- A link to an invite this phone made is not shown.
- Once stored, `recipientInvite` shows the recipient's screens: a sheet in tracker mode, the whole screen in viewer-only mode.

**Trap: the API hosts are written in more places than the xcconfig files.** Redeploying a stack means updating all of these, or the tests fail:

- `Config/Debug.xcconfig` and `Config/Release.xcconfig`
- `CycleTrackerTests/NetworkAllowListTests.swift` (`sharingDevHost`, `sharingProdHost`)
- `CycleTrackerTests/SharingServiceInfoPlistTests.swift` (`sharingDevHost`)
- `Packages/CycleStore/Tests/CycleStoreTests/InviteLinkTests.swift`
- `Packages/CycleStore/Tests/CycleStoreTests/SharingDevIntegrationTests.swift` (`productionHost`, and the example in its header)

Production links open the app only once the phone has fetched the association file through Apple's CDN; Debug builds fetch it from the host directly (`?mode=developer`). The root `README.md`, "Release build against production", covers testing this on simulators.

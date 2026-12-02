# Cycle tracker (Kiroween 2026)

An inclusive, privacy-focused cycle tracking app for iPhone, built for the Kiroween 2026 hackathon.

Three things set it apart from the large existing apps:

- **Cycle first.** No pregnancy mode, no "trying to conceive" goal, no baby content.
- **No assumptions about who you are.** The app never assumes gender, body, partner or relationship shape.
- **You decide who sees what.** Nothing is shared by default. The user picks the people and the categories, and can take access back at any time.

## Try it

For Kiroween judges, and anyone else with an iPhone on iOS 17 or later:

- **Install:** join the TestFlight beta at https://testflight.apple.com/join/rYQy9Fj6. There's no account and no login. The build is 0.1.0 (2), made from commit `e7d7ea6`.
- **Start with the costumes.** After the first-run screens, open Settings, then Theme, then Costume. Pick Elevator, Coffin or Shower and tap "Play start-up": each costume has its own hand-drawn start-up and restyles the whole app. Pick Shuffle and every cold start plays a different one.
- **Give it some history.** A new install has no data, so Today waits for your first log. In Calendar, tap a past day and switch on "Bleed on this day". Four starts about four weeks apart, the last about six weeks ago, put "Later than usual" on Today and fill in Insights.
- **The Circle needs two iPhones.** On the first, Circle, then Add a person: send the link and tell them the code another way. On the second, tap the link, type the code, then approve on the first. Just after installing, wait a minute before tapping an invite link, or it opens in Safari.
- **Known issue:** the invite code field doesn't show its hyphen as you type. Type the 8 characters; the code still works.
- **No iPhone?** https://cycle.lark.win shows every feature, and the demo video is https://youtu.be/DlD2dmnx__0.

## Where things are

- **Requirements:** [`.kiro/specs/we-want-to-build-an/requirements.md`](.kiro/specs/we-want-to-build-an/requirements.md)
- **Decisions, research summary and workflow board:** https://claude.ai/artifact/959YsaejUnAe7f8szxNHQU (ask Ian for access). Add the workflows you want the app to support there.

- **Technical design:** [`.kiro/specs/we-want-to-build-an/design.md`](.kiro/specs/we-want-to-build-an/design.md)
- **Design brief for mockups:** [`docs/design-brief.md`](docs/design-brief.md)
- **Design handoff (direction C, "Dusk"), historical:** [`docs/design-handoff.md`](docs/design-handoff.md). It describes the 13 November mockups. design.md "UI" supersedes it.
- **Research reports:** [`docs/research/`](docs/research/README.md)
- **Build plan and open items:** [`docs/sharing-service/sharing-service-aws-build-plan.md`](docs/sharing-service/sharing-service-aws-build-plan.md) and [`docs/end-of-cycle-checks.md`](docs/end-of-cycle-checks.md)

## For developers

design.md is the specification: what the app does and why. The guides below describe the code as built, and how to change it without breaking a rule a test or a user depends on.

### Code map

| Path | What it holds |
|---|---|
| `CycleTracker/` | The iPhone app target: SwiftUI screens, the app lock gate and the start-up player. |
| `CycleTrackerTests/` | App-hosted tests: screen renders, the lock and shield, appearance, notification taps, the Insights copy lint and the network allow-list. The composition tests are in `Packages/CycleFeatures/Tests`. |
| `Packages/CycleCore/` | Pure Swift with no I/O and no clock: cycle derivation, prediction, insights, copy and the chosen word, share projection, sharing cryptography, and the state-machine specs. |
| `Packages/CycleStore/` | The encrypted store (GRDB and SQLCipher), Keychain secrets, the app lock, delete everything, and the sharing client (`SyncClient`, `Outbox`). |
| `Packages/CycleTheme/` | Themes, colour tokens and contrast rules, type, symbols, motion, and the costume start-up animations. |
| `Packages/CycleFeatures/` | View models, app composition, the sharing session, reminder scheduling, and the delete and export flows. |
| `Packages/GRDB.swift/` | GRDB 7.12.0, vendored and patched to link SQLCipher. |
| `Services/sharing/` | The Sharing Service: TypeScript on Lambda with DynamoDB, plus its CDK infrastructure. |
| `Config/` | Build settings (each build's service host), Info.plist and entitlements. |
| `fixtures/transitions/` | JSON state-machine fixtures, replayed by both the Swift tests and the service tests. |
| `spikes/` | The GRDB and SQLCipher spike that settled the storage choice. |
| `docs/` | Developer guides, design records, research and checklists. |
| `.kiro/` | The Kiro spec: requirements, design and tasks. It must stay at the repo root. |

Packages depend in one direction: `CycleCore` ← `CycleStore` ← `CycleFeatures` ← app, and `CycleCore` ← `CycleTheme` ← app.

### Guides

- **How the app fits together:** [`docs/app-architecture.md`](docs/app-architecture.md). Launch, app modes, the root view, navigation, the lock and invite links.
- **Writing screens:** [`docs/ui-conventions.md`](docs/ui-conventions.md). The screen pattern, copy rules, accessibility, and recipes for a new screen or tracker.
- **Sharing, step by step:** [`docs/sharing-lifecycle.md`](docs/sharing-lifecycle.md). Which object does what from invite to removal, and every timer and trigger.
- **Sharing on the wire:** [`docs/sharing-protocol.md`](docs/sharing-protocol.md). Byte-level formats, the cryptography, the snapshot schema and retries.
- **Security on the phone:** [`docs/security-model.md`](docs/security-model.md). Keychain items, the database key, launch and reinstall, the app lock, and which side enforces each rule.
- **Each package:** [`CycleCore`](Packages/CycleCore/README.md) (purity, prediction, names that must never change), [`CycleStore`](Packages/CycleStore/README.md) (migrations), [`CycleTheme`](Packages/CycleTheme/README.md) (tokens, contrast, adding a theme or costume), [`CycleFeatures`](Packages/CycleFeatures/README.md) (composition, view model patterns, reminders), [`Services/sharing`](Services/sharing/README.md).
- **Costume themes:** [`docs/costume-launch/`](docs/costume-launch/README.md). The design of the three variants and their start-up animations.

## Build and test

Needs Xcode 27.2 or later. The app targets iOS 17. If `xcode-select -p` points at the Command Line Tools, prefix `xcodebuild` with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.

- Pure logic and property tests: `cd Packages/CycleCore && swift test`
- The same tests on the iOS simulator: `cd Packages/CycleCore && xcodebuild test -scheme CycleCore -destination 'platform=iOS Simulator,name=iPhone 17'`
- Encrypted storage (`LogStore` on GRDB and SQLCipher): `cd Packages/CycleStore && swift test`, or the same `xcodebuild test` with `-scheme CycleStore`. `Packages/GRDB.swift` is GRDB 7.12.0 patched to link SQLCipher; regenerate it with `spikes/grdb-sqlcipher/scripts/fetch-grdb-sqlcipher.sh Packages/GRDB.swift` (see `docs/spike-grdb-sqlcipher.md`).
- Themes, colours, type, symbols and motion (`CycleTheme`): `cd Packages/CycleTheme && swift test`, or the same `xcodebuild test` with `-scheme CycleTheme`. The fonts in `Packages/CycleTheme/Sources/CycleTheme/Fonts` are Fraunces, DM Sans, Cormorant Garamond and Bebas Neue under the SIL Open Font License; the licence texts sit beside them, and `FontRegistration.swift` records where each came from.
- View models, app composition and sharing flows (`CycleFeatures`): `cd Packages/CycleFeatures && swift test`, or the same `xcodebuild test` with `-scheme CycleFeatures`.
- App and app tests: `xcodebuild test -project CycleTracker.xcodeproj -scheme CycleTracker -destination 'platform=iOS Simulator,name=iPhone 17'`
- UI tests (the main flows through the running app, and an accessibility audit): the same command with `-scheme "CycleTracker UI Tests"`. Add `TEST_RUNNER_AUDIT_REPORT_PATH=/tmp/accessibility-audit.md` in front to keep the audit's report. See [`docs/ui-conventions.md`](docs/ui-conventions.md), "UI tests".
- Sharing Service: `cd Services/sharing && npm ci && npm test` (needs DynamoDB Local; see [`Services/sharing/README.md`](Services/sharing/README.md)).
- Shared state-machine fixtures: `python3 fixtures/transitions/check_fixtures.py` checks them; the Swift and service tests replay them (see [`fixtures/transitions/README.md`](fixtures/transitions/README.md)).

On every pull request and every push to `main`, GitHub Actions runs the four package `swift test` runs and the app tests on Xcode 27.2, the UI tests in a job of their own beside them, the fixture lint, and the Sharing Service's typecheck and tests against DynamoDB Local in Docker ([`.github/workflows/ci.yml`](.github/workflows/ci.yml)). The UI job puts the accessibility audit's report in the run's summary, and keeps its `.xcresult` bundle for seven days on every run. The packages' simulator runs stay manual. CI needs no secrets and never deploys. When the app tests fail, the run keeps the `.xcresult` bundle as an artifact for seven days.

`main` is protected. A pull request merges only after its three CI jobs, "Swift packages and app", "Sharing Service" and "Transition fixtures", have passed. A direct push to `main` is rejected unless its commit has already passed them, so changes go in through pull requests. No review is needed, and a branch doesn't have to be up to date with `main` before it merges. Repo admins can bypass the rule in an emergency. Force pushes to `main` and deleting it are blocked.

## Test phones: two simulators with sample data

Manual testing uses two simulated iPhones on one Mac:

- **CycleTracker Owner** tracks a cycle and shares it.
- **CycleTracker Viewer** receives the share.

Debug builds talk to the `SharingDev` stack, so sharing between the two works for real, with fake data, and nothing touches production. The step-by-step checklist is the simulator testing guide at https://claude.ai/artifact/4HxVPsmjoJpGEtMC5pexK4 (ask Diya for access).

In Xcode 27.2 simulators appear in **DeviceHub** (`/Applications/Xcode.app/Contents/Applications/DeviceHub.app`). There is no Simulator.app. The commands below need the same `DEVELOPER_DIR` prefix as above if `xcode-select -p` points at the Command Line Tools. `simctl` accepts the phone names in place of device IDs.

### Create the phones (once per Mac)

```sh
xcrun simctl create "CycleTracker Owner" "iPhone 17"
xcrun simctl create "CycleTracker Viewer" "iPhone 17 Pro"
```

With no runtime given, `simctl` uses iOS 27.0. In November 2026 the iOS 27.1 runtime refused to create iPhone 17 devices.

### Run the app on both

**From Xcode:**

1. Choose the scheme **CycleTracker (Sample regular)** and the phone **CycleTracker Owner**, and press Run.
2. Choose the scheme **CycleTracker** and the phone **CycleTracker Viewer**, and press Run again.

Xcode stops the first app when it runs the second. Tap its icon to open it again.

**From the command line:**

```sh
xcodebuild build -project CycleTracker.xcodeproj -scheme CycleTracker -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath DerivedData
APP=DerivedData/Build/Products/Debug-iphonesimulator/CycleTracker.app

xcrun simctl bootstatus "CycleTracker Owner" -b      # boots if needed and waits
xcrun simctl bootstatus "CycleTracker Viewer" -b
open /Applications/Xcode.app/Contents/Applications/DeviceHub.app

xcrun simctl install "CycleTracker Owner" "$APP"
xcrun simctl install "CycleTracker Viewer" "$APP"
xcrun simctl launch "CycleTracker Owner" co.larkwin.cycletracker -SampleHistory regular -StartTab today
xcrun simctl launch "CycleTracker Viewer" co.larkwin.cycletracker
```

`DerivedData/` is git-ignored. Anything after the bundle ID is passed to the app as a launch argument and lasts only for that launch. The one exception is `-ViewerReminderInSeconds`, described below.

### Seed sample data

`-SampleHistory <scenario>` seeds a sample history at launch. Debug builds only: none of it is in a Release build. The sample owner is **Sam** (they/them), so the testing guide calls the person Sam invites "Alex".

| Scenario | What it gives you | Shared scheme |
|---|---|---|
| `regular` | Nine cycles of 26 to 30 days, with today mid-cycle: an estimate with no labels, and statistics in Insights. Entries for flow, pain, mood, energy, sleep, medication, notes, symptoms, discharge, physical activity and digestion. | CycleTracker (Sample regular) |
| `early` | Two cycles: "Early estimate" and "1 more cycle needed". | none |
| `irregular` | Cycles of 24 to 36 days: "Irregular cycles" and a wide range. Uses the word "visitor". | CycleTracker (Sample irregular) |
| `later` | Today is day 40, past the predicted range: "Later than usual". Uses the word "period". | CycleTracker (Sample later) |
| `paused` | A pause that began nine days ago: "Predictions are paused". Uses the Lagoon theme. | none |
| `offer` | No bleed for about 96 days: the one-time "Pause predictions?" card. | none |

The shared schemes open on Today. Each also holds a `-StartTab calendar` argument that is switched off. For the scenarios without a scheme, use the command line, or add the argument in a scheme of your own rather than editing the shared ones.

- **It only seeds an empty store.** That means no days logged and onboarding not finished. A relaunch never seeds twice, and a phone that already has data ignores the argument. To switch scenario, reset the phone (below) and launch with the new one.
- **To check whether it seeded:** `xcrun simctl spawn "CycleTracker Owner" log show --last 5m --predicate 'category == "SampleHistory"'` shows "seeded …" or "the store already has data".
- **Dates move with today.** The same scenario on the same day always gives the same data.
- **Source:** `Packages/CycleFeatures/Sources/CycleFeatures/SampleHistory.swift`.

### Other Debug launch arguments

`CycleTracker/App/SampleHistoryLaunch.swift` has the full details.

- `-StartTab today|calendar|insights|circle`: the tab the app opens on.
- `-UITestReset YES`: starts the app as a new install. It deletes the app's Application Support and Caches folders and its stored defaults, and first-launch cleanup then deletes the Keychain items. The UI tests pass it, with `-SampleHistory` when a test should start from sample data.
- `-Theme <id>`: stores a theme at launch. Use a `ThemeID` such as `lagoon` or `costumeVampire`, or `costumeShuffle`. It doesn't reach viewer-only mode.
- `-OpenScreen settings|trackers|entry|calendarDay|logToday|deleteEverything`: opens that screen once the tabs show. `logToday` logs a bleed, and `deleteEverything` erases the data.
- `-StartUpSequence test`, `-StartUpFrame <n>` and `-StartUpPreview`: for the costume start-up animations.
- `-ViewerReminderInSeconds <n>`: every Viewer reminder fires n seconds after it is planned instead of on its day. Send the app to the background to see it arrive. Unlike the other arguments, it is remembered across launches until you launch with `-ViewerReminderInSeconds 0`.

### Move an invite link to the other phone

The share sheet's Copy stores a URL item that `simctl pbpaste` can't read. After **Share link → Copy** on the Owner, run:

```sh
xcrun simctl pbsync "CycleTracker Owner" host
LINK=$(osascript -l JavaScript -e "ObjC.import('AppKit'); var d=\$.NSPasteboard.generalPasteboard.dataForType('public.url'); ObjC.deepUnwrap(\$.NSPropertyListSerialization.propertyListWithDataOptionsFormatError(d, 0, null, null))[0]")
xcrun simctl openurl "CycleTracker Viewer" "$LINK"
```

- **The other way round:** swap the two names, for example when the Viewer starts tracking and shares back.
- **Your Mac's clipboard:** the command replaces it with the link.
- **Keep the link private:** don't print, paste or log it, because it carries the invite token.

### Reset, update, screenshot

- **Reset** (empty store, so a seed takes): run `xcrun simctl uninstall "CycleTracker Owner" co.larkwin.cycletracker`, then install and launch again. On the phone itself, you can instead touch and hold the app icon and choose Remove App.
- **Update but keep the data:** `simctl install` a new build over the old one, without uninstalling first.
- **After switching branches:** GRDB records each migration by its name only. If two branches use the same name for different changes, a store migrated on one branch skips the other branch's change, and the app then fails to read it. That happened with "v8" on 26 November 2026. Reset the phone whenever you switch between branches whose migrations differ. [`Packages/CycleStore/README.md`](Packages/CycleStore/README.md) has the rules for adding a migration.
- **Screenshot:** `xcrun simctl io "CycleTracker Owner" screenshot owner.png`
- **Shut down:** `xcrun simctl shutdown all`. To remove the phones, use `xcrun simctl delete "CycleTracker Owner"` (and the same for the Viewer).

### Release build against production

Release builds talk to `SharingProd`; the hosts are in `Config/Debug.xcconfig` and `Config/Release.xcconfig`. A Debug phone can't see production and a Release phone can't see dev, so both phones need the same build.

For a production pass (build plan step 26):

1. Reset both phones, so nothing from the dev service carries over.
2. Build with `-configuration Release`.
3. Install `DerivedData/Build/Products/Release-iphonesimulator/CycleTracker.app` on both.

Some things work differently in this pass:

- **No sample data.** Release has no sample history and no launch arguments, so the Owner goes through onboarding.
- **Links open in Safari at first.** Production invite links open the app only about a minute after install, once the phone has fetched the universal-links file through Apple's CDN.
- **Leave the shared schemes alone.** Build Release from the command line instead of changing a shared scheme's build configuration. The `.xcscheme` files are in the repo, so check `git status` for stray changes before committing.

## Hackathon constraints

- Submission closes **4 December 2026, 2:00pm PT**. No extensions.
- The app must be built with Kiro. The rules say insufficient use of Kiro leads to disqualification.
- The `.kiro` directory must stay at the root of the repo and must not be added to `.gitignore`.
- Before submission this repo must be **public** and carry an open-source licence that GitHub shows in the About section. The licence is AGPL-3.0 (see [Licence](#licence)), and the repo is public.
- Category: Costume Contest.

Rules: https://kiroween.devpost.com/rules

## Licence

Copyright (C) 2026 Ian Howlett and Diya Burman.

This program is free software: you can redistribute it and/or modify it under the terms of the GNU Affero General Public License as published by the Free Software Foundation, version 3 of the License. It is distributed WITHOUT ANY WARRANTY; see [`LICENSE`](LICENSE) for the full terms.

Anyone who distributes a modified version of the app, or runs a modified version of the sharing service for others to use, must publish their source under the same licence. The copyright holders can also license the code on other terms; ask them if the AGPL does not suit you.

Third-party code keeps its own licence:

- `Packages/GRDB.swift`: GRDB, MIT licence (see its `LICENSE`).
- SQLCipher, fetched by Swift Package Manager: its own BSD-style licence.
- The fonts in `Packages/CycleTheme/Sources/CycleTheme/Fonts`: SIL Open Font License, texts beside each font.
- The sharing service's npm packages (`Services/sharing`): their own licences, listed in `package-lock.json`.

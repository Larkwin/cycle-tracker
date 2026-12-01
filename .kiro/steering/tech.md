# Tech stack

## iPhone app

- Swift 6 (language mode 6, strict concurrency), SwiftUI, iOS 17+, iPhone only. Xcode 27.2 or later.
- Xcode project `CycleTracker.xcodeproj` (object version 77) with synchronized folders: adding or removing files needs no `project.pbxproj` edit. Leave any uncommitted pbxproj change alone.
- Local Swift packages in `Packages/` (swift-tools 6.0; each also lists macOS 14 only so `swift test` runs on the Mac).
- Third-party dependencies, pinned exactly. Add no others without asking:
  - GRDB 7.12.0, vendored and patched in `Packages/GRDB.swift` to link SQLCipher 4.x. Nothing else may link the system SQLite: no `import SQLite3`, no `libsqlite3.tbd`, no package that depends on upstream GRDB.
  - SwiftCheck 0.12.0, test targets only.
- Apple frameworks: CryptoKit (HPKE X25519, ChaChaPoly, HKDF, HMAC, Ed25519), CommonCrypto (PBKDF2), Keychain (`ThisDeviceOnly`), LocalAuthentication, UserNotifications, BackgroundTasks, Network (`NWPathMonitor`), Observation.
- Fonts: Fraunces (display) and DM Sans (text), plus Bebas Neue and Cormorant Garamond for the costume looks, bundled in `CycleTheme` under the SIL OFL with their licence files. Text scales with Dynamic Type through `Font.custom(_:size:relativeTo:)`.
- Costume start-up animations draw with SwiftUI shapes and SVG paths only: no new dependencies, and no blur, shadows, Core Image or Metal. Values come from the bundled `Timelines/*.json`, never from the reference HTML.
- Build configs: `Config/Debug.xcconfig` points at the `SharingDev` stack, `Config/Release.xcconfig` at `SharingProd`, through `SHARING_SERVICE_HOST`.

## Sharing Service (`Services/sharing/`)

- TypeScript (strict, `noUncheckedIndexedAccess`) on AWS Lambda, Node.js 24 arm64, behind an API Gateway HTTP API, with one DynamoDB table. Infrastructure in AWS CDK v2.
- AWS SDK v3 (`@aws-sdk/client-dynamodb`, `lib-dynamodb`). Vitest with DynamoDB Local for tests, esbuild for bundling, tsx for scripts, Ajv for fixture schema checks.
- Exact versions only (`.npmrc` has `save-exact=true` and `engine-strict=true`; `.nvmrc` names Node 24). Leave the held-back install scripts of `esbuild` and `fsevents` unapproved.
- Two stacks, `SharingDev` and `SharingProd`, in `us-east-1`. AWS access only through the `cycle` profile, never access keys.

## Shared contract

- `fixtures/transitions/*.json` define the invite, grant ledger and delete saga state machines. The Swift reducers in `CycleCore` and the service tests both replay them. Change both sides together, and lint after any change.

## Common commands

If `xcode-select -p` points at the Command Line Tools, prefix `swift` and `xcodebuild` with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.

```sh
# Swift packages on the Mac (fast, no simulator)
cd Packages/CycleCore && swift test
cd Packages/CycleStore && swift test
cd Packages/CycleTheme && swift test
cd Packages/CycleFeatures && swift test

# A package on the simulator (use -scheme CycleCore, CycleStore, CycleTheme or CycleFeatures)
cd Packages/CycleCore && xcodebuild test -scheme CycleCore -destination 'platform=iOS Simulator,name=iPhone 17'

# App and app tests
xcodebuild test -project CycleTracker.xcodeproj -scheme CycleTracker -destination 'platform=iOS Simulator,name=iPhone 17'

# UI tests (XCUITest on the running app; the accessibility audit reports only)
xcodebuild test -project CycleTracker.xcodeproj -scheme "CycleTracker UI Tests" -destination 'platform=iOS Simulator,name=iPhone 17'

# Fixture lint
python3 fixtures/transitions/check_fixtures.py

# Sharing Service (Node 24 first on PATH: export PATH="/opt/homebrew/opt/node@24/bin:$PATH")
cd Services/sharing
npm ci
npm run typecheck
DYNAMODB_ENDPOINT=http://127.0.0.1:8000 npm test   # DynamoDB Local in Docker: docker run -p 127.0.0.1:8000:8000 amazon/dynamodb-local
npm test                                           # or with a JDK, after npm run ddb-local:install
npm run smoke -- https://<api host>                # against a deployed stack
npx cdk deploy SharingDev --profile cycle --parameters AlarmEmail="$ALARM_EMAIL"
```

- The phase gate is all four package `swift test` runs plus the app's `xcodebuild test`, all green.
- `SharingDevIntegrationTests` in CycleStore runs only when `SHARING_DEV_URL` is set; routine runs stay offline.
- Render tests write PNGs to `/tmp/cycletracker-renders` only when that folder exists.
- DEBUG launch arguments (`App/SampleHistoryLaunch.swift`): `-SampleHistory regular|early|irregular|later|paused|offer`, `-StartTab`, `-OpenScreen`, and `-UITestReset`, which starts the app as a new install for the UI tests. Shared schemes "CycleTracker (Sample …)" pass them.

## Rules

- `CycleCore` is pure: no UI frameworks, no I/O, no clock. Dates are parameters. `PurityTests` enforces this with a source scan.
- Every user-facing string lives in `Packages/CycleCore/Sources/CycleCore/CopyCatalogue.swift` (`Copy` enum) and must pass `CopyLintTests`. Use `{bleed}`/`{Bleed}` for the user's word, never "period" or "bleed" literally. No gendered words, "partner", fertility, ovulation, streak, guilt, "normal", "late", diagnosis or medical jargon. "Pregnancy" only in `Copy.moreReasonsList` and the pregnancy test tracker's own strings (`Copy.pregnancyTestTracker`), and no copy ever prompts the user to take a test. New wording is draft: list it under "Draft copy needs a review" in `docs/end-of-cycle-checks.md`.
- Icons only from the `AppSymbol` allow-list in `CycleTheme` (no hearts, flowers or figures). Colours only from theme tokens and the fixed tracker/category/bleed colours; contrast tests must pass.
- Animations at most 0.6 s and instant under Reduce Motion (costume start-up animations have their own rules in `docs/costume-launch/`). Touch targets at least 44 × 44 pt.
- Derived data (cycles, prediction, insights, marks) is never stored. View models derive one `CycleState`/content value per store observation.
- Store schema changes are new GRDB migrations in `Schema.swift` (`v1`…`v10` so far); never edit an existing one. Stores from older builds must upgrade.
- Tests use XCTest (with SwiftCheck for properties). A new property test gets its own file in the `CycleCore` test target, the tag `// Feature: we-want-to-build-an, Property N: <text>`, and at least 100 iterations (500 for Properties 1, 2, 9 and 26).
- Network: only `SyncClient` makes requests, only to the Sharing Service host (`NetworkAllowListTests`).
- No installs (Homebrew, npm packages, tools) without the team's go-ahead. Ask before irreversible AWS actions such as deleting log groups or stacks.
- Comments cite design.md sections, requirement numbers (`Req 2.8`), task numbers or build plan steps, and explain why. Doc comments use `///`.

# Structure

## Top level

| Path | What it holds |
|---|---|
| `CycleTracker/` | The SwiftUI app target: screens, components, app root. |
| `CycleTrackerTests/` | App tests on the simulator: render tests, lock and shield, Info.plist checks, network allow-list, copy lint over UI text. |
| `Packages/` | Local Swift packages holding all logic (below), plus the vendored, patched `GRDB.swift`. Don't edit `GRDB.swift` by hand; regenerate it with `spikes/grdb-sqlcipher/scripts/fetch-grdb-sqlcipher.sh`. |
| `Services/sharing/` | The Sharing Service (TypeScript, Lambda, DynamoDB, CDK). |
| `fixtures/transitions/` | JSON state machine fixtures shared by Swift and TypeScript tests, with their schema and `check_fixtures.py`. |
| `Config/` | xcconfigs (Debug → SharingDev, Release → SharingProd), Info.plist, entitlements. |
| `docs/` | Design brief and handoff, research, sharing service decisions and build plan, costume launch designs, and `end-of-cycle-checks.md`. |
| `spikes/` | The GRDB + SQLCipher spike and its patch script. |
| `.kiro/specs/we-want-to-build-an/` | `requirements.md`, `design.md`, `tasks.md`: the source of truth. |

Ignore `.claude/worktrees/` (a separate git worktree), `.playwright-mcp/` (local tool output) and `docs/architecture.txt` (an old agent session transcript, not an architecture doc).

## Package layers

Dependencies point one way. Keep them that way.

```
CycleCore  (pure logic, no dependencies)
  ├── CycleTheme     (visual system; uses CycleCore enums only)
  └── CycleStore     (GRDB + SQLCipher, Keychain, sync)
        └── CycleFeatures  (MainActor @Observable view models; uses CycleCore + CycleStore)
App target imports all four.
```

- **CycleCore**: derivation (`Derive`), `Prediction`, `Insights`, `Projection`, `Reminders`, `ExportCodec`, `ShareCrypto`, the `Lexicon` and `CopyCatalogue`, and the state machine reducers (`InviteStateMachine`, `GrantLedger`, `DeleteSaga`). `LocalDay` is an `Int` (days since 2000-01-01), not a `Date`.
- **CycleTheme**: `Theme` and palettes (`Tokens/`), `FixedColors`, `Typography`, `Motion`, `Shapes`, the `AppSymbol` allow-list, SwiftUI environment bridges (`SwiftUI/`), fonts. For the costumes: the start-up clock, tracks, cues and gate (`StartUp/`), one scene and sequence per variant (`Sequences/Elevator`, `Vampire`, `Slasher`), sounds (`Sounds/`) and timeline copies (`Timelines/`, byte-identical to `docs/costume-launch/<variant>/timeline.json`, checked by `CostumeTimelineTests`).
- **CycleStore**: `AppDatabase`, `Schema` (migrations), `GRDBLogStore`, `ViewerStore`, `AppLock`, secrets in the Keychain, `SyncClient`, `Outbox`, `DeleteExecutor`, `InviteLink`.
- **CycleFeatures**: `AppComposition` (the composition root, from launch to delete everything) and one view model per screen (`TodayViewModel`, `CalendarViewModel`, `CircleViewModel`, …), plus coordinators for reminders, share upload and background sync.

Put logic in the lowest layer that can hold it. Anything that can be a pure function goes in CycleCore and gets a test there.

## App target layout

One folder per area: `App/`, `Onboarding/`, `Today/`, `DailyEntry/`, `Calendar/`, `Insights/`, `Circle/`, `Viewer/`, `Settings/`, `Lock/`, `StartUp/` (the costume start-up player, cue player and Today dressing), plus `Components/` (shared controls such as `Card`, `PrimaryButton`, `BottomSheet`, `FloatingTabBar`) and `Shared/` (views used by more than one area).

Each area follows the same file pattern. Copy it for new screens:

- `XScreen.swift`: connects the view model to the view. Runs the model in `.task`, builds an `XActions` struct of closures, and takes navigation as closures from the root.
- `XView.swift`: draws one immutable content value plus `XActions` (default no-op closures). No view model inside, so previews and render tests can use it directly. Reads `theme` and `motionPolicy` from the environment. Offers `scrolls: false` where `ImageRenderer` needs it.
- `XText.swift`: turns `Copy` entries into strings with the user's `Lexicon`, locale and time zone. It never contains literal user-facing sentences.
- `XPreviewSupport.swift`: `#if DEBUG` fixtures of every state with the design's sample data (Wednesday 11 November 2026, day 11 of a cycle), shared by previews and render tests.

## Tests

- Package tests: `Packages/<Name>/Tests/<Name>Tests/`, one file per unit (`PredictionTests`, `DeleteSagaFixtureTests`, …), with `TestSupport.swift` helpers.
- App render tests (`*RenderTests.swift`) host views in a real `UIWindow` and check layout facts, such as the cycle day and log button showing above the tab bar.
- Service tests: `Services/sharing/test/*.test.ts`, with helpers in `test/support/`.

## Sharing Service layout

- `src/handler.ts`: the single Lambda, with routing, signing and errors. `src/routes/` holds `accounts`, `invites`, `grants` and `public` (health, privacy page, invite landing, AASA file). `src/store.ts` holds all DynamoDB access, `src/auth.ts` Ed25519 request signing, and `src/http.ts` and `src/schema.ts` body parsing and errors.
- `infra/`: the CDK app and `sharing-stack.ts` (both stacks, IAM, alarms, budget, logs). `test/stack.test.ts` derives the allowed DynamoDB actions from `src/store.ts`, so a new kind of call fails until the policy allows it.
- `scripts/`: `smoke.ts` and `ddb-local.sh`.

## Tracking work

- Mark progress in `tasks.md` and in the build plan's checklist (`docs/sharing-service/sharing-service-aws-build-plan.md`).
- Record anything deferred, undecided or found along the way in `docs/end-of-cycle-checks.md`, with a **Due:** step. Ticked items say what was done and by whom.
- When behaviour changes, update the matching section of `design.md` in the same change.

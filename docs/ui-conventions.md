# UI conventions

How screens in the app target are built: the files each screen has, the rules every screen follows, how copy, themes and accessibility work in views, and how the app is tested. It is for developers adding or changing a screen. How the app launches and how screens are reached is in [`app-architecture.md`](app-architecture.md).

As built on 28 November 2026.

## Files per screen

A feature folder usually has four kinds of file. Today is the model to copy.

| File | Role | Example |
|---|---|---|
| `XScreen.swift` | Connects the view model to the view. Runs the model with `.task`, takes navigation closures from the app root, and builds the `XActions` value from the model's methods. | `TodayScreen` |
| `XView.swift` | The pure view: one content value and an `XActions` struct whose closures default to doing nothing, so previews and render tests need no model. A `scrolls` flag lays the screen out without its scroll view, because `ImageRenderer` can't draw scroll views. | `TodayView`, `TodayActions` |
| `XText.swift` | The screen's strings: `render(_:lexicon:values:)` from CycleCore with the user's word, plus dates and numbers formatted for the locale. It writes no sentences of its own. | `TodayText` |
| `XPreviewSupport.swift` | Fixtures for `#Preview` and for the render tests, with the design's sample data. | `TodayPreviewFixture` |

Variations:

- `OnboardingFlow` stands in for a Screen.
- `SharedWithMeScreen` and `SharedWithMeView` share one file.
- `Lock/` keeps its models (`LockScreenModel`, `PasscodeFlowModel`) in the app target, and so does `SettingsDeleteConfirmModel` (`Settings/SettingsDeleteConfirmView.swift`). Every other view model is in `Packages/CycleFeatures`.
- New `XPreviewSupport` files go inside `#if DEBUG`, as `TodayPreviewSupport.swift` does.

## Rules every screen follows

| Rule | How | Enforced by |
|---|---|---|
| Screens never push by themselves | Take closures (`onBack`, `onOpenSettings`, ...) and let `TrackerRootView` push or open Settings. A screen may present its own local sheets (see "Other sheets" in `docs/app-architecture.md`). | Review |
| Every user-facing string comes from `Copy` | See "Copy" below. Today no `Text`, `Button`, `Label`, `accessibilityLabel` or `accessibilityHint` in the app takes a string literal, outside doc comments and previews. | Review. `CopyLintTests` checks only what is in the catalogue. |
| Theme colours come from the environment | `@Environment(\.theme)`, then `theme.colors.<token>`. | Review |
| Tracker, category and bleed colours come from `theme.fixed[family]` | Never the `FixedColors` statics: a costume variant replaces the whole set. The app has no `FixedColors.` reads. | Review |
| Text uses a type role | `.themeFont(.body)`, `.themeFont(.screenTitle)`, and so on (`TypeRole` in CycleTheme). Roles scale with Dynamic Type. | Review |
| Icons come from the allow-list | `Image(symbol:)` or `Label(_:symbol:)` with an `AppSymbol` case, never `Image(systemName:)`. To add an icon, add a case to `AppSymbol` in `Packages/CycleTheme/Sources/CycleTheme/Symbols.swift`. | CycleTheme's `ResourceTests` and the app's `ThemeIntegrationTests` check that the name exists. Nothing checks the no-heart, flower or figure rule, so review it by hand |
| Motion goes through the theme | `motion.perform(.token) { ... }` with `@Environment(\.motionPolicy)`, or `.themedAnimation(.token, value:)`. No `withAnimation` or `.animation` with a duration of your own. The app has no `withAnimation` call. | Review |
| No networking and no web addresses | Only `SyncClient.swift` and `SharingSession.swift` may use `URLSession`, `URLRequest`, `NWConnection`, `WKWebView`, `SFSafariViewController`, `ASWebAuthenticationSession`, `Link(destination:)` or the other network APIs the test lists. No source file may have an `http`, `https`, `ws` or `wss` address in a string literal. This covers the app and the four packages' sources. | `NetworkAllowListTests` |
| No system navigation bar on the tabs' stack | Screens pushed on `TrackerRootView`'s stack hide it (`.toolbar(.hidden, for: .navigationBar)`) and draw their own back link. Settings' own stack hides it only on its root; its pages keep the system back button. | Review |

Motion tokens (`MotionToken`, `ThemeMotion.standard` in `Packages/CycleTheme/Sources/CycleTheme/Motion.swift`):

- Durations: `logConfirmation` 0.4 s, `toast` 0.25 s, `sheet` 0.25 s, `fade` 0.2 s, `tap` instant, `shake` 0.4 s.
- Every duration is capped at 0.6 s. Timing is ease-in-out, never springs.
- With Reduce Motion on, every token is instant, and `perform` also turns off implicit animations inside it.

## Recipe: add a pushed screen

1. Write `XScreen` and `XView` as above. Take an `onBack` closure.
2. Draw the header yourself:
   - Tab-level screens use `ScreenHeader`, with `HeaderButton` for a trailing control.
   - Circle-style pushed screens use `CirclePageLayout` or `CircleBackLink` from `Circle/CircleComponents.swift`. The back link reads the title of the screen it returns to.
3. Add a case to the private `TrackerRoute` enum in `App/TrackerRootView.swift`, and a branch in `destination(_:)` that builds the screen and closes the route with `close(route)`.
4. If the screen needs its own view model:
   - Add a `make...` method to `TrackerModels` (CycleFeatures).
   - Carry the model in a route struct with its own `id`, as `DailyEntryRoute` and `SharedWithMeRoute` do, so the model lives exactly as long as the screen.
5. If the screen polls, pass it `isActive: scenePhase == .active`, as `CircleInviteScreen` and `SharedWithMeScreen` get it.
6. If it presents a sheet:
   - Apply `.pinnedAppearance(theme)` to the sheet's content (see "Themes and appearance").
   - Apply `.modifier(SheetShield())` (see `app-architecture.md`, "App lock and privacy shield").
7. Add strings to the catalogue, a preview fixture, and a render test (see "Testing the app").

## Recipe: add a tracker card

Step 25e (commit `a7edbc9`) added symptoms, physical activity, digestion and stool, and the pregnancy test. The files it touched are the checklist.

**CycleCore**

- `Trackers.swift`: the `BuiltinTracker` case, its options enum (conforming to `SeveralChoiceOption` for "pick any"), and `isOnByDefault`.
- `CycleTypes.swift`: the day's value in `DayEntry`.
- `CopyCatalogue.swift`: the name and every option.
- `Lexicon.swift`: add the tracker's name to `reservedWords`, so no one can choose it as their word. `CopyLintTests` then checks the name appears in the catalogue.
- `Projection.swift`, `ShareCategory.swift`, `ViewerSnapshot.swift`: which share category carries it, if any. Step 25e put every new tracker in an existing category, so the Sharing Service and `fixtures/` did not change. The shared copy's schema moved to 2, and schema 1 copies still open.
- `ExportCodec.swift`: the JSON and CSV export.
- Tests: `CopyLintTests`, `ExportCodecTests`, `ExportCSVDecodingTests`, `ProjectionTests`, `SeveralChoiceTests`.

**CycleStore**

- `Schema.swift`: a migration. Step 25e's is `v9`.
- `LogReader.swift`, `LogStore.swift`: reading and writing the value.
- Test: `SchemaTests`.

**CycleTheme**

- `Tokens/FixedColors.swift`: the tracker's `ColorFamily` and its colours, and its `colorFamily` mapping.
- Test: `NeutralThemeTests`.

**CycleFeatures**

- `DailyEntryViewModel.swift`: a `DailyEntryCard` case and the tap handling.
- `SampleHistory.swift`: sample values for the DEBUG scenarios.
- Tests: `DailyEntryViewModelTests`, `SampleHistoryTests`, `SettingsViewModelTests`, `AppCompositionTests`.

**App**

- `DailyEntry/DailyEntryView.swift`: a closure in `DailyEntryActions`, and a branch in `card(_:_:_:)`. A card of option buttons goes through the `choice(...)` helper, which builds an `EntryChoiceCard` from `DailyEntryCards.swift`. Cards with other controls (bleed, sexual activity, medication, notes) have their own view in that file.
- `DailyEntry/DailyEntryScreen.swift`: wires the new closure to the view model.
- `DailyEntry/DailyEntryText.swift`: the option labels (`option(_:)`).
- `DailyEntry/DailyEntryPreviewSupport.swift`: fixtures.
- `Settings/SettingsText.swift`: the tracker's row in Settings.
- `Settings/SettingsWordPage.swift`: holds both the word page and `SettingsTrackersPage`.
- `Shared/ViewerSnapshotCard.swift`: how a Viewer sees it, if it is shared.
- `Circle/CirclePreviewSupport.swift`: preview data.
- Test: `CycleTrackerTests/DailyEntryRenderTests.swift`.

## Copy

All user-facing text lives in one catalogue, so one lint test can check all of it.

- **Where it lives:** the `Copy` enum in `Packages/CycleCore/Sources/CycleCore/CopyCatalogue.swift`, not the app. Each case has an arm in the private `entry` switch giving its `CopySection` and its template. The writing rules are in the file's header.
- **Placeholders:**
  - `{bleed}` is the user's word as chosen, and `{Bleed}` the same with its first letter capitalised.
  - Every other placeholder is a `CopyArgument` case (`Lexicon.swift`), filled from the `values` passed to `render`. A new placeholder needs a new `CopyArgument` case.
  - A placeholder with no value stays visible as written.
  - The placeholder rules are in the header of `Lexicon.swift`.
- **In a view:** call the feature's `XText` (`text(.todayLogButton)`, or `text(.addPersonPreviewButton, label: label)` in Circle). Viewers see the owner's word, so their `Lexicon` is built from the owner's `periodWord`.
- **Default reminder text** is not in the catalogue. It is `discreetReminderText` in `Packages/CycleCore/Sources/CycleCore/Reminders.swift`, which avoids the word on purpose.
- **Draft copy** that agents wrote where the design had none is tracked in `docs/end-of-cycle-checks.md`, "Draft copy needs a review".

### `CopyLintTests` (CycleCore)

Text is lower-cased, and curly apostrophes made straight, before matching.

| Test | Rule |
|---|---|
| `testNoEntryUsesBannedTerms` | No entry matches the banned list: gendered words ("woman", "female", "feminin", "lady", "girl", "male"), gendered pronouns ("she", "her", "he", "him", "his", and their -self forms), gendered roles ("mother", "mum", "wife", "husband", "boyfriend", "girlfriend"), "partner", fertility and conception ("fertil", "ovulat", "conceiv", "ttc", "baby"), a prompt to take a test, "streak", guilt ("don't forget", "you forgot", "miss", "missed", "keep it up", "fall behind", "should have", "you haven't"), lateness ("overdue", "late"), "fail", norms ("normal", "healthy"), diagnosis ("diagnos", "disorder", "syndrome", "disease"), condition names ("pcos", "pmdd", "endometrio", "menopaus", "deficien") and jargon ("menstru", "luteal", "follicular", "menorrh"). |
| (allow-list) | Two of the user's own answers are exempt from one rule each: `digestionAllNormal` ("All normal") from the norm rule, and `sexualActivityPartnered` ("Partnered") from the partner rule. `testTheAllowedAnswersAreExactlyThoseWords` pins their text. |
| `testPregnancyAppearsOnlyInTheMoreReasonsListAndThePregnancyTestTracker` | "pregnan" appears only in `Copy.moreReasonsList` (section `moreReasons`) and `Copy.pregnancyTestTracker` (section `dailyEntry`). |
| `testNothingPromptsAnyoneToTakeATest` | "test", "tests", "testing" and "tested" appear only in `trackerPregnancyTest`. The banned list must also catch a fixed set of prompts such as "Get tested". |
| `testPeriodWordIsAlwaysAPlaceholder` | "bleed" and "period" are never written literally, except in `wordChoicePeriod`, `wordChoiceBleed` and `wordSkip`. |
| `testPlaceholdersAreKnownAndTheWordIsNeverInflected` | Every placeholder is `{bleed}`, `{Bleed}` or a `CopyArgument`. No "a {bleed}" or "an {bleed}", no "{bleed}s" or "{bleed}'s". Rephrase instead: "your {bleed}", "{Bleed} days". |
| `testEveryReservedWordIsAFixedLabelInTheCatalogue` | Every word in `Lexicon.reservedWords` appears in some template. |
| `testPrivacySummaryAndDeleteConfirmationWording` | The privacy summary is at most 200 words and includes the lost-phone sentence. The delete confirmation body says "cannot be undone". |
| `testCostumePickerWording` | "Costume", "Shuffle" and "Play start-up" keep their agreed text, and their hints are in the `settings` section. |

### `InsightsCopyLintTests` (app)

`CycleTrackerTests/InsightsCopyLintTests.swift` checks Insights strings after they are filled in. It renders `InsightsText(content:).allStrings` for histories of 0 to 12 cycles in five words (none, "period", "visitor", "moon time", "IUD days").

- **Stricter banned list than the catalogue's**, including "usual", "expected", "typical", "irregular", "should", "too short", "doctor", "health professional", "medical", "symptom of" and "pregnan".
- **Every statistic sentence** starts "Your ", and the basis line starts "Based on ".
- **No unfilled placeholder** and no empty string.
- **Scale:** more than 1,000 strings are checked.

So a template can pass `CopyLintTests` and still fail here once filled in.

## Themes and appearance

The theme package is described in [`Packages/CycleTheme/README.md`](../Packages/CycleTheme/README.md). In views:

- **Where the theme comes from:**
  - `.cycleTheme(_:)` puts a theme in the environment, sets `ink` as the text colour and `link` as the tint, and registers the bundled fonts.
  - `CycleTrackerApp` applies `Theme.default` to everything.
  - The stored theme, `Theme.resolved(themeId:costumePick:)`, is applied by `TrackerRootView`, `ViewerOnlyRootView` and `SettingsScreen`.
- **No flash of the default theme:** `TrackerRootView` shows only the ground (`WaitingGround`) until `models.log.state` has its first value, so the default theme never flashes before the stored one.
- **Settings re-applies the theme from its own model**, so a new choice shows at once inside the open sheet.
- **Light and dark follow the device.** No view sets a colour scheme of its own. The exception is a costume variant pinned to one appearance:
  - Every root that applies the stored theme also applies `.pinnedAppearance(theme)` (`TrackerRootView`, `ViewerOnlyRootView`).
  - A sheet whose theme can change while it is open uses `.pinnedAppearance(theme, otherwise: presenterColorScheme)`. The presenter passes its `@Environment(\.colorScheme)`. `SettingsScreen` does this: an open sheet keeps the last appearance asked of it, so asking for "none" would leave it dark after leaving a dark costume. `SettingsAppearanceTests` covers it.
  - The passcode and delete-confirmation sheets that `SettingsScreen` presents apply `.cycleTheme(theme).pinnedAppearance(theme)`. The export share sheet applies neither.
  - Sheets presented inside the tabs apply `.pinnedAppearance(theme)`: "More reasons" (`TodayView`), the stop-all confirmation (`CircleScreen`) and the remove-person confirmation (`PersonDetailScreen`). Do the same for a new sheet.
- **Dark appearance:** the dark values of the neutral themes are provisional (the header of `Packages/CycleTheme/Sources/CycleTheme/Tokens/NeutralPalettes.swift`).
- **Costume start-up animation:**
  - The once-per-launch flag lives on `AppComposition` (`consumeStartUp()`), above the lock.
  - `StartUpLaunch` passes it to `TrackerRootView`, and `StartUpGate.shouldPlay` decides.
  - It ends at once if Reduce Motion or VoiceOver turns on, or the app goes to the background.
  - The rules are in [`costume-launch/README.md`](costume-launch/README.md), section 3, and the CycleTheme README.

## Accessibility as built

- **Announcements:** state changes a sighted user would see are announced with `AccessibilityNotification.Announcement(...).post()`. Examples:
  - "Saved" (`SavedIndicator`)
  - the undo toast (`UndoToast`)
  - a new month (`CalendarMonthCard`)
  - each delete stage (`SettingsDeleteProgressView.swift`)
  - a refused word (`OnboardingWordView`, `SettingsWordPage`)
  - a failed save (`SettingsView`, `OnboardingAboutView`)
  - lock screen feedback (`LockText`)
- **Traits and grouping:**
  - Screen and section titles carry `.isHeader`.
  - Option buttons carry the selected trait (`TrackerOptionButton`), and so does the selected tab.
  - The hero reads as one element (`HeroBlob`).
  - Decorative images, the costume dressing and the start-up scene are hidden from VoiceOver.
  - Hidden tabs are hidden from VoiceOver.
- **Codes:** invite codes and check codes use `CircleCodeText`, which VoiceOver reads one character at a time (`speechSpellsOutCharacters()`).
- **Layouts that change at accessibility text sizes** (`dynamicTypeSize.isAccessibilitySize`, AX1 to AX5):

| Where | What changes |
|---|---|
| `CalendarMonthCard` | The grid becomes a list, one row per day with its weekday, mark and the mark's name. |
| `OnboardingScreen` | The buttons stop being pinned to the bottom and scroll with the content. |
| `SettingsRows`, `AddPersonScreen` | Title and "Saved" or count stack instead of sitting side by side. |
| `SettingsThemePicker` | The costume options drop to two columns. |
| `OnboardingDateField`, `OnboardingLengthStepper` | Their controls rearrange. |

- **Deliberate Dynamic Type caps:**

| Where | Cap | Why |
|---|---|---|
| `FloatingTabBar` | `...xxLarge` | Like the system tab bar. A long press shows the large content viewer. |
| `CalendarMonthCard` list rows | marks at `...xLarge` | The mark is an icon; the text beside it carries the date. |
| `InsightsNotYetCard` badge icon (`InsightsView.swift`) | `...xxxLarge` | Decorative badge in a frame of at most 64 pt, hidden from VoiceOver. |

- **Scaling and touch targets:**
  - Sizes that should scale use `@ScaledMetric`.
  - The minimum touch target is `ThemeShapes.minimumTouchTarget` (44 pt).
  - Components that enforce a minimum height: `HeaderButton` and each tab at least 44 pt, `OutlineButton` 48 pt, `NavigationRow` 56 pt, `PrimaryButton` the theme's primary button height (56 pt).
- **Haptics:**
  - `.sensoryFeedback` fires on the optimistic state change, so it comes with the tap. `TodayView` uses success when logging, a light impact when removing, and selection for the flow level.
  - Switches and pickers use selection. A failed save and a wrong passcode use error.
- **Borders:**
  - Field and outline borders use `fieldBorder`, and unselected options use the family's `optionBorder`. Both reach at least 3:1.
  - `ThemeSwitchStyle` replaces the system switch, whose off track is too light.

## Testing the app

App tests are in `CycleTrackerTests/`, and UI tests in `CycleTrackerUITests/` (see "UI tests" below). The commands are in the root `README.md`, "Build and test".

- **App-hosted:** the tests run inside the app (`TEST_HOST` is `CycleTracker.app`).
- **The composition never launches under test:** while the app hosts the tests, `ContentView` does not call `launch()` (`DebugLaunchOptions.isHostingUnitTests`). So the composition never touches the real Keychain items, database or pending notifications. `SystemNotificationCenterTests` is the exception on purpose: it adds real pending requests in the host app and removes them at teardown.
- **Debug only:** the scheme's test action builds Debug. The render tests use the `XPreviewFixture` types. Most are inside `#if DEBUG`; Circle's and the Viewer's are not yet (an open item in `docs/end-of-cycle-checks.md`).
- **Render tests:**
  - Each feature has one (`TodayRenderTests`, `CalendarRenderTests`, and so on).
  - They draw a view in a real `UIWindow`, so safe areas and the tab bar are as on a phone, and often again with `ImageRenderer` at full length.
  - Several also run at `.accessibility3` or larger, and at an iPhone SE's width.
  - Some read the accessibility elements' frames, for example to check that Today's cycle day, range and log button sit above the tab bar at the default text size. To do that they turn on accessibility automation with `_AXSSetAutomationEnabled`, loaded with `dlopen` from `/usr/lib/libAccessibility.dylib`.
  - Each of the ten files that need these helpers (window, automation, element reading) has its own copy. There is no shared harness, so copy them from `TodayRenderTests`.
- **Keeping the pictures.** Two mechanisms are in use:

| Tests | How to keep the PNGs |
|---|---|
| `TodayRenderTests`, `TodayDressingRenderTests`, `CircleRenderTests`, `ViewerRenderTests` | Create the folder `/tmp/cycletracker-renders` before the run. Without it nothing is written. |
| `CalendarRenderTests`, `InsightsRenderTests`, `SettingsRenderTests`, `OnboardingRenderTests`, `DailyEntryRenderTests` | Pass `TEST_RUNNER_<NAME>_RENDERS_DIR=/tmp/<name>-renders` to `xcodebuild`, with `CALENDAR`, `INSIGHTS`, `SETTINGS`, `ONBOARDING` or `ENTRY` as the name. |
| `LockRenderTests` | Pass `TEST_RUNNER_LOCK_RENDER_DIR=/tmp/lock-renders`. |

  The folder needs no setting on the command line. `CircleRenderTests` moved from an environment variable to it on 24 November; prefer it for new render tests.
- **Other app tests:**
  - Configuration checks: `SharingServiceInfoPlistTests`, `BackgroundSyncInfoPlistTests`, `NetworkAllowListTests`.
  - Fonts and symbols on iOS: `ThemeIntegrationTests`.
  - The lock and shields: `AppLockGateTests`, `SceneShieldTests`, `LockShieldTests`, `LockScreenModelTests`, `PasscodeFlowModelTests`, with helpers in `LockTestSupport.swift` (`LockTestRig`, `LockFlakySecretStore`, `LockAnnouncementLog`).
  - The rest: the start-up player and cue player, notification taps, the system notification centre, the Keychain store, Settings' appearance, the invite screen's poll (`CircleInviteWatchTests`), calendar marks, Today's text, the Viewer card's lines, a smoke test, and the copy lint above.
- **Where logic is tested:** in the packages, with `swift test`. App tests cover what needs UIKit, the bundle or the simulator.

### UI tests

`CycleTrackerUITests/` drives the running app on a simulator with XCUITest. It has its own scheme, "CycleTracker UI Tests", so the app tests' scheme stays as fast as before, and CI runs it as a job of its own.

- **Every test starts as a new install.** `CycleApp.launch` passes `-UITestReset` (`SampleHistoryLaunch.swift`), and `-SampleHistory regular` when the test should start on Today with sample data. No test depends on another, or on what an earlier run left on the simulator.
- **Labels come from the copy catalogue.** The target links CycleCore, and `text(.todayLogButton)` renders the label with the default word. A copy change moves the tests with it, and the tests never repeat a sentence. Rows with help text read title and help together, so `button(startingWith:)` finds them.
- **Hidden tabs stay in the tree.** All four tabs are in the accessibility tree whichever is showing, so check a tab's button `isSelected`, or an element's `isHittable`, not only that it `exists`.
- **A failed wait attaches the screen.** `expect(_:_:)` adds the accessibility tree and a screenshot to the result bundle. On CI, download the `CycleTrackerUITests.xcresult` artifact and run `xcrun xcresulttool export attachments --path <bundle> --output-path <folder>`.
- **Unlocking returns to Today.** The lock drops everything behind it, Settings included (`docs/security-model.md`, "App lock").
- **"Start again" opens a new store**, and `-SampleHistory` seeds every new store, so a test that deletes everything onboards for real instead of starting from a sample.

| Test | What it drives |
|---|---|
| `testSkippingEveryQuestionEndsOnToday` | Onboarding's four screens, skipping each question, to Today with no prediction |
| `testLoggingUndoingAndLoggingAgain` | Log today, Undo from the toast, log again |
| `testEveryTabAndSettingsOpen` | Calendar, Insights, Circle and back to Today, then Settings and Done |
| `testTheLockCoversEverythingUntilThePasscode` | Set a passcode, leave the app and come back: the lock shows and nothing behind it, until the passcode |
| `testDeleteEverythingEndsOnTheStartScreen` | Delete everything from Settings, through the confirmation, to "Start again" and the start screen |
| `testAccessibilityAuditReport` | `performAccessibilityAudit` on nine screens: the start screen, the four tabs, Settings, choosing a passcode, the lock screen and the daily entry |

The accessibility audit **reports only**: its handler returns `true`, so no issue fails the run. It writes a Markdown report, attached to the result and, with `TEST_RUNNER_AUDIT_REPORT_PATH` set, to that file, which CI adds to the job summary. Each distinct issue is listed once with the screens it showed on. Once the tidy-up has cleared the list, make the handler return `false` so new issues fail CI (`docs/end-of-cycle-checks.md`, "CI and repo settings").


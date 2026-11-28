# Implementation plan: costume themes and start-up animations

> **Status, 28 November 2026: all eight phases are built and on main.** All eight phases were committed on main by 25 November 2026 (the last is 6b616b0). Main, with the costumes, was then merged into the `steps-25e-25f` branch (25f2dfa) before that branch came back to main as PR #3. The plan below is kept as it was written. Its status line and branch name are out of date.
>
> - The start-up sounds are still the silent placeholders from phase 7.
> - The "with and without blood imagery" item is still open.
> - "Play start-up" is hidden while Reduce Motion or VoiceOver is on, not only Reduce Motion.
>
> [`Packages/CycleTheme/README.md`](../../Packages/CycleTheme/README.md) describes the code as built.

This is the agreed plan for building what this folder designs. It covers the three variants (picker names Elevator, Coffin and Shower) and their start-up animations. Read it after [`README.md`](README.md) and each variant's README.

Everything goes on the branch `feature/costume-themes` as one PR, in eight phases. Each phase builds and passes every test command (see "Gate" at the end) before the next starts, and is pushed to the same PR.

**Status:** phase 1 (the spec changes) is done. Phases 2 to 8 need a Mac with Xcode, so start them in a Claude Code session on the Mac, in the repo, on this branch.

## Ground rules

- Port values from `timeline.json`, never from the HTML. `frame = floor(seconds × 12)`, values are held per frame, and every lookup is clamped to the last value.
- No new dependencies. No blur, shadows, Core Image or Metal filters in anything the start-up animations draw.
- Copy goes in `CopyCatalogue` and must pass `CopyLintTests`.
- No `project.pbxproj` edits are needed. The app and test targets use synchronized folders, and package resources go through `Package.swift`. Leave any uncommitted pbxproj change alone.
- If the docs conflict with the code or with each other, stop and ask.

## Decisions agreed with Ian

- **Spec scope.** Section 2 of the README is applied, and so are rewordings of the `design.md` lines that would have contradicted it (done in phase 1).
- **The Shower (slasher) gets a grey fixed colour set.**
  - Ten grey families, derived to pass every pair listed in `FixedColors.swift`.
  - `bleed` is its blood `#3B3937`, as its mockup's bleed dot already shows.
  - `logButtonDot` and `onStrong` are chosen to pass.
  - List the values in the PR for review.
  - Its `muted` is `#4A4845`, its own shadow grey (5.1:1 on `soft`). The README's `#5C5A57` is only 3.8:1 on its `soft` `#C4C1BB`, below the 4.5:1 rule for `muted` on `soft`.
- **Each costume look is pinned to its own appearance.**
  - `Theme.appearance: Appearance?` is light for Elevator and Shower and dark for Coffin.
  - While a costume is active, the app applies `.preferredColorScheme`, so the status bar and system controls match.
  - The costume swatches carry the same values in both appearances.
  - Every other theme still follows the device.
- **Names.** The swatch is "Costume", and its first option is "Shuffle", followed by Elevator, Coffin and Shower. The IDs are `costumeElevator`, `costumeVampire`, `costumeSlasher` and `costumeShuffle`.

## Readings of the docs

Flag any that turn out wrong.

- **Interactive-frame cap.** Frame 30 or earlier for every variant except the slasher, whose limit is frame 48 (4 s, Req 11.10). The "at most frame 30" in README §4 predates the slasher exception.
- **"DING!" becomes a vector path.** Convert it from Bangers once with fontTools, run outside the repo, and keep the path in code with an OFL attribution comment. Bangers isn't bundled. The only new fonts are Bebas Neue and Cormorant Garamond.
- **`frames.png` uses fallback fonts.** `reference.html` loads Google Fonts, and the slasher sheet shows no Bebas Neue. Type follows the READMEs. For by-eye checks, render `reference.html` with the fonts available.
- **Timeline data.** Bundle byte-identical copies of each `timeline.json` in CycleTheme's resources and decode them into typed `Codable` tracks.
  - A test checks the copies still match `docs/` (via `#filePath`).
  - The per-frame tests assert literal values copied from the JSON.
- **Hero handover.** The overlay draws the red (Elevator) or the dot (Shower) until it lands on the measured hero rect.
  - Reference rects map onto the screen and the measured hero by per-component interpolation, using the JSON's own values.
  - `HeroBlob` takes over at frame 38 for the Elevator and frame 55 for the Shower. Those are the frames where the JSON's rect equals the hero, 24, 137, 342 × 306 in the reference. From then on it draws the front blob with the per-frame radii and scale.
  - The hero text stays above the blob, and the end state is the real view, so nothing can jump.
- **Taps.** Before the interactive frame, the overlay catches taps and skips to the end. From the interactive frame on, taps reach Today and also finish the animation.
- **VoiceOver** running means the animation is skipped. **Reduce Motion** means none plays, and Today shows the finished dressing.
- **Cues.** Every frame crossed fires its cues once, so a hitch never drops one. A skip cancels the rest and stops any sound that's playing.
- **The once-per-launch flag** lives on `AppComposition` and isn't persisted. It's consumed at the first unlocked tracker appearance whether or not the animation plays (Reduce Motion, VoiceOver, an invite sheet, a debug screen).
- **Shuffle**
  - It resolves in `AppComposition.performLaunch`, once per process and before any themed view, and writes `costume_last_pick`.
  - After that, the theme is a pure function of `(theme_id, costume_last_pick)`.
  - Choosing Shuffle in Settings with no pick yet makes one at once.
- **"Play start-up"** closes Settings, selects Today and plays the active variant. It's hidden with Reduce Motion on.
- **Palette tokens the variants don't name** (`card` is their "surface"; also `link`, `line`, `edge`, `fieldBorder` and `navMuted` where missing) are derived, contrast-tested and listed in the PR. Two fixes are needed:
  - Elevator `link`: blood on stain is 4.28:1, so it gets a darker blood.
  - Coffin `link`: crimson on night is 2.4:1, so it gets a lighter tone.
- **New palette tokens `navSelected` and `onNavSelected`** for the Shower's paper-and-ink active tab. The neutral themes set them to `accent` and `onAccentPrimary`, so they look the same.
- The "with and without blood imagery" test-plan item stays open.

## Phases

### 1. Spec changes (done)
- `requirements.md`: Req 7.9 is replaced and Req 11.10 added.
- `design.md`: the Motion exception, the test plan note and the fixed-colour exception, plus the rewordings.
- `tasks.md`: task 8.13's bullet, the new sub-task 8.16 for the shared start-up player (now 8.18, because the trackers task also took 8.16), and task 8.14's note.

### 2. Theme plumbing
**CycleTheme**
- `Theme.swift`:
  - `ThemeID` gains the three costume cases.
  - `Theme` gains `fixedColors: FixedColorSet?`, `startUp: StartUp?` (a Hashable wrapper around `any StartUpSequence`) and `appearance: Appearance?`.
  - New `Theme.costumes`. `Theme.all` becomes neutral plus costumes.
  - The costume themes are Dusk-token placeholders until phase 3, and `SettingsThemePicker` iterates `Theme.neutral` until phase 6.
- `Tokens/FixedColors.swift`:
  - New `FixedColorSet` (families, `bleed`, `logButtonDot`, `onStrong`) with `.standard`.
  - Remove the public `ColorFamily.colors` and the `FixedColors` statics, so the compiler lists every read.
  - New `Theme.fixed`, which is `fixedColors ?? .standard`.
- New `ThemeSelection.swift`:
  - `ThemeSelection` (`.theme(ThemeID)` or `.costumeShuffle`)
  - `Theme.resolved(themeId:costumePick:)`
  - `CostumeShuffle.pick(excluding:using:)` over any `RandomNumberGenerator`
- Tests:
  - `FixedColorContrastTests`: every theme's resolved set, in both appearances, against every pair listed in `FixedColors.swift`. No test checks these pairs today.
  - `ThemeSelectionTests`: **Shuffle never repeats** over 10,000 seeded picks, every variant is reachable, and unknown values are handled.
  - Update `ThemeLookupTests` and `NeutralThemeTests`.

**CycleStore**
- Schema `v8`: `ALTER TABLE settings ADD COLUMN costume_last_pick TEXT`. Add `StoredSettings.costumeLastPick` and update `LogReader`'s fetch and write.
- Tests: `SchemaTests` and a `LogStoreWriteTests` round trip.

**CycleFeatures**
- `AppComposition`:
  - resolves Shuffle once in `performLaunch`, using `SettingsRecordStore`, so it works in both modes
  - adds the start-up flag (consumed once, plus a replay request)
- `ViewerOnlyModels` follows the pick.
- `SettingsViewModel` handles Shuffle.
- Tests:
  - A Shuffle pick is saved at launch, and consecutive launches differ.
  - A non-Shuffle theme writes nothing.
  - The flag survives lock and unlock.
  - Selecting Shuffle stores a pick.

**App**
- Route every fixed-colour read through `theme.fixed` (about 25 sites). Among them:
  - `CalendarDayMark`, `CalendarMonthCard` and `CalendarHistorySection`
  - `CircleComponents`, `DailyEntryCards`, `EntryControls` and `InsightsStatCard`
  - `SettingsRows`, `ViewerSnapshotCard`, `TodayFlowCard` and `TodayView`
  - `ThemeSwitchStyle`, `TrackerOptionButton` and `OnboardingWelcomeView`
- `TrackerRootView`, `SettingsScreen`, `SettingsView` and `ViewerOnlyRootView` use `Theme.resolved`, and apply `preferredColorScheme` when the theme is pinned.

### 3. The three themes, with Today in its final static state
**CycleTheme**
- `Tokens/CostumePalettes.swift` and `Tokens/CostumeFixedColors.swift`. The Elevator and Coffin values come from their README tables. The Shower's grey set is derived as above.
- Fonts:
  - `BebasNeue-Regular.ttf` and `CormorantGaramond-Bold.ttf`, with their OFL texts, from google/fonts and the upstream Cormorant repo (CatharsisFonts/Cormorant). Record their provenance in the `FontRegistration.swift` header, as for Fraunces and DM Sans.
  - New `FontFace` cases.
  - `Typography.vampire` (Cormorant Garamond Bold display) and `.slasher` (Bebas Neue display). The Elevator uses `.standard`.
- Move `OrganicBlobShape` into CycleTheme as public, so the sequences can draw it.
- New `StartUp/SVGPath.swift`: an SVG path parser for M L H V Q C S A Z, absolute and relative, plus `translate` and `rotate` transforms. The slasher's shadow figure also uses `<ellipse>` elements. Also the timeline JSON resources and their `Codable` models.

**App**
- `StartUp/TodayDressingView.swift` draws each variant's Today dressing at full size, anchored to the screen, header, Settings button, hero and tab bar. `TodayView`, `HeroBlob` and `FloatingTabBar` publish those anchors.
- `FloatingTabBar` uses the `navSelected` tokens.
- A DEBUG `-Theme <id>` launch argument, beside the others in `SampleHistoryLaunch.swift`, for trying a variant before phase 6.

**Tests**
- Palette and fixed-set values match the README tables.
- The palette contrast test covers `Theme.all`.
- `ResourceTests` and `ThemeIntegrationTests` expect four fonts and four licences.
- `SVGPathTests`.
- An app test per variant at the largest Dynamic Type size: no dressing rect intersects text, icons or touch targets. PNGs go to `/tmp/cycletracker-renders`, as in `TodayRenderTests`.

### 4. `StartUpPlayer`
**CycleTheme**
- `StartUpClock`: `frame = floor(elapsed × 12)` from wall-clock time, clamped to `lastFrame`.
- `Track<T>`: `startFrame` plus values, held per frame and clamped.
- The `StartUpSequence` protocol:
  - `lastFrame`, `interactiveFrame` and `todayAppearFrame`
  - `cues`
  - `drawScene(frame:context:size:anchors:)`
  - `dressing(frame:)`
  - `hero(frame:)`, for the handover
  - the final static state

**App**
- `StartUp/StartUpPlayer.swift`: `TimelineView` plus `Canvas`; tap to skip; the Reduce Motion and VoiceOver paths. Today is hidden from VoiceOver and taps until the interactive frame.
- `StartUp/StartUpAnchors.swift`.
- A hero-override environment value that `HeroBlob` reads.
- DEBUG `StartUpPreview`: a variant picker, a frame slider and a `-StartUpFrame N` freeze, for screenshots.
- A tiny test sequence to exercise the player before the real ones exist.

**Tests**
- `StartUpClockTests`: floor, clamp, and a hitch skips frames without slowing.
- `TrackTests`.
- A pure `StartUpGate.shouldPlay` function: costume theme, tracker mode, Today as destination, unlocked, first time, no Reduce Motion, no VoiceOver.
- An app test for hit testing before and after the interactive frame.

### 5. The sequences: Elevator, then Coffin, then Shower
- Each variant gets `Sequences/<Variant>/` with its timeline model, `Canvas` scene (layers as its README §3 lists them) and dressing.
- Timeline tests at each README's frames, with literal values:
  - Elevator: 0, 13, 22, 28, 31, 44 and 61
  - Coffin: 0, 3, 11, 24, 28 and 40
  - Shower: 0, 8, 14, 20, 34, 46, 48 and 61
- Bounds tests: the interactive frame is within its cap, and `lastFrame / 12` is at most 6 s.
- Key-frame renders go to PNGs, compared by eye with `frames.png` and with `reference.html`. Ask Ian to compare motion in a browser.

### 6. Theme picker
- Six neutral swatches plus one Costume swatch.
- Choosing Costume shows a row with Shuffle, Elevator, Coffin and Shower, each with its own swatch. Shuffle is selected the first time Costume is chosen.
- "Play start-up" sits in that row and is hidden with Reduce Motion on.
- New copy in `CopyCatalogue`, including accessibility labels.
- New `AppSymbol.shuffle`. "Play start-up" uses `.resume` (`play.circle`).
- Tests: `CopyLintTests`, `SettingsViewModelTests`, `SettingsRenderTests`, and an app test that the button is hidden with Reduce Motion on.

### 7. Sound and haptics
- Silent placeholder WAVs, one per cue, in CycleTheme `Sounds/`, until Ian supplies the real files:
  - Elevator: ding
  - Coffin: thunder, creak, lid scrape and wing flutter
  - Shower: ring scrape, knife swish, string stab and drain gurgle
- `StartUpCuePlayer`:
  - `AVAudioSession` `.ambient` and preloaded `AVAudioPlayer`s
  - the gurgle fades out by frame 46
  - `UIImpactFeedbackGenerator` in light, heavy, rigid and soft
- Tests: each cue fires once in order, including across skipped frames, and none fires after a skip. Every cue has a resource.

### 8. Final pass
- Run every test command.
- Work through the shared checklist and each variant's acceptance checklist.
- Commit key-frame screenshots under `docs/costume-launch/screenshots/`.
- Write the PR description with a checklist and those screenshots.

## Gate (every phase, on the Mac)

```
cd Packages/CycleCore && swift test
cd Packages/CycleStore && swift test
cd Packages/CycleTheme && swift test
cd Packages/CycleFeatures && swift test
xcodebuild test -project CycleTracker.xcodeproj -scheme CycleTracker -destination 'platform=iOS Simulator,name=iPhone 17'
```

Also run `xcodebuild test -scheme CycleTheme` on the simulator, and check these by hand in the simulator:
- Reduce Motion
- VoiceOver
- tap to skip
- lock and unlock, with no replay
- the smallest and largest supported iPhones

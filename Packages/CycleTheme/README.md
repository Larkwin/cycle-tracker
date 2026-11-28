# CycleTheme

CycleTheme is the app's visual system: the themes, their colour tokens, the fixed tracker and category colours, type, shapes, motion, the SF Symbols allow-list, and the Kiroween costume start-up animations. This README is for anyone who changes a theme, adds one, or works on the start-up animations. It lists the rules the tests enforce, so you know what a new theme has to pass.

As built on 28 November 2026.

The Kiroween costume themes and their start-up animations are Ian's area. Talk to him before you change them.

The design behind it is in `.kiro/specs/we-want-to-build-an/design.md` ("UI") and `docs/costume-launch/`. Where those docs and this README disagree, this README describes the code.

## Running the tests

```
cd Packages/CycleTheme && swift test
```

You can also run `xcodebuild test` with `-scheme CycleTheme` on a simulator. CycleTheme is a package rather than part of the app so that these tests run on the Mac without a simulator. It depends on CycleCore only for the tracker, share category and calendar mark enums. CycleCore cannot hold the theme because it must stay free of SwiftUI.

Some theme checks live in the app's tests (`CycleTrackerTests`):
- `ThemeIntegrationTests`: fonts load through UIKit, and the symbols exist on iOS.
- `TodayDressingRenderTests`: at the largest Dynamic Type size, the costume dressing covers no text, icons or touch targets.
- `StartUpPlayerTests` and `StartUpCuePlayerTests`.
- `SettingsAppearanceTests` and `SettingsRenderTests`.

## Module map

| Path | What it holds |
|---|---|
| `Theme.swift` | `ThemeID`, `Theme`, `ThemeSound`, the six neutral themes and the three costumes |
| `ThemeSelection.swift` | `ThemeSelection`, `Theme.resolved(themeId:costumePick:)`, `Theme.costumeSwatch`, `CostumeShuffle` |
| `ThemeLookup.swift` | `Theme.stored(_:)`, the older lookup. Only `ThemeLookupTests` uses it now. |
| `Tokens/ThemePalette.swift` | `PaletteToken`, `ThemePalette`, `ContrastRule`, `ThemePalette.contrastRules` |
| `Tokens/NeutralPalettes.swift` | The six neutral palettes |
| `Tokens/CostumePalettes.swift` | The three costume palettes |
| `Tokens/FixedColors.swift` | `ColorFamily`, `FamilyColors`, `FixedColorSet.standard`, `BuiltinTracker.colorFamily`, `ShareCategory.colorFamily` |
| `Tokens/CostumeFixedColors.swift` | The costume fixed colour sets |
| `Tokens/RGB.swift`, `Tokens/Contrast.swift` | `RGB`, `Appearance`, `Swatch`; the WCAG contrast maths |
| `Typography.swift`, `FontRegistration.swift` | `FontFace`, `TypeRole`, `Typography`; `ThemeFonts`, with each font's provenance in the header comment |
| `Motion.swift` | `MotionToken`, `ThemeMotion`, `MotionPolicy` |
| `Shapes.swift`, `OrganicBlobShape.swift` | `MarkShape`, `ThemeShapes`; the hero blob shape |
| `Symbols.swift` | `AppSymbol`, the SF Symbols allow-list |
| `SwiftUI/ThemeEnvironment.swift` | `\.theme`, `\.motionPolicy`, `cycleTheme(_:)`, `pinnedAppearance(_:)`, `themeFont(_:)`, `themedAnimation(_:value:)` |
| `SwiftUI/ColorBridge.swift` | `Color(RGB)`, `Color(Swatch)` (a dynamic light and dark colour), `theme.colors.<token>` |
| `StartUp/` | The shared start-up parts: `StartUpSequence`, `StartUp`, `StartUpClock`, `Track`, `StartUpCue`, `StartUpGate`, `StartUpSounds`, `HeroOverride`, `CostumeTimelines` (with `CostumeVariant`), `TodayDressing`, `SketchKit` (`DesignSpace`, `RectMapping`, `SVGPathCache`) and `SVGPath` |
| `Sequences/<Variant>/` | Each costume's `<Variant>Scene` (its timeline, decoded) and `<Variant>Sequence`. The Elevator also has `DingLettering`. |
| `Fonts/` | Seven font files and four SIL Open Font License texts |
| `Sounds/` | Nine start-up sounds, all silent placeholders for now (see "Provisional and unused") |
| `Timelines/` | `elevator.json`, `vampire.json` and `slasher.json`: byte-identical copies of `docs/costume-launch/<variant>/timeline.json` |

## How the stored choice becomes a theme

### Theme IDs

| `ThemeID` | Name in Settings | Kind | Appearance |
|---|---|---|---|
| `dusk` | Dusk | Neutral, the default (`Theme.default`) | Follows the device |
| `lagoon` | Lagoon | Neutral | Follows the device |
| `moss` | Moss | Neutral | Follows the device |
| `saffron` | Saffron | Neutral | Follows the device |
| `sky` | Sky | Neutral | Follows the device |
| `plum` | Plum | Neutral | Follows the device |
| `costumeElevator` | Elevator | Costume | Light |
| `costumeVampire` | Coffin | Costume | Dark |
| `costumeSlasher` | Shower | Costume | Light |

- The raw value is what `settings.theme_id` stores. Never rename a case.
- An unknown or missing value shows `Theme.default` (Dusk). A costume is never the default (Req 7.9).
- `Theme.neutral` sets the order of the neutral swatches in Settings. The Costume row comes from `ThemeSelection.costumeOptions`, built from `ThemeID.costumes` (Shuffle first). `Theme.all` is neutral followed by costumes.
- The theme names come from `Theme.name`, not from `CopyCatalogue`.

### Stored values

- `settings.theme_id` holds a `ThemeID` raw value, or `"costumeShuffle"` (`ThemeSelection.costumeShuffleValue`) for Costume with Shuffle.
- `settings.costume_last_pick` holds Shuffle's pick as a `ThemeID` raw value. It was added in CycleStore's schema migration `v8`. It sits in the encrypted settings table, not `UserDefaults`.

### `Theme.resolved(themeId:costumePick:)`

This is the one function the app uses to turn those two values into a theme:
- A chosen theme is that theme, whatever the pick.
- Shuffle is the costume in `costumePick`. If there is no pick, or the pick names no costume, it is the first costume (`Theme.costumes[0]`, the Elevator).
- No choice, or an unknown one, is `Theme.default`.

It is called in `CycleTracker/App/TrackerRootView.swift`, `CycleTracker/Settings/SettingsScreen.swift` and `CycleTracker/Viewer/ViewerOnlyRootView.swift`. Everything outside those roots (launch, the lock screen, the shield) uses `Theme.default`, applied in `CycleTracker/CycleTrackerApp.swift`.

### Shuffle

- `CostumeShuffle.pick(excluding:using:)` picks at random from `ThemeID.costumes`, never the last pick. When the last pick is nil or not a costume, any costume can come up.
- CycleFeatures does not depend on CycleTheme, so the app passes the pick in. CycleFeatures holds the `CostumeShuffler` type (`CostumeShuffler.swift`), and the app supplies `CostumeShuffler.live` (`CycleTracker/App/CostumeShuffler+Live.swift`).
- `AppComposition` re-picks once per process, after the store opens and before any themed view draws (startup order, step 2 in `AppComposition.swift`). The pick is written to `costume_last_pick`.
- When someone chooses Shuffle in Settings and no pick is stored, `SettingsViewModel` makes one in the same write.
- A tap on the Costume swatch from any other theme chooses Shuffle (`ThemeSelection.choosingCostume`), because nothing records which variant was chosen before. The row below it is `ThemeSelection.costumeOptions`: Shuffle, then each variant.

### Applying the theme and pinning the appearance

- `cycleTheme(_:)` puts the theme in the environment, sets `ink` as the default text colour and `link` as the tint, and registers the bundled fonts. It sets no colour scheme.
- `Theme.appearance` is nil for every neutral theme, so they follow the device (Req 11.6). Each costume is pinned to the appearance it was designed in.
- The roots apply `pinnedAppearance(theme)` next to `cycleTheme(theme)`, so the status bar and system controls match a pinned costume.
- **The sheet quirk.** A presented sheet keeps the last appearance asked of it. If its preference goes from pinned back to nil, the window follows the device again, but the open sheet does not change until it is shown again. So Settings, where the theme can change while the sheet is open, uses `pinnedAppearance(theme, otherwise: presenterColorScheme)`. The preference then stays explicit and changes at once.

## Colour tokens

Each theme has a `ThemePalette` of 18 tokens. Each token is a `Swatch` with a light and a dark value. Screens read them as `theme.colors.<token>`.

| Token | Use |
|---|---|
| `ground` | Screen background |
| `card` | Cards and fields. White in every neutral light palette. |
| `ink` | Main text |
| `muted` | Secondary text |
| `accent` | A fill: the hero shape, the selected tab pill, today in the calendar |
| `soft` | The shape behind the hero, info panels, the step bar track |
| `line` | Dividers |
| `edge` | History bars |
| `fieldBorder` | Borders of text fields, outline buttons and unselected options on theme surfaces |
| `link` | Text links and the tint of system controls |
| `onAccentPrimary` | Main text and icons on `accent` |
| `onAccent` | Secondary text and outlines on `accent` |
| `primaryFill` | The primary button fill |
| `onPrimary` | Text on `primaryFill` |
| `nav` | Tab bar fill |
| `navMuted` | Unselected tab labels and icons |
| `navSelected` | The selected tab's pill |
| `onNavSelected` | Text and icons on `navSelected` |

Rules:
- `accent` is never text on `ground` or `card`. Use `link` for coloured text. In dark appearance `accent` is too dark to read.
- `edge` is not a border colour. At about 1.8:1 it fails SC 1.4.11, so field and control borders use `fieldBorder`.
- In the neutral themes:
  - `link` equals `accent` in light, and is a lighter tint of it in dark.
  - `primaryFill` equals `ink` in light. In dark, `ink` is light, so the button inverts.
  - `navSelected` and `onNavSelected` default to `accent` and `onAccentPrimary`. The Shower's pill is paper (`#E9E7E3`) with ink.
- Eight tokens are not in design.md's token table: `card`, `fieldBorder`, `link`, `onAccentPrimary`, `primaryFill`, `onPrimary`, `navSelected` and `onNavSelected`.

## Fixed colours

Tracker, share category and bleed colours sit outside the palette, in a `FixedColorSet`:
- Ten families (`ColorFamily`): `flow`, `pain`, `mood`, `energy`, `sleep`, `discharge`, `sexual`, `medication`, `notes`, `cyclePhase`.
- Each family has `soft` (card and chip fill, a `Swatch`), `strong` (the dot, selected option fill and switch-on fill) and `optionBorder` (an unselected option's border, a `Swatch`).
- Each set has `bleed`, `logButtonDot` and `onStrong` (text and icons on `strong` and on `bleed`).

**Read `theme.fixed`, never `FixedColorSet.standard`.** `theme.fixed` is the theme's own set, or the standard one. The neutral themes have no set of their own. Each costume has one, which replaces the standard set while that costume is active.

The standard set:
- `bleed` is `#C2410C`, the same as flow's `strong`.
- `logButtonDot` is `#F08A5D`.
- `onStrong` is white.
- `strong` is the same in both appearances. `soft` and `optionBorder` have dark values.

Mapping (`BuiltinTracker.colorFamily`, `ShareCategory.colorFamily`):
- A category with several trackers uses its first tracker's family: Mood for "Mood and energy", Pain for "Pain and symptoms".
- The trackers added at step 25e borrow a family until they are designed: symptoms uses pain, physical activity uses energy, and digestion uses discharge. The pregnancy test, in no category, uses notes.
- "Cycle phase and prediction" uses `cyclePhase`.

## Contrast rules the tests enforce

The thresholds are `Contrast.minimumForText` = 4.5 (SC 1.4.3) and `Contrast.minimumForNonText` = 3.0 (SC 1.4.11). Derived colours aim higher, to leave a margin: 3.2:1 where 3:1 is needed, and 4.7:1 where 4.5:1 is needed.

**Palette pairs** (`ThemePalette.contrastRules`). Checked for every theme in `Theme.all`, in both appearances, by `NeutralThemeTests.testEveryContrastRuleHoldsInBothAppearances`.

| Foreground | On | At least |
|---|---|---|
| `ink`, `muted`, `link` | `ground`, `card`, `soft` | 4.5:1 |
| `onAccentPrimary`, `onAccent` | `accent` | 4.5:1 |
| `onPrimary` | `primaryFill` | 4.5:1 |
| `navMuted` | `nav` | 4.5:1 |
| `onNavSelected` | `navSelected` | 4.5:1 |
| `fieldBorder` | `card`, `ground` | 3:1 |

**Fixed-set pairs.** Checked for every theme's `theme.fixed`, in both appearances, for all ten families, by `FixedColorContrastTests`.

| Pair | At least |
|---|---|
| Theme `ink` and `muted` on the family's `soft` | 4.5:1 |
| `onStrong` on each family's `strong` | 4.5:1 |
| `onStrong` on `bleed` | 4.5:1 |
| `optionBorder` against the family's `soft` and the theme's `card` | 3:1 |
| `onStrong` against `optionBorder`, so a switch's thumb shows on its track when off | 3:1 |
| `bleed` against the theme's `ground` and `card`, so the dashed "predicted" ring shows | 3:1 |

**Costume-only pairs.** These are checked in each costume's pinned appearance by `CostumeThemeTests.testCostumeThumbsAndLogDotsShow`.

| Pair | At least |
|---|---|
| `onStrong` on `link` and on `fieldBorder` (the theme switch's thumb) | 3:1 |
| `logButtonDot` on `primaryFill` | 3:1 |

They are not rules for every theme: the white thumb on a neutral theme's dark `link` is about 2.5 to 2.8:1.

**Other value checks:**
- `NeutralThemeTests` pins the light values of the design's ten tokens to design.md's table, as literal hex. It also checks, in light: `card`, `onAccentPrimary` and `onPrimary` are white, and `primaryFill` equals `ink`.
- `CostumeThemeTests` pins every costume palette token and fixed-set value as literal hex. It also checks that each costume's tokens and fixed colours are the same in light and dark.
- The Shower is greys only:
  - `CostumeAcceptanceTests.testTheShowerHasNoColour`: every colour in its timeline, palette and fixed set has channels within 10 of each other.
  - `CostumeThemeTests.testTheShowerFixedColours`: its families are warm greys (red ≥ green ≥ blue, and red − blue < 12).
- `FixedColorContrastTests`: a neutral theme has no set of its own (`fixedColors` is nil).

## Provisional dark values and known gaps

Dark appearance is not designed yet. Every neutral dark value is provisional. The header of `Tokens/NeutralPalettes.swift` explains how each was derived from the light tokens so that every rule above still passes. In short:
- Dark `ground` and `card` are the light `ink` darkened, to a relative luminance of at most 0.005 and 0.0095. That keeps the `#C2410C` bleed at 3:1 or more for the predicted ring.
- Dark `link` is `accent` lightened to at least 4.7:1.
- The primary button inverts.

The standard set's dark `soft` and `optionBorder` are provisional too (`Tokens/FixedColors.swift`).

Known gaps, to settle when dark is designed:
- `accent` against the dark `card` is about 2.2 to 2.9:1. The "today" square in the calendar and the selected tab pill rely on their white text to be seen, not on the fill.
- The white switch thumb on a neutral theme's dark `link` is about 2.5 to 2.8:1 (Lagoon about 2.45, Dusk about 2.76). The comment in `CostumeThemeTests` still says 2.9.

The costumes have no dark design. They are pinned, and their light and dark values are equal.

## Type

| Face | File | Used by |
|---|---|---|
| Fraunces 72pt SemiBold | `Fraunces_72pt-SemiBold.ttf` | Display in the neutral themes and the Elevator |
| DM Sans Regular, Medium, SemiBold, Bold | `DMSans-*.ttf` | Text in every theme |
| Cormorant Garamond Bold | `CormorantGaramond-Bold.ttf` | The Coffin's display face |
| Bebas Neue Regular | `BebasNeue-Regular.ttf` | The Shower's display face (capitals only) |

- Screens ask for a role (`themeFont(_:)`), never for a font or size.
- Every role scales with Dynamic Type through `Font.custom(_:size:relativeTo:)`.
- Sizes at the default text size:

  | Role | Face | Size |
  |---|---|---|
  | `screenTitle` | Display | 30 |
  | `heroNumber` | Display | 92 |
  | `heroNumberCompact` | Display | 84 |
  | `heroSubline` | Medium | 24 |
  | `sectionTitle` | Display | 20 |
  | `code` | Display | 34 |
  | `body` | Regular | 17 |
  | `bodyStrong` | SemiBold | 17 |
  | `bodySmall` | Regular | 15 |
  | `label` | Medium | 13 |
  | `chip` | SemiBold | 14 |
  | `button` | Bold | 17 |
  | `tab` | SemiBold | 11 |

- `ThemeFonts.registerBundledFonts()` registers the fonts at run time, so the app needs no `UIAppFonts` entry. `cycleTheme(_:)` calls it.
- A missing face would fall back to the system font without any warning. `ResourceTests.testBundledFontsRegister` catches that.

## Shapes

- `ThemeShapes.standard` is used by every theme, the costumes included:

  | Value | Points |
  |---|---|
  | Card corner radius | 24 |
  | Small card corner radius | 16 |
  | Field corner radius | 14 |
  | Primary button height | 56 |
  | Screen side padding | 20 |
  | Calendar day size | 36 |

- Chips, option buttons and primary buttons are capsules.
- Calendar marks differ by shape (Req 5.2): a filled circle for logged bleed, a dashed ring for predicted bleed, a small square for other entries.
- `ThemeShapes.minimumTouchTarget` is 44 pt (Req 11.7).
- The hero blob is `OrganicBlobShape.heroFront` over `heroBack`. The back shape is drawn rotated −8°.

## Motion

| `MotionToken` | Seconds | What |
|---|---|---|
| `logConfirmation` | 0.4 | The hero cross-fades to "Day 1" while the blob scales from 0.96 to 1 |
| `toast` | 0.25 | The undo toast slides in |
| `sheet` | 0.25 | A bottom sheet slides in |
| `fade` | 0.2 | Small changes, such as "Saved" |
| `tap` | 0 | Option and switch taps: instant, with haptics |
| `shake` | 0.4 | A wrong passcode. With Reduce Motion on, nothing moves. |

- `ThemeMotion.maximumDuration` is 0.6 s (Req 11.4). `ThemeMotion.init` cuts any longer duration to 0.6. `MotionTests` checks every theme.
- With Reduce Motion on, `MotionPolicy` makes every duration 0 (Req 11.5). `MotionPolicy.perform` also turns off implicit animations, so Reduce Motion wins over any `.animation` modifier.
- Animations are ease-in-out, never springs, so the duration is exact.
- Screens use `themedAnimation(_:value:)` or `@Environment(\.motionPolicy)`. They do not call `withAnimation` or `.animation` with their own durations.
- The one exception is a costume's start-up animation (Req 11.10). It does not go through `ThemeMotion`; see below.

## Symbols

- Icons come only from `AppSymbol`. Use `Image(symbol:)` or `Label(_:symbol:)`, not `Image(systemName:)`.
- The list holds nothing named with "heart", "flower", "figure" or "person", and not `camera.macro`, which draws a tulip (Req 7.4). Circle avatars show the person's initial.
- To add an icon, add a case. Read "Rules claimed but not enforced" first.

## Start-up animations, as built

### Package and app

| Where | What |
|---|---|
| CycleTheme | `StartUpSequence` (each variant's frames, scene, dressing, hero and cues), `StartUpClock`, `Track`, `StartUpCue`, `StartUpGate`, `TodayDressing`, `HeroOverride`, the timelines and the three sequences |
| `CycleTracker/StartUp/` | `StartUpPlayer` (the overlay: a `TimelineView`, tap to skip, hiding Today until it may show), `StartUpPlayback` (one run), `StartUpCuePlayer` (sound and haptics), `StartUpAnchors` (what Today measures), `TodayDressingView`, the DEBUG `StartUpPreview` and `StartUpTestSequence` |
| `CycleFeatures/AppComposition.swift` | The once-per-launch flag and the "Play start-up" request |
| `CycleTracker/App/TrackerRootView.swift` | Builds the gate's conditions and starts the playback |

### Clock and frames

- 12 drawings a second (`StartUpClock.framesPerSecond`).
- `frame = floor(seconds × 12)` from wall-clock time. There is a 1e-6 epsilon, so that k/12 seconds always lands on frame k.
- A hitch skips frames; the animation never slows down. Lookups are clamped, so the last frame always lands.
- `Track` holds each value for its frame, with no tweening. `values[i]` applies on frame `startFrame + i`, and the last value holds after that. `value(at:)` is nil before the start, which means hidden.

| Variant | `lastFrame` | `interactiveFrame` | `todayAppearFrame` | Hero handover |
|---|---|---|---|---|
| Elevator | 61 (5.1 s) | 30 (2.5 s) | 30 | 38 |
| Coffin | 40 (3.3 s) | 28 (2.3 s) | 28 | None: the hero pops in under the flash at 28 |
| Shower | 61 (5.1 s) | 47 (3.9 s) | 46 | 55 |

`StartUpSequenceInvariantTests` enforces these limits:
- `interactiveFrame` is at most 30. The 48-frame limit applies only to `.costumeSlasher` (4 s, Req 11.10).
- `lastFrame / 12` is at most 6 s.
- `todayAppearFrame` ≤ `interactiveFrame` ≤ `lastFrame`.

### What a sequence must do

- Before `todayAppearFrame`, Today is laid out but invisible, so its anchors are measured from the first frame.
- From `todayAppearFrame`, Today shows under the scene.
- From `interactiveFrame`, Today takes taps and VoiceOver. Before it, the scene catches every tap, and a tap skips to the end. After it, a tap reaches Today and also finishes the animation.
- At `lastFrame`, `hero(frame:)` is nil and `dressing(frame:in:)` equals `TodayDressing.items(for:in:)`. The end is the real view, so the overlay can go without a jump.
- At the hero handover, the scene stops drawing the red (Elevator) or the dot (Shower), and `HeroBlob` draws it from the sequence's `HeroOverride`. Reference rects map onto the measured hero with `RectMapping`, component by component.
- Scenes draw in a 390 × 844 pt `DesignSpace`, scaled to `min(width / 390, height / 844)` and centred. Lines that run to the design space's edges use `DesignSpace.pinnedToEdges`.
- Line wobble comes from three pre-jittered copies of each stroke, shown as copy `frame % 3` (`SketchGroup`). No blur, shadows, gradients or filters.

### When it plays

`StartUpGate.shouldPlay` is true only when all of these hold:
- the theme is a costume, and it has a start-up;
- tracker mode (not onboarding, not viewer-only);
- the app opens on Today with nothing over it (an invite, a debug screen);
- unlocked;
- the launch's first time, or a replay from Settings;
- Reduce Motion is off. With it on, nothing plays and Today shows the finished dressing;
- VoiceOver is off. With it on, the animation is skipped and focus lands on Today.

The once-per-launch flag is on `AppComposition` (`consumeStartUp()`), above `AppLockGate`, and is not persisted. `AppLockGate` drops its content when it locks, so a flag kept below it would replay after every unlock. The first unlocked tracker appearance consumes the flag, whether or not the animation then plays.

"Play start-up" in Settings calls `requestStartUpReplay()`. The tabs close Settings, select Today, and play under the same gate. The button is hidden while Reduce Motion or VoiceOver is on (`SettingsThemePicker.showsPlayStartUp`).

### Cues

- `StartUpCue.due` fires the cues of every frame crossed, once each, in order, so a hitch never drops a cue.
- Sound and haptic frames:
  - **Elevator:** the ding sound and a light haptic at the ding (frame 13). These are set in `ElevatorSequence.cues`; its timeline has no `sounds` key.
  - **Coffin and Shower:** read from their timeline's `sounds` and `haptics`.
  - **Shower gurgle:** fades from frame 34 and is silent and stopped at 46, when the drain is removed. The one-second fade is this port's choice.
- A haptic name must be `light`, `heavy`, `rigid` or `soft` (`StartUpCue.Haptic`). Any other name in a timeline is dropped without an error.
- `StartUpCuePlayer` uses the `.ambient` audio session, so it respects the silent switch and mixes with the user's music. A skip stops every sound.

### Timelines

- Values come from `timeline.json`, never from `reference.html`.
- The copies in `Timelines/` must stay byte-identical to `docs/costume-launch/<variant>/timeline.json`. `CostumeTimelineTests.testTheBundledCopiesMatchTheDocs` compares them. To change a timeline, edit the docs copy, then copy it over.
- A bundled timeline that fails to decode stops the app (`preconditionFailure`). The tests decode every one.

### Today dressing

`TodayDressing.items(for:in:frame:)` places the drips, bats, cobweb, rod, rings and spatter from the timeline, re-anchored to what Today measured (`TodayDressingInput`):
- items on the top edge, against the screen's width;
- items round the hero, against the hero;
- items on the tab bar, against the tab bar.

Rules (`TodayDressingTests`):
- An item never covers text, icons or touch targets. It keeps `TodayDressing.clearance` (4 pt) from:
  - the header text and the Settings button;
  - the hero's text;
  - the tab icons and labels;
  - Today's content at rest, and the undo toast.
- When there is no room, a drip stops short, the cobweb shrinks, and anything else drops out.
- Nothing is drawn above the status bar (`statusBarBottom`), at rest or on any frame.
- Each costume keeps room under the status bar for its top pieces: `TodayDressing.reservedTop(for:)`, 0 for a neutral theme. `TodayView` starts its content at `max(8, reservedTop)`.
- The fixtures are the iPhone 17 (402 × 874), iPhone SE (375 × 667) and iPhone 17 Pro Max (440 × 956), plus the iPhone 17 with the undo toast.

When no start-up is playing, `TodayDressingView` draws the final dressing on Today whenever a costume is active. That includes Reduce Motion, when nothing plays.

## Add a neutral theme

Files to touch:
1. `Theme.swift`:
   - a `ThemeID` case. Its raw value is stored, so choose it once.
   - the case in `ThemeID.theme`.
   - a `Theme.<name>` static made with `makeNeutral`.
   - the theme in `Theme.neutral`. Its position is its place in Settings.
2. `StartUp/CostumeTimelines.swift`: add the case to the `return nil` list in `CostumeVariant.init?(themeID:)`. The switch is exhaustive, so the build fails until you do.
3. `Tokens/NeutralPalettes.swift`: a `ThemePalette` with all 16 required tokens. Leave out `navSelected` and `onNavSelected`, so they default to `accent` and `onAccentPrimary`. Derive the dark values as the file's header describes.
4. design.md, "Theme tokens": add the light values to the table.

Nothing else is needed for Settings: `SettingsThemePicker` lists `Theme.neutral`.

Tests that fail until updated:
- `NeutralThemeTests.testSixNeutralThemesWithDuskAsDefault`: the six names are hard-coded.
- `NeutralThemeTests.testLightTokensMatchTheDesignTable`: add the theme's ten design hex values. The test also asserts, in light, that `card`, `onAccentPrimary` and `onPrimary` are white and `primaryFill` equals `ink`, and that `appearance` and `startUp` are nil.

Tests the new palette must pass:
- `NeutralThemeTests.testEveryContrastRuleHoldsInBothAppearances`.
- `FixedColorContrastTests`: the theme's `ink` and `muted` on all ten standard `soft` colours, the standard `optionBorder` against each `soft` and the theme's `card`, and `bleed` against its `card` and `ground`, in light and dark.
- `CostumeThemeTests.testTheNeutralThemesShowTheSelectedTabInAccent`.
- `MotionTests`, `ResourceTests`, `ThemeLookupTests`, `ThemeSelectionTests`. These need no change.

Req 7.3 says no default theme may be pink. No test checks that.

## Add a costume variant

Talk to Ian first. Files to touch:
1. `Theme.swift`:
   - a `ThemeID` case whose raw value starts with `costume`;
   - the case in `ThemeID.costumes` (Settings order) and in `ThemeID.theme`;
   - a `Theme.<name>` static made with `makeCostume`, which needs a palette, typography, fixed colours, an appearance and a start-up;
   - the theme in `Theme.costumes`.
2. `StartUp/CostumeTimelines.swift`:
   - a `CostumeVariant` case. Its raw value is the docs folder name and the `Timelines/` file name.
   - the case in `init?(themeID:)` and `themeID`. Keep `CostumeVariant.allCases` in the same order as `ThemeID.costumes`.
   - a `<Variant>Timeline` model and a `CostumeTimelines` static.
3. `Tokens/CostumePalettes.swift`: a `ThemePalette`, each token the same in both appearances (`both(_:)`).
4. `Tokens/CostumeFixedColors.swift`: a `FixedColorSet`, the same in both appearances.
5. For a new face:
   - a `FontFace` in `Typography.swift`, added to `FontFace.bundled`, and a `Typography`;
   - the .ttf and its OFL text in `Fonts/`;
   - its provenance in the header of `FontRegistration.swift`.
6. `Timelines/<variant>.json`: a byte-identical copy of `docs/costume-launch/<variant>/timeline.json`.
7. `Sequences/<Variant>/`: a `<Variant>Scene` decoded from the timeline, and a `<Variant>Sequence` that conforms to `StartUpSequence`.
8. `StartUp/TodayDressing.swift`: add the variant to the switches in `items(for:in:frame:)` and `topReach(of:)`, and add a `DressingMotion.<variant>(…)` function and a `Layout.<variant>(…)` final-layout method for `items(for:in:frame:)` to call.
9. `Sounds/<name>.wav`: one file for each sound the sequence cues.

Tests that fail or crash until updated:
- `ThemeSelectionTests`:
  - `testThreeCostumesAfterTheNeutralThemes` (ids and names);
  - `testEachCostumeIsPinnedToTheAppearanceItWasDesignedIn` (`[.light, .dark, .light]`);
  - `testStoredValuesRoundTrip` (the list of `costume…` raw values).
- `CostumePickerTests.testTheRowIsShuffleThenEachVariant`: the Costume row is hard-coded as Shuffle then the three variants.
- `TodayDressingTests.testEachCostumeMakesRoomForItsWholeTop`: it force-unwraps a per-variant `tops` dictionary, so it crashes for a new variant.
- `SVGPathTests.testEveryShapeInTheTimelinesParses`, only if the new timeline holds SVG markup strings (`<…`): it expects exactly two across all timelines.
- `ResourceTests` and the app's `ThemeIntegrationTests`, for a new font: both expect 7 faces and 4 licences.
- `StartUpSequenceInvariantTests`: the 48-frame limit is keyed to `.costumeSlasher`. Any other costume must be usable by frame 30.
- Add literal-hex tests for the new palette and fixed set in `CostumeThemeTests`, as for the other three.

Tests the variant must pass:
- `NeutralThemeTests.testEveryContrastRuleHoldsInBothAppearances` and `FixedColorContrastTests`.
- `CostumeThemeTests`:
  - `testACostumeLooksTheSameInBothAppearances`;
  - `testCostumeThumbsAndLogDotsShow`.
- `CostumeTimelineTests`:
  - `testTheBundledCopiesMatchTheDocs`;
  - `testEachVariantIsACostumeTheme`.
- `StartUpSequenceInvariantTests`:
  - `todayAppearFrame` ≤ `interactiveFrame` ≤ `lastFrame`, and within the limits above;
  - no hero override at `lastFrame`;
  - the last frame's dressing equals the final dressing, to 0.01 pt;
  - cues are in order and within the frames;
  - the dressing before `todayAppearFrame` differs from the final one.
- `StartUpSoundTests`:
  - every costume needs at least one sound cue;
  - each sound file must decode;
  - a fade or stop must follow its sound.
- `TodayDressingTests`:
  - nothing covers what it must not, on the three device fixtures and with the toast;
  - nothing goes above the status bar on frames 0 to 80;
  - `reservedTop` is more than 8.

Add the variant for coverage in these too. They do not fail without it:
- `variants` in the app's `TodayDressingRenderTests`;
- `CostumeShuffler.inOrder` in CycleFeatures' `TestSupport.swift`.

## Rules claimed but not enforced

- **Symbol exclusions.** Until 28 November the header of `Symbols.swift` said the theme tests check that no symbol is from the excluded groups. No such test exists, and the header now says so. `ResourceTests.testEveryAllowListedSymbolExists` and the app's `ThemeIntegrationTests` only check that each name exists. Until a test is added, check a new `AppSymbol` by hand against the exclusions.
- **44 pt touch targets.** `ThemeShapes.minimumTouchTarget` is a constant that screens apply themselves. No theme test checks it, and design.md and the costume docs now say so. The app's `TodayDressingRenderTests` checks only that the dressing does not cover touch targets.
- **Not pink** (Req 7.3) has no test.

## Provisional and unused

- **Sounds.** All nine files in `Sounds/` are silent placeholders: 22.05 kHz, 16-bit mono, every sample zero. The start-ups make no sound until Ian supplies the real files. A replacement keeps the same name and `.wav` extension (`StartUpSounds.url(named:)`).
- **`ThemeSound`.** `Theme.sound` exists, but no theme sets it and nothing plays it. The start-up sounds are cues, not `ThemeSound`.
- **`Theme.stored(_:)`.** It is superseded by `Theme.resolved`, which handles Shuffle. Only `ThemeLookupTests` calls it.
- **Neutral dark values** (see above).
- **Blood imagery.** Whether to offer the costume without blood imagery is still open (design.md, "Not designed yet"; `tasks.md`'s open design items). No such option exists.

## Debug launch arguments

`-Theme <id>`, `-StartUpSequence test`, `-StartUpFrame <n>` and `-StartUpPreview` are described in the root `README.md` and in `CycleTracker/App/SampleHistoryLaunch.swift`.

# Kiroween costume themes and their start-up animations

> **Status: built.** This folder was the design, written before the build. The three variants are built and on main. This README is now the record of what was decided. [`Packages/CycleTheme/README.md`](../../Packages/CycleTheme/README.md) describes the code as built, and it wins where the two differ. The costume themes are Ian's area.

The costume theme is opt-in. It is a family of costume variants. Each variant is a full theme with its own look: palette, fixed colours, display type and the small horror touches on Today. Each also has its own start-up animation.

In Settings, someone picks Costume and then either **Shuffle** or one specific variant. Shuffle picks a different variant on each cold launch.

| Variant | Name in Settings | `ThemeID` | Start-up idea | Status | Folder |
|---|---|---|---|---|---|
| The elevator | Elevator | `costumeElevator` | The elevator dings, the doors open, and a wave of blood drains into the Today hero | Built | [`elevator/`](elevator/README.md) |
| Gothic vampire | Coffin | `costumeVampire` | Lightning, then a coffin seen from above. The lid creaks and slides off, bats burst out, and a second strike shows Today. | Built | [`vampire/`](vampire/README.md) |
| Slasher | Shower | `costumeSlasher` | In film greys. A shower curtain slides aside onto subway tiles and a shadow raising its hands, a knife swings down, then a slow push in on the drain with an iris, and the plughole becomes the dot. | Built | [`slasher/`](slasher/README.md) |

The names are final:
- The variants' names are their themes' names (`Theme.name` in `Packages/CycleTheme/Sources/CycleTheme/Theme.swift`), as for the neutral themes.
- "Costume", "Shuffle" and "Play start-up" are in `CopyCatalogue`.

This README covers what is shared by every variant: the decisions, and the rules every start-up animation follows. Each variant's folder has its own look and animation, a reference player, frame data and a contact sheet. Key-frame screenshots of the build are in [`screenshots/`](screenshots/).

## 1. Decisions

- **Opt-in, not the default.**
  - Dusk stays the default theme, in the hackathon build too.
  - Costume appears in the theme picker like any other theme, so the start-up animation is never the first thing someone sees.
- **A family of variants, each with its own look.**
  - Each variant is a complete `Theme`, with its own palette, fixed colours, display face and start-up animation.
  - Shapes, spacing, the hero blob and the motion durations are Dusk's. No variant has a `ThemeSound`.
  - Each meets the same allow-list, contrast and Reduce Motion rules as every other theme. `Packages/CycleTheme/README.md` lists what the tests check, and two rules the tests do not check (the symbol exclusions and touch targets).
- **Each look is pinned to the appearance it was designed in.** The Elevator and the Shower are light, and the Coffin is dark. While a variant is active, the app asks for that colour scheme, so the status bar and system controls match. Every other theme follows the device.
- **Shuffle or pick.**
  - Choosing Costume shows a choice of Shuffle or one specific variant. Shuffle is selected when Costume is first chosen.
  - Shuffle picks a variant at random on each cold launch, never the same one twice in a row. The whole look changes with it.
- **The start-up animation is a one-off exception to the 600 ms rule.** It is not a state-change animation and does not go through `ThemeMotion`. It is bounded instead by the rules in section 3.
- **Built natively in SwiftUI.** There is no Lottie or video and no new dependency.
- **Colours stay consistent across the app while a variant is active.**
  - Each variant replaces the fixed tracker, category and bleed colours with its own set, matched to its look, so no screen breaks the theme.
  - The replacement set meets the same contrast pairs as the standard set.
  - Each variant's README lists its set:
    - the elevator: muted inky hues, with blood-red bleed marks;
    - the vampire: jewel tones on night, with bright crimson bleed marks;
    - the slasher: greys only, so no colour appears anywhere in it.

## 2. Spec changes (applied)

The decisions above changed agreed requirements. The changes were agreed and applied before the build:
- `requirements.md`: Requirement 7, criterion 9 was replaced (at least three variants, never the default, one variant or Shuffle). Requirement 11, criterion 10 was added (the start-up animation's rules and limits).
- `design.md`: the costume decision in "Decisions from the design round", "Rules that hold on every screen", "Tracker and category colours", and the test plan's animation check, which now excludes start-up animations.
- `tasks.md`: task 8.13, a sub-task for the shared start-up player, and task 8.14's animation-cap note.

**Still open.** Whether to offer the costume without blood imagery (design.md, "Not designed yet"; the open design items in `tasks.md`). No such option exists.
- Does a no-blood option exist? If so, is it per variant, or does it turn the start-up animation off?
- The gothic variant could be the low-blood one.

## 3. Rules every start-up animation follows

- **One sketch style throughout. This is the visual throughline across every variant.**
  - Hand-drawn lines with a slight wobble: three pre-jittered copies of each stroke, swapped every drawing.
  - Flat fills, with no gradients, blur or glow effects.
  - Lines draw themselves in.
  - Motion on twos.
  - Each variant changes the palette, props and story, never the drawing style.
  - The Today dressing (drips, bats, cobwebs) is drawn in the same style. The app's own UI stays clean and readable.
- **When it plays.**
  - The active theme must be a costume variant.
  - It plays on a cold launch, once the app is unlocked and Today is the destination, with nothing (such as an invite) over Today. It never plays during onboarding or in viewer-only mode.
  - With no lock set, it plays right after launch.
- **It never plays over the lock.**
  - The player lives inside `AppLockGate`'s unlocked content, so no cycle data is ever visible before unlock.
  - The "already played" flag lives above `AppLockGate`, on `AppComposition`, and is not persisted. `AppLockGate` drops its content subtree when it locks, so a flag inside the content would replay the animation after every unlock.
- **Once per cold launch.** It does not replay when returning from the background or unlocking again. The first unlocked appearance of the tabs takes the flag, whether or not the animation then plays.
- **Tap to skip.** Before Today is usable, a tap anywhere jumps to the end state at once. After that, a tap reaches Today and also finishes the animation. That covers Req 11.8.
- **Reduce Motion: none.** Today appears in the variant's finished state.
- **VoiceOver: none.** While VoiceOver is on, the animation does not play and focus lands on Today straight away.
- **Bounded.**
  - Today must be usable by 2.5 s (frame 30), and everything must settle by 6 s. Today stays hidden from VoiceOver until it is usable.
  - The slasher is the one agreed exception, because its slow drain shot is the point of it. Its Today is usable at frame 47 (3.9 s), under a limit of frame 48 (4 s, Req 11.10).
- **Play start-up.** Settings has a "Play start-up" button in the Costume row. It closes Settings, selects Today and plays the active variant under the same rules. It is hidden while Reduce Motion or VoiceOver is on.
- **Timing.**
  - Draw on twos: 12 drawings a second, `frame = floor(seconds × 12)`, from wall-clock time. If the main thread hitches, frames are skipped and the animation never slows down.
  - Values are held per frame with no tweening, and no implicit animations or springs on top.
  - Clamp lookups to the last value so the end state always lands. The web mockup got stuck one frame short through floating-point rounding.
- **Drawing.**
  - Use `TimelineView` plus `Canvas`.
  - Use no blur, shadows, Core Image or Metal filters.
  - Sketchy line wobble comes from three pre-jittered copies of each stroke, shown as copy `frame % 3`.
- **Layout.**
  - Each variant's scene is drawn in a 390 × 844 pt design space, scaled to fit and centred.
  - Anything that lands on the real UI (the Today hero, the tab bar, the screen edges) is measured at runtime with anchor preferences, not hard-coded.
- **Sound and haptics.**
  - Cues sit on specific frames. Every frame crossed fires its cues once, so a hitch never drops one. A skip stops every sound.
  - Sound uses the `.ambient` audio session, so it respects the silent switch and doesn't stop the user's music.
  - The bundled sounds are still silent placeholders until the real files are supplied.
- **Today dressing.**
  - Leftovers such as drips and spatter are part of the variant's Today look whenever that variant is active, drawn at their final size.
  - The start-up animation is the only time they move.
  - At the largest Dynamic Type size they never cover text, icons or touch targets.
  - They never cover the status bar either (Ian, 25 November 2026). What each variant's README places on "the top edge" hangs from where the status bar ends. Each variant keeps just enough room there for its top pieces, and Today's header starts below that room.

## 4. Architecture

[`Packages/CycleTheme/README.md`](../../Packages/CycleTheme/README.md) describes the architecture as built, with checklists for adding a variant. In short:
- **Themes.** Each variant is a `ThemeID` case and a full `Theme` in `Theme.costumes`, so the palette, fixed-colour and motion tests cover it. Each `Theme` has these optional parts:
  - `fixedColors`, a `FixedColorSet`;
  - `startUp`, a `StartUp`, which wraps a `StartUpSequence`;
  - `appearance`, its pinned appearance.

  Screens read the fixed colours as `theme.fixed`.
- **Stored selection.**
  - `settings.theme_id` holds a theme ID, or `costumeShuffle` for Shuffle.
  - `settings.costume_last_pick` holds Shuffle's last pick, in the encrypted settings table.
  - `AppComposition` re-picks once per cold launch, before the first themed view draws. After that, the theme is `Theme.resolved(themeId:costumePick:)`.
- **`StartUpSequence`** (in CycleTheme). Each variant provides:
  - `lastFrame`, `interactiveFrame` and `todayAppearFrame`;
  - its cues;
  - `drawScene(frame:context:size:anchors:)`;
  - `dressing(frame:in:)`;
  - `hero(frame:)`, for the handover to the real hero.
- **When it plays.** `StartUpGate.shouldPlay` in CycleTheme is a pure function of the conditions in section 3. `TrackerRootView` builds those conditions.
- **The player** (in the app's `CycleTracker/StartUp/`). `StartUpPlayer` is one overlay that plays any sequence: the clock, tap to skip, and hiding Today until it may show. Beside it are `StartUpCuePlayer` (sound and haptics) and `StartUpAnchors` (what Today measures).
- **Theme picker.** Settings shows the six neutral swatches plus one Costume swatch. Choosing Costume shows a row: Shuffle and each variant by name, each with its own small swatch, then "Play start-up".

The build followed the [implementation plan](implementation-plan.md). It was started from a prompt that pointed a Claude Code session at this folder.

# Kiroween costume themes and their start-up animations

The costume theme is opt-in. It is a family of costume variants. Each variant is a full theme with its own look: palette, type and the small horror touches on Today. Each also has its own start-up animation.

In Settings, someone picks Costume and then either **Shuffle** or one specific variant. Shuffle picks a different variant on each cold launch.

The variants planned so far:

| Variant | Start-up idea | Status | Folder |
|---|---|---|---|
| The elevator | Elevator dings, the doors open, and a wave of blood drains into the Today hero | Designed and ready to build | [`elevator/`](elevator/README.md) |
| Gothic vampire | Lightning, then a coffin seen from above. The lid creaks and slides off, bats burst out, and a second strike shows Today. | Designed and ready to build | [`vampire/`](vampire/README.md) |
| Slasher | In film greys. A shower curtain slides aside onto subway tiles and a shadow raising its hands, a knife swings down, then a slow push in on the drain with an iris, and the plughole becomes the dot. | Designed and ready to build | [`slasher/`](slasher/README.md) |

The user-facing names are placeholders until the copy is written. Whatever they become goes in `CopyCatalogue` and has to pass `CopyLintTests`.

This README covers what is shared by every variant: the decisions, the spec changes they need, and one start-up player that plays any variant's animation. Each variant's folder has its own look and animation, a reference player, frame data and a contact sheet.

## 1. Decisions

- **Opt-in, not the default.**
  - Dusk stays the default theme, in the hackathon build too.
  - Costume appears in the theme picker like any other theme, so the start-up animation is never the first thing someone sees.
- **A family of variants, each with its own look.** Each variant is a complete `Theme`: colours, type, shapes, motion caps and sound. It meets the same allow-list, contrast, touch-target and Reduce Motion rules as every other theme.
- **Shuffle or pick.**
  - Choosing Costume shows a choice of Shuffle or one specific variant. Shuffle is selected when Costume is first chosen.
  - Shuffle picks a variant at random on each cold launch, never the same one twice in a row. The whole look changes with it.
- **The start-up animation is a one-off exception to the 600 ms rule.** It is not a state-change animation and does not go through `ThemeMotion`. It is bounded instead by the rules in section 3.
- **Built natively in SwiftUI.** There is no Lottie or video and no new dependency.
- **Colours stay consistent across the app while a variant is active.**
  - A costume variant can replace the fixed tracker, category and bleed colours with its own set, matched to its look, so no screen breaks the theme.
  - The replacement set must meet the same contrast pairs as the standard set.
  - All three variants do this, and each variant's README lists its set:
    - the elevator: muted inky hues, with blood-red bleed marks
    - the vampire: jewel tones on night, with bright crimson bleed marks
    - the slasher: greys

## 2. Spec changes to apply

These are the wording changes the decisions need. Apply them first and get Diya's agreement, as they change agreed requirements.

**requirements.md, Requirement 7, criterion 9.** Replace:

> THE app SHALL include a Kiroween costume theme, and the hackathon build SHALL start in that theme. The user SHALL be able to switch to any other theme, and the costume theme SHALL meet Requirements 7.4, 10.3 and 11.5 to 11.7 like every other theme.

with:

> THE app SHALL include a Kiroween costume theme with at least three variants, each with its own look and start-up animation. THE costume theme SHALL NOT be selected by default. WHEN the user selects it THEN the user SHALL be able to choose one variant or Shuffle, and Shuffle SHALL pick a different variant at each cold launch. Every variant SHALL meet Requirements 7.4, 10.3 and 11.5 to 11.7 like every other theme.

**requirements.md, Requirement 11.** Add a criterion:

> 10. WHERE a costume variant is the active theme THE app MAY play that variant's start-up animation once per cold launch, after the app is unlocked. IT SHALL be skippable with a tap, SHALL NOT play when Reduce Motion is on, SHALL make Today usable within 2.5 seconds (4 seconds for the slasher variant, whose drain shot is deliberately slow), and SHALL end within 6 seconds. Criterion 4's 600 millisecond limit does not apply to it.

**design.md, "Motion" (line 466).** After "Animations are at most 0.6 s and become instant when Reduce Motion is on.", add:

> The one exception is a costume variant's start-up animation (Req 11.10): it plays once per cold launch after unlock, a tap skips it, and it never plays with Reduce Motion on. See `docs/costume-launch/`.

**design.md, test plan (line 1172).** Change "Animation constant is at most 0.6 s, and Reduce Motion disables it (Req 11.4, 11.5)" to:

> Animation constant is at most 0.6 s, and Reduce Motion disables it (Req 11.4, 11.5). Start-up animations are excluded and have their own checks (Req 11.10).

**tasks.md, task 8.13.** Replace its first bullet with:

> Build the Kiroween costume variants as full themes (the elevator first; slasher and gothic vampire to follow), each with its start-up animation and Today dressing. A Costume entry in the theme picker with Shuffle or a specific variant. Not selected by default, in the hackathon build too. Same allow-list, contrast, touch-target and Reduce Motion rules; no change to app icon, name or default reminder text.

Add a sub-task for the shared start-up player, section 4 below.

**design.md, "Tracker and category colours" (line 505).** Replace "These do not change with the theme." with:

> These do not change with the theme, except that a costume variant may replace them with its own set while it is active. Each costume variant has one, matched to its look. A replacement set meets the same contrast pairs listed in `FixedColors.swift`, and the same colour still marks a tracker, its category and that category in a Viewer's view on the same phone.

**tasks.md, task 8.14.** In the bullet list, change "600 ms animation cap" to "600 ms animation cap, with start-up animations checked against Req 11.10 instead".

**Still open.** The test plan on design.md line 725 and tasks.md line 375 mentions the costume theme "with and without blood imagery".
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
  - It plays on a cold launch, once the app is unlocked and Today is the destination. It never plays during onboarding or in viewer-only mode.
  - With no lock set, it plays right after launch.
- **It never plays over the lock.**
  - The player lives inside `AppLockGate`'s unlocked content, so no cycle data is ever visible before unlock.
  - The "already played" flag lives above `AppLockGate`, in the app root or composition, and is not persisted. `AppLockGate` drops its content subtree when it locks, so a flag inside the content would replay the animation after every unlock.
- **Once per cold launch.** It does not replay when returning from the background or unlocking again.
- **Tap to skip.** A tap anywhere jumps to the end state at once, and Today is usable. That covers Req 11.8.
- **Reduce Motion: none.** Today appears in the variant's finished state.
- **VoiceOver: proposed to skip.** The animation is purely visual, and focus should land on Today straight away.
- **Bounded.** Today must be usable by 2.5 s, everything must settle by 6 s, and Today stays hidden from VoiceOver until then. The slasher is the one agreed exception: Today is usable at 3.9 s, because its slow drain shot is the point of it.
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
  - Cues sit on specific frames.
  - Sound uses the `.ambient` audio session, so it respects the silent switch and doesn't stop the user's music.
- **Today dressing.**
  - Leftovers such as drips and spatter are part of the variant's Today look whenever that variant is active, drawn at their final size.
  - The start-up animation is the only time they move.
  - At the largest Dynamic Type size they never cover text, icons or touch targets.
  - They never cover the status bar either (Ian, 25 November 2026). What each variant's README places on "the top edge" hangs from where the status bar ends. Each variant keeps just enough room there for its top pieces, and Today's header starts below that room.

## 4. Architecture

- **`ThemeID`.** Add one case per variant, for example `costumeElevator`, `costumeSlasher` and `costumeVampire`.
  - Each is a full `Theme` in `Theme.all`, so every existing theme test (contrast, touch targets, motion caps) covers it.
  - Add the variants as they are built. The elevator is first.
- **Stored selection.**
  - The existing `theme_id` setting keeps a theme ID, or one new value for Shuffle, for example `costumeShuffle`.
  - Store the last variant Shuffle picked next to it in the settings table, not `UserDefaults`, so it stays inside the encrypted store with the other settings.
- **Resolving the theme at launch.**
  - If the setting is Shuffle, pick at random from the costume variants, excluding the last pick, and save the pick.
  - Do this once per cold launch, before the first themed view draws, so the whole app comes up in that variant.
- **`Theme.startUp: StartUpSequence?`.** Optional, the way `ThemeSound` is optional. The neutral themes have none.
- **`Theme.fixedColors: FixedColorSet?`.** Optional. When set, it replaces `ColorFamily.colors`, `FixedColors.bleed`, `FixedColors.logButtonDot` and `FixedColors.onStrong` for that theme.
  - The app currently reads those statics directly in about 22 places, `CalendarDayMark` among them. Route every one through the theme environment.
  - Extend the theme tests so every set, standard or replacement, meets the contrast pairs in `FixedColors.swift`.
- **`StartUpSequence` protocol.** Each variant provides:
  - `lastFrame` and `interactiveFrame` (Today is usable from this frame, at most frame 30)
  - sound and haptic cues by frame
  - `draw(frame:context:size:anchors:)` for the scene
  - the Today dressing at a given frame, plus its final static state
- **`StartUpPlayer`.** One overlay that plays any `StartUpSequence`. It owns everything in section 3: the clock, skip, the Reduce Motion and VoiceOver paths, the once-per-launch flag, lock gating, and the anchor measurement for the hero blob, tab bar and screen.
- **Theme picker.**
  - `SettingsThemePicker` shows the six neutral swatches plus one Costume swatch.
  - Choosing Costume shows a row below it: Shuffle and each variant by name, each with its own small swatch.
  - Proposal: a "Play start-up" button there, so people can see an animation without relaunching. It is hidden with Reduce Motion on.

## 5. Starting the code session

Paste this into a Claude session in the repo:

> Read `docs/costume-launch/README.md`, then `docs/costume-launch/elevator/README.md` and `elevator/timeline.json`. Treat `elevator/reference.html` and `elevator/frames.png` as the visual source of truth. Look at `frames.png` yourself, and ask me to check `reference.html` in a browser when you need motion compared.
>
> Before writing code, read `Theme.swift`, `ThemeLookup.swift`, `Motion.swift`, `SettingsThemePicker.swift`, `SettingsRecordStore.swift`, `AppLockGate.swift`, `AppRootView.swift`, `TrackerRootView.swift`, `HeroBlob.swift`, `OrganicBlobShape.swift` and `FloatingTabBar.swift`. Then propose a plan.
>
> Order: apply the spec changes in section 2 once I confirm them. Then build the shared `StartUpPlayer` with the elevator as its first sequence, then the elevator theme and its Today dressing, then the Costume picker with Shuffle. Then add the vampire variant from `docs/costume-launch/vampire/` and the slasher from `docs/costume-launch/slasher/`.
>
> Work in small commits on a branch, with unit tests for the timeline lookups and the Shuffle pick (never the same twice in a row).

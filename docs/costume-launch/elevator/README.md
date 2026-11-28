# Costume variant 1: the elevator

This is the first Kiroween costume variant. The shared rules, the spec changes and the start-up player are in [`../README.md`](../README.md). This file covers only what is specific to the elevator: its look, its start-up animation and its Today dressing.

The start-up animation goes like this:
1. A blank white screen.
2. A sketchy elevator draws itself in, dings, and blood trickles down the seam between the doors.
3. The doors open and a wave of blood rushes at the screen.
4. The red drains into the Today hero blob, leaving drips on the top edge, the tab bar and under the hero.

Today is usable at 2.5 s, and the last drip settles at about 5.2 s. Everything is drawn on twos: 12 drawings a second.

| File | What it is |
|---|---|
| `reference.html` | The source of truth for look and timing. Open it in a browser to play the animation or scrub to any frame. It loads fonts from Google Fonts. |
| `timeline.json` | Every value for every frame, and every shape, in a 390 × 844 pt design space. Port numbers from here. |
| `frames.png` | Every frame, 0 to 61, on one sheet. A label like `d22` means frame 22. |

The design came from the Design canvas "Cycle tracker mockups", page "Kiroween costume", board "Launch: elevator into Today".

## 1. The look

The variant's palette, used for the start-up animation and the whole app while it is active:

| Token | Hex | Used for |
|---|---|---|
| paper | `#FFFFFF` | App ground, the scene background, door leaves |
| ink | `#1C1A17` | Text, line art, outlines, the primary button, the tab bar |
| blood | `#D0021B` | Accent: the hero blob, the active tab pill, the bleed dot, every blood fill |
| bloodShadow | `#8A0012` | Ripple lines in the blood wall and the wave |
| bloodHighlight | `#FF5468` | Highlight curls on the wave's crest |
| stain | `#F6D9DC` | The `soft` colour: the back blob |
| surface | `#F4F0EC` | Chips and the "Fill in today" row |
| secondary text | `#5A5650` | Dates and supporting text |
| on accent | `#FFFFFF`, with `#FFE3E3` for the softer hero lines | Hero text |

Contrast checks:
- White on blood is 5.67:1 and `#FFE3E3` on blood is 4.68:1, so the hero text passes AA.
- Blood on the ink tab bar is 3.06:1, which is fine for the drips because they are decoration.
- The bleed dot sits beside its text label, so colour isn't the only signal.

**Fixed colours, matched to this look.** While the elevator is active, it replaces the app's fixed tracker, category and bleed colours (see `../README.md`, section 1).
- The families are the standard hues, muted and inked down to sit with paper, ink and blood.
- Cycle phase uses ink.
- Bleed marks are blood.

| Family | `soft` | `strong` | `optionBorder` |
|---|---|---|---|
| Flow (and bleed days) | `#F9E1E4` | `#D0021B` | `#DE4B5D` |
| Pain | `#F0EAE6` | `#86542D` | `#9F7859` |
| Mood | `#EDEBE4` | `#66561D` | `#8C8055` |
| Energy | `#E8ECE6` | `#426031` | `#718864` |
| Sleep | `#E7EBF0` | `#395C82` | `#67819F` |
| Discharge | `#E5EBEA` | `#245A53` | `#5F8781` |
| Sex drive, sexual activity | `#EEE9EE` | `#75496E` | `#977692` |
| Medication and hormones | `#EAEBF1` | `#4F5888` | `#777EA3` |
| Notes | `#EAEAE9` | `#4F4E49` | `#82817E` |
| Cycle phase and prediction | `#E4E4E3` | `#1C1A17` | `#7E7C7B` |

`bleed` is `#D0021B`, `logButtonDot` is `#E3001B`, and `onStrong` is white.

Every contrast pair from `FixedColors.swift` holds. The worst cases are:

| Pairing | Worst ratio | Needs |
|---|---|---|
| ink on `soft` | 13.7:1 | 4.5:1 |
| muted on `soft` | 5.7:1 | 4.5:1 |
| white on `strong` and on `bleed` | 5.7:1 | 4.5:1 |
| `optionBorder` on `soft` | 3.2:1 | 3:1 |
| `optionBorder` on card | 3.9:1 | 3:1 |
| `bleed` on ground and card | 5.7:1 | 3:1 |

This look is light only. As built, the theme is pinned to light appearance (`Theme.appearance`), and every token has the same value in light and dark.

**Tokens chosen in the build.** These are the token names the build uses. The tab label and pill colours appear in the table above under their mockup names; the build chose the rest, and the contrast tests check them (`Tokens/CostumePalettes.swift` in CycleTheme):

| Token | Hex | Why |
|---|---|---|
| `line` | `#E8E8E8` | Paper mixed towards ink |
| `edge` | `#BFBFBE` | Paper mixed towards ink |
| `fieldBorder` | `#878684` | 3.6:1 on paper and 3.2:1 on surface |
| `link` | `#C6021A` | A darker blood: blood on stain is only 4.28:1 |
| `navMuted` | `#CFC8C0` | The mockup's tab label grey |
| `navSelected` / `onNavSelected` | `#D0021B` / `#FFFFFF` | The blood tab pill with white |

Type in the mockup: Fraunces for the title and hero number, and DM Sans for everything else, the same as Dusk. Shapes, spacing and the hero blob are Dusk's (`ThemeShapes.standard`, `OrganicBlobShape.heroFront/heroBack`). The start-up animation always draws on white paper.

## 2. Beat sheet

| Frames | Seconds | What happens | `timeline.json` key |
|---|---|---|---|
| 0–3 | 0–0.33 | Blank white | |
| 4–14 | 0.33–1.25 | Elevator lines draw in, staggered: outer frame at 4, inner frame at 5, doors at 6, floor/dial/lamp/panel at 7, floor perspective and dial ticks at 8. Each group draws in over 6 frames, easing out. | `lineDrawOn` |
| 8–16 | 0.67–1.42 | The needle appears and swings from −70° to 60°, overshooting to 68° on the ding | `needle` |
| 13 | 1.08 | **Ding.** The lamp lights, "DING!" pops and wobbles, the sound marks shiver and the elevator shudders. The ding sound and a light haptic play. | `ding`, `lamp`, `shudder` |
| 15–21 | 1.25–1.83 | Blood runs down the door seam, accelerating, and reaches the floor at 21. It is removed at 22. | `trickle` |
| 19–26 | 1.58–2.25 | The doors slide apart, easing in and out | `doors` |
| 21–27 | 1.75–2.33 | A pool spreads on the floor | `pool` |
| 22–29 | 1.83–2.5 | The wave rushes the camera: it scales from 0.35 to 4.4 about (195, 640), accelerating, and swaps between three outlines | `wave` |
| 24–29 | 2.0–2.5 | Eight drops fly off the crest and shoulders | `drops` |
| 28 | 2.33 | The full-screen red layer appears | `drain` |
| 29 | 2.42 | The scene is removed, and the Today dressing appears under the red | `sceneRemovedFrame`, `leftoversAppearFrame` |
| 30 | 2.5 | Today is in place under the red, **and usable** | `todayInteractiveFrame` |
| 31–38 | 2.58–3.25 | The red drains into the hero blob, easing out, with its corners wobbling | `drain` |
| 38–40 | 3.17–3.42 | Spatter pops | `spatter` |
| 39–44 | 3.25–3.75 | The blob jiggles and settles | `drain` |
| 39–41 | 3.25–3.5 | The back blob fades in | `backBlob` |
| 40–42 | 3.33–3.58 | The hero text fades and rises in | `heroText` |
| 31–61 | 2.58–5.17 | The drips creep down to full length | `topDrips`, `tabBarDrips`, `heroDrips` |

Each track in `timeline.json` uses `startFrame` plus a list of values. `values[i]` applies on frame `startFrame + i`, and after the list ends the last value holds.

## 3. Layers, bottom to top

1. Today, in this variant. It is hidden until frame 30.
2. The back blob (stain), behind the hero.
3. The Today dressing: the top band and top drips, the spatter, then the tab-bar drips with the tab-bar band over them.
4. The scene, frames 0–28.
   - The elevator line art, then the blood wall behind the doors, then the doors, then the trickle and pool.
   - Then "DING!", the wave and the drops. The elevator group shudders on the ding.
5. The red layer: full screen at 28, ending as the hero blob.
6. The hero text, the real `TodayHero` content.
7. The hero drips, coming out from under the blob's lower edge.

## 4. Building it

- **The scene.** Scale the elevator, wave and drops to fit (`min(width/390, height/844)`), centred, on white.
  - The floor line and floor perspective lines run to the screen edges in the reference, so extend them on wider screens.
  - The red layer always fills the screen, grown by 12 pt on every side.
- **Line draw-in and wobble.**
  - Trim each stroke from 0 to `lineDrawOn.progress[i]` (`trimmedPath(from:to:)`).
  - Show copy `frame % 3` of every stroke, from `shapes.elevator.*.variants`.
- **The wave.**
  - Swap between the three `shapes.wave.outlineVariants` by `frame % 3`.
  - Scale the path about (195, 640), then stroke it, so the outline stays 3 pt.
- **Shapes.** Most paths are SVG path data using M, L, Q, C and Z.
  - These use arcs: the dial semicircle, the lamp ring, the two call buttons and the drip beads. Build them with `addArc`/`addEllipse`.
  - Drips follow the formula in `shapes.drip`.
- **The drain onto the real hero.**
  - Measure the `HeroBlob` front blob's frame.
  - Build `OrganicBlobShape(horizontal:vertical:)` per frame from `drain.frames[].horizontal/vertical`. These include a small wobble that calms down.
  - For the frame itself:

| Frame | 28–30 | 31 | 32 | 33 | 34 | 35 | 36 | 37 | 38 | 39 | 40 | 41 | 42 | 43 | 44 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| p (screen → hero) | 0 | .18 | .40 | .60 | .75 | .86 | .94 | .99 | 1 | | | | | | |
| width × | | | | | | | | | | 1.035 | .977 | 1.012 | .994 | 1.003 | 1 |
| height × | | | | | | | | | | .967 | 1.026 | .987 | 1.007 | .997 | 1 |

  - Frames 28–38 interpolate from the grown screen rect to the hero frame by `p`.
  - Frames 39–44 scale the hero size about its centre.
  - It must end exactly on the hero, with no jump when the overlay goes away.
- **The Today dressing**, anchored to the real UI:
  - Top drips hang from the screen's top edge. Their x scales with width / 390.
  - The band and the top drips hang from where the status bar ends, not over it (Ian, 25 November 2026). Today's header moves down to make room for the band and the shortest drip.
  - Tab-bar drips sit at 24.6%, 49.7% and 74.9% of the `FloatingTabBar`'s width, between the tabs. They hang from 4 pt below its top edge, and the band sits over that top edge.
  - Hero drips sit at 36.8%, 53.2% and 64.3% of the hero's width. They come out from 13 pt above its lower edge.
  - Spatter is listed in reference points. Re-anchor the first six to the hero frame and the last two to the tab bar's top edge (48 and 34 pt above it).
  - Each drip is drawn at full length and slid down by `offsetY`, clipped at its anchor edge, so it looks like it grows.
  - Shorten top drips so they stop above the header text at large Dynamic Type sizes.
- **Cues.** Play the ding sound and a light impact haptic at frame 13.

## 5. Assets

- **Ding sound.** A short elevator ding, either recorded by you or licensed.
- **"DING!" lettering.** It uses Bangers (SIL Open Font License). Either bundle the font with its licence, or convert the one word to a vector path. The path is simpler and renders the same everywhere.
  - Built as a vector path: `DingLettering` in CycleTheme's `Sequences/Elevator/DingLettering.swift`, with the Bangers attribution in its header. Bangers is not bundled.

## 6. Acceptance checks

These come on top of the shared checks in `../README.md`.

- [ ] Frames 0, 13, 22, 26, 28, 34 and 61 match `frames.png` and `reference.html` by eye.
- [ ] Today is usable from frame 30.
- [ ] The red ends exactly on the hero blob on the smallest and largest supported iPhones.
- [ ] No drip or spatter covers text, icons or touch targets at the largest Dynamic Type size.
- [ ] With Reduce Motion on, Today shows the dressing at full length and nothing moves.
- [ ] Unit tests check the timeline lookups against `timeline.json` at frames 0, 13, 22, 28, 31, 44 and 61.

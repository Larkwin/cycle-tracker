# Costume variant 2: gothic vampire (the coffin)

This is the second Kiroween costume variant. The shared rules, the spec changes and the start-up player are in [`../README.md`](../README.md). This file covers only what is specific to this variant: its look, its start-up animation and its Today dressing. It uses the same sketch style as the elevator.

The start-up animation goes like this:
1. A dark stone floor. A jagged yellow strike shows a coffin seen from above, and the screen flashes.
2. The coffin's gold lines sketch themselves in.
3. The lid creaks twice, with a red glow round its edge, then slides off onto red velvet.
4. Bats burst out and rush the screen.
5. A second strike and flash, and when it fades the coffin is gone and Today is there.
6. The last bats scatter. Two drop in to hang from the top edge, one lands on the tab bar, and a cobweb draws itself into the top-right corner.

Today is usable at 2.33 s (frame 28), and everything has settled at 3.33 s (frame 40). Everything is drawn on twos: 12 drawings a second.

| File | What it is |
|---|---|
| `reference.html` | The source of truth for look and timing. Open it in a browser to play the animation or scrub to any frame. It loads fonts from Google Fonts. |
| `timeline.json` | Every value for every frame, and every shape, in a 390 × 844 pt design space. Port numbers from here. |
| `frames.png` | Every frame, 0 to 40, on one sheet. A label like `d28` means frame 28. |

The design came from the Design canvas "Cycle tracker mockups", page "Kiroween costume", board "Launch: coffin into Today, gothic vampire".

## 1. The look

| Token | Hex | Used for |
|---|---|---|
| night | `#140E17` | App ground and the scene background |
| surface | `#21182A` | Chips, the settings button, the "Fill in today" row |
| bone | `#EFE6D8` | Text, the primary button, bat outlines |
| sec | `#B8AEC0` | Dates, supporting text, tab labels, the cobweb |
| crimson | `#A3132B` | Accent: the hero blob, the active tab pill, the log button's dot |
| soft | `#3B1B2C` | The back blob |
| dot | `#E2425A` | The bleed dot on the chip (the bleed colour, below) |
| pink | `#F3D9DE` | The softer hero lines and the hero pill's border |
| tab | `#0B080D` | The tab bar |
| gold | `#C9A45C` | Coffin line art, studs, plaque |
| base / lid / grain | `#241418` / `#3A2228` / `#2A171C` | Coffin wood |
| velvet / tuft / crease / pillow | `#6B0F22` / `#2E040C` / `#4A0915` / `#8A1830` | Coffin interior |
| glow | `#FF2E4D` | The red glow round the lid, and bat eyes |
| bolt / boltedge | `#FFD23F` / `#5C4300` | The lightning strike and its hairline edge |
| flash | `#FFF6D8` | The full-screen flash |
| stone | `#2A2030` | Floor lines |
| batfill | `#07050A` | Bat bodies |

Contrast checks:

| Pairing | Ratio |
|---|---|
| Bone on night | 15.4:1 |
| sec on night | 8.9:1 |
| Bone on surface | 13.8:1 |
| White on crimson | 7.8:1 |
| Pink on crimson | 5.9:1 |
| Night on the bone button | 15.4:1 |
| Tab labels | 9.3:1 |

The bleed dot is 4.2:1 on its chip, which passes the 3:1 needed for non-text marks, and it sits beside a text label.

**Fixed colours, matched to this look.** While the vampire is active, it replaces the app's fixed tracker, category and bleed colours (see `../README.md`, section 1).
- The families are jewel tones bright enough to read on night.
- Cycle phase uses gold.
- Bleed marks are a bright crimson.
- Text on these colours is night, not white.

| Family | `soft` | `strong` | `optionBorder` |
|---|---|---|---|
| Flow (and bleed days) | `#411926` | `#E2425A` | `#D23E55` |
| Pain | `#3F2A24` | `#D98E54` | `#B27448` |
| Mood | `#3E321A` | `#D5B026` | `#AE9023` |
| Energy | `#293324` | `#75B852` | `#629646` |
| Sleep | `#272C3F` | `#6998CC` | `#587CA8` |
| Discharge | `#1C3538` | `#38BDAC` | `#319A8E` |
| Sex drive, sexual activity | `#382738` | `#B97FAF` | `#9B6B94` |
| Medication and hormones | `#2F2C3E` | `#8D95C6` | `#757AA3` |
| Notes | `#2F292F` | `#8D8B83` | `#7C7A74` |
| Cycle phase and prediction | `#3C2F26` | `#C9A45C` | `#A5864E` |

`bleed` is `#E2425A`, the same as flow's `strong`. `logButtonDot` is `#A3132B` on the bone button, and `onStrong` is `#140E17`.

Every contrast pair from `FixedColors.swift` holds. The worst cases are:

| Pairing | Worst ratio | Needs |
|---|---|---|
| bone on `soft` | 10.1:1 | 4.5:1 |
| sec on `soft` | 5.9:1 | 4.5:1 |
| night on `strong` and on `bleed` | 4.7:1 | 4.5:1 |
| `optionBorder` on `soft` | 3.2:1 | 3:1 |
| `optionBorder` on card | 3.7:1 | 3:1 |
| `bleed` on ground | 4.7:1 | 3:1 |
| `bleed` on card | 4.2:1 | 3:1 |

The same values apply in light and dark appearance.

**Tokens chosen in the build.** These are the token names the build uses. The tab label and pill colours appear in the tables above under their mockup names; the build chose the rest, and the contrast tests check them (`Tokens/CostumePalettes.swift` in CycleTheme):

| Token | Hex | Why |
|---|---|---|
| `line` | `#2A242A` | Night mixed towards bone |
| `edge` | `#514A4D` | Night mixed towards bone |
| `fieldBorder` | `#716A69` | 3.6:1 on night and 3.2:1 on surface |
| `link` | `#C97583` | A lighter crimson: crimson on night is only 2.4:1 |
| `navMuted` | `#B8AEC0` | sec, the tab labels |
| `navSelected` / `onNavSelected` | `#A3132B` / `#FFFFFF` | The crimson tab pill with white |

Type: Cormorant Garamond (bold) for the title and hero number, and DM Sans for everything else. Shapes, spacing and the hero blob are Dusk's. As built, the theme is pinned to dark appearance (`Theme.appearance`), and every token has the same value in light and dark.

**Line weights.** These are thinner than the elevator's:
- coffin outline 2 pt, handles 2.6, lid 1.8, trim 1.2
- floor 1.4, grain 1.3, creases 1.1, red glow 3
- bat outlines 1.1, cobweb 1

## 2. Beat sheet

| Frames | Seconds | What happens | `timeline.json` key |
|---|---|---|---|
| 0–2 | 0–0.25 | Dark | |
| 3 | 0.25 | **First strike** (left side). The floor and the coffin's wood show. | `strike1`, `floorAppearFrame`, `coffinAppearFrame` |
| 4 | 0.33 | Full flash, with thunder and a heavy haptic | `flash1`, `sounds`, `haptics` |
| 5–8 | 0.42–0.75 | The strike flickers back once at 6, then the flash fades | `strike1`, `flash1` |
| 4–12 | 0.33–1.08 | Gold lines draw in: the outline and handles from 4, the lid edge from 5, the trim from 6 | `lineDrawOn` |
| 10–16 | 0.83–1.42 | Two creaks: the lid jolts at 11 and 14, the red glow shows round it from 10, with a creak sound and light haptic on each jolt | `lid`, `seamGlowAppearFrame` |
| 17–24 | 1.42–2.08 | The lid slides off to the lower right, easing in and out, onto the velvet. A scrape sound plays. | `lid` |
| 19–28 | 1.58–2.42 | 18 bats burst out and rush the camera, flapping every frame. The last ones cover the screen. | `burstBats`, `wingFlap` |
| 27 | 2.25 | **Second strike** (right side) | `strike2` |
| 28 | 2.33 | Full flash and thunder, with a rigid haptic. Under it the scene is removed and Today is there, **usable**, with the hero blob popping in. | `flash2`, `sceneRemovedFrame`, `todayAppearFrame`, `hero` |
| 28–35 | 2.33–3.0 | Six bats scatter off the screen over Today | `scatterBats` |
| 29–32 | 2.42–2.75 | The back blob and hero text come in | `backBlob`, `heroText` |
| 30–36 | 2.5–3.08 | The cobweb draws itself into the top-right corner | `cobweb` |
| 31–39 | 2.58–3.33 | A bat flies in and lands on the tab bar's top edge, folding into its perched pose at 37 | `perchFlight`, `perch` |
| 33–40 | 2.75–3.42 | Two bats drop in from above and hang from the top edge, with a small bounce and sway | `hangingBats`, `hangingBatMotion` |

Each track in `timeline.json` uses `startFrame` plus a list of values. `values[i]` applies on frame `startFrame + i`, and after the list ends the last value holds.

## 3. Layers, bottom to top

1. Today, in this variant: the hero, back blob and hero text, plus its dressing, which is the cobweb, the hanging bats and the perched bat. It is hidden until frame 28.
2. The scene, until frame 28: the night ground, the floor lines, then the coffin.
   - The coffin is its base and outline, the velvet interior with tufts, creases and pillow, the red glow, then the lid group on top.
   - The lid group is the wood, grain, studs, plaque, lid edge and trim.
3. The burst bats, until frame 28.
4. The scatter bats, from frame 28.
5. The first flash, then the second.
6. The strikes, drawn above the flashes.

## 4. Building it

- **The scene.** Scale the floor, coffin and burst bats to fit (`min(width/390, height/844)`), centred, on night.
  - The floor lines run to the screen edges, so extend them on wider screens.
  - The flashes fill the screen.
  - The strikes run from above the top edge to below the bottom edge. Stretch them vertically to the screen height.
- **Line draw-in and wobble.**
  - Trim each gold line from 0 to `lineDrawOn.progress[i]`.
  - Show copy `frame % 3` of every sketched line, from `shapes.coffin.*Sketch` and `shapes.floorLines.variants`.
  - The strikes have three variants too, in `shapes.strike1/2.variants`.
- **The lid.** One group with a transform per frame from `lid.transform`, rotating about (195, 400).
  - The red glow is the lid's outline stroked 3 pt in glow, drawn under the lid. It peeks out only when the lid moves.
- **Bats.**
  - Each flying bat alternates its two wing poses every frame. `wingPhase` says which pose it starts on.
  - Its position, tilt and scale per frame are in `burstBats` and `scatterBats`.
  - Scale the shape, then stroke it, so the 1.1 pt outline stays 1.1 pt as bats come close to the camera.
  - The eyes are two glow-coloured dots.
- **The strikes.** Each is filled ribbons: a main strike 8 pt wide at the top tapering to 1.4 pt, and two thinner forks, with a 0.8 pt edge in boltedge. There are no glows or blurs.
- **Today's entrance.** The flash at frame 28 hides the cut. Today is laid out underneath from the start and simply shown at 28.
  - The hero blob scales 0.9, 1.05, 0.98, 1.01, 1 about its centre.
  - Measure the hero's frame rather than using the reference numbers.
- **The Today dressing**, anchored to the real UI:
  - The hanging bats hang from the screen's top edge at x = 238 and 288 in the reference. Scale x with width / 390. They must stay clear of the settings button and the header text.
  - The "top edge" is where the status bar ends, and the cobweb's corner is there too: nothing covers the status bar (Ian, 25 November 2026). Today's header moves down to make room for a hanging bat.
  - The perched bat sits on the `FloatingTabBar`'s top edge at 87.2% of its width, in empty space above the Circle tab.
  - The cobweb is anchored to the screen's top-right corner and stays above the settings button.
  - With Reduce Motion on, all three show in their final state, and nothing moves.
- **Cues.** These are the frames for sounds and haptics:
  - thunder at 4 and 28
  - creaks at 11 and 14
  - lid scrape at 17
  - wing flutter at 19
  - a heavy haptic at 4, light ones at 11 and 14, and a rigid one at 28

## 5. Assets

- **Sounds.** Thunder, a wooden creak, a lid scrape and a wing flutter, each recorded by you or licensed.
- **Font.** Cormorant Garamond, which is under the SIL Open Font License, so it can be bundled with the app along with its licence.

## 6. Acceptance checks

These come on top of the shared checks in `../README.md`.

- [ ] Frames 3, 4, 11, 21, 26, 28 and 40 match `frames.png` and `reference.html` by eye.
- [ ] Today is usable from frame 28.
- [ ] The cut to Today is never visible: it happens under the frame-28 flash.
- [ ] No bat, cobweb or strike covers text, icons or touch targets on the settled Today at the largest Dynamic Type size.
- [ ] Bat outlines stay 1.1 pt at every scale.
- [ ] Unit tests check the timeline lookups against `timeline.json` at frames 0, 3, 11, 24, 28 and 40.

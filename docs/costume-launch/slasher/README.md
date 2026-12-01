# Costume variant 3: slasher (the shower)

This is the third Kiroween costume variant. The shared rules, the spec changes and the start-up player are in [`../README.md`](../README.md). This file covers only what is specific to the slasher: its look, its start-up animation and its Today dressing. It uses the same sketch style as the other two, in the greys of an old black-and-white film.

The start-up animation goes like this:
1. A shower curtain on a rod of rings sketches itself in.
2. The rings scrape and the curtain slides aside onto white subway tiles. A faint shadow of a person on the tiles puts its hands up.
3. A knife swings down across it, there's a sharp string stab, and a pale flash cuts to the next shot.
4. Close on the drain, the camera slowly pushes in as dark streaks swirl down with the water, and a film iris closes in on the plughole.
5. The iris opens back out onto Today, and the plughole swells into the hero blob.

Today is usable at 3.9 s (frame 47), and everything has settled at 5.1 s (frame 61). This is the one agreed exception to the 2.5 s rule, because the slow drain shot is the point of it. Everything is drawn on twos: 12 drawings a second.

| File | What it is |
|---|---|
| `reference.html` | The source of truth for look and timing. Open it in a browser to play the animation or scrub to any frame. It loads fonts from Google Fonts. |
| `timeline.json` | Every value for every frame, and every shape, in a 390 × 844 pt design space. Port numbers from here. |
| `frames.png` | Every frame, 0 to 61, on one sheet. A label like `d47` means frame 47. |

The design came from the Design canvas "Cycle tracker mockups", page "Kiroween costume", board "Launch: shower into Today, slasher".

## 1. The look

Greys only, with no pure black or white anywhere and no colour accent. The blood is dark grey, as it would read on black-and-white film.

| Token | Hex | Used for |
|---|---|---|
| paper | `#E9E7E3` | App ground |
| ink | `#1E1D1C` | Text, streak edges, the iris edge |
| sec | `#5C5A57` | Dates, supporting text. Built as `#4A4845` instead (see below). |
| surface | `#D6D3CE` | Chips, the settings button, the "Fill in today" row |
| hero | `#2F2E2D` | The hero blob, the log button, the plughole |
| herotext / herosoft | `#F2F0EC` / `#C9C6C0` | Hero text, and its softer lines |
| soft | `#C4C1BB` | The back blob |
| tab / tablabel | `#262524` / `#A8A5A0` | The tab bar and its labels. The active pill uses paper with ink. |
| blood | `#3B3937` | Streaks, the bleed dot, spatter |
| metal | `#5C5A57` | Rod, rings, drain rings |
| wall / grout | `#E2E0DC` / `#B5B2AC` | Tiles above the rod |
| tile / tilegrout | `#EEECE8` / `#C9C6C0` | Subway tiles behind the curtain |
| curtain / band / fold | `#D9D7D2` / `#CFCCC7` / `#9C9993` | The curtain |
| shadow | `#4A4845` | The victim's shadow, at 7% and 15% opacity |
| blade / sheen / handle / handleline | `#BDBAB4` / `#EDEBE7` / `#3E3C3A` / `#8A8782` | The knife |
| speed | `#7C7974` | Speed lines |
| flash | `#F0EEEA` | The cut flash |
| tub / plate / slot / water | `#E4E2DE` / `#A9A6A0` / `#3A3836` / `#B8B5AF` | The drain shot |

Contrast checks:

| Pairing | Ratio |
|---|---|
| Text on paper | 13.6:1 |
| sec on paper | 5.6:1 |
| Text on surface | 11.3:1 |
| sec on surface | 4.6:1 |
| Hero text on hero | 11.9:1 |
| herosoft on hero | 8:1 |
| Button text | 11.9:1 |
| Tab labels | 6.2:1 |
| Bleed dot on its chip | 7.7:1 |

**Built differently: secondary text.** `sec` `#5C5A57` is only 3.8:1 on `soft` `#C4C1BB`, below the 4.5:1 that secondary text on `soft` needs. The build uses the shadow grey `#4A4845` as `muted`: 7.4:1 on paper, 6.1:1 on surface and 5.1:1 on `soft`. `metal` stays `#5C5A57`.

**Tokens chosen in the build.** These are the token names the build uses. The tab label and pill colours appear in the table above under their mockup names; the build chose the rest, and the contrast tests check them (`Tokens/CostumePalettes.swift` in CycleTheme):

| Token | Hex | Why |
|---|---|---|
| `line` | `#D5D3CF` | Paper mixed towards ink |
| `edge` | `#B0AEAB` | Paper mixed towards ink |
| `fieldBorder` | `#737270` | 3.9:1 on paper and 3.2:1 on surface |
| `link` | `#2F2E2D` | The hero grey, as `link` equals `accent` in the neutral light palettes |
| `navMuted` | `#A8A5A0` | tablabel |
| `navSelected` / `onNavSelected` | `#E9E7E3` / `#1E1D1C` | The active pill, paper with ink |

As built, the theme is pinned to light appearance (`Theme.appearance`), and every token has the same value in light and dark.

Type: Bebas Neue for the title and hero number, and DM Sans for everything else. Shapes, spacing and the hero blob are Dusk's.

**Decided: grey fixed colours.** The README asked whether the slasher gets grey equivalents of the fixed bleed, tracker and category colours, or keeps the standard colours. It gets greys (`FixedColorSet.slasher` in CycleTheme's `Tokens/CostumeFixedColors.swift`). There are ten warm greys, one per family, chosen to pass every pair in `FixedColors.swift`. The marks already differ by shape, so the greys lose no meaning.

| Family | `soft` | `strong` | `optionBorder` |
|---|---|---|---|
| Flow (and bleed days) | `#DEDBD6` | `#3B3937` | `#74726F` |
| Pain | `#D9D6D1` | `#55524E` | `#75726D` |
| Mood | `#E0DDD8` | `#625F5A` | `#75726D` |
| Energy | `#D4D1CB` | `#4A4844` | `#72706B` |
| Sleep | `#DBD8D3` | `#2F2E2D` | `#74726F` |
| Discharge | `#D1CEC8` | `#5C5A56` | `#706E69` |
| Sex drive, sexual activity | `#DDDAD5` | `#44423F` | `#73716D` |
| Medication and hormones | `#D6D3CD` | `#514F4B` | `#74716D` |
| Notes | `#E2DFDB` | `#67645F` | `#75726D` |
| Cycle phase and prediction | `#CFCCC6` | `#1E1D1C` | `#6F6D6A` |

`bleed` is the blood `#3B3937`, `logButtonDot` is herosoft `#C9C6C0`, and `onStrong` is herotext `#F2F0EC`, so no pure black or white appears.

## 2. Beat sheet

| Frames | Seconds | What happens | `timeline.json` key |
|---|---|---|---|
| 0–1 | 0–0.17 | Blank | |
| 2–8 | 0.17–0.75 | The tiled wall and curtain appear. The rod draws in from 2, the folds and rings from 3. | `shot1` |
| 8–14 | 0.67–1.25 | **Ring scrape.** The curtain bunches to the left and the rings slide along the rod, with a light haptic. | `shot1.slide` |
| 9–14 | 0.75–1.25 | The shadow shows on the tiles and shrinks back slightly | `victim` |
| 10–15 | 0.83–1.33 | Its hands go up | `victim.armsScaleY` |
| 14–19 | 1.17–1.67 | **The knife** swings down through the middle, with a swish at 15, speed lines at 16–18, and a string stab and rigid haptic at 16 | `knife`, `speedLines` |
| 19 | 1.58 | Pale flash cut | `cutFlash` |
| 20–46 | 1.67–3.92 | **The drain.** A slow push in from 0.85× to 1.9×. Dark streaks start lazily, spin faster and tighten into the plughole as the water turns, with a gurgle at 20. | `drain.push`, `drain.streaks`, `drain.water` |
| 34–46 | 2.83–3.92 | The iris holds wide, then closes hard onto the plughole | `drain.iris` |
| 46 | 3.83 | The drain is removed under the closed iris and Today is there. The plughole becomes the dot, with a soft haptic. | `todayAppearFrame`, `dot` |
| 46–51 | 3.83–4.33 | The iris opens out over Today. Today is **usable from 47**. | `irisOut` |
| 48–59 | 4.0–5.0 | The dot grows into the hero blob, then jiggles and settles | `dot.grow` |
| 50–55 | 4.17–4.67 | The rod draws in along the top edge | `dressing.rod` |
| 52–61 | 4.33–5.17 | Three rings drop onto the rod and swing to rest | `dressing.rings`, `dressing.ringMotion` |
| 54–59 | 4.5–5.0 | Spatter pops | `dressing.spatter` |
| 55–58 | 4.58–4.92 | The back blob and hero text come in | `backBlob`, `heroText` |

Each track in `timeline.json` uses `startFrame` plus a list of values. `values[i]` applies on frame `startFrame + i`, and after the list ends the last value holds.

## 3. Layers, bottom to top

1. Today, in this variant, with its dressing (rod, rings, spatter). It is hidden until frame 46.
2. The drain shot, frames 20–45: tub, water lines, plate, rings, slots, plughole and streaks, all inside the push. The iris sits on top and is not pushed.
3. Shots 1 and 2, until frame 20.
   - The wall above the rod, the subway tiles, and the victim's shadow.
   - Then the curtain (fill, bands and folds), the rod, the rings, the speed lines and the knife.
4. The cut flash.
5. The iris-out, frames 46–51.
6. The dot that becomes the hero, then the hero text. The back blob sits with Today in layer 1.

## 4. Building it

- **The scene.** Scale every shot to fit (`min(width/390, height/844)`), centred.
  - The tiles, the curtain, the rod, and the dark area round the iris run to the screen edges, so extend them on wider screens.
  - The iris is a dark screen with a round hole. Make the hole's radius `100 × scale` and centre it on the plughole's position on screen.
- **Wobble.** Show copy `frame % 3` of every line group, the shadow and the knife.
- **The curtain.** Scale the curtain group in x from its left edge. Move each ring to `ringX × scaleX` so the rings stay round.
- **The shadow.** Two flat layers of the same figure: the back one 5% larger at 7% opacity, the front one at 15%. No blur.
  - The arms are scaled in y from the shoulders (212, 520), so the hands rise.
- **The knife.** Its handle end sits at the pivot (330, −260), scaled 2.2×, rotated by `knife.rotationDeg`. Each set of speed lines shows for one frame.
- **The drain.**
  - The push scales everything about the plughole (195, 430).
  - The streaks also rotate and shrink about it, and the water rotates at half the streaks' rate.
  - The streak ribbons are filled shapes in `shapes.streaks.paths`.
- **The dot and the hero.**
  - The dot starts at 60 pt across, the size of the plughole at the end of the push.
  - It grows along `dot.grow.frames` using `OrganicBlobShape(horizontal:vertical:)`.
  - Map it onto the measured hero frame, as the elevator does. It must end exactly on the hero with no jump.
- **The Today dressing**, anchored to the real UI:
  - The rod runs along the top, just under the status bar (4 pt clear of it), rather than at y 22 across it (Ian, 25 November 2026). Today's header moves down to make room for the rod and rings.
  - The three rings hang from it at x = 60, 196 and 312 in the reference. Scale x with width / 390.
  - The spatter re-anchors to the hero frame, like the elevator's.
  - With Reduce Motion on, all of it shows in its final state.
- **Cues.**
  - Sounds: ring scrape at 8, knife swish at 15, string stab at 16, and a drain gurgle from 20 that fades out by 46.
  - Haptics: light at 8, rigid at 16, soft at 46.
  - Use an original string stab, not anything from a film score.

## 5. Assets

- **Sounds.** A curtain-ring scrape, a knife swish, a short string stab and a drain gurgle, each recorded by you or licensed.
- **Font.** Bebas Neue, which is under the SIL Open Font License, so it can be bundled with the app along with its licence.

## 6. Acceptance checks

These come on top of the shared checks in `../README.md`.

- [ ] Frames 6, 11, 17, 19, 34, 46, 50 and 61 match `frames.png` and `reference.html` by eye.
- [ ] Today is usable from frame 47.
- [ ] The cut to Today is never visible: it happens under the closed iris at frame 46.
- [ ] No colour appears anywhere in the start-up animation or on Today. The fixed colours are greys too (section 1). `CostumeAcceptanceTests.testTheShowerHasNoColour` checks this.
- [ ] No ring or spatter covers text, icons or touch targets on the settled Today at the largest Dynamic Type size.
- [ ] Unit tests check the timeline lookups against `timeline.json` at frames 0, 8, 14, 20, 34, 46, 48 and 61.

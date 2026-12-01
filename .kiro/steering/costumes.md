---
inclusion: fileMatch
fileMatchPattern: ["Packages/CycleTheme/Sources/CycleTheme/StartUp/**", "Packages/CycleTheme/Sources/CycleTheme/Sequences/**", "Packages/CycleTheme/Sources/CycleTheme/Sounds/**", "Packages/CycleTheme/Sources/CycleTheme/Timelines/**", "CycleTracker/StartUp/**", "docs/costume-launch/**"]
---

# Costumes

The Kiroween costume family (Elevator, Coffin, Shower, Shuffle) is the hackathon's showpiece. It must never cost the user any privacy or accessibility.

- **Opt-in, never the default (Req 7.9).** Dusk stays the default, in the hackathon build too, so a horror start-up is never the first thing someone sees (costume README, section 1).
- **Costumes change only the inside of the app.** The icon, the app name and reminder text stay discreet in every variant. Other people see the home screen and the lock screen, and a horror icon or a themed reminder says what the app is (Req 7.9 holds every variant to Req 10.3).
  - Before: a costume reminder, "The coffin creaks: your {bleed} is near".
  - After: the same discreet default text as every other theme (`discreetReminderText`).
- **One sketch style for every variant.** Wobbling hand-drawn lines, flat fills, lines that draw themselves in, motion on twos. A variant changes the palette, props and story, never the drawing style (README, section 3).
- **Timing comes from `Timelines/*.json`.** Each is a byte-identical copy of `docs/costume-launch/<variant>/timeline.json`, the designed original, and `CostumeTimelineTests` checks it. Change the original, then copy it over. Never tune a value in Swift, or the build drifts from the reviewed design.
- **`StartUpGate.shouldPlay` is the only way in.**
  - It refuses under Reduce Motion (Req 11.10). It also refuses under VoiceOver, so focus lands on Today at once instead of on a scene that is hidden from VoiceOver.
  - It plays only once the app is unlocked, so no cycle data shows before unlock (Req 9.5).
  - It plays once per cold launch, or again when the user taps "Play start-up".
  - Don't add another path that plays the animation.
- **Costumes pass the same contrast tests.** `NeutralThemeTests` runs every theme's contrast rules, and `FixedColorContrastTests` checks each variant's replacement colours (Req 7.9, 11.7).

The decisions and the rules every start-up animation follows:

#[[file:docs/costume-launch/README.md]]

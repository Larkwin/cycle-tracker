---
inclusion: fileMatch
fileMatchPattern: ["CycleTracker/**/*View.swift", "CycleTracker/Components/**", "Packages/CycleTheme/Sources/**"]
---

# Accessibility

The target is WCAG 2.2 AA (Req 11.7). tech.md has the limits for touch targets and animations. docs/ui-conventions.md, "Accessibility as built", lists the patterns already in use. Copy them.

- **Contrast (Req 11.7).** Text needs 4.5:1, and field borders and unselected options 3:1. Use theme tokens only.
  - `NeutralThemeTests.testEveryContrastRuleHoldsInBothAppearances` checks `ThemePalette.contrastRules` in every theme, costumes included, and `FixedColorContrastTests` the fixed colours. `ContrastTests` only checks the maths.
  - A new colour pair needs a rule, or nothing checks it.
- **Touch targets of at least 44 × 44 pt (Req 11.7).** Use `ThemeShapes.minimumTouchTarget`, or a component that already enforces it (`HeaderButton`, `PrimaryButton`, `NavigationRow`). No test checks this.
- **A VoiceOver label on every control (Req 11.7).** The label comes from `Copy`. Without one, VoiceOver reads an icon-only button with a guessed name, or just "button".

```swift
// Before: no label, and no 44 pt target
Button(action: actions.openSettings) { Image(systemName: AppSymbol.settings.rawValue) }
// After: labelled from Copy and sized by the component
HeaderButton(text(.navSettings), symbol: .settings, action: actions.openSettings)
```

- **Dynamic Type.** WCAG AA requires resizable text (1.4.4). Sizes that grow with the text use `@ScaledMetric`. At accessibility sizes, change the layout rather than truncate, as ui-conventions.md's table shows.
- **Light and dark (Req 11.6).** Follow the device. Tokens carry both, and the contrast tests check both. Only a costume pins one.
- **Animations of at most 600 ms, instant under Reduce Motion (Req 11.4, 11.5).** Use `themedAnimation(_:value:)` or `MotionPolicy`, never your own duration: `withAnimation(.spring(duration: 0.8))` breaks both rules, `.themedAnimation(.fade, value: saved)` keeps them.
- **Visible feedback within 100 ms of every tap (Req 11.8).** Change the state optimistically, with `.sensoryFeedback` on that change. Don't wait for the write.
- **Calendar marks differ by shape as well as colour (Req 5.2).** Colour alone fails colour-blind users. Each theme gives the three marks different `MarkShape`s. No test checks this, so keep them distinct by hand.

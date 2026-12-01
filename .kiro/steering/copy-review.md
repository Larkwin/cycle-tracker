---
inclusion: manual
---

# Copy review

Review the current changes against language.md. **Report findings; don't fix anything unless asked.** The author may have a reason, and copy changes need the team's review (tech.md, "Draft copy needs a review").

## Scope

The branch's changes plus anything uncommitted or untracked: `git diff main...HEAD`, `git diff HEAD` and `git status --short`.

## Checklist

1. **Hard-coded strings.** Look for user-facing literals outside `CopyCatalogue.swift`: in `Text`, `Button`, `Label`, `.navigationTitle`, `.accessibilityLabel` and `.accessibilityHint`, alerts, and view model properties a screen shows. `CopyLintTests` can't see these.
2. **The user's word.**
   - New templates use `{bleed}` or `{Bleed}`, never "bleed" or "period" written out.
   - The word is never inflected: no "a {bleed}", no "{bleed}s".
   - Viewer screens use the owner's word.
3. **Banned terms.**
   - Run `swift test --package-path Packages/CycleCore --filter CopyLintTests`.
   - If Insights changed, also run the app tests with `-only-testing:CycleTrackerTests/InsightsCopyLintTests`.
   - Then read the new copy for what a pattern can miss: a synonym, a euphemism, or a banned word only made once the placeholders are filled.
4. **Implied norms or diagnosis (Req 6.3, 6.4, 11.9).**
   - Look for any comparison with other people or a norm: "typical", "for most people", "too long", "should".
   - Look for advice to see a doctor, guilt about missed days, and synonyms for "late".
   - "Usual" and "irregular" are fine about the user's own cycles ("Later than usual", "Irregular cycles"), but `InsightsCopyLintTests` bans them in Insights.
5. **The lock screen (Req 10.3).** Read each reminder as a stranger glancing at a locked phone. Default text must not say "period", "bleed", "cycle", the user's word, a costume, or what the app is for.
6. **Draft copy.** New wording should be listed under "Draft copy needs a review" in `docs/end-of-cycle-checks.md`.

## Report

List each finding with its file and line, the rule or requirement it breaks, and a suggested rewrite. Mark each one as either a lint failure or a judgement call. If nothing is wrong, say so.

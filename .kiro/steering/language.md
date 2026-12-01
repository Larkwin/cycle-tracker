---
inclusion: fileMatch
fileMatchPattern: ["Packages/CycleCore/Sources/CycleCore/CopyCatalogue.swift", "Packages/CycleCore/Sources/CycleCore/Lexicon.swift", "CycleTracker/**/*Text.swift"]
---

# Language

tech.md lists the banned words, and docs/ui-conventions.md ("Copy") what each lint test checks. This file gives the reasons, from docs/design-brief.md ("Words and tone") and docs/research/, and the exceptions.

## Why

- **Gender-neutral (Req 7.1), and no "partner" (Req 8.2).** The user can be any gender, and their Circle can be a friend, parent or carer.
- **The user's word everywhere (Req 7.2).** In one survey, 36% of trans and gender-expansive respondents replaced at least one reproductive health term, such as "period" (04-inclusive-design-and-sharing.md, section 2). Viewers see the owner's word. Default reminder text never uses it, because it shows on a lock screen (Req 10.3).
- **Pregnancy only in "More reasons" and the pregnancy test tracker, never a prompt to test (Req 7.5).** The critiques target fertility as the default framing (04, section 6), and "late" predictions fuel pregnancy scares (02-user-sentiment.md, section 3). "More reasons" keeps pregnancy as one reason, so care isn't delayed.
- **Insights describe the user's own data (Req 6.3, 6.4).** Apps that assume regular cycles fail everyone else (02, section 3), so show the user's own variability, not "normal ranges" (04, "Draft choices to reconsider"). A diagnosis also edges the app towards a medical device (04, section 7).
- **Plain and friendly (Req 11.9).** No jargon, streaks or guilt. Users already complain of nags that carry on after they log (02, section 3).

## Where text goes

`CopyLintTests` reads only the catalogue. A literal in a view escapes it, and it hard-codes the word.

```swift
// Before
Text("Log your period today")
// After: CopyCatalogue has  case .todayLogButton: (.today, "Log {bleed} today")
Text(text(.todayLogButton))
```

Write "your {bleed}", never "a {bleed}" or "{bleed}s", because a typed word like "moon time" takes neither. A new fixed label the user might type as their word goes in `Lexicon.reservedWords` (Req 1.11).

## The two allowed exceptions

`CopyLintTests.allowed` exempts two answers the user picks about their own day, each from one rule:

- **`digestionAllNormal`, "All normal":** the user describing their own day, not the app comparing them with a norm.
- **`sexualActivityPartnered`, "Partnered":** a kind of activity beside "Solo". It doesn't assume or label anyone.

Every other rule still applies to both. `testTheAllowedAnswersAreExactlyThoseWords` pins their text, so a new wording means revisiting the exemption.

# Design handoff: direction C, "Dusk"

> **Historical record, 13 November 2026.** This handoff predates the Kiroween costume themes and the build. Its sections are folded into the "UI" section of `.kiro/specs/we-want-to-build-an/design.md`, which wins where the two differ. Since this file was written:
> - the costume variants were designed, and they replace the fixed colours while active (`docs/costume-launch/`);
> - the option and field borders were fixed with new tokens;
> - eight colour tokens were added.
>
> [`Packages/CycleTheme/README.md`](../Packages/CycleTheme/README.md) has the token list and contrast rules as built.

This file hands the agreed mockups back to the spec. It is written for Kiro to fold into `.kiro/specs/we-want-to-build-an/requirements.md` and `design.md` before the task breakdown.

- Mockups: the "Cycle tracker mockups" design canvas, https://claude.ai/artifact/AY8rrrciyZGL414qZKa7GG (ask Ian for access). The screens for this handoff are the artboards whose titles start "Dusk ·". Rows A, B and D are the rejected directions and are kept only for reference.
- Brief the mockups answer: [`docs/design-brief.md`](design-brief.md).
- Date: 13 November 2026. Reviewed by Ian and Diya.

**How to use this file.** Section 2 lists proposed requirement changes; apply them only as proposals for the team to accept. Sections 3 to 7 belong in the UI part of `design.md`. Section 8 lists what is not designed yet, and section 9 lists open questions. Where this file and `requirements.md` disagree and section 2 does not propose a change, the requirements win.

The mockups are HTML and use made-up sample data (day 11 of a cycle, next bleed 27 to 29 November, past cycles of 26 and 28 days). Treat them as a visual and behavioural reference, not as code.

## 1. Decisions from this round

| Decision | Detail |
|---|---|
| Direction | C, "Dusk", chosen over A (Orbit), B (Almanac) and D (Sticker). A was second choice. |
| What Today leads with | The countdown to the next bleed ("16–18 days away"). Cycle day and the last bleed sit just below as chips, so Req 11.1 is still met without scrolling. |
| Neutral themes | Six: Dusk (default), Lagoon, Moss, Saffron, Sky, Plum. All pass the contrast checks in section 6. None is pink (Req 7.3). |
| Colour coding | Each built-in tracker and each share category has its own fixed colour that does not change with the theme. The same colour marks a tracker in the daily entry, its category in Circle, and that category in what a Viewer sees. |
| Bleed colour | One fixed colour, `#C2410C`, for logged and predicted bleed marks in every theme. |
| Navigation | A floating, rounded tab bar with Today, Calendar, Insights and Circle. The selected tab is a filled pill in the theme accent. |
| Kiroween costume | Deferred to a later design round. Req 7.9 still stands, so the costume theme still has to be designed before the hackathon build. |

## 2. Proposed changes to requirements.md

Status for all rows: proposed, for the team to accept or reject.

| Requirement | Proposed change | Why |
|---|---|---|
| 8 (new criterion after 8.17) | WHEN an invited person redeems an invite THEN the app SHALL show the user the name that person chose and a short check code, and SHALL share nothing with that person until the user approves. | `design.md` already has this approval step (Invite flow), but no acceptance criterion covers it. The Circle mockup shows it. |
| 12 (new 12.4) | WHEN a Viewer opens "Shared with me" with a connection THEN the app SHALL show a brief checking state on each card until it has checked for changes, and SHALL NOT present older data as current. | The brief asks for this and `design.md` relies on sync-before-render, but no acceptance criterion says it. The "Shared with me" mockup shows it. |
| 8.10 (clarify) | Add: the "last updated" time SHALL appear on every Viewer card in the same way, including a card with nothing to show. | A card that drops its timestamp when it is empty would reveal that something changed. The mockup now shows the timestamp on the empty card too. |

No other requirement needs to change. Each screen in section 5 lists the requirements it shows.

## 3. Navigation map

Tracker mode (a person tracking their own cycle):

- First run: Welcome → Your word → Your cycle → About you → Today. Every step after Welcome can be skipped (Req 1.1 to 1.9).
- Tabs: Today, Calendar, Insights, Circle. Circle is one tap from Today (Req 8.14).
- Today → Settings (button, top right). Today → Daily entry ("Fill in today").
- Calendar → Daily entry for a tapped day, today or earlier only (Req 2.5, 5.3).
- Circle → Add a person → Preview → Invite → back to Circle, where the person shows as invited.
- Circle → a person (person detail, not designed yet; see section 8).

Viewer-only mode: one screen, "Shared with me", with no tab bar (Req 8.12).

## 4. Visual system

### 4.1 Theme tokens

A theme is one value, as `design.md` already says. These are the colour tokens of the six neutral themes, light appearance only. Dark appearance is not designed yet (section 8).

| Token | Use | Dusk | Lagoon | Moss | Saffron | Sky | Plum |
|---|---|---|---|---|---|---|---|
| `ground` | Screen background | `#EEF0FA` | `#E8F3F2` | `#EEF3E8` | `#FAF3E3` | `#EAF1FA` | `#F3EEF7` |
| `ink` | Main text, primary button fill | `#1E2148` | `#0F2E2E` | `#1F2D17` | `#2F2410` | `#12253D` | `#2A1838` |
| `muted` | Secondary text | `#4F557A` | `#476563` | `#52604A` | `#6A5A3A` | `#4A5D75` | `#5F4E6E` |
| `accent` | Hero shape, selected tab, today in the calendar | `#3B3FB6` | `#0F6E6E` | `#3F6B2E` | `#8C5300` | `#1D5FA8` | `#6B3F8A` |
| `soft` | Shape behind the hero, info panels, step bar track | `#DADDF5` | `#CDE6E3` | `#DCE7D0` | `#F2E2BC` | `#D3E2F4` | `#E4D8EE` |
| `line` | Dividers | `#E3E5F3` | `#DCEBE9` | `#E2E9D9` | `#EFE5CC` | `#DDE7F3` | `#EAE1F0` |
| `edge` | Field and outline-button borders, history bars | `#B9BDDB` | `#A9CBC7` | `#BCCDAE` | `#DCC79A` | `#ADC4E2` | `#CDBBDB` |
| `onAccent` | Secondary text and outlines on `accent` | `#E4E5FA` | `#D4ECEA` | `#E1EBD8` | `#F6E7C8` | `#DCE8F6` | `#EADFF2` |
| `nav` | Tab bar fill | `#1E2148` | `#0F2E2E` | `#1F2D17` | `#2F2410` | `#12253D` | `#2A1838` |
| `navMuted` | Unselected tab labels and icons | `#B4B8E0` | `#A9CFCB` | `#BFD0B0` | `#E0CFA8` | `#A9C2E0` | `#CDB8DD` |

Cards and fields are white (`#FFFFFF`) in every theme. Text on `accent` and on `ink` is white.

### 4.2 Tracker and category colours

These do not change with the theme. `soft` is the card or chip fill; `strong` is the dot, the selected option fill and the switch-on fill. White text on `strong` passes 4.5:1 in every case.

| Tracker | Share category | `soft` | `strong` |
|---|---|---|---|
| Flow (shown as "{Word} flow") | Bleed days | `#FBE3D6` | `#C2410C` |
| Pain | Pain and symptoms | `#FCEBCF` | `#B45309` |
| Mood | Mood and energy | `#FBF3C9` | `#8A6D00` |
| Energy | Mood and energy | `#E1F2D3` | `#3F7A1F` |
| Sleep | Mood and energy | `#DCE8FA` | `#1D5FA8` |
| Discharge | Pain and symptoms | `#D7F0EC` | `#0F7669` |
| Sex drive, sexual activity (not mocked) | Sexual activity and sex drive | `#F3DDF0` | `#8E3A80` |
| Medication and hormones | Medication and hormones | `#E0E6F8` | `#3B4BA8` |
| Notes | Notes | `#ECEBE6` | `#55534B` |
| (none) | Cycle phase and prediction | `#E3E4F8` | `#4A4FC4` |

Where a category covers several trackers (Mood and energy, Pain and symptoms), the category chip uses the colour of its first tracker: Mood for "Mood and energy" and Pain for "Pain and symptoms". The tracker-to-category mapping follows the table in `design.md` (sleep sits under Mood and energy, discharge under Pain and symptoms).

Two more fixed colours: the dot on the "Log {word} today" button is `#F08A5D`, and the flow card's unselected option border is `#E2B9A4` (see the contrast fix in section 6).

### 4.3 Type

- Display: Fraunces (semibold, 600) for screen titles, the hero number, section titles and large codes.
- Text: DM Sans (400 to 700) for everything else.
- Both are published under the SIL Open Font License, so they can be bundled with the app; include the licence files. If the team would rather not bundle fonts, Apple's New York (serif) and SF Pro are the closest system pair.
- Sizes in the mockups, at the default text size: screen title 30, hero number 92 (84 for "Day 1"), hero subline 24, section title 20, body 15 to 17, labels and chips 13 to 15, tab labels 11. All text must scale with Dynamic Type (`Font.custom(_:size:relativeTo:)`).

### 4.4 Shape and spacing

- Screen side padding 16 to 24 pt. Top padding leaves the system status bar clear; the mockups draw no status bar.
- Corner radii: cards 24, small cards and fields 14 to 18, chips and option buttons fully rounded, primary buttons fully rounded (height 56 to 64).
- The hero is an organic blob: an `accent` shape over a slightly rotated `soft` shape. Approximate radii, as CSS percentages: front `58% 42% 52% 48% / 46% 54% 46% 54%`, back `46% 54% 41% 59% / 55% 43% 57% 45%` rotated −8°.
- Every touch target is at least 44 × 44 pt.
- Icons are simple line icons. They must come from the SF Symbols allow-list in `design.md` (no hearts, flowers or figures).

## 5. Screens

Each item names the artboard on the canvas, what the screen shows, how it behaves and the requirements it covers. `{word}` is the user's chosen word and `{Word}` is the same word capitalised; `{label}` is the user's label for a person.

### 5.1 Welcome (artboard "1 · Welcome") — Req 1.1, 1.6, 9.9

- Hero blob with the three calendar marks and the app name. The name is a placeholder, "[App name]".
- Heading "Track your cycle, your way." Body: "No account and no email. What you log stays on this phone unless you choose to share it."
- Primary button "Get started". Text link "How we look after your data" opens the privacy summary (not designed yet).

### 5.2 Your word (artboard "2 · Your word") — Req 1.8, 1.9, 7.2

- Step indicator "Step 1 of 3" with a three-part bar, and a back button.
- Heading "What word should we use?" Body: "We'll use it everywhere in the app and in anything you share. You can change it later."
- Single choice: Period, Bleed, Cycle, Your own word. Choosing "Your own word" shows a text field.
- A live example under the choices: "How it reads: Next {word} in 16–18 days".
- "Continue", and the text link "Skip and use "bleed"".
- The mockup preselects Period so the example has something to show. Recommendation: preselect nothing and fill the example only once a choice is made, so skipping and choosing never look the same. See question 2 in section 9.

### 5.3 Your cycle (artboard "3 · Your cycle") — Req 1.4, 1.5, 1.10

- "Step 2 of 3". Heading "A bit about your cycle". Body "Both are optional. A rough answer is fine."
- Card 1, "When did your last {word} start?": a date button that opens a date picker, plus an "I'm not sure" toggle that dims the date.
- Card 2, "How long is your cycle, usually?": a − / + stepper (default 28 days) plus an "I'm not sure" toggle. Help text: "From the first day of one {word} to the day before the next." Build the stepper range as 10 to 90 days to match the glossary (the mockup uses 15 to 90).
- Panel: "Predictions start once you log a {word} in the app. Until then, Today shows how to begin."
- "Continue" and "Skip".

### 5.4 About you (artboard "4 · About you") — Req 1.2, 1.7

- "Step 3 of 3". Heading "Anything else?" Body "Both are optional, and you can change them any time in Settings."
- Free-text fields "Your name" (placeholder "What should we call you?") and "Pronouns" (placeholder "Type them however you like").
- Panel with a lock icon: "No account, no email. Nothing leaves this phone unless you add someone to your Circle."
- "Finish" and "Skip" both go to Today in its no-prediction state.

### 5.5 Today (artboards "Today (tap to log)" and "Today states") — Req 2.1, 2.3, 2.7, 4.2 to 4.5, 4.7, 7.6 to 7.8, 11.1, 11.3

Layout, top to bottom:

1. Date line (muted) and the title "Today". Settings button (label "Settings") on the right.
2. Hero blob. Default content: "Your next {word} is", "16–18", "days away", and a pill "27 to 29 November".
3. Chips: "Cycle day 11" and "{Word} 1–5 Nov" with a bleed-colour dot.
4. Primary button "Log {word} today".
5. Row link "Fill in today / Mood, pain, sleep and more" to the daily entry.
6. Floating tab bar.

States (all on the "Today states" board):

| State | Hero | Below the hero |
|---|---|---|
| No {word} logged yet (Req 1.5, 1.10) | "Predictions start with your first log" and "Tap the button below on the first day of your next {word}. We'll estimate the one after from there." | If onboarding was answered: "You told us your last {word} started around 20 October and cycles run about 28 days. We use that once you log." No chips. Log button. |
| Early estimate (Req 4.3) | Default content with an "Early estimate" pill above it. | "Based on your first full cycle. The range narrows after three." Chips. Log button. |
| Irregular (Req 4.4) | Default content with an "Irregular cycles" pill and a wider range. | "Your recent cycles ran 21 to 36 days, so the range is wide." |
| Early and irregular | Both pills. | "Based on two cycles, 22 and 35 days long. It narrows as you log more." |
| Just logged (Req 2.1, 2.3, 2.7) | "{Word} logged today", "Day 1", pill "Next {word} around 7–9 Dec". | Flow card "How heavy? Optional" with Spotting, Light, Medium, Heavy; one tap saves and shows "Saved"; tap again clears. The log button is hidden. A toast above the tab bar: "{Word} logged for today" with an "Undo" button, shown for at least five seconds (`design.md` keeps the undo for six). |
| Later than usual (Req 4.5, 7.6) | "Day", "43", "Later than usual", "Your recent cycles ran 26 to 41 days; today is day 43." No warning colour or icon. | An outline button "More reasons". |
| More reasons (Req 4.5, 7.5) | — | Bottom sheet: "Some reasons a cycle runs long", "Cycles change for lots of reasons. A few common ones:", then a list: stress or a big change in your life; travel, shift work or a new routine; being unwell; changes in sleep, eating or exercise; pregnancy; starting, stopping or changing hormones or medication; cycles naturally shifting over the years. Closing line: "Sometimes there's no clear reason. If something feels off, a health professional can help." Button "Close". No pregnancy test prompt. |
| Predictions paused (Req 4.7, 10.6) | Pause icon, "Predictions are paused", "You can still log anything. Turn predictions back on in Settings whenever you like." | "The "expected soon" reminder is off while paused. Other reminders carry on." Chips and log button stay. |
| One-time offer to pause (Req 7.7, 7.8) | "Day", "92", "since your last logged {word}". | Card "Pause predictions?" with "It's been a while since a {word} was logged. Pausing hides predicted dates and the "expected soon" reminder.", buttons "Pause predictions" and "Not now", and "We'll only ask this once. You can pause or resume any time in Settings." "Not now", dismissing or ignoring all count as declined. |

`design.md` says the later-than-usual state is dismissible per range. The mockup does not show the dismiss control yet.

### 5.6 Daily entry (artboard "Daily entry (full scroll)") — Req 3.1, 3.2, 3.5 to 3.8, 8.7, 11.2

- Back link "Today". Title is the date (for example "Wednesday 11 November"). Subtitle "Each answer saves as you tap. Tap again to clear it."
- One card per tracker that is switched on, filled with its `soft` colour and marked with a `strong` dot. A selected option fills with `strong` and white text. After a tap, the card shows "Saved" (announced to VoiceOver).
- Proposed options, for the team to confirm:

| Tracker | Choice | Options |
|---|---|---|
| {Word} flow | one | Spotting, Light, Medium, Heavy |
| Pain | one | None, Mild, Moderate, Strong |
| Mood | any number ("Pick any") | Calm, Happy, Low, Irritable, Anxious, Sensitive |
| Energy | one | Low, Okay, High |
| Sleep | one | Poor, Okay, Good |
| Discharge | one | None, Sticky, Creamy, Watery, Other |

- Medication and hormones: a list of the user's named items (the sample shows "Testosterone gel" and "Iron tablet"), each with a "Mark taken" / "Taken" toggle, and "Add an item".
- Note: a text field and a switch "Share this note", described as "Only people who can see notes will see it" (Req 8.7).
- Footer: "Sex drive and sexual activity are switched off. You can turn them on, or switch any tracker off, in Settings." and a "Manage trackers" link. The sex drive and sexual activity cards are not mocked (section 8).
- The same screen opens for any past day from the Calendar, titled with that date.

### 5.7 Calendar (artboard "Calendar") — Req 2.4, 2.5, 5.1 to 5.4

- Title "Calendar" with the hint "Tap a past day to change it".
- Month card with a pill-shaped month switcher (previous, "November 2026", next) and weekday initials. The mockup starts the week on Sunday; follow the device's first weekday.
- Day marks, each 36 pt:
  - Logged {word}: filled circle in the bleed colour, white number.
  - Predicted: dashed ring in the bleed colour.
  - Other entries: a 6 pt square in `muted` under the number.
  - Today: a rounded square filled with `accent`, white number.
- Today and earlier days open the daily entry for that day. Later days are not tappable.
- Key under the grid: "{Word}", "Predicted", "Other entries".
- "Past cycles": one row per cycle with the start date on the left, then "26 days · {word} 5 days" on the right, and a bar under it: a bleed-colour segment for the bleed days and an `edge` segment for the rest, about 10.7 pt per day. The current cycle reads "1 Nov · this cycle" and "day 11 · {word} 5 days", and its bar ends in a dashed segment up to the predicted start.
- VoiceOver label pattern for a day: "Today, 11 November, {word} logged, other entries".

### 5.8 Circle (artboard "Circle") — Req 8.1, 8.2, 8.14, 8.15

- Title "Circle". Intro: "Nothing is shared until you switch it on, one person and one category at a time."
- Approval card, shown when someone redeems an invite: "{label} accepted your invite", "They chose the name {display name}. Check their screen shows the same code before you approve.", the check code in large type, and buttons "Approve" and "Decline".
- A card per person: a round avatar with their initial, the label, a status ("Active" or "Invited · waiting for them to accept"), and a chip for each category that is switched on, in that category's colour. Tapping a card opens person detail (not designed yet).
- Primary button "Add a person".
- Text button "Stop all sharing" with "Removes everyone at once. Nobody is told." It needs a confirmation (not designed yet).

### 5.9 Add a person (artboard "Add a person") — Req 8.2, 8.3, 8.5, 8.6

- Back link "Circle". Title "Add a person".
- Field "What do you call them?" (placeholder "A name, or however you think of them"), helper "Only you see this label." The app never suggests "partner".
- "What they can see", with a live count "{n} of 7 on" and "Everything starts off. Change it any time."
- Seven switch rows, all off at first. Each row has a tile in the category's colour, the name and a one-line description:
  - Cycle phase and prediction: "Cycle day and your next predicted dates"
  - Bleed days (shown as "{Word} days"): "The days you log a {word}"
  - Mood and energy: "Mood, energy and sleep"
  - Pain and symptoms: "Pain and discharge"
  - Sexual activity and sex drive: "Only if you track them"
  - Medication and hormones: "What you mark as taken"
  - Notes: "Only notes you mark as shareable"
- Buttons "Preview what {label} sees" and "Create invite".

### 5.10 Preview (artboard "Preview") — Req 8.8

- Title "What {label} sees". Body: "This is exactly what appears in {label}'s app. Nothing else is sent."
- A framed copy of the Viewer card (section 5.12), built by the same `project` function that builds the upload (`design.md`, Property 22).
- "Switch a category off and it disappears from {label}'s view the next time their app checks in."
- Buttons "Change what {label} sees" and "Looks right, create invite".
- The same preview must also be reachable after the invite is sent, from person detail (Req 8.8).

### 5.11 Invite (artboard "Invite") — Req 8.4, 8.17

- Title "Invite {label}". Body: "Send the link and the code by two different routes. If someone else sees the link, they still can't join without the code."
- Step 1, "Send the link": "By message, email or any app you like. It works once and expires in 7 days." Button "Share link" opens the iOS share sheet.
- Step 2, "Tell them this code another way": "Say it out loud, or send it in a different app from the link." The code is shown large, in two groups of four (the mockup shows "K7QM 2XRD", matching the 8-character code in `design.md`). VoiceOver reads it one character at a time.
- Panel: "Then you approve them. When {label} joins, you'll see the name they chose and a short check code. Nothing is shared until you approve."
- "Done" returns to Circle, where the person shows as invited.

### 5.12 Shared with me (artboard "Shared with me (viewer)") — Req 8.10 to 8.12, 8.16, 12.3

- No tab bar. Title "Shared with me", a Settings button, and "What people choose to share with you. Nothing here can be changed from your phone."
- One card per person who shares, in the order the connections were made: avatar, the owner's name, and "Updated just now" or "Last updated 2 hours ago" (the time of the Viewer's last sync).
- Each shared category is a panel in its category colour, written with the owner's word (the sample owner Alex uses "visitor": "Next visitor in 5–8 days").
- Offline: a banner inside the card, "You're offline. This is what {name} last shared." (Req 12.3)
- Checking: "Checking for changes…" in place of the time, with grey placeholder lines (proposed Req 12.4).
- Nothing to show: "Nothing to show right now.", with the same "Updated" line as any other card. This one card covers a category switched off, sharing paused, nothing logged, and the Viewer having been removed (Req 8.10, 8.16).
- Footer: "Want to track your own cycle?" and "Start tracking".

## 6. Accessibility

Contrast was calculated for every text and colour pair in sections 4.1 and 4.2:

- All text pairs pass 4.5:1. The lowest are Lagoon `muted` on `soft` (4.8:1) and Lagoon `onAccent` on `accent` (4.9:1).
- White on every tracker `strong` colour passes, lowest 4.9:1 (Mood).
- **Fix before build:** the borders of unselected option buttons and text fields are about 1.8:1 against white (`edge` and `#E2B9A4`). WCAG 2.2 asks for 3:1 for the visual boundary of a control. Darken those borders to at least 3:1, for example by using the tracker's `strong` colour at reduced strength, or give unselected options a fill that differs by 3:1.
- The mockups use real buttons, switches and labelled fields. In SwiftUI: option buttons get the selected trait, the share switches are toggles, the hero reads as one element, "Saved" and the undo toast are announced, and codes are read one character at a time.
- Colour is never the only signal: calendar marks differ by shape, and every category chip carries its name.
- A WCAG audit with assistive technology is still needed (`design.md`, Manual checks).

## 7. Motion

Not mocked yet. Proposed, within Req 11.4, 11.5 and 11.8:

- Logging: the hero content cross-fades to the "Day 1" state while the blob scales from 0.96 to 1, about 400 ms in total.
- Toast and bottom sheet slide in over about 250 ms.
- Option and switch taps change state at once, with haptic feedback.
- With Reduce Motion on, every change is instant.

## 8. Not designed yet

Each of these still needs a design before or during the build:

- Insights, in both states: averages, and "N more cycles needed" (Req 6).
- Settings: word, themes, trackers, reminders, app lock, pause predictions, export, privacy summary, delete everything (Req 3.2, 7.2, 9, 10).
- Lock screen shield and the task-switcher snapshot (Req 9.4, 9.5).
- Privacy summary screen (Req 9.9).
- Delete everything: the confirmation and the offline "sharing has not ended yet" message (Req 9.7, 9.8, 9.10).
- Person detail: switches, preview after the invite, remove person, and pause if it is kept (Req 8.8, 8.9, 8.16).
- "Stop all sharing" confirmation (Req 8.15).
- The Viewer's first run: open the link, enter the code, choose a display name, see the check code, and wait for approval (Req 8.4, 8.12, 8.17).
- Sex drive and sexual activity tracker cards (Req 3.5, 3.8), adding a medication item, and custom trackers (Req 3.4, built last).
- Dark appearance for all six themes (Req 11.6).
- The Kiroween costume theme, with and without blood imagery (Req 7.9).
- Error states from the error table in `design.md`.
- Layout at the largest Dynamic Type sizes.

## 9. Open questions

1. **The word "cycle".** If a user picks "cycle" as their word, copy such as "Next cycle in 16–18 days" next to "Cycle day 11" and "Past cycles" becomes confusing. Should the fixed UI labels use a different term, or should "cycle" be dropped from the word choices?
2. **Word screen default.** Should the word screen preselect nothing (recommended), or preselect "bleed" to match what Skip does?
3. **Where pronouns appear.** Req 1.7 allows them in the user's own interface and in what Viewers see, but no mocked screen shows them. A suggestion: under the owner's name on the Viewer card, for example "Morgan · they/them".
4. **Per-person pause.** The mockups work with category switches and removal alone, which answers the brief's question in favour of dropping it. This matches `design.md` open question 4; the team should confirm.
5. **Check code length.** The approval card shows a 3-digit check code. `design.md` calls it a short key fingerprint without a length. Settle the length and format.
6. **Tracker options.** Confirm the option lists in section 5.6.
7. **App name.** Still a placeholder.

# Design brief for mockups

This brief is for whoever builds the mockups. It gathers what the screens must show and the journeys they must support, which the technical design in `.kiro/specs/we-want-to-build-an/design.md` mostly leaves out. Where this brief and `requirements.md` disagree, the requirements win.

The team's workflow board had no entries when this was written (11 November 2026), so the workflows below are derived from the requirements. Requirement numbers are in brackets.

## The product in brief

A cycle tracking app for iPhone, entered in the Kiroween 2026 Costume Contest. Three things set it apart:

- **Cycle first.** No pregnancy mode, no conception goal, no baby content.
- **No assumptions.** The app never asks or assumes gender, sex, orientation or relationship status.
- **The user decides who sees what.** Nothing is shared by default. Sharing is with a "Circle" of any number of people, each with their own category switches.

It should feel simple, quick and friendly, not clinical. Logging a bleed takes one tap.

## Structure

Four tabs: **Today**, **Calendar**, **Insights**, **Circle**. Settings opens from Today (11.3). A person who only views someone else's data sees a single screen, **Shared with me**, and none of the four tabs (8.12).

## Screens to mock

| Screen | Must show |
|---|---|
| Onboarding (4 screens at most) | Welcome with a link to the privacy summary; choice of word; cycle questions; optional name and pronouns |
| Today | Current cycle day, next predicted range and the main log button, all without scrolling (11.1) |
| Daily entry | The trackers that are switched on; each saves on tap, with no save button (3.7) |
| Calendar | Month view with three marks, plus a history list of past cycles (5.1, 5.4) |
| Insights | Averages, or how many more cycles are needed (6.1, 6.5) |
| Circle | Everyone in the Circle with their label and switched-on categories (8.14) |
| Add a person | Label, categories, preview, invite |
| Preview | Exactly what one person sees (8.8) |
| Shared with me | One card per person who shares with this viewer |
| Settings | Word, themes, trackers, reminders, app lock, pause predictions, export, privacy summary, delete everything |
| Lock screen | A blank shield with no data (9.5) |

## Workflows

### 1. First run

1. Welcome, with a link to the privacy summary.
2. Choose a word for a period: period, bleed, cycle, or type your own. Can be skipped; the app then uses "bleed" (1.8, 1.9).
3. Last bleed start date and typical cycle length, each with an "I'm not sure" choice (1.4).
4. Optional name and pronouns, as free text (1.7).
5. Today screen. No account, no email (1.6).

There is no prediction yet, even if step 3 was answered. Today explains that predictions appear after the first bleed is logged in the app (1.5, 1.10).

### 2. Log a bleed in one tap

1. Tap the main log button on Today. Today is recorded as a bleed day (2.1).
2. A short animation plays, 600 ms at most (11.4).
3. An optional flow level appears: spotting, light, medium, heavy (2.3).
4. An undo stays available for at least five seconds (2.7).

### 3. Fill in a day

1. Open today's entry, or tap any past day on the Calendar (5.3).
2. Tap values for the trackers that are on. Each saves as it is tapped.
3. Write a note if wanted, and choose whether that one note is shareable (8.7).

Built-in trackers: flow, pain, mood, energy, sleep, discharge, sex drive, sexual activity, medication and hormones, notes (3.1). Sex drive and sexual activity are off until the user turns them on (3.8). Sexual activity records only that it happened, plus the user's own tags (3.5). Medication and hormones is a list of items the user names and marks as taken (3.6). A full entry should take under 15 seconds (11.2).

### 4. Look back and correct

1. Calendar shows logged bleed days, predicted days and days with other entries. The three marks differ by shape as well as colour: the design proposes a filled circle, a dashed ring and a small square (5.2).
2. Tap a past day to add, change or remove a bleed. Future days cannot be logged (2.4, 2.5).
3. History and the prediction update together, at once (2.8).
4. The history list shows each cycle's start date, length and bleed length (5.4).

### 5. When a bleed is later than predicted

1. Today shows a neutral "later than usual" message with the user's own recent range, for example "Your recent cycles ran 26 to 41 days; today is day 43" (4.5).
2. The message has no warning colour or icon, and does not mention pregnancy.
3. A "More reasons" option opens a list of possible reasons. Pregnancy appears there only, as one item among several (4.5, 7.5).

### 6. Pause predictions

1. The user pauses predictions in Settings, for any length of time (4.7).
2. Today shows no predicted dates. Logging still works.
3. The "expected soon" reminder stops. Daily log and medication reminders carry on (10.6).
4. After 90 days with no bleed logged, the app offers once to pause predictions. It never offers again, whatever the user does (7.7, 7.8).

### 7. Add someone to the Circle

1. Circle, then add a person.
2. Give them a label in the user's own words. The app never suggests "partner" (8.2, 8.3).
3. Choose categories. All seven start off (8.6).
4. Preview what that person will see (8.8).
5. Send the invite link through one channel and a short code through another, for example spoken aloud (8.4, 8.17).
6. The person shows as invited. When they accept, the user sees their chosen name and a short check code, and approves.
7. The person shows as active.

The seven categories: cycle phase and prediction; bleed days; mood and energy; pain and symptoms; sexual activity and sex drive; medication and hormones; notes (8.5).

### 8. Change or end sharing

1. Switch a category on or off for one person at any time.
2. Remove a person. They get no notice (8.16).
3. "Stop all sharing" removes everyone in one action (8.15).

### 9. Viewing someone else's data

1. Install the app, open the invite link, enter the code, choose a display name.
2. Wait for approval.
3. "Shared with me" shows a card for each person, under that person's name and using that person's word.
4. With no connection, the card shows the last data received and when it was last updated (12.3). With a connection, the app shows a brief waiting state until it has checked for changes.
5. A viewer can never edit or add anything (8.11). They can choose "Start tracking" to become a full user.

**One card must cover four cases and look identical in all of them:** a category switched off, sharing paused, nothing logged, and the viewer having been removed (8.10, 8.16). A removed person's card stays in the list, under the last known name, showing the same empty view.

### 10. Reminders

1. All reminders are off until the user turns them on (10.1).
2. Three reminders, each with its own switch and time: bleed expected soon, daily log, medication. "Expected soon" fires one to five days ahead (10.2, 10.5).
3. The default text is discreet. It never contains "period", "bleed", "cycle" or the user's word (10.3).
4. The user can write their own text for each (10.4).

### 11. Lock, export and delete

1. App lock with a passcode and Face ID. While locked, nothing is visible, including in the app switcher (9.4, 9.5).
2. Export all data as CSV and as JSON (9.6).
3. "Delete everything" asks for confirmation and says it cannot be undone (9.8).
4. After confirming, no data is ever shown again. If the phone is offline and the user has shared, the screen says the phone is erased and sharing will end when back online (9.7, 9.10).

## States to mock for Today

Today changes most between users, so mock each of these:

- No bleed logged yet: no prediction, with the explanation.
- Early estimate: fewer than three full cycles (4.3).
- Regular estimate.
- Irregular: a wider range, stated as irregular without judgement (4.4).
- Early and irregular together.
- Later than usual.
- Predictions paused.
- The one-time offer to pause after 90 days.

Insights needs two: fewer than three cycles ("2 more cycles needed"), and the averages.

## Words and tone

- The user's chosen word replaces "bleed" everywhere in the app and in what viewers see. Mock at least one screen with a custom word.
- Never use "women", "female", "feminine", "ladies" or "girl" for the user or their body (7.1).
- Never label anyone a "partner".
- No "fertile", "ovulation", or pregnancy wording outside the "More reasons" list.
- Insights describe the user's own data. No comparison to "normal", no diagnosis, no condition names (6.3, 6.4).
- Plain, friendly wording with no medical jargon. No streaks, no guilt for missed days (11.9).
- An absent or irregular cycle is never an error or a warning (7.6).

## Visual rules

- At least four colour themes. The default is not pink (7.3).
- No flowers, hearts or gendered figures (7.4).
- Light and dark appearance, following the phone (11.6).
- WCAG 2.2 AA for contrast, touch target size and screen reader labels (11.7).
- Animations of 600 ms at most, replaced by instant changes when Reduce Motion is on (11.4, 11.5).
- Every tap gives visible feedback (11.8).

## The Kiroween costume

The team is entering the Costume Contest, which asks for "a haunting user interface that's polished and unforgettable", and wants something over the top and weird. Judging on category fit is pass or fail, so the look must be obvious in a three-minute video.

- The costume is one theme. The hackathon build starts in it, and the user can switch to a neutral theme (7.9).
- It changes the look inside the app only. The app icon, app name and reminder text stay discreet.
- It still follows every visual rule above, including contrast and Reduce Motion.
- Mock the main screens in the costume and in one neutral theme, so the team can see both.
- Blood and gore imagery is an obvious direction for a haunted app about bleeding. Whether that is funny or off-putting is the team's call, so show an option with it and one without.

## Do not design

Pregnancy or conception features, a fertile window, articles or community, paid plans or upsells, account sign-up with email, Android or web versions, backup or recovery, a doctor-ready export, a protection field on sexual activity.

Custom trackers (3.4) and the "where in the cycle" insight (6.2) are built last and may miss the deadline. Mock them only if time allows.

## Questions the mockups can help settle

- Does sharing need a per-person "pause", or are the category switches enough?
- Is sending a link and a separate code tolerable, and how should the screen explain it?
- How should the "More reasons" list be worded? The app may not prompt anyone to take a pregnancy test (7.5).
- What should Today look like when there is no prediction, so it does not feel empty?
- How far can the costume go before the app stops feeling friendly?

## Where to look for more

- Requirements: `.kiro/specs/we-want-to-build-an/requirements.md`
- Technical design: `.kiro/specs/we-want-to-build-an/design.md`
- Research behind these choices: `docs/research/`

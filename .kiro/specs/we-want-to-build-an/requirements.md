# Requirements Document

## Introduction

A cycle tracking app in the spirit of Flo, with three deliberate differences:

1. **Cycle first.** The product is about understanding your own cycle. It has no pregnancy mode, no "trying to conceive" goal, and no baby content.
2. **No assumptions about who you are.** The app never assumes the user's gender, body, partner, or relationship shape. Language is neutral by default and adjustable by the user.
3. **You decide who sees what.** Nothing is shared by default. The user picks the people, picks the categories, and can take access back at any time.

The experience is simple, fast, and polished: logging a day takes one tap, and the app feels friendly rather than clinical.

### Decisions

These three choices shape the rest of this document. The team decided them on 11 November 2026.

| Choice | Decided | Not chosen |
|---|---|---|
| Platform | Native iPhone app | Mobile-first web app; Android alongside iPhone |
| Where data lives | On the user's device; an account is optional and only needed for sharing | Account required, data stored in the cloud |
| Fertile-window estimate | Not offered in the first version | Off by default, available as an opt-in |

## Glossary

| Term | Meaning |
|---|---|
| Cycle | The span from the first day of one bleed to the day before the next. |
| Bleed | The word this document uses for a period. In the app, the user chooses their own word during onboarding and can change it later. |
| Full cycle | A completed cycle, from one bleed start to the next. A cycle shorter than 10 days or longer than 90 days, or one that overlaps a paused span, is kept in history but is not counted in predictions or insights. |
| Log entry | Everything recorded for one calendar day. |
| Tracker | One thing a user can record on a day, such as flow, pain, or mood. |
| Prediction | The app's estimate of when the next bleed will start, shown as a date range. |
| Circle | The list of people a user has chosen to share with. |
| Viewer | A person in someone's Circle who can read what was shared with them. |
| Share category | A group of data that can be shared or withheld as a unit. |

## Requirements

### Requirement 1: Onboarding without assumptions

**User Story:** As a new user, I want to start tracking without being asked who I am or why I bleed, so that I feel the app is for me.

#### Acceptance criteria

1. WHEN a user opens the app for the first time THEN the app SHALL let them reach the home screen in no more than four screens.
2. THE app SHALL NOT ask for gender, sex, sexual orientation, or relationship status during onboarding.
3. THE app SHALL NOT offer "trying to conceive", "pregnant", or "avoiding pregnancy" as a goal anywhere in the product.
4. WHEN onboarding asks for the last bleed start date and typical cycle length THEN the app SHALL let the user skip either question with an "I'm not sure" choice.
5. WHEN a user skips the cycle questions THEN the app SHALL start with no prediction and SHALL explain that predictions appear after the first logged bleed.
6. THE app SHALL let the user begin tracking without creating an account or giving an email address.
7. WHERE the user chooses to give a name or pronouns THE app SHALL store them as free text and SHALL use them only in the user's own interface and in what Viewers see.
8. WHEN onboarding runs THEN the app SHALL offer the user a choice of word for a period (period, bleed, or a word they type), and SHALL let the user skip the choice.
9. WHEN the user skips the choice of word THEN the app SHALL use "bleed" until the user chooses a word in settings.
10. WHEN the user answers the last bleed start date and typical cycle length questions THEN the app SHALL show no prediction until the user logs a bleed within the app.
11. IF the user types a word that the app's fixed labels already use, such as "cycle", THEN the app SHALL NOT accept it and SHALL say why.

### Requirement 2: Logging a bleed

**User Story:** As a user, I want to record when I bleed in one tap, so that tracking never feels like work.

#### Acceptance criteria

1. WHEN the user taps the main log button on the home screen THEN the app SHALL record today as a bleed day without further input.
2. WHEN a bleed day is logged with no bleed on the previous day THEN the app SHALL treat it as the start of a new cycle.
3. WHEN the user logs a bleed day THEN the app SHALL offer an optional flow level of spotting, light, medium, or heavy.
4. THE app SHALL let the user add, edit, or remove a bleed day for any past date.
5. THE app SHALL NOT let the user log a bleed day on a future date.
6. WHEN the user changes any past bleed day THEN the app SHALL recalculate cycle history and the prediction immediately.
7. WHEN the user logs a bleed day by mistake THEN the app SHALL offer an undo for at least five seconds.
8. WHEN the user changes any past bleed day THEN the app SHALL update cycle history and the prediction together as one atomic change, so that the user never sees one updated before the other.

### Requirement 3: Daily trackers

**User Story:** As a user, I want to record the things that matter to my body, and hide the things that do not, so that the app fits me.

#### Acceptance criteria

1. THE app SHALL provide these built-in trackers, in this order on the log screen and in tracker settings: flow, pain, symptoms, mood, energy, sleep, physical activity, discharge, digestion and stool, sex drive, sexual activity, pregnancy test, medication and hormones, and free-text notes.
2. WHEN the user opens tracker settings THEN the app SHALL let them turn each built-in tracker on or off.
3. WHEN a tracker is turned off THEN the app SHALL hide it from the log screen and insights, and SHALL keep any data already recorded for it.
4. **Deferred to a later version, not in the first version:** THE app SHALL let the user create custom trackers with a name, an icon, and one of three types: yes/no, scale of one to five, or pick-from-list.
5. THE sexual activity tracker SHALL record only whether activity happened and, when it did, any of the built-in choices Solo, Partnered, Oral, Anal, Touch, Toys, Orgasm and No orgasm, picked together, and optional user-defined tags beside them. It SHALL NOT ask about a partner's gender or about protection against pregnancy. WHEN the user records that activity didn't happen THEN the tracker SHALL record no choices and no tags.
6. THE medication and hormones tracker SHALL let the user add any item by name, including hormone therapy and contraception, and mark it as taken on a day.
7. WHEN the user logs any tracker THEN the app SHALL save the value on tap, with no separate save step.
8. THE sex drive, sexual activity, digestion and stool, physical activity and pregnancy test trackers SHALL be off by default. Every other built-in tracker, symptoms included, SHALL be on by default.
9. THE symptoms, mood, physical activity, discharge, and digestion and stool trackers, and the built-in choices of the sexual activity tracker, SHALL each let the user pick several choices on a day. Flow, pain, energy, sleep and sex drive SHALL each take one choice, and the pregnancy test tracker SHALL take one of Positive, Negative or Unclear. "No symptoms", "All normal", "Rest day" and discharge's "None" SHALL stand alone: WHEN the user picks one THEN the app SHALL clear the tracker's other choices for that day, and WHEN the user picks any other choice of that tracker THEN the app SHALL clear the stand-alone choice.

### Requirement 4: Predictions

**User Story:** As a user, I want to know roughly when my next bleed will come, so that I can plan.

#### Acceptance criteria

1. WHEN at least one bleed start is logged THEN the app SHALL show a predicted start for the next bleed.
2. THE app SHALL show the prediction as a date range, not a single day.
3. WHEN fewer than three full cycles are logged THEN the app SHALL label the prediction as an early estimate.
4. WHEN the user's last six cycles vary in length by more than seven days THEN the app SHALL widen the range and SHALL state that the cycle is irregular.
5. WHEN a predicted range passes with no bleed logged THEN the app SHALL show a neutral "later than usual" message that includes the range of the user's own recent cycle lengths, and SHALL offer a "More reasons" option. The message itself SHALL NOT mention pregnancy; pregnancy SHALL appear only behind "More reasons", as one item in a list of possible reasons.
6. THE app SHALL NOT show a fertile window or ovulation estimate.
7. THE app SHALL let the user pause predictions for any length of time, and WHILE predictions are paused THE app SHALL keep logging available and show no predicted dates.
8. WHEN the user resumes predictions after a pause THEN the app SHALL exclude the paused span from cycle length calculations.

### Requirement 5: Calendar and history

**User Story:** As a user, I want to look back over my cycles, so that I can see what happened and when.

#### Acceptance criteria

1. THE app SHALL provide a month calendar that marks logged bleed days, predicted bleed days, and days with any other log entry, each with a distinct mark.
2. THE calendar marks SHALL be distinguishable by shape or pattern as well as by colour.
3. WHEN the user taps a day on the calendar THEN the app SHALL open that day's log entry for viewing and editing.
4. THE app SHALL provide a history list showing each past cycle with its start date, length in days, and bleed length in days.
5. THE app SHALL let the user scroll back to the earliest logged date with no limit on history.

### Requirement 6: Insights

**User Story:** As a user, I want plain summaries of my patterns, so that I understand my cycle without reading charts.

#### Acceptance criteria

1. WHEN at least three full cycles are logged THEN the app SHALL show average cycle length, shortest and longest cycle, and average bleed length.
2. **Deferred to a later version, not in the first version:** WHEN a tracker has entries in at least three full cycles THEN the app SHALL show where in the cycle that tracker's entries most often fall.
3. THE app SHALL word every insight as an observation about the user's own data and SHALL NOT compare the user to a "normal" range.
4. THE app SHALL NOT give a diagnosis or name a medical condition.
5. WHEN fewer than three full cycles are logged THEN the app SHALL show how many more cycles are needed before insights appear.

### Requirement 7: Inclusive language and personalisation

**User Story:** As a user whose body or identity does not match the usual assumptions, I want the app to speak to me correctly, so that I am not misgendered by my own tracker.

#### Acceptance criteria

1. THE app SHALL use gender-neutral wording in all built-in text, and SHALL NOT use "women", "female", "feminine", "ladies", or "girl" to describe the user or their body.
2. THE app SHALL use the word the user chose during onboarding everywhere in the app and in what Viewers see, except in default reminder text (Requirement 10.3), and SHALL let the user change that word at any time in settings.
3. THE app SHALL offer at least four colour themes, and the default theme SHALL NOT be pink.
4. THE app SHALL NOT use flowers, hearts, or gendered figures as default iconography.
5. THE app SHALL contain no pregnancy mode, no pregnancy articles, and no prompts, reminders or suggestions to take a pregnancy test. Pregnancy SHALL be mentioned only in the "More reasons" list (Requirement 4.5) and in the optional pregnancy test tracker, which is off by default and never shared.
6. THE app SHALL work for users whose cycles are absent, suppressed, or irregular, including users on hormone therapy or contraception, without showing error or warning states for a lack of bleeds.
7. WHEN no bleed has been logged for 90 days THEN the app SHALL offer once to pause predictions, and SHALL NOT repeat the offer if declined.
8. WHEN the user dismisses or ignores the offer to pause predictions THEN the app SHALL treat the offer as declined and SHALL permanently suppress it.
9. THE app SHALL include a Kiroween costume theme with at least three variants, each with its own look and start-up animation. THE costume theme SHALL NOT be selected by default. WHEN the user selects it THEN the user SHALL be able to choose one variant or Shuffle, and Shuffle SHALL pick a different variant at each cold launch. Every variant SHALL meet Requirements 7.4, 10.3 and 11.5 to 11.7 like every other theme.

### Requirement 8: Sharing with chosen people

**User Story:** As a user, I want to choose exactly who sees my information and how much, so that sharing fits my relationships rather than a default idea of a "partner".

#### Acceptance criteria

1. THE app SHALL share nothing with anyone by default.
2. THE app SHALL let the user add any number of people to their Circle, and SHALL NOT limit the Circle to one person or label anyone as a "partner".
3. WHEN the user adds a person THEN the app SHALL let the user give that person a free-text label of the user's choosing.
4. WHEN the user adds a person THEN the app SHALL create a single-use invite link that expires after seven days, and the invited person SHALL install the iPhone app to accept it.
5. THE app SHALL offer these share categories, each switchable per person, holding the data listed: cycle phase and prediction (the cycle day and the predicted range); bleed days (the bleed days and their flow); mood and energy (mood, energy, sleep and physical activity); pain and symptoms (pain, symptoms, discharge, and digestion and stool); sexual activity and sex drive (sexual activity with its choices and tags, and sex drive); medication and hormones (the items taken); and notes (the notes marked shareable). The pregnancy test tracker SHALL belong to no category and SHALL NOT be shared with anyone.
6. WHEN a new person is added THEN every share category SHALL start switched off for that person.
7. THE notes category SHALL share only notes the user has marked as shareable, one note at a time.
8. THE app SHALL let the user preview exactly what a given person sees before and after sending an invite.
9. WHEN the user removes a person or switches off a category THEN that person SHALL lose access to the affected data within one minute while online, and SHALL NOT keep a readable copy in the app.
10. THE app SHALL NOT tell a Viewer which categories have been withheld from them, and withheld data and days with nothing logged SHALL look identical to a Viewer.
11. A Viewer SHALL be able to read shared data only, and SHALL NOT be able to edit or add to another person's log.
12. A Viewer SHALL be able to use the iPhone app only as a Viewer, without tracking a cycle of their own.
13. THE app SHALL let two users share with each other, with each direction controlled separately.
14. THE app SHALL show the user a list of everyone in their Circle and the categories each can see, reachable in no more than two taps from the home screen.
15. WHEN the user chooses "stop all sharing" THEN the app SHALL remove access for every Viewer in one action.
16. WHEN the user removes a person or switches off a category THEN the app SHALL NOT send that person any notice of the change, and a removed person's app SHALL show the same view as when nothing is shared with them.
17. THE app SHALL bind each invite link to its intended recipient so that only that recipient can redeem it.
18. WHEN an invited person redeems an invite THEN the app SHALL show the user the name that person chose and a short check code, and SHALL share nothing with that person until the user approves.
19. **Deferred to a later version, not in the first version:** WHERE the user has created a custom tracker THE app SHALL let the user share that tracker with each person separately, and it SHALL start switched off for every person.

### Requirement 9: Privacy and control of data

**User Story:** As a user, I want my cycle data to stay mine, so that I can track without worrying who else can read it.

#### Acceptance criteria

1. THE app SHALL store log data on the user's device and SHALL work fully for a single user with no account.
2. WHERE the user creates an account for sharing THE app SHALL encrypt log data so that the service operator cannot read it.
3. THE app SHALL NOT include advertising, and SHALL NOT send log data to any analytics or third-party service.
4. THE app SHALL let the user lock the app with a passcode, and with device biometrics where the device supports them.
5. WHEN the app is locked THEN the app SHALL show no log data, predictions, or Circle details until unlocked.
6. THE app SHALL let the user export all of their data as a CSV file and as a JSON file.
7. WHEN the user chooses "delete everything" and confirms THEN the app SHALL make all log data on the device unreadable immediately, whether or not the device is online, and SHALL then end all sharing and erase every copy held for sharing.
8. THE delete confirmation SHALL state that the action cannot be undone.
9. THE app SHALL present a privacy summary in plain language of no more than 200 words, reachable from settings and from onboarding, and the summary SHALL state that data cannot be recovered from a lost or replaced phone.
10. IF ending sharing or erasing the copies held for sharing cannot complete, for example because the device is offline, THEN the app SHALL retry until it completes, SHALL show no log data in the meantime, and SHALL tell the user that sharing has not yet ended.

### Requirement 10: Reminders

**User Story:** As a user, I want gentle reminders that do not expose what the app is for, so that a glance at my lock screen gives nothing away.

#### Acceptance criteria

1. THE app SHALL send no notifications until the user turns them on.
2. THE app SHALL offer three reminders, each switchable on its own: bleed expected soon, daily log reminder, and medication reminder.
3. THE default notification text SHALL be discreet and SHALL NOT include the words "period", "bleed", "cycle", or the user's replacement word.
4. THE app SHALL let the user write their own text for each reminder.
5. THE app SHALL let the user choose the time of day for each reminder, and how many days ahead the "expected soon" reminder fires, from one to five.
6. WHILE predictions are paused THE app SHALL NOT send the "expected soon" reminder, and SHALL keep sending the daily log and medication reminders the user has turned on.
7. WHEN a Viewer can see an owner's cycle phase and prediction THEN the app SHALL let the Viewer turn on an "expected soon" reminder about that owner, from the owner's card in "Shared with me", in tracker mode and in viewer-only mode. It SHALL have its own switch, how many days before the predicted range it fires (one to five), the time of day and optional text, as in 10.4 and 10.5, and SHALL be separate from the Viewer's own reminders.
8. THE Viewer's reminder SHALL be offered only while the newest copy the Viewer holds includes the owner's cycle phase and prediction, never from any other category. It SHALL be planned on the Viewer's phone from that copy's predicted range, SHALL fire at most once for that range, and SHALL NOT be sent late. While that copy has no upcoming range, for example while the owner's predictions are paused, it SHALL keep the Viewer's choices and send nothing.
9. WHEN a sync shows that the owner stopped sharing their cycle phase and prediction, or removed the Viewer, THEN the app SHALL cancel the Viewer's reminder and forget its choices. IF the owner shares it again THEN the reminder SHALL show as off until the Viewer turns it on.
10. THE default text of a Viewer's reminder SHALL follow 10.3, and SHALL also leave out the owner's name and the owner's word. Turning the first Viewer reminder on SHALL be what asks iOS for permission (10.1).
11. WHERE an owner chooses what to share with a person THEN the app SHALL say that people who see their prediction can set a reminder for it.

### Requirement 11: Simple, fun, polished experience

**User Story:** As a user, I want the app to feel quick and delightful, so that I enjoy opening it.

#### Acceptance criteria

1. THE home screen SHALL show, without scrolling: the current cycle day, the next predicted bleed range, and the main log button.
2. A returning user SHALL be able to log a bleed day in one tap and a full daily entry in under 15 seconds, measured only over the time spent inside the entry flow and excluding navigation to reach it.
3. THE app SHALL provide primary navigation of no more than four destinations: Today, Calendar, Insights, and Circle, with settings reachable from Today.
4. WHEN the user completes a log THEN the app SHALL respond with a short animation of no more than 600 milliseconds.
5. WHERE the device has reduced motion turned on THE app SHALL replace animations with instant state changes.
6. THE app SHALL support light and dark appearance and SHALL follow the device setting by default.
7. THE app SHALL meet WCAG 2.2 level AA for contrast, touch target size, and screen reader labelling.
8. THE app SHALL respond to every tap with visible feedback within 100 milliseconds.
9. THE app SHALL use friendly, plain wording with no medical jargon in built-in text, and SHALL NOT use guilt or streak pressure to prompt logging.
10. WHERE a costume variant is the active theme THE app MAY play that variant's start-up animation once per cold launch, after the app is unlocked. IT SHALL be skippable with a tap, SHALL NOT play when Reduce Motion is on, SHALL make Today usable within 2.5 seconds (4 seconds for the slasher variant, whose drain shot is deliberately slow), and SHALL end within 6 seconds. Criterion 4's 600 millisecond limit does not apply to it.

### Requirement 12: Works offline

**User Story:** As a user, I want to log wherever I am, so that a bad connection never loses an entry.

#### Acceptance criteria

1. THE app SHALL allow logging, viewing the calendar, viewing insights, and viewing predictions with no network connection.
2. WHEN the device comes back online THEN the app SHALL update shared views with changes made while offline, without user action.
3. WHILE offline THE app SHALL show a Viewer the last shared data they received, marked with the time it was last updated.
4. WHEN a Viewer opens "Shared with me" with a connection THEN the app SHALL show a brief checking state on each card until it has checked for changes, and SHALL NOT present older data as current.

## Out of scope

- Pregnancy tracking, conception planning, and postpartum tracking.
- Articles, courses, community forums, and chat.
- Medical advice, diagnosis, or contact with clinicians.
- Connections to wearables or to Apple Health and Google Health Connect.
- Paid plans, subscriptions, and advertising.
- Languages other than English at launch.

### Out of scope for the first version

These are left out of the first version and may be revisited later.

- Android and web versions.
- Fertile-window and ovulation estimates.
- Backup, and recovery of data from a lost or replaced phone.
- Editing the same data on two devices.
- A protection field on the sexual activity tracker. The decision is deferred.
- Sharing a "No" for sexual activity. The first version shares only the days when activity happened; a "No" is left out, so to the person it is shared with, that day looks the same as a day with nothing logged. The decision is deferred.
- A summary export formatted for a doctor.
- Showing the "last updated" time on every Viewer card in the same way, including a card with nothing to show.
- A per-person pause for sharing. The first version uses the category switches and removal.
- A stronger invite exchange that removes the offline-guess risk on the invite code (a PAKE such as SPAKE2+).
- Predictions and insights for cycles longer than 90 days, for example around perimenopause and menopause or after a pregnancy.
- Batching share uploads onto a fixed schedule, so that upload times reveal less about when the user logs.
- Handling a shared copy that grows past the Sharing Service's size limit. Only very long notes reach it, roughly 600 words a day for 90 days. Until then, uploads to that person stop and neither person is told.
- Further protections against pressure to share: shares that lapse unless renewed, private reminders of who sees what, and extra confirmation before sharing sensitive categories. These need more discovery, including testing with a domestic-abuse organisation.
- A review against the UK Children's Code before any public launch.
- A decoy screen and scheduled auto-delete.
- Custom trackers (Requirement 3.4), and sharing them per person (Requirement 8.19).
- The insight that shows where in the cycle a tracker's entries most often fall (Requirement 6.2).
- Alerts on a Viewer's phone when the owner logs something, such as mood. These need push notifications from the server.
- Sharing pregnancy test results. In the first version the pregnancy test tracker is never shared, and its card says "Only you can see this for now. Sharing is coming in a future update." (Diya, 25 November). The plan for the next version: an eighth share category, "Pregnancy tests", off for every person until the owner switches it on, so results are never shared along with anything else. It needs changes to the app and to the shared test fixtures (`fixtures/transitions/`) only, because the Sharing Service doesn't read share categories.
- Closing the gap where a Viewer's 'expected soon' reminder that was already scheduled still fires once after the owner stops sharing their prediction or removes the Viewer, because the Viewer's phone was offline or hadn't synced since. This needs push notifications from the server. Diya and Ian will decide on it later.

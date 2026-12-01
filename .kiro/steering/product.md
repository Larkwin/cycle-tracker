# Product

An inclusive, privacy-first cycle tracker for iPhone, built by Ian and Diya for the Kiroween 2026 hackathon (Costume Contest category). The app name is still the placeholder "CycleTracker"; the bundle id is `co.larkwin.cycletracker`.

## What sets it apart

- **Cycle first.** No pregnancy mode, no "trying to conceive", no fertile-window or ovulation estimate anywhere in the code base. The optional pregnancy test tracker is allowed: it is off by default, like sex drive, sexual activity, digestion and physical activity, and nothing prompts the user to test.
- **No assumptions about the user.** Never assumes gender, body, partner or relationship. The user picks their own word for a period ("bleed" is preselected, "period" or a typed word also allowed), and the UI uses it everywhere.
- **Nothing shared by default.** The user picks people (their "Circle") and per-person categories, and can revoke at any time. Sharing is end-to-end encrypted; the service sees only ciphertext and minimal metadata.
- **Data stays on the phone.** One encrypted database. The app works fully offline and with no account. An account exists only for sharing, and it is an anonymous device key pair (no email, no password). No analytics or ads SDKs.
- **Friendly, plain wording.** No streaks, no guilt copy, no diagnosis, no comparison to a "normal".

## Main features

- Onboarding: four skippable screens (welcome, your word, your cycle, about you).
- Tabs: Today, Calendar, Insights, Circle, in a floating tab bar. Settings opens from Today. Daily entry opens from Today and Calendar.
- Predictions are ranges with "early estimate" and "irregular" labels, a "later than usual" state, and pauses that exclude spans from statistics.
- Sharing: invite by link plus an out-of-band code, owner approval with a check code, per-category switches, remove one person, stop all sharing.
- Viewer-only mode: a fresh install opened from an invite link shows only "Shared with me" and never creates a log store.
- Privacy: app lock (passcode and Face ID), task-switcher shield, export (JSON and CSV), "Delete everything".
- Look: direction "Dusk", six neutral themes (none pink), plus an opt-in Kiroween costume family (Elevator, Coffin, Shower, Shuffle) with start-up animations. A costume is never the default.

## Sources of truth

- Requirements: `.kiro/specs/we-want-to-build-an/requirements.md` (includes "Out of scope for the first version").
- Design: `.kiro/specs/we-want-to-build-an/design.md`. Tasks: `tasks.md` in the same folder.
- Where a mockup and the requirements disagree, the requirements win. If docs conflict with the code or with each other, stop and ask.
- Deferred, do not build: custom trackers and their sharing (Req 3.4, 8.19), the tracker-position insight (Req 6.2, Property 13), push notifications.

## Hackathon constraints

- Submission closes 4 December 2026, 2:00pm PT.
- The repo goes public before submission, so nothing private may be committed: no keys, AWS account ID, alarm email address or `cdk.context.json`.
- Licence: AGPL-3.0 (`LICENSE`). Third-party code keeps its own licence (GRDB MIT, SQLCipher BSD-style, fonts SIL OFL with texts beside them).
- `.kiro/` must stay at the repo root and must never be gitignored.

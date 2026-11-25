# Cycle tracker (Kiroween 2026)

An inclusive, privacy-focused cycle tracking app for iPhone, built for the Kiroween 2026 hackathon.

Three things set it apart from the large existing apps:

- **Cycle first.** No pregnancy mode, no "trying to conceive" goal, no baby content.
- **No assumptions about who you are.** The app never assumes gender, body, partner or relationship shape.
- **You decide who sees what.** Nothing is shared by default. The user picks the people and the categories, and can take access back at any time.

## Where things are

- **Requirements:** [`.kiro/specs/we-want-to-build-an/requirements.md`](.kiro/specs/we-want-to-build-an/requirements.md)
- **Decisions, research summary and workflow board:** https://claude.ai/artifact/959YsaejUnAe7f8szxNHQU (ask Ian for access). Add the workflows you want the app to support there.

- **Technical design:** [`.kiro/specs/we-want-to-build-an/design.md`](.kiro/specs/we-want-to-build-an/design.md)
- **Design brief for mockups:** [`docs/design-brief.md`](docs/design-brief.md)
- **Design handoff (direction C, "Dusk"):** [`docs/design-handoff.md`](docs/design-handoff.md)
- **Research reports:** [`docs/research/`](docs/research/README.md)

## Build and test

Needs Xcode 27.2 or later. The app targets iOS 17. If `xcode-select -p` points at the Command Line Tools, prefix `xcodebuild` with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.

- Pure logic and property tests: `cd Packages/CycleCore && swift test`
- The same tests on the iOS simulator: `cd Packages/CycleCore && xcodebuild test -scheme CycleCore -destination 'platform=iOS Simulator,name=iPhone 17'`
- Encrypted storage (`LogStore` on GRDB and SQLCipher): `cd Packages/CycleStore && swift test`, or the same `xcodebuild test` with `-scheme CycleStore`. `Packages/GRDB.swift` is GRDB 7.12.0 patched to link SQLCipher; regenerate it with `spikes/grdb-sqlcipher/scripts/fetch-grdb-sqlcipher.sh Packages/GRDB.swift` (see `docs/spike-grdb-sqlcipher.md`).
- Themes, colours, type, symbols and motion (`CycleTheme`): `cd Packages/CycleTheme && swift test`, or the same `xcodebuild test` with `-scheme CycleTheme`. The fonts in `Packages/CycleTheme/Sources/CycleTheme/Fonts` are Fraunces, DM Sans, Cormorant Garamond and Bebas Neue under the SIL Open Font License; the licence texts sit beside them, and `FontRegistration.swift` records where each came from.
- App and app tests: `xcodebuild test -project CycleTracker.xcodeproj -scheme CycleTracker -destination 'platform=iOS Simulator,name=iPhone 17'`

## Hackathon constraints

- Submission closes **4 December 2026, 2:00pm PT**. No extensions.
- The app must be built with Kiro. The rules say insufficient use of Kiro leads to disqualification.
- The `.kiro` directory must stay at the root of the repo and must not be added to `.gitignore`.
- Before submission this repo must be **public** and carry an open-source licence. It is private for now and has no licence yet.
- Category: Costume Contest.

Rules: https://kiroween.devpost.com/rules

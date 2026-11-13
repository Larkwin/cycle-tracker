# Design Document

## Overview

This document designs a native iPhone cycle tracker with on-device data, an optional anonymous account used only for sharing, and end-to-end encrypted sharing with a Circle of chosen people. It covers every requirement in `requirements.md` except the three marked there as deferred to a later version (Req 3.4, 6.2 and 8.19).

Decisions carried in from the requirements and `.spec-state.json`:

- Native iPhone app (Swift, SwiftUI, iOS 17+). No Android or web.
- Log data lives on the device. The app works fully with no account. An account exists only to share.
- No fertile-window or ovulation estimate exists anywhere in the code base.

Design decisions and why:

| Decision | Rationale |
|---|---|
| All cycle logic lives in a pure Swift package, `CycleCore`, with no I/O | Prediction, derivation, insights, share projection, reminders and export are deterministic functions. That makes atomicity (Req 2.8) trivial and makes them property-testable. |
| Only raw day data is stored. Cycles, history, prediction and insights are derived, never persisted | History and prediction cannot disagree, because both come from one function call (Req 2.6, 2.8). |
| Account identity is a device-generated key pair, with no email or password | Satisfies Req 1.6 and keeps the operator's knowledge minimal. Cost: a lost phone loses the account, which matches Req 9.9. |
| Sharing uses per-recipient grants, each with its own random key | Revoking one person is deleting one grant. It needs no re-encryption of anyone else's data (Req 8.9). |
| Every Viewer snapshot has all seven category slots, padded to a fixed size bucket | Withheld and empty look identical to a Viewer (Req 8.10). |
| Invites need a link and an out-of-band code | A forwarded or intercepted link is useless alone (Req 8.17). |
| Delete erases the phone first, then ends sharing with an idempotent retry | A phone and a server cannot commit together. Erasing locally first means delete works offline, and the user never sees their data again after confirming (Req 9.7, 9.10). |
| The Kiroween costume is one theme among the others, selected by default in the hackathon build | The Costume Contest entry needs the look to be visible, and the neutral themes stay one tap away (Req 7.9). |
| The visual direction is "Dusk", with six neutral themes and fixed tracker, category and bleed colours | Chosen from the mockups on 13 November 2026. One colour per tracker means the same colour marks it in the daily entry, in Circle and in what a Viewer sees (Req 7.3, 11.7). Details are in "UI". |

Assumptions I made where the requirements were silent. Each is flagged again where it applies:

1. The fallback cycle length when no length is known is 28 days, labelled as an early estimate (Req 4.1).
2. Cycle lengths outside 10 to 90 days are kept in history but excluded from prediction and insight statistics. This is data hygiene, not a judgement of "normal" (Req 6.3).
3. Viewers see a rolling 90-day window of shared entries plus the current prediction.
4. Custom trackers are deferred to a later version (Req 3.4, 8.19). When they are built, they belong to no share category, and each one has its own switch per person, which starts off.
5. There is no per-person pause in the first version. Sharing is controlled by the category switches and by removing a person.
6. The "last bleed start date" given in onboarding is stored as a seed bleed day flagged `origin = onboarding`, and it never triggers a prediction by itself (Req 1.10).

### First-version build order

Custom trackers with their per-person sharing (Req 3.4, 8.19) and the tracker-position insight (Req 6.2) are deferred to a later version and are not built. For the hackathon build, this part comes last and can slip past the deadline without breaking anything else:

- Decoding of CSV exports. Encoding stays in.

Three things to confirm with a short spike before task planning:

- SwiftCheck builds and runs with the current Xcode and Swift version.
- GRDB with SQLCipher installs cleanly through Swift Package Manager. If it does not, the fallback is plain GRDB with iOS file protection.
- The Sharing Service language. If it is not Swift, the state-machine transition tables are shared with it as test fixtures.

### Research summary

- CryptoKit (iOS 17) ships HPKE (RFC 9180) with X25519, plus ChaChaPoly, AES-GCM, HKDF and HMAC. That covers all the sharing cryptography with no third-party crypto. It does not ship a password-hashing function, so code stretching uses PBKDF2 from CommonCrypto.
- Silent push (`content-available`) is throttled by iOS. A one-minute revocation guarantee therefore cannot rely on push alone. The design combines server-side enforcement, foreground polling and sync-before-render.
- GRDB.swift with SQLCipher gives transactional SQLite with an observation API and a single file key. Deleting that key makes the whole store unreadable in one operation.
- SwiftCheck is the Swift property-testing library used in the testing strategy. Swift Testing or XCTest hosts the tests.

Content from these sources was rephrased and used only to inform the choices above.

## Architecture

```mermaid
flowchart TB
  subgraph Device["iPhone"]
    UI["SwiftUI App\nTabs: Today, Calendar, Insights, Circle"]
    VM["View models (MainActor)"]
    Core["CycleCore (pure Swift)\nDerive, Predict, Insights,\nProjection, Lexicon, ReminderPlanner,\nExportCodec, state machines"]
    Store["LogStore (GRDB + SQLCipher)"]
    Crypto["ShareCrypto (CryptoKit)"]
    Sync["SyncClient + Outbox"]
    Keys["Keychain\nDB key, identity keys,\ngrant keys, passcode hash"]
    Notif["Local notifications"]
  end
  subgraph Service["Sharing Service (stateless HTTPS API)"]
    API["API + Authorizer"]
    DB[("Transactional store\nciphertext + metadata only")]
    Push["APNs silent push"]
  end
  UI --> VM --> Core
  VM --> Store
  VM --> Sync
  Sync --> Crypto --> Keys
  Store --> Keys
  VM --> Notif
  Sync <-->|"TLS, ciphertext"| API --> DB
  API --> Push -.-> Device
```

Layers:

- CycleCore. No UIKit, no I/O, no clock access (the date is a parameter). Every rule in the requirements that can be a function is one.
- LogStore. Persists raw data in one SQLCipher database. Exposes an async write API and one observation that publishes an immutable `CycleState`.
- ShareCrypto. Key generation, HPKE wrapping, snapshot sealing, invite key confirmation.
- SyncClient. REST client with a persisted outbox. Used only when an account exists.
- Sharing Service. A small stateless API plus a transactional store. I suggest AWS (API Gateway, Lambda, DynamoDB with conditional writes and TTL), but nothing in the design depends on it. The service stores only ciphertext and the metadata listed in "Data Models".
- App modes. `AppMode` is `.tracker` or `.viewerOnly`. In viewer-only mode `LogStore` is never created.

### Atomic recalculation (Req 2.6, 2.8)

```mermaid
sequenceDiagram
  participant U as User
  participant VM as LogViewModel
  participant S as LogStore
  participant C as CycleCore
  U->>VM: edit past bleed day
  VM->>S: write(day change) in ONE transaction
  S-->>VM: observation fires with new raw days
  VM->>C: derive(days, pauses, settings, today)
  C-->>VM: CycleState (cycles + prediction + marks)
  VM->>VM: publish CycleState as a single value
```

History, calendar marks, prediction, insights, reminders and the Viewer projection are all fields of or functions of the one `CycleState` value. A screen can never read a history from one edit and a prediction from another, because there is only one value to read. Derived data is never written to disk, so it cannot go stale. The data volume (a few hundred bleed days over years) makes recomputation cheap. A test budget of 50 ms for ten years of data is part of the testing strategy.

### Sharing and encryption

Key hierarchy, all held in the Keychain with `ThisDeviceOnly` accessibility:

- Identity: an X25519 agreement key pair and an Ed25519 signing key pair. The public keys are the account. The service authenticates a session by challenge and signature.
- Grant key: 256 random bits per (owner, viewer) grant. It is wrapped to the viewer's X25519 public key with HPKE and uploaded as an opaque blob.
- Snapshot: the owner's `ViewerSnapshot` sealed with ChaChaPoly under the grant key. The associated data is `grantId || schemaVersion`. The plaintext is padded to the next 4 KiB bucket. A monotonic `seq` stops the service replaying older snapshots.

What the operator can see: account public keys, the sharing graph (which accounts hold a grant from which), timestamps, bucketed blob sizes, and push tokens. It cannot see: any log data, names, pronouns, the chosen word, category settings, or the labels the owner gives people. Labels and category settings stay on the owner's device only. The sharing graph is an accepted leak and is stated in the privacy summary. Upload times are visible too, and they can hint at when the owner logs. Batching uploads onto a fixed schedule would reduce that and is left for a later version (see "Out of scope for the first version" in `requirements.md`).

Known limit: cryptography cannot unshare what a Viewer has already read or copied. Revocation stops all future access and removes the Viewer app's copy. The privacy summary says this.

### Invite flow (Req 8.4, 8.17)

```mermaid
sequenceDiagram
  participant O as Owner app
  participant S as Service
  participant V as Recipient app
  O->>O: make token (128 bit) and code (8 chars, 40 bit)
  O->>S: create invite: hash(token), expiresAt = now + 7d
  O-->>V: link (carries token) via one channel
  O-->>V: code via a different channel (spoken, other app)
  V->>V: install app, create account keys, open link, enter code
  V->>V: k = HKDF(PBKDF2(code, token)); mac = HMAC(k, viewerPubKey || inviteId)
  V->>S: redeem(token, viewerPubKey, mac, sealedName)
  S->>S: atomic: PENDING -> BOUND (one winner)
  S-->>O: silent push / poll shows BOUND
  O->>O: verify mac with own k; show name + check code
  O->>S: approve: HPKE-wrapped grant key, first empty snapshot
  S->>S: atomic: BOUND -> ACTIVE
```

How this meets the requirements:

- Single use: `PENDING -> BOUND -> ACTIVE` is enforced by conditional writes. Only one redeem can win the move out of `PENDING`.
- Expiry: invites older than 7 days cannot be redeemed or approved. Expired, used and unknown invites all return the same generic error, so the service is not an oracle.
- Recipient binding: redeeming needs the link and the code. The owner's device checks the MAC, which only someone holding the code can produce. A wrong MAC makes the owner reject the bind, which returns the invite to `PENDING`. After three rejected binds the invite is dead.
- Server man-in-the-middle: the service cannot substitute its own public key, because it cannot produce a valid MAC without the code. The owner also sees the Viewer's chosen display name and the check code before approving.
- Approval: on the Circle screen the owner sees an approval card with the chosen name and the check code. The code is four digits taken from a hash of the Viewer's public key and the invite id. The recipient's app shows the same code, so the two people can compare. Nothing is shared before approval, because the grant key and the first snapshot are uploaded only on approve (Req 8.18). "Decline" on that card is `ownerRevokeInvite`: the invite dies at once, and the owner can add the person again with a new invite.
- Display name: the recipient's chosen display name is sealed with ChaChaPoly under a second key derived from the same code and token, and sent with the redeem as `sealedName`. The owner's device opens it. The service never sees the name.
- Residual risk: an operator who recorded a redeem could try to brute-force a 40-bit code offline. PBKDF2 at 600,000 iterations makes each guess slow. This is the weakest point in the design. The team accepted it for the first version on 13 November 2026. A PAKE such as SPAKE2+ would remove it and is listed for later (see "Out of scope for the first version" in `requirements.md`).

### Revocation and offline Viewers (Req 8.9, 8.10, 8.15, 8.16, 12.3)

Server enforcement is immediate. Access is checked on every read:

```text
canRead(viewer, grant) =
  grant exists AND grant.viewer == viewer
  AND NOT grant.revoked
  AND grant.generation == ownerAccount.generation
  AND ownerAccount.status == ACTIVE
```

- Remove one person: set `grant.revoked`, then purge the blob asynchronously.
- Stop all sharing: increment `ownerAccount.generation` in one conditional write. Every grant dies at once in O(1), whatever the Circle size.
- Switch a category off: the owner re-seals the snapshot with that slot emptied and uploads it with a higher `seq`.
- A read that fails `canRead` returns an empty result with no blob. The Viewer app shows this exactly as it shows a snapshot whose slots are all empty, so inside the app revoked, withheld and empty look the same. Someone inspecting their own phone's network traffic could tell a revoked grant from an empty snapshot. That limit is accepted.

The Viewer app must also delete its local copy. The one-minute target "while online" is met by three triggers:

1. Foreground: poll every 15 seconds. When the device has a network path, the app never renders cached data before a sync completes. It shows a neutral waiting state, "Checking for changes…", on each card and retries (Req 12.4). Cached data is shown without a sync only when there is no network path (Req 12.3).
2. Background: a silent push with no alert text, plus a background refresh task. iOS may throttle these, so they are best effort.
3. Offline: nothing can be learned, so the last snapshot stays visible with its last-synced time (Req 12.3). The next successful sync wipes it if access was revoked.

When a sync returns the empty result, the app deletes the cached snapshot and the grant key. The connection stays in "Shared with me" under the owner's last known name and word, which the app keeps separately from the snapshot, and it shows the same empty card used for "nothing shared" (Req 8.16). The Viewer receives no explanation, and can remove the connection themselves. The owner's removal or toggle sends no notification of any kind (Req 8.16): the only push in this flow is a silent data-changed push with no content.

"Last updated" on a Viewer screen is the time of the Viewer's last successful sync, not the owner's last edit. A sync that returns the empty result counts as successful, so the time keeps moving for a removed Viewer too. That value is identical whether data is withheld or just not logged. The mockup shows it on the empty card as well. That is not required in the first version (see "Out of scope for the first version" in `requirements.md`).

### Delete everything (Req 9.7, 9.8, 9.10)

A phone and a server cannot commit together, so the design erases the phone first and makes the server step retriable and idempotent. The user's guarantee is: once they confirm, they never see their data again, online or offline, and sharing ends as soon as the service can be reached.

```mermaid
stateDiagram-v2
  [*] --> Intact
  Intact --> LocalErased: user confirms (text says cannot be undone), database key destroyed
  LocalErased --> LocalErased: file cleanup fails (retry from persisted intent)
  LocalErased --> AwaitingServer: local cleanup done, account exists
  LocalErased --> Erased: local cleanup done, no account
  AwaitingServer --> AwaitingServer: server step fails or offline (retry)
  AwaitingServer --> Erased: server confirms account erased, grants ended, blobs purged
  Erased --> [*]
```

- On confirmation the app writes a `delete_intent` record to a minimal file outside the main database, then destroys the SQLCipher key in the Keychain. Destroying the key is a single operation that makes the log data unreadable at once, even if the later file deletion is interrupted.
- Local cleanup then deletes the database files, grant keys and caches. A crash during cleanup resumes from the intent record on the next launch.
- The identity signing key is kept until the server step succeeds, because it is needed to authenticate `DELETE /account`. It is deleted, with the intent record, on reaching `Erased`.
- Server step: `DELETE /account` is idempotent. It first flips `account.status = DELETING` in one conditional write, which instantly kills all reads. It then purges grants, snapshots, invites and push tokens, and answers success only when the purge is complete. A retry after a partial purge continues the purge.
- From confirmation onwards the UI shows no data. In `AwaitingServer` it shows "Your data is erased from this phone. Sharing has not ended yet and will end when you are back online" and retries with backoff (Req 9.10). Until then, Viewers keep the last snapshot they received.
- A user with no account goes straight from local cleanup to `Erased`.
- The user can start again once the saga reaches `Erased`.

### Viewer-only mode (Req 8.11, 8.12)

- A fresh install that opens an invite link skips cycle onboarding and runs in `.viewerOnly`. The UI has one destination, "Shared with me". There is no Today, Calendar or Insights, and no `LogStore`.
- A `ViewerStore` exposes read-only access to cached snapshots. No write API for another person's data exists in the client at all.
- The service enforces it too: `PUT snapshot` is allowed only for the grant's owner. A Viewer's attempt returns 403.
- A viewer-only user can later choose "Start tracking" to move to `.tracker`. Mutual sharing (Req 8.13) is two independent grants, one in each direction, each with its own key and categories.
- What a Viewer sees follows the owner's chosen word and optional name and pronouns, which travel inside the encrypted snapshot (Req 1.7, 7.2).

## Components and Interfaces

### CycleCore (pure)

```swift
typealias LocalDay = Int   // days since 2000-01-01 in the user's calendar; no time zone drift

struct CycleState: Equatable {
    var cycles: [Cycle]                 // history, newest first (Req 5.4)
    var currentCycleDay: Int?           // Req 11.1
    var prediction: PredictionState
    var marks: [LocalDay: Set<CalendarMark>]
    var stats: InsightStats?            // nil until 3 full cycles
}

func derive(days: [LocalDay: DayEntry], pauses: [PauseSpan],
            settings: CycleSettings, today: LocalDay) -> CycleState
```

Derivation rules:

- A bleed day is any day with `bleed != nil` (spotting counts).
- A cycle starts at a bleed day whose previous day is not a bleed day (Req 2.2).
- Cycle length is the difference between consecutive starts. The in-progress cycle is not a full cycle.
- Bleed length is the count of consecutive bleed days from the start.
- A full cycle is "valid" for statistics if its length is 10 to 90 days and it does not intersect a pause span.

```swift
enum PredictionState: Equatable {
    case none(reason: NoPredictionReason)       // .noUserBleedYet, .paused
    case estimate(range: ClosedRange<LocalDay>, early: Bool, irregular: Bool)  // the two labels are independent
    case later(range: ClosedRange<LocalDay>, recentLengths: ClosedRange<Int>)  // Req 4.5
}
```

Prediction algorithm, with `S` the latest bleed start and `L` the valid lengths of the last up to six full cycles:

1. If no bleed day has `origin == .user`, return `.none(.noUserBleedYet)` (Req 1.5, 1.10).
2. If today is inside an open pause span, return `.none(.paused)` (Req 4.7).
3. Let `n = |L|` and `c = round(mean(L))`. If `n == 0`, `c` is the typical length from onboarding, else 28 (assumption 1).
4. Labels: `early = n < 3` (Req 4.3) and `irregular = n >= 2 && max(L) - min(L) > 7` (Req 4.4). The two are independent, so a short, uneven history carries both labels.
5. Base range: `[S + c - h, S + c + h]`, with `h = 4` when `early` and `h = 2` otherwise.
6. When `irregular`, the range is `[S + min(L) - 1, S + max(L) + 1]` instead. This always contains every observed length and is wider than either base range.
7. Clamp the low end to at least `S + 1`.
8. If today is after the high end and no bleed start exists after `S`, return `.later(range, min(L)...max(L))`. With `n == 0` there are no lengths, and the message omits that clause.

The `.later` message is neutral in wording and style (no warning colour or icon, dismissible per range). Pregnancy appears only on the "More reasons" screen, which lists several reasons (Req 4.5, 7.5). Because Req 7.6 forbids warning states for users with absent cycles, `.later` is shown as information, and the 90-day pause offer is the follow-up for long gaps.

Pause handling: `PauseSpan { from, to? }`. Resuming sets `to = today`. A cycle that intersects any span is excluded from `L` (Req 4.8). While a span is open, logging still works but prediction and the "expected soon" reminder are off. The daily log and medication reminders keep working (Req 10.6).

```swift
struct PauseOfferPolicy {
    // Offer once, 90 days after the later of last bleed day and onboarding completion.
    static func next(state: OfferState, daysSinceBleed: Int, paused: Bool) -> (show: Bool, state: OfferState)
}
enum OfferState { case neverShown, consumed }
```

Presenting the offer sets `consumed` immediately. Accepting, dismissing and ignoring all leave it `consumed`, so it never repeats (Req 7.7, 7.8).

```swift
func insights(from cycles: [Cycle]) -> InsightStats?
// Shows average, shortest, longest cycle and average bleed length when valid full cycles >= 3.
// remainingCyclesNeeded = max(0, 3 - validFullCycles)   (Req 6.5)
```

Insight text comes from templates that describe the user's own data ("Your cycles ran 26 to 31 days") and never compare to a norm or name a condition (Req 6.3, 6.4).

```swift
struct Lexicon { var periodWord: String? }        // nil -> "bleed"
func isReserved(_ word: String) -> Bool   // true for a word the fixed labels already use, such as "cycle", in any letter case (Req 1.11)
func render(_ copy: Copy, lexicon: Lexicon) -> String   // fills {bleed} everywhere (Req 1.8, 1.9, 7.2)

func discreetReminderText(for kind: ReminderKind, userWord: String?) -> String
// Picks the first of several neutral candidates that neither contains the word nor is contained by it.
// Final fallback is a symbol-only string, so the result is always safe (Req 10.3).

func planReminders(settings: ReminderSettings, state: CycleState,
                   paused: Bool, now: Date) -> [ReminderRequest]
// Nothing enabled -> []. Paused -> no "expected soon" reminder; daily log and medication reminders still fire.
// "Expected soon" fires at range.lowerBound - k days, k clamped to 1...5.
// A reminder with user-written text uses that text verbatim in place of the discreet default (Req 10.4).
```

```swift
struct ShareGrantSettings: Equatable { var categories: Set<ShareCategory> }
func project(state: CycleState, days: [LocalDay: DayEntry], owner: OwnerDisplay,
             grant: ShareGrantSettings, today: LocalDay) -> ViewerSnapshot
```

`project` is the only function that builds what a Viewer sees. The preview screen (Req 8.8) and the upload both call it, so the preview matches reality by construction. The owner sees the preview by running `project` for a draft grant before any invite exists.

Category mapping (assumption 4 and the tracker-to-category choices):

| Category | Data |
|---|---|
| Cycle phase and prediction | current cycle day, phase (`bleeding`, `after`, `beforeNext`; no ovulatory phases), prediction range |
| Bleed days | bleed days and flow levels |
| Mood and energy | mood, energy, sleep |
| Pain and symptoms | pain, discharge |
| Sexual activity and sex drive | both trackers |
| Medication and hormones | items taken |
| Notes | only notes with `shareable == true` (Req 8.7) |

Data from a tracker that is switched off is not projected. Custom trackers are deferred, so nothing from them is projected.

```swift
struct ViewerSnapshot: Codable, Equatable {
    var schema: Int; var seq: UInt64
    var owner: OwnerDisplay           // name?, pronouns?, periodWord
    var slots: [ShareCategory: CategoryPayload]   // ALWAYS all seven keys; empty payload when withheld
}
```

Pure state machines, each unit and property tested without a network:

```swift
enum InviteState { case pending(failedBinds: Int), bound(failedBinds: Int), active, dead }
func step(_ s: InviteState, _ e: InviteEvent, now: Date, expiresAt: Date) -> InviteState
// events: redeem, ownerReject, ownerApprove(macValid), ownerRevokeInvite

struct GrantLedger { func apply(_ op: GrantOp) -> GrantLedger; func canRead(viewer:, grant:) -> Bool }
// ops: add, setCategories, remove, stopAll, deleteAccount

struct ViewerCache { mutating func apply(_ e: SyncEvent); var visible: CachedSnapshot?; var lastSyncedAt: Date? }
// events: syncOK(snapshot), syncEmpty, offline

enum Authorizer { static func canWriteSnapshot(account: AccountID, grant: Grant) -> Bool }

struct DeleteSaga { mutating func apply(_ e: DeleteEvent); var phase: DeletePhase; var dataVisible: Bool }
```

### ShareCrypto

```swift
func seal(_ s: ViewerSnapshot, grantKey: SymmetricKey, grantId: UUID) throws -> Data   // pad, then ChaChaPoly
func open(_ blob: Data, grantKey: SymmetricKey, grantId: UUID) throws -> ViewerSnapshot
func wrapGrantKey(_ k: SymmetricKey, to viewer: Curve25519.KeyAgreement.PublicKey) throws -> Data   // HPKE
func unwrapGrantKey(_ w: Data, with sk: Curve25519.KeyAgreement.PrivateKey) throws -> SymmetricKey
func inviteMAC(token: Data, code: String, viewerPub: Data, inviteId: UUID) -> Data
```

### LogStore and view models

```swift
protocol LogStore {
    func setBleed(_ day: LocalDay, flow: FlowLevel?) async throws
    func clearBleed(_ day: LocalDay) async throws
    func setTracker(_ id: TrackerID, day: LocalDay, value: TrackerValue?) async throws  // saves on tap (Req 3.7)
    func observe() -> AsyncStream<RawLog>
}
```

- `LogViewModel.logToday()` rejects dates after today before any write (Req 2.5) and keeps an `UndoToken` for 6 seconds. Undo is a compensating write that restores the previous `DayEntry` (Req 2.7).
- `AppLock`: passcode (PBKDF2 hash in Keychain) and optional `LocalAuthentication`. While locked, the view-model tree is torn down and a blank shield is shown. The app also shields the task-switcher snapshot (Req 9.4, 9.5).
- `ExportCodec`: `encodeJSON`, `decodeJSON`, `encodeCSV`, `decodeCSV`, both versioned, covering days, trackers, medications, notes, pauses, settings and Circle labels (Req 9.6).
- `SyncClient` and `Outbox`: a persisted queue of "re-seal and upload snapshot for grant X" jobs, coalesced per grant. It flushes when `NWPathMonitor` reports a connection and on a background task, with no user action (Req 12.2).

### UI

The visual direction is C, "Dusk". Ian and Diya agreed it on 13 November 2026 from the mockups. This section folds in [`docs/design-handoff.md`](../../../docs/design-handoff.md), which links the mockup canvas. The artboards are the ones whose titles start "Dusk ·", and each screen below names its artboard.

The mockups are HTML and use made-up sample data (day 11 of a cycle, next bleed 27 to 29 November, past cycles of 26 and 28 days). Treat them as a visual and behavioural reference, not as code. Where a mockup and `requirements.md` disagree, the requirements win.

#### Decisions from the design round

| Decision | Detail |
|---|---|
| Direction | C, "Dusk", chosen over A (Orbit), B (Almanac) and D (Sticker). A was second choice. |
| What Today leads with | The countdown to the next bleed ("16–18 days away"). Cycle day and the last bleed sit just below as chips, so Req 11.1 is still met without scrolling. |
| Neutral themes | Six: Dusk (default), Lagoon, Moss, Saffron, Sky, Plum. All pass the contrast checks under "Accessibility". None is pink (Req 7.3). |
| Colour coding | Each built-in tracker and each share category has its own fixed colour that does not change with the theme. The same colour marks a tracker in the daily entry, its category in Circle, and that category in what a Viewer sees. |
| Bleed colour | One fixed colour, `#C2410C`, for logged and predicted bleed marks in every theme. |
| Navigation | A floating, rounded tab bar with Today, Calendar, Insights and Circle. The selected tab is a filled pill in the theme accent. |
| Kiroween costume | Deferred to a later design round. Req 7.9 still stands, so the costume theme still has to be designed before the hackathon build. |

#### Rules that hold on every screen

- Four tabs: Today, Calendar, Insights, Circle, in a floating tab bar. Settings opens from Today (Req 11.3). The home screen shows cycle day, next range and the log button without scrolling at default Dynamic Type (Req 11.1).
- Onboarding is four screens: welcome with a privacy summary link, word choice, cycle questions with "I'm not sure", and optional name and pronouns. Every question can be skipped (Req 1.1 to 1.9).
- Calendar marks use shape as well as colour: filled circle for logged bleed, dashed ring for predicted, small square for other entries (Req 5.2).
- Six neutral themes, with Dusk as the default and none of them pink, plus the Kiroween costume. Icons come from a SF Symbols allow-list that excludes heart, flower and figure symbols (Req 7.3, 7.4).
- A theme is one value: colours, type, corner and mark shapes, motion and optional sound. Tracker, category and bleed colours sit outside the theme and stay fixed. The Kiroween costume is one such theme and is selected by default in the hackathon build (Req 7.9). Its design is deferred to a later round and has to be done before the hackathon build. It changes the look inside the app only. It follows the same symbol allow-list, contrast, touch-target and Reduce Motion rules as the other themes, and it does not change the app icon, the app name or the default reminder text.
- Light and dark follow the system; dark appearance is not designed yet. Animations are at most 0.6 s and become instant when Reduce Motion is on. Every tap gives haptic and visual feedback inside 100 ms because writes run off the main thread and the UI updates optimistically (Req 11.4 to 11.8).
- The Circle list shows each person, their label and their enabled categories, and is one tap from Today (Req 8.14).
- Wording is friendly and plain. There are no streaks and no guilt copy (Req 11.9). A lint test scans the copy catalogue for banned terms.

#### Navigation map

Tracker mode (a person tracking their own cycle):

- First run: Welcome → Your word → Your cycle → About you → Today. Every step after Welcome can be skipped (Req 1.1 to 1.9).
- Tabs: Today, Calendar, Insights, Circle. Circle is one tap from Today (Req 8.14).
- Today → Settings (button, top right). Today → Daily entry ("Fill in today").
- Calendar → Daily entry for a tapped day, today or earlier only (Req 2.5, 5.3).
- Circle → Add a person → Preview → Invite → back to Circle, where the person shows as invited.
- Circle → a person (person detail, not designed yet).

Viewer-only mode: one screen, "Shared with me", with no tab bar (Req 8.12).

#### Visual system

##### Theme tokens

A theme is one value. These are the colour tokens of the six neutral themes, light appearance only. Dark appearance is not designed yet (see "Not designed yet").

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

##### Tracker and category colours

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

Where a category covers several trackers (Mood and energy, Pain and symptoms), the category chip uses the colour of its first tracker: Mood for "Mood and energy" and Pain for "Pain and symptoms". The tracker-to-category mapping follows the category mapping table above (sleep sits under Mood and energy, discharge under Pain and symptoms).

Two more fixed colours: the dot on the "Log {word} today" button is `#F08A5D`, and the flow card's unselected option border is `#E2B9A4` (see the contrast fix under "Accessibility").

##### Type

- Display: Fraunces (semibold, 600) for screen titles, the hero number, section titles and large codes.
- Text: DM Sans (400 to 700) for everything else.
- Both are published under the SIL Open Font License, so they can be bundled with the app; include the licence files. If the team would rather not bundle fonts, Apple's New York (serif) and SF Pro are the closest system pair.
- Sizes in the mockups, at the default text size: screen title 30, hero number 92 (84 for "Day 1"), hero subline 24, section title 20, body 15 to 17, labels and chips 13 to 15, tab labels 11. All text must scale with Dynamic Type (`Font.custom(_:size:relativeTo:)`).

##### Shape and spacing

- Screen side padding 16 to 24 pt. Top padding leaves the system status bar clear; the mockups draw no status bar.
- Corner radii: cards 24, small cards and fields 14 to 18, chips and option buttons fully rounded, primary buttons fully rounded (height 56 to 64).
- The hero is an organic blob: an `accent` shape over a slightly rotated `soft` shape. Approximate radii, as CSS percentages: front `58% 42% 52% 48% / 46% 54% 46% 54%`, back `46% 54% 41% 59% / 55% 43% 57% 45%` rotated −8°.
- Every touch target is at least 44 × 44 pt.
- Icons are simple line icons. They must come from the SF Symbols allow-list (no hearts, flowers or figures).

#### Screens

Each item names the artboard on the canvas, what the screen shows, how it behaves and the requirements it covers. `{word}` is the user's chosen word and `{Word}` is the same word capitalised; `{label}` is the user's label for a person.

##### Welcome (artboard "1 · Welcome") — Req 1.1, 1.6, 9.9

- Hero blob with the three calendar marks and the app name. The name is a placeholder, "[App name]".
- Heading "Track your cycle, your way." Body: "No account and no email. What you log stays on this phone unless you choose to share it."
- Primary button "Get started". Text link "How we look after your data" opens the privacy summary (not designed yet).

##### Your word (artboard "2 · Your word") — Req 1.8, 1.9, 7.2

- Step indicator "Step 1 of 3" with a three-part bar, and a back button.
- Heading "What word should we use?" Body: "We'll use it everywhere in the app and in anything you share. You can change it later."
- Single choice: Period, Bleed, Your own word. Choosing "Your own word" shows a text field. A typed word that the fixed labels already use, such as "cycle", is refused with a short explanation (Req 1.11). The mockup still lists Cycle.
- A live example under the choices: "How it reads: Next {word} in 16–18 days".
- "Continue", and the text link "Skip and use "bleed"".
- "Bleed" is preselected, which matches what Skip does, and the example shows it. The mockup preselects Period.

##### Your cycle (artboard "3 · Your cycle") — Req 1.4, 1.5, 1.10

- "Step 2 of 3". Heading "A bit about your cycle". Body "Both are optional. A rough answer is fine."
- Card 1, "When did your last {word} start?": a date button that opens a date picker, plus an "I'm not sure" toggle that dims the date.
- Card 2, "How long is your cycle, usually?": a − / + stepper (default 28 days) plus an "I'm not sure" toggle. Help text: "From the first day of one {word} to the day before the next." Build the stepper range as 10 to 90 days to match the glossary (the mockup uses 15 to 90).
- Panel: "Predictions start once you log a {word} in the app. Until then, Today shows how to begin."
- "Continue" and "Skip".

##### About you (artboard "4 · About you") — Req 1.2, 1.7

- "Step 3 of 3". Heading "Anything else?" Body "Both are optional, and you can change them any time in Settings."
- Free-text fields "Your name" (placeholder "What should we call you?") and "Pronouns" (placeholder "Type them however you like").
- Panel with a lock icon: "No account, no email. Nothing leaves this phone unless you add someone to your Circle."
- "Finish" and "Skip" both go to Today in its no-prediction state.

##### Today (artboards "Today (tap to log)" and "Today states") — Req 2.1, 2.3, 2.7, 4.2 to 4.5, 4.7, 7.6 to 7.8, 11.1, 11.3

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
| Just logged (Req 2.1, 2.3, 2.7) | "{Word} logged today", "Day 1", pill "Next {word} around 7–9 Dec". | Flow card "How heavy? Optional" with Spotting, Light, Medium, Heavy; one tap saves and shows "Saved"; tap again clears. The log button stays visible, because the user may want to log more (Req 11.1). The mockup hides it, and the button's label and action once today is logged are not designed yet. A toast above the tab bar: "{Word} logged for today" with an "Undo" button, shown for at least five seconds (`LogViewModel` keeps the undo for six). |
| Later than usual (Req 4.5, 7.6) | "Day", "43", "Later than usual", "Your recent cycles ran 26 to 41 days; today is day 43." No warning colour or icon. | An outline button "More reasons". |
| More reasons (Req 4.5, 7.5) | — | Bottom sheet: "Some reasons a cycle runs long", "Cycles change for lots of reasons. A few common ones:", then a list: stress or a big change in your life; travel, shift work or a new routine; being unwell; changes in sleep, eating or exercise; pregnancy; starting, stopping or changing hormones or medication; cycles naturally shifting over the years. Closing line: "Sometimes there's no clear reason. If something feels off, a health professional can help." Button "Close". No pregnancy test prompt. |
| Predictions paused (Req 4.7, 10.6) | Pause icon, "Predictions are paused", "You can still log anything. Turn predictions back on in Settings whenever you like." | "The "expected soon" reminder is off while paused. Other reminders carry on." Chips and log button stay. |
| One-time offer to pause (Req 7.7, 7.8) | "Day", "92", "since your last logged {word}". | Card "Pause predictions?" with "It's been a while since a {word} was logged. Pausing hides predicted dates and the "expected soon" reminder.", buttons "Pause predictions" and "Not now", and "We'll only ask this once. You can pause or resume any time in Settings." "Not now", dismissing or ignoring all count as declined. |

The later-than-usual state is dismissible per range (see the prediction algorithm). The mockup does not show the dismiss control yet.

##### Daily entry (artboard "Daily entry (full scroll)") — Req 3.1, 3.2, 3.5 to 3.8, 8.7, 11.2

- Back link "Today". Title is the date (for example "Wednesday 11 November"). Subtitle "Each answer saves as you tap. Tap again to clear it."
- One card per tracker that is switched on, filled with its `soft` colour and marked with a `strong` dot. A selected option fills with `strong` and white text. After a tap, the card shows "Saved" (announced to VoiceOver).
- Proposed options, for the team to confirm (open question 1). Mood is the only multi-select built-in tracker, so its `tracker_value.value` holds a set:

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
- Footer: "Sex drive and sexual activity are switched off. You can turn them on, or switch any tracker off, in Settings." and a "Manage trackers" link. The sex drive and sexual activity cards are not mocked yet.
- The same screen opens for any past day from the Calendar, titled with that date.

##### Calendar (artboard "Calendar") — Req 2.4, 2.5, 5.1 to 5.4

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

##### Circle (artboard "Circle") — Req 8.1, 8.2, 8.14, 8.15, 8.18

- Title "Circle". Intro: "Nothing is shared until you switch it on, one person and one category at a time."
- Approval card, shown when someone redeems an invite: "{label} accepted your invite", "They chose the name {display name}. Check their screen shows the same code before you approve.", the check code in large type, and buttons "Approve" and "Decline" (Req 8.18). The check code is four digits; the mockup shows three. "Decline" ends the invite at once.
- A card per person: a round avatar with their initial, the label, a status ("Active" or "Invited · waiting for them to accept"), and a chip for each category that is switched on, in that category's colour. Tapping a card opens person detail (not designed yet).
- Primary button "Add a person".
- Text button "Stop all sharing" with "Removes everyone at once. Nobody is told." It needs a confirmation (not designed yet).

##### Add a person (artboard "Add a person") — Req 8.2, 8.3, 8.5, 8.6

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

##### Preview (artboard "Preview") — Req 8.8

- Title "What {label} sees". Body: "This is exactly what appears in {label}'s app. Nothing else is sent."
- A framed copy of the Viewer card ("Shared with me" below), built by the same `project` function that builds the upload (Property 22).
- "Switch a category off and it disappears from {label}'s view the next time their app checks in."
- Buttons "Change what {label} sees" and "Looks right, create invite".
- The same preview must also be reachable after the invite is sent, from person detail (Req 8.8).

##### Invite (artboard "Invite") — Req 8.4, 8.17

- Title "Invite {label}". Body: "Send the link and the code by two different routes. If someone else sees the link, they still can't join without the code."
- Step 1, "Send the link": "By message, email or any app you like. It works once and expires in 7 days." Button "Share link" opens the iOS share sheet.
- Step 2, "Tell them this code another way": "Say it out loud, or send it in a different app from the link." The code is shown large, in two groups of four (the mockup shows "K7QM 2XRD", matching the 8-character code in the invite flow). VoiceOver reads it one character at a time.
- Panel: "Then you approve them. When {label} joins, you'll see the name they chose and a short check code. Nothing is shared until you approve."
- "Done" returns to Circle, where the person shows as invited.

##### Shared with me (artboard "Shared with me (viewer)") — Req 8.10 to 8.12, 8.16, 12.3, 12.4

- No tab bar. Title "Shared with me", a Settings button, and "What people choose to share with you. Nothing here can be changed from your phone."
- One card per person who shares, in the order the connections were made: avatar, the owner's name with their pronouns after it if they gave any (for example "Morgan · they/them"; not in the mockup), and "Updated just now" or "Last updated 2 hours ago" (the time of the Viewer's last sync).
- Each shared category is a panel in its category colour, written with the owner's word (the sample owner Alex uses "visitor": "Next visitor in 5–8 days").
- Offline: a banner inside the card, "You're offline. This is what {name} last shared." (Req 12.3)
- Checking: "Checking for changes…" in place of the time, with grey placeholder lines (Req 12.4).
- Nothing to show: "Nothing to show right now." The mockup gives this card the same "Updated" line as any other card, which is not required in the first version. This one card covers a category switched off, nothing logged, and the Viewer having been removed (Req 8.10, 8.16).
- Footer: "Want to track your own cycle?" and "Start tracking".

#### Accessibility

Contrast was calculated for every text and colour pair in sections 4.1 and 4.2:

- All text pairs pass 4.5:1. The lowest are Lagoon `muted` on `soft` (4.8:1) and Lagoon `onAccent` on `accent` (4.9:1).
- White on every tracker `strong` colour passes, lowest 4.9:1 (Mood).
- **Fix before build:** the borders of unselected option buttons and text fields are about 1.8:1 against white (`edge` and `#E2B9A4`). WCAG 2.2 asks for 3:1 for the visual boundary of a control. Darken those borders to at least 3:1, for example by using the tracker's `strong` colour at reduced strength, or give unselected options a fill that differs by 3:1.
- The mockups use real buttons, switches and labelled fields. In SwiftUI: option buttons get the selected trait, the share switches are toggles, the hero reads as one element, "Saved" and the undo toast are announced, and codes are read one character at a time.
- Colour is never the only signal: calendar marks differ by shape, and every category chip carries its name.
- A WCAG audit with assistive technology is still needed (see "Manual checks").

#### Motion

Not mocked yet. Proposed, within Req 11.4, 11.5 and 11.8:

- Logging: the hero content cross-fades to the "Day 1" state while the blob scales from 0.96 to 1, about 400 ms in total.
- Toast and bottom sheet slide in over about 250 ms.
- Option and switch taps change state at once, with haptic feedback.
- With Reduce Motion on, every change is instant.

#### Not designed yet

Each of these still needs a design before or during the build:

- Insights, in both states: averages, and "N more cycles needed" (Req 6).
- Settings: word, themes, trackers, reminders, app lock, pause predictions, export, privacy summary, delete everything (Req 3.2, 7.2, 9, 10).
- Lock screen shield and the task-switcher snapshot (Req 9.4, 9.5).
- Privacy summary screen (Req 9.9).
- Delete everything: the confirmation and the offline "sharing has not ended yet" message (Req 9.7, 9.8, 9.10).
- Person detail: switches, preview after the invite, and remove person (Req 8.8, 8.9, 8.16).
- "Stop all sharing" confirmation (Req 8.15).
- The Viewer's first run: open the link, enter the code, choose a display name, see the check code, and wait for approval (Req 8.4, 8.12, 8.17).
- Sex drive and sexual activity tracker cards (Req 3.5, 3.8), and adding a medication item.
- The log button on Today once today is logged: its label and what it does (Req 11.1).
- Dark appearance for all six themes (Req 11.6).
- The Kiroween costume theme, with and without blood imagery (Req 7.9).
- Error states from the "Error Handling" table.
- Layout at the largest Dynamic Type sizes.

### Sharing Service API

| Call | Who | Purpose |
|---|---|---|
| `POST /accounts`, `POST /sessions` | any | register public keys; challenge and signature login |
| `POST /invites` | owner | store hash of token and expiry |
| `POST /invites/{id}/redeem` | recipient | atomic bind with MAC |
| `POST /invites/{id}/reject`, `/approve` | owner | verify result; approve uploads wrapped key |
| `PUT /grants/{id}/snapshot` | grant owner only | upload sealed snapshot with `seq` |
| `GET /grants/{id}/snapshot` | grant viewer only | fetch, with ETag; a revoked or missing grant returns an empty result |
| `DELETE /grants/{id}` | owner | remove one person |
| `DELETE /grants` | owner | stop all sharing (generation bump) |
| `DELETE /account` | owner | idempotent staged delete |
| `PUT /devices/{id}/push-token` | any | silent push registration |

## Data Models

### On device (SQLCipher)

| Table | Columns |
|---|---|
| `day_entry` | `day` (PK), `bleed_flow` (null, spotting, light, medium, heavy; null means not a bleed day), `has_bleed` bool, `origin` (user, onboarding), `updated_at` |
| `tracker_def` | `id`, `builtin_kind`, `name`, `icon`, `enabled` |
| `tracker_value` | `(tracker_id, day)` PK, `value` (for sexual activity: a yes flag plus optional user-defined tags, Req 3.5) |
| `medication_item` / `medication_taken` | item name; `(item_id, day)` |
| `note` | `id`, `day`, `text`, `shareable` bool (default false) |
| `pause_span` | `from_day`, `to_day` (null while open) |
| `settings` | period word, name, pronouns, theme, reminder settings, typical length, `offer_state`, lock settings, `onboarding_completed_at`, `app_mode` |
| `circle_member` | `id`, `label` (local only), `grant_id`, `categories` bitset, `status` (invited, bound, active) |
| `invite_local` | `invite_id`, `token`, `code_hash`, `expires_at` |
| `viewer_connection` | `connection_id`, `grant_id`, `owner_display` (last known name and word, kept after the snapshot is cleared), `cache_blob` (encrypted), `last_synced_at`, `last_seq` |
| `outbox` | `grant_id`, `reason`, `enqueued_at` |
| `delete_intent` | single row, kept in a minimal file outside the main database |

Keychain items: `db_key`, identity key pairs, one grant key per grant (owner side) or per connection (viewer side), passcode hash, invite secrets.

### On the service (ciphertext and metadata only)

| Entity | Fields |
|---|---|
| `Account` | `accountId`, `agreementPub`, `signingPub`, `status` (ACTIVE, DELETING), `generation` |
| `Grant` | `grantId`, `ownerId`, `viewerId`, `wrappedKey`, `revoked`, `generation` |
| `Snapshot` | `grantId`, `seq`, `blob` (padded ciphertext), `updatedAt` |
| `Invite` | `inviteId`, `ownerId`, `tokenHash`, `state`, `failedBinds`, `boundViewerPub`, `bindMac`, `expiresAt` (TTL) |
| `Device` | `accountId`, `pushToken` |

Not present on the service, by design: labels, category settings, names, pronouns, period word, any log value.

### Export schema

`{ "version": 1, "days": [...], "trackers": [...], "trackerValues": [...], "medications": [...], "notes": [...], "pauses": [...], "settings": {...}, "circle": [{ "label", "categories" }] }`. The CSV export has one row per day with a column per tracker, with RFC 4180 quoting for commas, quotes and newlines in notes.


## Correctness Properties

Correctness properties are characteristics or behaviors that should hold true across all valid executions of a system. They are formal statements about what the system should do, and they bridge human-readable specifications and machine-verifiable correctness guarantees.

Reflection on redundancy: I merged "log a bleed adds a start" into the derivation property, merged "preview equals delivered" with the projection properties only where they test the same function, and folded 1.10 into 1.5 and 7.8 into 7.7. Criteria about layout, timing, WCAG and OS integration are not properties and appear in the Testing Strategy as examples or manual checks.

### Property 1: Cycle derivation matches the bleed-day set

For any set of bleed days, the derived cycle starts are exactly the bleed days whose previous day is not a bleed day. Each cycle length equals the difference between consecutive starts, and each bleed length equals the run of consecutive bleed days from its start.

**Validates: Requirements 2.2, 5.4**

### Property 2: Edits are confluent and atomic

For any initial day set and any sequence of add, edit and remove operations on past days, the `CycleState` after the sequence equals `derive` of the final day set. History and prediction come from that one value.

**Validates: Requirements 2.4, 2.6, 2.8**

### Property 3: Future bleed days are rejected

For any date after today, logging a bleed on that date fails and leaves the stored days unchanged.

**Validates: Requirements 2.5**

### Property 4: Log then undo restores state

For any starting day set, logging today as a bleed puts a bleed on today, and undoing that log returns the day set to exactly its starting value.

**Validates: Requirements 2.1, 2.7**

### Property 5: No prediction without a user-logged bleed, or while paused

For any onboarding seed values and any history with no bleed whose origin is the user, the prediction is `none(noUserBleedYet)`. For any history with an open pause span, the prediction is `none(paused)`.

**Validates: Requirements 1.5, 1.10, 4.7**

### Property 6: Predictions are well-formed ranges

For any history with at least one user-logged bleed and no open pause, the prediction is a range with `low <= high` and `low > S`, where `S` is the latest bleed start.

**Validates: Requirements 4.1, 4.2**

### Property 7: Early estimate label

For any history, the prediction is labelled early exactly when fewer than three valid full cycles exist, whether or not it is also labelled irregular.

**Validates: Requirements 4.3**

### Property 8: Irregular cycles widen the range

For any history whose last six valid cycle lengths differ by more than seven days, the prediction is labelled irregular, the range contains every one of those lengths added to `S`, and it is strictly wider than the base range for the same history.

**Validates: Requirements 4.4**

### Property 9: Paused spans do not affect cycle statistics

For any history and any set of pause spans, the prediction equals the prediction computed on the same history with every cycle that intersects a pause span removed.

**Validates: Requirements 4.8**

### Property 10: Later-than-usual state

For any history where today is after the predicted high end and no bleed starts after `S`, the state is `later` and carries the min to max of the recent valid lengths. The rendered main message never contains the word "pregnan".

**Validates: Requirements 4.5**

### Property 11: No error states for absent or irregular cycles

For any history, including none, sparse and suppressed ones, `derive` produces only informational states and never an error or warning state.

**Validates: Requirements 7.6**

### Property 12: Insight statistics match a reference model

For any list of cycles, statistics are present exactly when at least three valid full cycles exist. When present, the average, shortest, longest and average bleed length equal a straightforward reference calculation. When absent, `remainingCyclesNeeded = max(0, 3 - n)`.

**Validates: Requirements 6.1, 6.5**

### Property 13: Deferred

This was the tracker-position insight property. It is deferred with Req 6.2 and has no test in the first version. The number is kept so that the later properties keep theirs.

### Property 14: Stored data round-trips and tracker toggling keeps data

For any day entry, tracker value, medication name, name or pronoun string, writing then reading returns the same value. For any recorded data, switching a built-in tracker off and on again leaves its values unchanged, and while it is off it is absent from insights and from Viewer projections.

**Validates: Requirements 1.7, 3.3, 3.6, 3.7**

### Property 15: Chosen word is used everywhere

For any user-chosen word, rendering any copy item replaces every placeholder with that word and changes nothing else. When no word is chosen, the word is "bleed".

**Validates: Requirements 1.9, 7.2**

### Property 16: Default notification text is discreet

For any user word, including none, the default text for each reminder kind contains none of "period", "bleed" or "cycle", and does not contain the user's word.

**Validates: Requirements 10.3**

### Property 17: Reminder planning respects settings and pause

For any settings and state, the plan is empty when notifications are not enabled. Otherwise it contains only the enabled reminder kinds, it never contains an "expected soon" reminder while predictions are paused, and each "expected soon" reminder fires `k` days before the range start, with `k` clamped to 1 to 5.

**Validates: Requirements 10.1, 10.2, 10.5, 10.6**

### Property 18: The pause offer appears at most once

For any sequence of days and user responses, the pause offer is shown only when at least 90 days have passed with no bleed and the app is not paused, and it is shown at most once in total whether it is accepted, dismissed or ignored.

**Validates: Requirements 7.7, 7.8**

### Property 19: Calendar marks reflect the state

For any state, a day gets the logged-bleed mark if and only if it is a bleed day, the predicted mark if and only if it is in the predicted range and not a bleed day, and the other-entry mark if and only if it has any other entry.

**Validates: Requirements 5.1**

### Property 20: Projection leaks nothing outside enabled categories

For any state and grant, a default grant (all categories off) projects to the empty snapshot. Changing data in any disabled category does not change the projection. With notes enabled, the projected notes are exactly the notes marked shareable.

**Validates: Requirements 8.1, 8.5, 8.6, 8.7**

### Property 21: Withheld looks the same as empty

For any state and any category C, the projection with C off and data present in C equals the projection with C on and no data in C. The sealed blob length depends only on the size bucket.

**Validates: Requirements 8.10**

### Property 22: Preview equals what the Viewer receives

For any state and grant, opening the sealed snapshot produced for upload returns exactly the preview value.

**Validates: Requirements 8.8**

### Property 23: Sealing round-trips and fails closed

For any snapshot and grant key, `open(seal(s, k), k) == s`. Opening with any other key, a modified ciphertext or a different grant id fails. For any key pair, `unwrap(wrap(k, pub), priv) == k`.

**Validates: Requirements 9.2**

### Property 24: Invites are single-use, expiring and bounded

For any sequence of redeem, reject, decline, approve and clock events, at most one transition to `active` ever occurs and it follows an owner approval, none occurs after seven days, none occurs after three rejected binds or after the owner declines, and `active` and `dead` are absorbing.

**Validates: Requirements 8.4, 8.18**

### Property 25: Invite binding requires the code

For any token, code, viewer key and invite id, the invite MAC verifies if and only if the verifier uses the same token, code, key and invite id. For any different code, verification fails.

**Validates: Requirements 8.17**

### Property 26: Revocation removes access

For any sequence of add, set-categories, remove and stop-all operations on a ledger of any size, a viewer can read exactly the grants that were added and not since removed, not covered by a later stop-all, and whose owner is active. A revoked grant returns an empty result. Operations on the grant A to B do not change the grant B to A.

**Validates: Requirements 8.2, 8.9, 8.13, 8.15**

### Property 27: Removal produces no notice

For any ledger operation that removes access or switches a category off, the outbound events contain no alert notification to the affected Viewer. Only silent data-changed events can appear.

**Validates: Requirements 8.16**

### Property 28: Viewer cache follows the last sync

For any sequence of sync-success, sync-empty and offline events, the cached snapshot is visible exactly when the last online sync returned a snapshot, and `lastSyncedAt` equals the time of the last successful sync, where a sync-empty event counts as successful. Offline events never change either value. The connection and the owner's last known name stay listed after a sync-empty event.

**Validates: Requirements 8.9, 8.16, 12.3**

### Property 29: Only the grant owner can write

For any accounts and grant, snapshot writes are authorized if and only if the account is the grant's owner.

**Validates: Requirements 8.11**

### Property 30: Outbox converges to the latest state

For any sequence of local changes made while offline, flushing the outbox uploads one snapshot per grant, and it equals the projection of the final state.

**Validates: Requirements 12.2**

### Property 31: Locked app shows nothing

For any state, lock status and passcode setting, the presented view model while locked equals one fixed placeholder that contains no log data, prediction or Circle detail.

**Validates: Requirements 9.5**

### Property 32: Export round-trips

For any complete data set, including notes with commas, quotes, newlines and non-ASCII text, `decodeJSON(encodeJSON(x)) == x` and `decodeCSV(encodeCSV(x))` equals the day and tracker content of `x`.

**Validates: Requirements 9.6**

### Property 33: Delete hides data at once and always finishes

For any schedule of server failures, local failures, crashes and restarts, the saga is always in `Intact`, `LocalErased`, `AwaitingServer` or `Erased`. In `Intact` the data is unchanged and visible. In every later state no data is visible and the database key no longer exists. If failures are finite, the saga reaches `Erased`. With an account, `Erased` is never reached without the server confirmation, and the identity signing key exists until then.

**Validates: Requirements 9.7, 9.10**

## Error Handling

| Situation | Behaviour |
|---|---|
| Write to the database fails | The tap shows a short inline "Couldn't save, try again" message. No partial state is published, because the transaction rolled back. |
| Log to a future date | Rejected before any write. The control for future days is disabled (Req 2.5). |
| No network, with an account | Local features are unaffected. Sharing changes sit in the outbox and flush on reconnect (Req 12.2). |
| Viewer sync returns empty for a known connection | Delete cache and grant key. Keep the connection listed under its last known name. Show the same empty card as "nothing shared". No explanation. |
| Viewer offline | Show cached data marked with the last-synced time (Req 12.3). |
| Snapshot fails to open (tamper, wrong key) | Discard it. Keep showing the previous cache. Retry on the next sync. Do not tell the Viewer anything that distinguishes this from "nothing shared". |
| Snapshot `seq` older than last seen | Ignore it. This blocks replay by the service. |
| Invite expired, used or unknown | One generic "This invite can't be used" screen. |
| Wrong invite code | Generic failure for the recipient. The owner is asked to reject the bind. After three rejected binds the invite is dead and the owner is told to make a new one. |
| Invite redeemed on a device that reports the MAC invalid | Owner sees "Couldn't confirm this person" with a reject button. |
| Delete: local cleanup is interrupted | The database key is already destroyed, so no data is readable. Show "Finishing deletion" and retry the cleanup on every launch from the persisted intent. |
| Delete: server step fails or the device is offline | Show no data. Say that the phone is erased and sharing has not ended yet, and retry with backoff until it does (Req 9.10). |
| Database file present but its key is missing (restored from a backup) | The file is unreadable by design. Delete it and start as a fresh install. The privacy summary already says data cannot be recovered (Req 9.9). |
| Keychain items present but no database (app reinstalled) | Detect the first launch after install and delete the leftover keys before anything else runs. |
| Passcode attempts fail repeatedly | Escalating delay. Biometric fallback remains. There is no recovery path, and the privacy summary says so. |
| Biometrics change or are unavailable | Fall back to the passcode. |
| Time zone or clock change | Days are civil dates. A device date earlier than the latest logged bleed makes new bleeds on dates after it still valid, and `derive` takes the date as input, so it stays deterministic. |
| Import or export file errors | Export writes to a temporary file and shows a system share sheet. Failure shows a plain error and leaves the data untouched. |
| Push token registration fails | The app falls back to polling. Nothing is shown to the user. |

## Testing Strategy

Property-based testing applies to `CycleCore` and `ShareCrypto`, which are pure and data-heavy. It does not apply to the UI, the Keychain, OS notifications, the real service or network, so those use example, snapshot and integration tests.

### Property-based tests

- Library: SwiftCheck, hosted in the XCTest target of the `CycleCore` package. We will not write a property-testing framework ourselves.
- Each correctness property above, except the deferred Property 13, is implemented by exactly one property test.
- Each test runs at least 100 iterations (`maxSuccessfulTests: 100`, and 500 for Properties 1, 2, 9 and 26).
- Each test carries a comment tag in this form: `// Feature: we-want-to-build-an, Property N: <property text>`.
- Generators: day sets with gaps, long runs, ten-year spans and empty sets; pause spans that overlap, touch and miss cycles; arbitrary Unicode strings for words, names, labels and notes, including words like "the" and "cycle"; ledger operation sequences; event sequences with failures for the invite, viewer cache and delete state machines.
- Reference models: Properties 12, 24, 26, 28 and 33 compare the implementation to an obviously correct, simple model.
- The state machines in Properties 24, 26, 28 and 33 run as pure reducers, so the tests need no network. The service implements the same transitions with conditional writes. Integration tests replay the same transition tables against it, so the client reducers and the service are checked against one source.

### Unit and example tests

- The word screen offers period, bleed and a typed word, preselects "bleed", and refuses "cycle" in any letter case (Req 1.8, 1.11).
- Onboarding is four screens at most, offers skip on every question, asks no excluded questions, and starts with no prediction (Req 1.1 to 1.4, 1.6, 1.8).
- Copy lint over the whole catalogue: no banned gendered terms, no streak or guilt wording, no diagnosis, no "fertile" or "ovulation", and "pregnan" appears only in the "More reasons" list (Req 1.2, 1.3, 4.6, 6.3, 6.4, 7.1, 7.5, 11.9).
- Defaults: sexual activity and sex drive are off; default theme is not pink; at least four themes; no heart, flower or figure symbols in the allow-list (Req 3.8, 7.3, 7.4).
- Calendar mark shapes are pairwise distinct (Req 5.2).
- Theme tokens: in all six neutral themes every text and background pair is at least 4.5:1, white on every tracker `strong` colour is at least 4.5:1, and the borders of fields and unselected options are at least 3:1 (Req 11.7).
- Viewer cards: with a network path, a card shows the checking state until the first sync completes (Req 12.4).
- The privacy summary is at most 200 words and contains the lost-phone statement. The delete dialog contains "cannot be undone" (Req 9.8, 9.9).
- Animation constant is at most 0.6 s, and Reduce Motion disables it (Req 11.4, 11.5).
- Navigation has exactly four destinations, and the Circle list is two taps from Today (Req 8.14, 11.3).
- Ten years of data derives in under 50 ms on a mid-range device. Logging a tap updates the visible state in under 100 ms (Req 11.8).
- Service authorization: a Viewer `PUT snapshot` returns 403 (Req 8.11).

### Integration tests

- Two simulator instances against a local service: invite, redeem, approve, share a category, remove the person, and confirm the Viewer cache is cleared on the next sync within one minute with the app in the foreground (Req 8.4, 8.9).
- Revocation of an offline Viewer: data stays visible with the last-synced time, then clears on reconnect (Req 12.3).
- Silent-push-only revocation with the app in the background is verified as best effort and is not a pass criterion.
- Delete in airplane mode makes the data unreadable at once and ends sharing after reconnecting. Delete with a forced server failure shows no data and retries. Delete with a forced local cleanup failure retries on relaunch. Kill the app at each step (Req 9.7, 9.10).
- Network allow-list: the app contacts only the Sharing Service host, and no analytics or advertising SDK is linked (Req 9.3).
- Fresh install in viewer-only mode shows no tracking screens and creates no `LogStore` (Req 8.12).
- Airplane mode: logging, calendar, insights and predictions all work (Req 12.1).

### Manual checks

- WCAG 2.2 AA: contrast, touch target size and VoiceOver labelling need an audit with assistive technology and an accessibility specialist. Automated Xcode accessibility audits catch only part of this (Req 11.7).
- Timing of a full daily entry under 15 seconds, measured with real users on the entry flow only (Req 11.2).
- Home screen fits without scrolling at the default text size and at larger sizes (Req 11.1).

### Open questions for review

1. Tracker options. Confirm the option lists under "Daily entry".
2. App name. Still a placeholder. The team will choose it later, before submission.
3. The flow card in the daily entry has four levels and "tap again to clear". How does the user add a past bleed day with no flow level, and does clearing the level also remove the bleed day (Req 2.3, 2.4)? Parked on 13 November 2026.

### Settled on 13 November 2026

Ian answered the earlier open questions. Each answer is folded into the sections above, and anything left for later is listed under "Out of scope for the first version" in `requirements.md`.

| Question | Answer |
|---|---|
| 40-bit invite code with PBKDF2, or a PAKE? | Good enough for the first version. A PAKE is listed for later. |
| 90-day Viewer window, and custom trackers never shared? | The 90-day window stays. A custom tracker can be shared, per person and off by default (Req 8.19). Custom trackers and their sharing were then deferred to a later version. |
| 28-day fallback and the 10 to 90 day filter? | Good enough for the first version. Cycles longer than 90 days are listed for later. |
| Per-person pause for sharing? | Not in the first version. Removed from Req 8.10 and from the design, and listed for later. |
| Keep the onboarding seed bleed day? | Keep it. |
| "Cycle" as a word choice? | Dropped from the choices, and a typed word that the fixed labels already use is refused (Req 1.8, 1.11). |
| Word screen default? | "Bleed" is preselected. |
| Where pronouns appear? | After the owner's name on the Viewer card. |
| Check code length and format? | Left to the design: four digits. |
| What "Decline" does? | The invite dies at once. |
| Log button after logging today? | It stays visible (Req 11.1). |

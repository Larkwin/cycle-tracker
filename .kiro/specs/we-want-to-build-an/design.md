# Design Document

## Overview

This document designs a native iPhone cycle tracker with on-device data, an optional anonymous account used only for sharing, and end-to-end encrypted sharing with a Circle of chosen people. It covers every requirement in `requirements.md`.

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
| Every Viewer snapshot has all seven category slots, padded to a fixed size bucket | Withheld, paused and empty look identical to a Viewer (Req 8.10). |
| Invites need a link and an out-of-band code | A forwarded or intercepted link is useless alone (Req 8.17). |
| Delete erases the phone first, then ends sharing with an idempotent retry | A phone and a server cannot commit together. Erasing locally first means delete works offline, and the user never sees their data again after confirming (Req 9.7, 9.10). |
| The Kiroween costume is one theme among the others, selected by default in the hackathon build | The Costume Contest entry needs the look to be visible, and the neutral themes stay one tap away (Req 7.9). |

Assumptions I made where the requirements were silent. Each is flagged again where it applies:

1. The fallback cycle length when no length is known is 28 days, labelled as an early estimate (Req 4.1).
2. Cycle lengths outside 10 to 90 days are kept in history but excluded from prediction and insight statistics. This is data hygiene, not a judgement of "normal" (Req 6.3).
3. Viewers see a rolling 90-day window of shared entries plus the current prediction.
4. Custom trackers belong to no share category and are never shared.
5. "Paused sharing" (Req 8.10) is a per-person pause that behaves as all categories off.
6. The "last bleed start date" given in onboarding is stored as a seed bleed day flagged `origin = onboarding`, and it never triggers a prediction by itself (Req 1.10).

### First-version build order

The design covers every requirement. For the hackathon build, these parts come last and can slip past the deadline without breaking anything else:

- Custom trackers (Req 3.4).
- The tracker-position insight (Req 6.2, Property 13).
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

What the operator can see: account public keys, the sharing graph (which accounts hold a grant from which), timestamps, bucketed blob sizes, and push tokens. It cannot see: any log data, names, pronouns, the chosen word, category settings, or the labels the owner gives people. Labels and category settings stay on the owner's device only. The sharing graph is an accepted leak and is stated in the privacy summary. Upload times are visible too, and they can hint at when the owner logs. Batching uploads onto a fixed schedule would reduce that and is left for a later version.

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
  O->>O: verify mac with own k; show name + key fingerprint
  O->>S: approve: HPKE-wrapped grant key, first empty snapshot
  S->>S: atomic: BOUND -> ACTIVE
```

How this meets the requirements:

- Single use: `PENDING -> BOUND -> ACTIVE` is enforced by conditional writes. Only one redeem can win the move out of `PENDING`.
- Expiry: invites older than 7 days cannot be redeemed or approved. Expired, used and unknown invites all return the same generic error, so the service is not an oracle.
- Recipient binding: redeeming needs the link and the code. The owner's device checks the MAC, which only someone holding the code can produce. A wrong MAC makes the owner reject the bind, which returns the invite to `PENDING`. After three rejected binds the invite is dead.
- Server man-in-the-middle: the service cannot substitute its own public key, because it cannot produce a valid MAC without the code. The owner also sees the Viewer's chosen display name and a short key fingerprint before approving.
- Display name: the recipient's chosen display name is sealed with ChaChaPoly under a second key derived from the same code and token, and sent with the redeem as `sealedName`. The owner's device opens it. The service never sees the name.
- Residual risk: an operator who recorded a redeem could try to brute-force a 40-bit code offline. PBKDF2 at 600,000 iterations makes each guess slow. This is the weakest point in the design and is listed in the open questions. A PAKE such as SPAKE2+ would remove it.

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
- A read that fails `canRead` returns an empty result with no blob. The Viewer app shows this exactly as it shows a snapshot whose seven slots are empty, so inside the app revoked, withheld, paused and empty look the same. Someone inspecting their own phone's network traffic could tell a revoked grant from an empty snapshot. That limit is accepted.

The Viewer app must also delete its local copy. The one-minute target "while online" is met by three triggers:

1. Foreground: poll every 15 seconds. When the device has a network path, the app never renders cached data before a sync completes. It shows a neutral waiting state and retries. Cached data is shown without a sync only when there is no network path (Req 12.3).
2. Background: a silent push with no alert text, plus a background refresh task. iOS may throttle these, so they are best effort.
3. Offline: nothing can be learned, so the last snapshot stays visible with its last-synced time (Req 12.3). The next successful sync wipes it if access was revoked.

When a sync returns the empty result, the app deletes the cached snapshot and the grant key. The connection stays in "Shared with me" under the owner's last known name and word, which the app keeps separately from the snapshot, and it shows the same empty card used for "nothing shared" (Req 8.16). The Viewer receives no explanation, and can remove the connection themselves. The owner's removal or toggle sends no notification of any kind (Req 8.16): the only push in this flow is a silent data-changed push with no content.

"Last updated" on a Viewer screen is the time of the Viewer's last successful sync, not the owner's last edit. That value is identical whether data is withheld, paused or just not logged.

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
func insights(from cycles: [Cycle], trackers: [TrackerID: [LocalDay: TrackerValue]]) -> InsightStats?
// Shows average, shortest, longest cycle and average bleed length when valid full cycles >= 3.
// remainingCyclesNeeded = max(0, 3 - validFullCycles)   (Req 6.5)
// Tracker position: for trackers with entries in >= 3 full cycles, the most common cycle-day window (3 days wide).
```

Insight text comes from templates that describe the user's own data ("Your entries for X most often fall on cycle days 2 to 4") and never compare to a norm or name a condition (Req 6.3, 6.4).

```swift
struct Lexicon { var periodWord: String? }        // nil -> "bleed"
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
struct ShareGrantSettings: Equatable { var categories: Set<ShareCategory>; var paused: Bool }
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

Data from a tracker that is switched off is not projected. Custom trackers are never projected.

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
// ops: add, setCategories, pause, remove, stopAll, deleteAccount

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
- `ExportCodec`: `encodeJSON`, `decodeJSON`, `encodeCSV`, `decodeCSV`, both versioned, covering days, trackers, custom definitions, medications, notes, pauses, settings and Circle labels (Req 9.6).
- `SyncClient` and `Outbox`: a persisted queue of "re-seal and upload snapshot for grant X" jobs, coalesced per grant. It flushes when `NWPathMonitor` reports a connection and on a background task, with no user action (Req 12.2).

### UI

- Four tabs: Today, Calendar, Insights, Circle. Settings opens from Today (Req 11.3). The home screen shows cycle day, next range and the log button without scrolling at default Dynamic Type (Req 11.1).
- Onboarding is four screens: welcome with a privacy summary link, word choice, cycle questions with "I'm not sure", and optional name and pronouns. Every question can be skipped (Req 1.1 to 1.9).
- Calendar marks use shape as well as colour: filled circle for logged bleed, dashed ring for predicted, small square for other entries (Req 5.2).
- At least four themes, none pink by default, with a SF Symbols allow-list that excludes heart, flower and figure symbols (Req 7.3, 7.4).
- A theme is one value: colours, type, corner and mark shapes, motion and optional sound. The Kiroween costume is one such theme and is selected by default in the hackathon build (Req 7.9). It changes the look inside the app only. It follows the same symbol allow-list, contrast, touch-target and Reduce Motion rules as the other themes, and it does not change the app icon, the app name or the default reminder text.
- Light and dark follow the system. Animations are at most 0.6 s and become instant when Reduce Motion is on. Every tap gives haptic and visual feedback inside 100 ms because writes run off the main thread and the UI updates optimistically (Req 11.4 to 11.8).
- The Circle list shows each person, their label and their enabled categories, and is two taps from Today (Req 8.14).
- Wording is friendly and plain. There are no streaks and no guilt copy (Req 11.9). A lint test scans the copy catalogue for banned terms.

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
| `tracker_def` | `id`, `name`, `icon`, `type` (builtin, yesNo, scale5, list), `options`, `enabled`, `builtin_kind` |
| `tracker_value` | `(tracker_id, day)` PK, `value` (for sexual activity: a yes flag plus optional user-defined tags, Req 3.5) |
| `medication_item` / `medication_taken` | item name; `(item_id, day)` |
| `note` | `id`, `day`, `text`, `shareable` bool (default false) |
| `pause_span` | `from_day`, `to_day` (null while open) |
| `settings` | period word, name, pronouns, theme, reminder settings, typical length, `offer_state`, lock settings, `onboarding_completed_at`, `app_mode` |
| `circle_member` | `id`, `label` (local only), `grant_id`, `categories` bitset, `paused`, `status` (invited, bound, active) |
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

### Property 13: Tracker position insight matches brute force

For any tracker entries over at least three full cycles, the reported most-common three-day window equals the window found by exhaustive counting.

**Validates: Requirements 6.2**

### Property 14: Stored data round-trips and tracker toggling keeps data

For any day entry, tracker value, custom tracker definition, medication name, name or pronoun string, writing then reading returns the same value. For any recorded data, switching a built-in tracker off and on again leaves its values unchanged, and while it is off it is absent from insights and from Viewer projections.

**Validates: Requirements 1.7, 3.3, 3.4, 3.6, 3.7**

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

For any state and any category C, the projection with C off and data present in C equals the projection with C on and no data in C, and a paused grant equals an all-off grant. The sealed blob length depends only on the size bucket.

**Validates: Requirements 8.10**

### Property 22: Preview equals what the Viewer receives

For any state and grant, opening the sealed snapshot produced for upload returns exactly the preview value.

**Validates: Requirements 8.8**

### Property 23: Sealing round-trips and fails closed

For any snapshot and grant key, `open(seal(s, k), k) == s`. Opening with any other key, a modified ciphertext or a different grant id fails. For any key pair, `unwrap(wrap(k, pub), priv) == k`.

**Validates: Requirements 9.2**

### Property 24: Invites are single-use, expiring and bounded

For any sequence of redeem, reject, approve and clock events, at most one transition to `active` ever occurs, none occurs after seven days, none occurs after three rejected binds, and `active` and `dead` are absorbing.

**Validates: Requirements 8.4**

### Property 25: Invite binding requires the code

For any token, code, viewer key and invite id, the invite MAC verifies if and only if the verifier uses the same token, code, key and invite id. For any different code, verification fails.

**Validates: Requirements 8.17**

### Property 26: Revocation removes access

For any sequence of add, set-categories, pause, remove and stop-all operations on a ledger of any size, a viewer can read exactly the grants that were added and not since removed, not covered by a later stop-all, and whose owner is active. A revoked grant returns an empty result. Operations on the grant A to B do not change the grant B to A.

**Validates: Requirements 8.2, 8.9, 8.13, 8.15**

### Property 27: Removal produces no notice

For any ledger operation that removes access or switches a category off, the outbound events contain no alert notification to the affected Viewer. Only silent data-changed events can appear.

**Validates: Requirements 8.16**

### Property 28: Viewer cache follows the last sync

For any sequence of sync-success, sync-empty and offline events, the cached snapshot is visible exactly when the last online sync returned a snapshot, and `lastSyncedAt` equals the time of the last successful sync. Offline events never change either value. The connection and the owner's last known name stay listed after a sync-empty event.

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
- Each correctness property above is implemented by exactly one property test.
- Each test runs at least 100 iterations (`maxSuccessfulTests: 100`, and 500 for Properties 1, 2, 9 and 26).
- Each test carries a comment tag in this form: `// Feature: we-want-to-build-an, Property N: <property text>`.
- Generators: day sets with gaps, long runs, ten-year spans and empty sets; pause spans that overlap, touch and miss cycles; arbitrary Unicode strings for words, names, labels and notes, including words like "the" and "cycle"; ledger operation sequences; event sequences with failures for the invite, viewer cache and delete state machines.
- Reference models: Properties 12, 13, 24, 26, 28 and 33 compare the implementation to an obviously correct, simple model.
- The state machines in Properties 24, 26, 28 and 33 run as pure reducers, so the tests need no network. The service implements the same transitions with conditional writes. Integration tests replay the same transition tables against it, so the client reducers and the service are checked against one source.

### Unit and example tests

- Onboarding is four screens at most, offers skip on every question, asks no excluded questions, and starts with no prediction (Req 1.1 to 1.4, 1.6, 1.8).
- Copy lint over the whole catalogue: no banned gendered terms, no streak or guilt wording, no diagnosis, no "fertile" or "ovulation", and "pregnan" appears only in the "More reasons" list (Req 1.2, 1.3, 4.6, 6.3, 6.4, 7.1, 7.5, 11.9).
- Defaults: sexual activity and sex drive are off; default theme is not pink; at least four themes; no heart, flower or figure symbols in the allow-list (Req 3.8, 7.3, 7.4).
- Calendar mark shapes are pairwise distinct (Req 5.2).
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

1. Is a 40-bit invite code stretched with PBKDF2 acceptable, or should the design adopt a PAKE (SPAKE2+) to remove the offline-guess risk?
2. Is the 90-day Viewer window and the "custom trackers never shared" rule right, or should the user choose?
3. Is the 28-day fallback length acceptable? The 10 to 90 day statistics filter is now in the requirements glossary, but a user whose cycles run longer than 90 days would never see insights. Should the upper limit be raised or removed?
4. Should "paused sharing" exist as its own per-person control, or should it be removed from Req 8.10?
5. The onboarding "last bleed start date" becomes a seed bleed day. Should it instead be discarded?

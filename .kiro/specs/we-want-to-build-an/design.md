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
| The Kiroween costume is an opt-in family of themes, each variant with its own look and start-up animation. It is never selected by default, in the hackathon build too | The Costume Contest entry needs the look to be there, and Dusk stays the default so a start-up animation is never the first thing someone sees (Req 7.9, 11.10). |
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

Three things were settled before task planning:

- SwiftCheck 0.12.0 builds and runs on the current Xcode and Swift version.
- GRDB 7.12.0 with SQLCipher 4.20.0 works through Swift Package Manager, so the fallback of plain GRDB with iOS file protection is not needed. `docs/spike-grdb-sqlcipher.md` has the details.
- The Sharing Service is TypeScript. The state-machine transition tables are shared with it as JSON fixtures in `fixtures/transitions/`.

### Research summary

- CryptoKit (iOS 17) ships HPKE (RFC 9180) with X25519, plus ChaChaPoly, AES-GCM, HKDF and HMAC. That covers all the sharing cryptography with no third-party crypto. It does not ship a password-hashing function, so code stretching uses PBKDF2 from CommonCrypto.
- Push is cut from the first version. Silent push (`content-available`) is throttled by iOS anyway, so a one-minute revocation guarantee could not rely on it. Revocation relies on server-side enforcement, foreground polling and sync-before-render, with a background refresh task as best effort.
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
    API["HTTP API + Lambda\nsigned-request check"]
    DB[("DynamoDB table\nciphertext + metadata only")]
  end
  UI --> VM --> Core
  VM --> Store
  VM --> Sync
  Sync --> Crypto --> Keys
  Store --> Keys
  VM --> Notif
  Sync <-->|"TLS, signed requests, ciphertext"| API --> DB
```

Layers:

- CycleCore. No UIKit, no I/O, no clock access (the date is a parameter). Every rule in the requirements that can be a function is one.
- LogStore. Persists raw data in one SQLCipher database. Exposes an async write API and one observation that publishes an immutable `RawLog`; `LogViewModel` derives the `CycleState` from it.
- ShareCrypto. Key generation, HPKE wrapping, snapshot sealing, invite key confirmation.
- SyncClient. REST client with a persisted outbox. Used only when an account exists.
- Sharing Service. A small stateless API plus one DynamoDB table with conditional writes and TTL. It is TypeScript on Lambda (Node.js 24, arm64) behind an API Gateway HTTP API, with the infrastructure in CDK, in `us-east-1`. It is deployed as two stacks, `SharingDev` and `SharingProd`, each with its own table and API. Dependencies are pinned to exact versions in `package.json` with a lockfile, and `.nvmrc` names Node 24. The service stores only ciphertext and the metadata listed in "Data Models".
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

Key hierarchy, all held in the Keychain with `WhenUnlockedThisDeviceOnly` accessibility (`docs/security-model.md` lists every item):

- Identity: an X25519 agreement key pair and an Ed25519 signing key pair. The public keys are the account. Every request is signed with the Ed25519 key. There are no sessions and no challenge login. The account id is `base64url(SHA-256(signingPub))`, so the service checks a signature without looking anything up (see "Request signing").
- Grant key: 256 random bits per (owner, viewer) grant. It is wrapped to the viewer's X25519 public key with HPKE and uploaded as an opaque blob.
- Snapshot: the owner's `ViewerSnapshot` sealed with ChaChaPoly under the grant key. The associated data is `grantId || schemaVersion`. The plaintext is padded to the next 4 KiB bucket. A monotonic `seq` stops the service replaying older snapshots.

What the operator can see: account public keys, the sharing graph (which accounts hold a grant from which), timestamps and bucketed blob sizes. It also holds invite and grant metadata: `redeemHash`, the `redeemKey` sent with a redeem, the bound recipient's public key, `bindMac`, the sealed display name, wrapped grant keys and `grantKeyMac`. None of it helps guess an invite code without the invite token, which never reaches the service. It cannot see: any log data, names, pronouns, the chosen word, category settings, or the labels the owner gives people. Labels and category settings stay on the owner's device only. The sharing graph is an accepted leak and is stated in the privacy summary. Upload times are visible too, and they can hint at when the owner logs. Batching uploads onto a fixed schedule would reduce that and is left for a later version (see "Out of scope for the first version" in `requirements.md`).

Known limit: cryptography cannot unshare what a Viewer has already read or copied. Revocation stops all future access and removes the Viewer app's copy. The privacy summary says this.

### Invite flow (Req 8.4, 8.17)

```mermaid
sequenceDiagram
  participant O as Owner app
  participant S as Service
  participant V as Recipient app
  O->>S: POST /accounts (once per SyncClient, when a call first needs an account)
  O->>O: make invite id, token (128 bit) and code (8 chars, 40 bit)
  O->>O: redeemKey = HKDF(token), redeemHash = SHA-256(redeemKey)
  O->>S: POST /invites with inviteId and redeemHash
  S->>S: store as pending, expiresAt = service clock + 7 days
  O-->>V: link (carries invite id and token) via one channel
  O-->>V: code via a different channel (spoken, other app)
  V->>V: install app, create account keys
  V->>S: POST /accounts
  V->>V: open link, enter code, choose display name
  V->>V: k = HKDF(PBKDF2(code, token)), bindMac = HMAC(k, viewerPub || inviteId)
  V->>S: redeem with redeemKey, viewerPub, bindMac, sealedName
  S->>S: atomic pending to bound if SHA-256(redeemKey) = redeemHash (one winner)
  O->>S: poll GET /invites/{id}
  S-->>O: bound, with viewerPub, bindMac, sealedName
  O->>O: verify bindMac with own k, show name and check code
  O->>S: approve with bindMac, grantId, wrapped grant key, grantKeyMac, first empty copy
  S->>S: atomic bound to active, grant and first copy stored
  V->>S: poll GET /invites/{id}
  S-->>V: active, with grantId, wrapped key, grantKeyMac
  V->>V: check grantKeyMac, then unwrap and store the grant key
  V->>V: delete invite secrets
```

How this meets the requirements:

- Single use: `pending -> bound -> active` is enforced by conditional writes. Only one redeem can win the move out of `pending`.
- Expiry: invites older than 7 days cannot be redeemed or approved. The service sets `expiresAt` from its own clock when the invite is created and checks it inside each write's condition. Expired, used and unknown invites all return the same generic error, so the service is not an oracle.
- Recipient binding: redeeming needs the link and the code. The link's token gives `redeemKey`, which the service checks against `redeemHash`. Only someone holding the code and the token can produce a valid `bindMac`. The owner's device checks it. A wrong MAC makes the owner reject the bind, which returns the invite to `pending`. Reject and approve both carry the `bindMac` of the bind the owner checked, and the service acts on either only when it matches the invite's `bindMac`. A reject retried after a lost response therefore cannot reject a newer bind the owner never checked, and a grant only ever goes to the bind the owner checked. A rejected bind removes all of the recipient's data from the invite: `recipientId`, `recipientPub`, `bindMac`, `sealedName` and `GSI2PK`. After three rejected binds the invite is dead.
  - A rejected bind does not end the recipient's flow, because the invite allows three tries. After its redeem was accepted, the recipient's waiting screen gets the generic invite error from its next poll. The screen then shows "Couldn't connect yet. Check the code with the person who invited you, then enter it again." with a way to enter the code again.
  - The message does not say the code was wrong. A decline or an expiry gives the same error, and the phone cannot tell them apart.
  - The phone keeps the invite token and drops the code that was entered. A redeem with a new code works while the invite is `pending`.
  - If a redeem itself gets the generic invite error, the phone shows "This invite can't be used" and deletes the invite secrets.
  - Both of the recipient's waiting screens, while waiting for approval and on "Couldn't connect yet", have a "Remove this invite" button. It deletes the invite's Keychain item and `invite_local` row on the phone, and returns the recipient to where they started. On a phone with nothing else on it, such as a new install made only to accept this invite, that is the start screen a new install shows, and nothing else on the phone changes. It does not contact the service, because only the owner can end an invite there, and the invite expires on its own.
  - Because removal does not contact the service, a `bound` invite stays bound until the owner approves, rejects or declines it, or it expires. If the owner then approves it, the owner's Circle shows the person as connected although the recipient will never collect the grant key. This is the same edge case accepted for a recipient who does not open the app within 30 days of approval (see "Error Handling"), and the owner can remove the person and invite them again.
  - The wording of these screens and of "Remove this invite" goes in `CopyCatalogue`, with the other Viewer strings.
- Redeem without the invite token: the token is the salt that stretches the code, so a service that saw it could test guessed codes against `bindMac`. Both phones therefore derive `redeemKey` from the token with HKDF. `POST /invites` sends only `redeemHash = SHA-256(redeemKey)`, and the redeem sends `redeemKey`. The token itself never reaches the service, and the link carries it after `#`, which is never sent to a server.
- Server man-in-the-middle: the service cannot substitute its own public key at redeem, because it cannot produce a valid `bindMac` without the code and the token. It cannot substitute its own grant key at approve either, because it cannot produce a valid `grantKeyMac` (next bullet). The owner also sees the Viewer's chosen display name and the check code before approving.
- The Viewer checks the grant key came from the owner. Without this check, anyone could wrap a key to the Viewer's public key. Someone in control of the service could then hand the Viewer a grant key of their own and serve invented snapshots under the owner's name. They still could not read the owner's real data.
  - The check reuses the secret both phones already share from the code and the token. `deriveInviteKeys` derives a third key, `grantKeyMacKey`.
  - At approve, the owner's phone sends `grantKeyMac = HMAC-SHA256(grantKeyMacKey, inviteId || grantId || wrappedKey)` with the wrapped key. The service stores it on the grant and returns it to the recipient from `GET /invites/{id}`.
  - The recipient's phone checks it in constant time before it unwraps or stores the grant key. A failed check is handled like any failed invite. When an invite becomes active, the recipient's phone deletes its invite secrets only after the check.
  - Snapshots need no signatures. ChaChaPoly refuses anything not sealed with the grant key, and the service never has that key.
  - This holds only while a grant's key never changes after approval, which is true in this design. Replacing grant keys later would need owner signatures.
  - Build this check together with redeem without the invite token, and never ship the check without it. If the service had the token, it could guess the code offline and rebuild `grantKeyMacKey`.
- Approval: on the Circle screen the owner sees an approval card with the chosen name and the check code. The code is four digits taken from a hash of the Viewer's public key and the invite id. The recipient's app shows the same code, so the two people can compare. Nothing is shared before approval, because the grant key and the first snapshot are uploaded only on approve (Req 8.18). "Decline" on that card is `ownerRevokeInvite`, sent as `DELETE /invites/{id}`: the invite dies at once, and the owner can add the person again with a new invite. Declining a `bound` invite also removes all of the recipient's data from the invite: `recipientId`, `recipientPub`, `bindMac`, `sealedName` and `GSI2PK`.
- Display name: the recipient's chosen display name is sealed with ChaChaPoly under a second key derived from the same code and token, and sent with the redeem as `sealedName`. The owner's device opens it. The service never sees the name. The name is at most 40 characters, and never more than the 1,020 bytes of UTF-8 a sealed name can hold (four 256-byte buckets less the 4-byte length; the service refuses more). The field stops taking input at either limit, and spaces at either end are trimmed before it is sent.
- Residual risk: the service never learns the token, and the token is the PBKDF2 salt that stretches the code. An operator who recorded a redeem therefore has nothing to test guessed codes against. An offline guess now needs both the link and the service's stored data. Someone holding only the link can guess online, but the owner rejects each wrong bind and the invite dies after three. PBKDF2 at 600,000 iterations still makes each guess slow. The team first accepted this risk for the first version on 13 November 2026, and accepted it again in this form on 19 November 2026. A PAKE such as SPAKE2+ would remove it and stays listed for later (see "Out of scope for the first version" in `requirements.md`).

### Revocation and offline Viewers (Req 8.9, 8.10, 8.15, 8.16, 12.3)

Server enforcement is immediate. Access is checked on every read:

```text
canRead(viewer, grant) =
  grant exists AND grant.viewer == viewer
  AND NOT grant.revoked
  AND grant.generation == ownerAccount.generation
  AND ownerAccount.status == ACTIVE
```

- Remove one person: set `grant.revoked`, then delete the blob (see "The writes that carry the rules").
- Stop all sharing: increment `ownerAccount.generation` in one conditional write. Every grant dies at once in O(1), whatever the Circle size.
- Switch a category off: the owner re-seals the snapshot with that slot emptied and uploads it with a higher `seq`.
- A read that fails `canRead` returns an empty result with no blob: `204` with no body and no ETag, the same answer as a grant with nothing uploaded. The Viewer app shows this exactly as it shows a snapshot whose slots are all empty, so inside the app revoked, withheld and empty look the same. Someone inspecting their own phone's network traffic could tell a revoked grant from an empty snapshot. That limit is accepted.

The Viewer app must also delete its local copy. The one-minute target "while online" is met by three triggers:

1. Foreground: poll every 15 seconds while "Shared with me" is open, in either mode. When the device has a network path, the app never renders cached data before a sync completes. It shows a neutral waiting state, "Checking for changes…", on each card and retries (Req 12.4). Cached data is shown without a sync only when there is no network path (Req 12.3). When the network path comes back, a fetch still in flight from before is cancelled and a fresh check starts at once, instead of waiting out the 30-second request timeout and then the next poll.
2. Background: a background refresh task. iOS decides when it runs, so it is best effort. The first version has no push.
3. Offline: nothing can be learned, so the last snapshot stays visible with its last-synced time (Req 12.3). The next successful sync wipes it if access was revoked.

When a sync returns the empty result, the app deletes the cached snapshot and the grant key. The connection stays in "Shared with me" under the owner's last known name and word, which the app keeps separately from the snapshot, and it shows the same empty card used for "nothing shared" (Req 8.16). The Viewer receives no explanation. As built, the Viewer cannot remove the connection: `ViewerStore.removeConnection` exists but no screen calls it, so the empty card stays and the app keeps fetching it. Whether a removed Viewer should be able to clear the card, or lose it, is an open decision ([`docs/end-of-cycle-checks.md`](../../../docs/end-of-cycle-checks.md), "What a removed Viewer sees"). The owner's removal or toggle sends no notification of any kind (Req 8.16). The first version sends no push at all.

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
- Local cleanup then deletes the database files, the caches (`Library/Caches` and `tmp`) and every Keychain item except the identity signing key, the app lock's passcode included. A crash during cleanup resumes from the intent record on the next launch.
- The identity signing key is kept until the server step succeeds, because it is needed to authenticate `DELETE /account`. It is deleted, with the intent record, on reaching `Erased`.
- Server step: `DELETE /account` is idempotent. It first sets the account's `status` to `deleting` in one conditional write, which instantly kills all reads. It then deletes the invites, grants and copies it finds through the `byOwner` and `byViewer` indexes, retrying unprocessed items. That includes grants made to the account and invites it redeemed that were never approved. Index reads are only eventually consistent, so before deleting the account item it queries both indexes again and deletes anything new. It repeats until both come back empty, for up to 3 more passes, and after the last pass it goes on regardless. It deletes the account item last, and answers success only when the purge is complete. A retry after a partial purge continues the purge. A call that finds no account, a retry included, still runs the purge for the key in `X-Key`, then answers success.
- Some items can still escape the purge, and the first version accepts that. One case is a grant to the account that another owner approves after the last `byViewer` query. The other is an item written just before a query that the index doesn't show yet. TTL removes a leftover invite. A leftover grant or copy stays, but the service never serves it: reading a copy needs the Viewer's signing key and an active owner account, and a deleted account has neither.
- From confirmation onwards the UI shows no data. In `AwaitingServer` it shows "Your data is erased from this phone. Sharing has not ended yet and will end when you are back online" and retries with backoff (Req 9.10). Until then, Viewers keep the last snapshot they received.
- A user with no account goes straight from local cleanup to `Erased`.
- The user can start again once the saga reaches `Erased`.

On the phone the steps run in this order (`SettingsViewModel.deleteEverything(passcode:)`, then `AppComposition.deleteEverything()`):

1. With the app lock on, Settings checks the passcode with `AppLock.changePasscode(current:to:)` and the same code. It counts as an attempt, with the usual escalating delay.
2. Settings cancels pending text saves, waits for writes in flight and removes every pending notification.
3. The app composition stops everything that reads the database: sharing (uploads, Viewer reminders and the background task's participants), the reminder coordinator and the shared log. It removes the Viewer reminders and suspends them, then shows the delete progress screen.
4. `DeleteExecutor.confirm(closing:)` runs with the open database.
5. If `confirm` throws, nothing was deleted: the same session starts again, and Settings schedules the reminders again.
6. Settings removes every pending notification once more, in case anything was scheduled meanwhile.
7. "Start again" launches afresh with a new app lock, then shows onboarding.

Viewer-only mode runs the same steps with no `LogStore` and no owner reminders.

### Viewer-only mode (Req 8.11, 8.12)

- A fresh install that opens an invite link skips cycle onboarding and runs in `.viewerOnly`. The UI has one destination, "Shared with me". There is no Today, Calendar or Insights, and no `LogStore`. The fresh install does not save `.viewerOnly` as its app mode until its first connection is added, after a passing grant key check. Until then, "Remove this invite" leaves the phone exactly as a new install.
- The first run is the recipient's side of the invite flow: enter the code, choose a display name, compare the check code and wait for approval. After a rejected bind, the waiting screen shows "Couldn't connect yet" and lets the recipient enter the code again. Both waiting screens have a "Remove this invite" button, which deletes the invite from the phone without contacting the service. On a phone with nothing else on it, such as a new install made only to accept this invite, it leads to the start screen a new install shows, and nothing else on the phone changes (see "Invite flow").
- "A phone with nothing else on it" means a phone with no saved app mode: owner onboarding never finished, and no connection has been added yet, so `.viewerOnly` was never saved. On such a phone, "Remove this invite" shows the start screen a new install shows. A relaunch shows the screen for the invite in progress if there is one (for example waiting for approval, or "Couldn't connect yet"), and the new-install start screen otherwise. A phone that finished owner onboarding, or that has added a connection, has something else on it: there, "Remove this invite" returns to the tabs or to "Shared with me".
- Settings in viewer-only mode has the theme, the app lock, the privacy summary and delete everything, and no export. Its theme is stored in the `settings` row, which the app reads and writes without a `LogStore`. Delete everything runs the same saga as in tracker mode; the server step deletes the account, which purges the grants made to it and the invites it redeemed.
- A `ViewerStore` exposes read-only access to cached snapshots. No write API for another person's data exists in the client at all.
- The service enforces it too: `PUT snapshot` is allowed only for the grant's owner. A Viewer's attempt returns 403.
- A viewer-only user can later choose "Start tracking" to move to `.tracker`. Their connections stay, and once onboarding is done they show in the "Shared with me" row at the bottom of Circle. Mutual sharing (Req 8.13) is two independent grants, one in each direction, each with its own key and categories. A tracker who accepts someone's invite finds that connection in the same row.
- What a Viewer sees follows the owner's chosen word and optional name and pronouns, which travel inside the encrypted snapshot (Req 1.7, 7.2).

### Owner reminders (Req 10.1 to 10.6)

- **Planning** (`planReminders`, CycleCore, pure). It plans from the reminder settings, the derived `CycleState`, whether a pause span is open, the time now, the time zone and the word as typed. Tracker mode and onboarding only: viewer-only mode makes neither a `ReminderScheduler` nor a `ReminderCoordinator`.
- **Scheduling** (`ReminderScheduler`, CycleFeatures). Each pass makes the pending requests whose identifiers start `reminder.` match the plan, and is skipped when the plan and the time zone equal the last complete pass. Reminders are pending only while "Turn on reminders" is on and iOS allows notifications.
- **When it re-plans** (`ReminderCoordinator`). On every value the store emits, on the system's time zone, clock and day change notifications, and when the app becomes active, which also catches notifications turned on or off in iOS Settings. It keeps running while the app lock is shut.
- **Permission** is asked only when the user turns on "Turn on reminders" in Settings (Req 10.1). If they decline, or notifications are off in iOS Settings, the switch stays off.
- **Time zones.** Daily reminders carry an hour and minute and no calendar, so they fire at that wall-clock time in any zone. "Expected soon" carries a Gregorian date and time. iOS fixes its zone when the request is added, so a pass in a new zone adds it again. If the app isn't opened after a change of zone, it fires at the chosen time in the old zone.
- **Content** is the body only, with the default sound: no title, badge or user info.
- **Delete everything** removes every pending request, Viewer reminders included, without listing them first.

### Viewer reminders (Req 10.7 to 10.11)

Added at step 25f (25 November). A Viewer can have an "expected soon" reminder about each owner whose cycle phase and prediction they see. Nothing on the server changes: it is planned on the Viewer's phone from the copy it already holds.

- **Planning** (`planViewerReminder`, CycleCore, pure). It needs the cycle and prediction slot with a predicted range, and fires once at the chosen time on the range's first day minus the days chosen (1 to 5). A moment that has passed is left out, never sent late. No range (predictions paused), a range that has passed (later than usual), or an empty slot plans nothing. There is at most one request per connection, so a stale copy can cause no more than the next reminder.
- **When it is offered.** Only while the newest copy held has a non-empty cycle and prediction slot. Because withheld and empty look the same (Req 8.10), an owner who shares the category but has no cycle data at all looks the same as one who doesn't share it, and gets no reminder row. A paused prediction still shares the cycle day, so the row stays, with its value "No upcoming date". The row follows the copy the phone holds, not what the card shows, so it stays while a card is checking (after iOS's permission prompt, or while the server can't be reached) and a reminder can always be turned off.
- **Storage.** `viewer_reminder` (migration v10): one row per connection, holding the switch, days before, hour, minute and text. `ViewerStore` deletes the row when a sync returns a copy whose cycle and prediction slot is empty, when it returns the empty result, and with the connection. So sharing the category again shows the reminder as off.
- **Scheduling** (`ViewerReminderScheduler`, CycleFeatures). It belongs to `SharingSession`, so it runs in both modes, and follows `ViewerStore.updates()`. That means every sync path re-plans: the poll on "Shared with me", the background refresh task, and the sync that runs when the app becomes active. That sync fetches every connection whose reminder is on, without showing anything, so a Viewer who never opens "Shared with me" still learns of a revocation the next time they open the app. `run()` does the same sync first, because on a cold launch the app becomes active before the session exists. The background refresh task awaits a re-plan after its sync, so iOS can't suspend the app between learning of a revocation and removing the request. Every pass reads the store's current list, and in tracker mode a change of the user's own word also re-plans.
- **Identifiers.** Viewer reminders use `viewer-reminder.<connection id>`, which the owner's `reminder.` prefix doesn't match, so neither scheduler removes the other's requests. The Viewer scheduler removes requests by identifier for the connections it has seen and never lists pending requests. Delete everything removes every pending notification in both modes, and `ViewerReminderScheduler.removeAll()` suspends Viewer reminders until the services start again, so a pass already under way adds nothing back. If delete everything fails, the restarted scheduler plans afresh.
- **Permission.** Turning a Viewer reminder on is what asks iOS (Req 10.1). If permission is declined or off in iOS Settings, nothing is saved and the page shows the panel from Settings.
- **Text.** The default is the discreet "expected soon" text, which also avoids the Viewer's own word, the owner's word and the owner's name (Req 10.3, 10.10). On the page, the owner's name and word appear, with no pronouns: "Reminder for {name}", "Remind me before {name}'s next {bleed}", or "Remind me before the next {bleed}" when the owner has no name.
- **Tapping the notification** opens "Shared with me": in tracker mode the app switches to the Circle and pushes it, behind the app lock if it is on.
- **Telling the owner.** Under the category switches on Add a person and on a person's page: "People who see your prediction can set a reminder for it." (Req 10.11)
- **Testing.** The DEBUG launch argument `-ViewerReminderInSeconds <n>` makes every Viewer reminder fire n seconds after it is planned.
- **Accepted gap** (requirements.md, "Out of scope for the first version"). If the owner stops sharing while the Viewer's phone is offline, or before it next syncs, the reminder already scheduled can still fire once. It comes from a prediction the Viewer had already seen. Only push from the server could close it, and the first version has none.

## Components and Interfaces

### CycleCore (pure)

```swift
typealias LocalDay = Int   // days since 2000-01-01 in the user's calendar; no time zone drift

struct CycleState: Equatable {
    var cycles: [Cycle]                 // history, newest first (Req 5.4)
    var currentCycleDay: Int?           // Req 11.1
    var prediction: PredictionState
    var marks: [LocalDay: Set<CalendarMark>]
    var stats: InsightStats?            // nil until 3 valid full cycles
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
    case later(range: ClosedRange<LocalDay>, recentLengths: ClosedRange<Int>?)  // Req 4.5; nil when no valid full cycle exists
}
```

Prediction algorithm, with `S` the latest bleed start, whatever its origin, and `L` the lengths of the six newest valid full cycles (fewer when fewer exist). Leaving out an invalid cycle brings in the next older valid one:

1. If no bleed day has `origin == .user`, return `.none(.noUserBleedYet)` (Req 1.5, 1.10).
2. If any pause span is open, return `.none(.paused)` (Req 4.7). This includes a span that starts after today, which happens only when the clock moved backwards.
3. Let `n = |L|` and `c = round(mean(L))`, rounding half up (28.5 gives 29). If `n == 0`, `c` is the typical length from onboarding when it is 10 to 90 days, else 28 (assumptions 1 and 2).
4. Labels: `early = n < 3` (Req 4.3) and `irregular = n >= 2 && max(L) - min(L) > 7` (Req 4.4). The two are independent, so a short, uneven history carries both labels.
5. Base range: `[S + c - h, S + c + h]`, with `h = 4` when `early` and `h = 2` otherwise.
6. When `irregular`, the range is `[S + min(L) - 1, S + max(L) + 1]` instead. This always contains every observed length and is wider than either base range.
7. Clamp the low end to at least `S + 1`.
8. If today is after the high end and no bleed start exists after `S`, return `.later(range, min(L)...max(L))`. With `n == 0` there are no lengths, and the message omits that clause.

The `.later` message is neutral in wording and style (no warning colour or icon). It always shows while the state holds, with "More reasons", and can't be hidden. Pregnancy appears only on the "More reasons" screen, which lists several reasons (Req 4.5, 7.5). Because Req 7.6 forbids warning states for users with absent cycles, `.later` is shown as information, and the 90-day pause offer is the follow-up for long gaps.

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
struct Lexicon { var periodWord: String? }        // nil, blank or a reserved word -> "bleed"
func isReserved(_ word: String) -> Bool   // true for a word the fixed labels already use, such as "cycle", or its singular or plural, in any letter case (Req 1.11)
func render(_ copy: Copy, lexicon: Lexicon, values: [CopyArgument: String] = [:]) -> String   // fills {bleed} everywhere, and other placeholders from values (Req 1.8, 1.9, 7.2)

func discreetReminderText(for kind: ReminderKind, userWord: String?) -> String
// Picks the first of several neutral candidates that contains none of "period", "bleed" or "cycle" and neither contains the word nor is contained by it.
// discreetReminderText(for:avoiding:) does the same for several words (Viewer reminders).
// Final fallback is a symbol-only string, so the result is always safe (Req 10.3).

func planReminders(settings: ReminderSettings, state: CycleState, paused: Bool,
                   now: Date, timeZone: TimeZone, userWord: String?) -> [ReminderRequest]
// Nothing enabled -> []. Paused -> no "expected soon" reminder; daily log and medication reminders still fire.
// "Expected soon" fires at range.lowerBound - k days, k clamped to 1...5.
// A reminder with user-written text uses that text verbatim in place of the discreet default (Req 10.4).
```

```swift
struct ShareGrantSettings: Equatable { var categories: Set<ShareCategory> }
func project(state: CycleState, days: [LocalDay: DayEntry], owner: OwnerDisplay,
             grant: ShareGrantSettings, trackers: TrackerSettings,
             today: LocalDay, seq: UInt64 = 0) -> ViewerSnapshot
```

`project` is the only function that builds what a Viewer sees. The preview screen (Req 8.8) and the upload both call it, so the preview matches reality by construction. The owner sees the preview by running `project` for a draft grant before any invite exists.

Category mapping (assumption 4 and the tracker-to-category choices):

| Category | Data |
|---|---|
| Cycle phase and prediction | current cycle day, phase (`bleeding`, `after`, `beforeNext`; no ovulatory phases), prediction range |
| Bleed days | bleed days and flow levels |
| Mood and energy | mood, energy, sleep, physical activity |
| Pain and symptoms | pain, symptoms, discharge, digestion and stool |
| Sexual activity and sex drive | both trackers; for sexual activity only days it happened, with their built-in choices and tags (a No is left out, as if nothing were logged) |
| Medication and hormones | items taken |
| Notes | only notes with `shareable == true` (Req 8.7) |

Data from a tracker that is switched off is not projected. The pregnancy test tracker belongs to no category (`BuiltinTracker.shareCategory` is nil for it), so it never reaches a projection, a shared copy or the Viewer card, whatever is switched on (Req 7.5, 8.5). Custom trackers are deferred, so nothing from them is projected.

Several-choice values are shared as arrays in their option order: mood, physical activity, symptoms, discharge, digestion and the sexual activity choices. The copy's format is schema 2 since symptoms, digestion, physical activity and the sexual activity choices were added and discharge became a list. A Viewer also opens a schema 1 copy, which lacks those fields: they read as empty, and its single discharge value reads as a one-item list.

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

struct ViewerCache { mutating func apply(_ e: SyncEvent); var visible: CachedSnapshot?; var lastSyncedAt: Date?
                     var lastSeq: UInt64?; var freshness: ViewerFreshness; var card: ViewerCard; var keepsGrantKey: Bool }
// events: syncOK(snapshot, at:), syncEmpty(at:), offline, needsCheck

enum Authorizer { static func canWriteSnapshot(account: AccountID, grant: Grant) -> Bool }

struct DeleteSaga { mutating func apply(_ e: DeleteEvent); var phase: DeletePhase; var dataVisible: Bool }
```

### ShareCrypto

`ShareCrypto` is a namespace of pure functions in `CycleCore`. Key storage lives in the app, not here.

```swift
enum ShareCrypto {
    // Grant keys
    static func makeGrantKey() -> SymmetricKey                                   // 256 random bits
    static func wrapGrantKey(_ grantKey: SymmetricKey,
                             to viewer: Curve25519.KeyAgreement.PublicKey) throws -> Data   // HPKE, 80 bytes
    static func unwrapGrantKey(_ wrapped: Data,
                               with privateKey: Curve25519.KeyAgreement.PrivateKey) throws -> SymmetricKey

    // Snapshots: pad to 4 KiB buckets, then ChaChaPoly with grantId || schema as associated data
    static func seal(_ snapshot: ViewerSnapshot, grantKey: SymmetricKey, grantId: UUID) throws -> Data
    static func open(_ blob: Data, grantKey: SymmetricKey, grantId: UUID) throws -> ViewerSnapshot

    // Invites
    static func deriveInviteKeys(token: Data, code: String,
                                 iterations: UInt32 = 600_000) throws -> InviteKeys
    static func inviteMAC(keys: InviteKeys, viewerPub: Data, inviteId: UUID) -> Data               // bindMac
    static func verifyInviteMAC(_ mac: Data, keys: InviteKeys, viewerPub: Data, inviteId: UUID) -> Bool
    static func sealName(_ name: String, keys: InviteKeys, inviteId: UUID) throws -> Data          // sealedName
    static func openName(_ blob: Data, keys: InviteKeys, inviteId: UUID) throws -> String
    static func checkCode(viewerPub: Data, inviteId: UUID) -> String                               // four digits

    // Redeem without the invite token
    static func redeemKey(token: Data) throws -> Data                                              // 32 bytes
    static func redeemHash(_ redeemKey: Data) -> Data                                              // SHA-256

    // The Viewer checks the grant key came from the owner
    static func grantKeyMac(keys: InviteKeys, inviteId: UUID, grantId: UUID, wrappedKey: Data) -> Data
    static func verifyGrantKeyMac(_ mac: Data, keys: InviteKeys, inviteId: UUID,
                                  grantId: UUID, wrappedKey: Data) -> Bool
}

struct InviteKeys { let macKey, nameKey, grantKeyMacKey: SymmetricKey }   // made only by deriveInviteKeys
```

- Every failure to open or unwrap throws one error case (`openFailed` or `unwrapFailed`), so a caller cannot tell a wrong key from a changed byte. The `ViewerSnapshot` overloads sit on a `Data` layer that takes an explicit schema version.
- Ids become bytes the same way everywhere in `ShareCrypto`: the 16 raw bytes of the UUID (`id.uuid`), in the order of its text form.
- `deriveInviteKeys` runs PBKDF2-HMAC-SHA256 over the normalized code, with the token as salt, at 600,000 iterations. HKDF-SHA256 with an empty salt then derives three 32-byte keys from that output, with these info labels:
  - `macKey`: `CycleCore.ShareCrypto.inviteMAC.v1`, for `bindMac`.
  - `nameKey`: `CycleCore.ShareCrypto.inviteName.v1`, for `sealedName`.
  - `grantKeyMacKey`: `CycleCore.ShareCrypto.grantKeyMAC.v1`, for `grantKeyMac`. This key is new.
- `redeemKey(token:)` is HKDF-SHA256 with the raw token as input key material, an empty salt like the other HKDF calls, the info `CycleCore.ShareCrypto.inviteRedeem.v1` and 32 bytes of output. It needs no PBKDF2, because the token already carries at least 128 random bits. Like `deriveInviteKeys`, it throws `invalidInviteToken` for a shorter token.
- `redeemHash(_:)` is SHA-256 of the redeem key.
- `grantKeyMac` is `HMAC-SHA256(grantKeyMacKey, inviteId || grantId || wrappedKey)`. Both ids are a fixed 16 bytes, so the split is unambiguous. `wrappedKey` is the 80-byte output of `wrapGrantKey`, exactly as sent.
- `verifyGrantKeyMac` compares in constant time with CryptoKit's `HMAC.isValidAuthenticationCode`, as `verifyInviteMAC` does.
- `SnapshotSealer` and `SnapshotOpener` in `CycleStore` do not change.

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
- `AppLock`: passcode (PBKDF2 hash in Keychain) and optional `LocalAuthentication`. While locked, the view-model tree is torn down and a blank shield is shown. The app also shields the task-switcher snapshot (Req 9.4, 9.5). The shield is a window above the app's own, so it covers every sheet and full-screen cover too, in both modes; when the app locks, everything presented is dismissed.
- `ExportCodec`: `encodeJSON`, `decodeJSON`, `encodeCSV`, `decodeCSV`, both versioned, covering days, trackers, medications, notes, pauses, settings and Circle labels (Req 9.6).
- `SyncClient` and `Outbox`: a persisted queue of "re-seal and upload snapshot for grant X" jobs, coalesced per grant. `ShareUploadCoordinator` enqueues a job only for a grant whose projected snapshot changed, compared by digest, so a change no Viewer can see uploads nothing. It flushes with no user action (Req 12.2): after a change while online, when `NWPathMonitor` reports a connection, when the app becomes active, on a time zone, clock or day change, when protected data becomes available, right after an approve, and on the background refresh task. It flushes only while protected data is available: every Keychain item is `WhenUnlockedThisDeviceOnly`, so while the phone is locked the jobs wait for the next unlock. [`docs/sharing-lifecycle.md`](../../../docs/sharing-lifecycle.md) lists every trigger and timer.

### UI

The visual direction is C, "Dusk". Ian and Diya agreed it on 13 November 2026 from the mockups. This section folds in [`docs/design-handoff.md`](../../../docs/design-handoff.md), which links the mockup canvas. The artboards are the ones whose titles start "Dusk ·", and each screen below names its artboard.

The mockups are HTML and use made-up sample data (day 11 of a cycle, next bleed 27 to 29 November, past cycles of 26 and 28 days). Treat them as a visual and behavioural reference, not as code. Where a mockup and `requirements.md` disagree, the requirements win.

#### App root

As built, `AppRootView` shows one screen per `AppComposition` phase: launching, unavailable ("Can't open right now"), deleting, onboarding, tracker and viewer-only. The last three sit behind `AppLockGate`, which builds their view models only while the app is unlocked and drops them when it locks, and a separate shield window covers every sheet while the scene is not active. Tracker mode is one navigation stack over the four tabs, with Settings as a sheet that has its own stack; viewer-only mode is "Shared with me" alone. The lock screen, the shield, onboarding, the launching and "Can't open right now" screens (`LaunchingView`, `StartupUnavailableView`) and the delete progress screen use the default theme, so nothing before unlock shows the chosen one. A costume's start-up animation plays after unlock, in the stored theme. [`docs/app-architecture.md`](../../../docs/app-architecture.md) has the launch order, how the mode is chosen, model lifetimes and every route and sheet; [`docs/ui-conventions.md`](../../../docs/ui-conventions.md) has the rules for building a screen.

#### Decisions from the design round

| Decision | Detail |
|---|---|
| Direction | C, "Dusk", chosen over A (Orbit), B (Almanac) and D (Sticker). A was second choice. |
| What Today leads with | The countdown to the next bleed ("16–18 days away"). Cycle day and the last bleed sit just below as chips, so Req 11.1 is still met without scrolling. |
| Neutral themes | Six: Dusk (default), Lagoon, Moss, Saffron, Sky, Plum. All pass the contrast checks under "Accessibility". None is pink (Req 7.3). |
| Colour coding | Each built-in tracker and each share category has its own fixed colour that does not change with the theme, except that a costume variant may replace the whole set with its own while it is active. The same colour marks a tracker in the daily entry, its category in Circle, and that category in what a Viewer sees. |
| Bleed colour | One fixed colour, `#C2410C`, for logged and predicted bleed marks in every neutral theme. A costume variant's own set has its own bleed colour. |
| Navigation | A floating, rounded tab bar with Today, Calendar, Insights and Circle. The selected tab is a filled pill in the theme accent (the `navSelected` token; the Shower costume's pill is paper with ink). |
| Kiroween costume | Designed in a later round: three variants, each with its own look and start-up animation, in [`docs/costume-launch/`](../../../docs/costume-launch/README.md). Opt-in and never the default (Req 7.9, 11.10). |

#### Rules that hold on every screen

- Four tabs: Today, Calendar, Insights, Circle, in a floating tab bar. Settings opens from Today (Req 11.3). The home screen shows cycle day, next range and the log button without scrolling at default Dynamic Type (Req 11.1).
- Onboarding is four screens: welcome with a privacy summary link, word choice, cycle questions with "I'm not sure", and optional name and pronouns. Every question can be skipped (Req 1.1 to 1.9).
- Calendar marks use shape as well as colour: filled circle for logged bleed, dashed ring for predicted, small square for other entries (Req 5.2).
- Six neutral themes, with Dusk as the default and none of them pink, plus the Kiroween costume. Icons come from a SF Symbols allow-list that excludes heart, flower and figure symbols (Req 7.3, 7.4).
- A theme is one value: colours, type, corner and mark shapes, motion and optional sound. Tracker, category and bleed colours sit outside the theme and stay fixed, except that a costume variant may replace them with its own set while it is active (see "Tracker and category colours"). The Kiroween costume is a family of such themes, opt-in and never selected by default (Req 7.9). The user picks one variant or Shuffle, which picks a different variant at each cold launch. Each variant's look is designed in one appearance, light or dark, and the app uses that appearance while the variant is active; every other theme follows the system. The design is in [`docs/costume-launch/`](../../../docs/costume-launch/README.md). A costume changes the look inside the app only. It follows the same symbol allow-list, contrast, touch-target and Reduce Motion rules as the other themes, and it does not change the app icon, the app name or the default reminder text.
- Light and dark follow the system; dark appearance is not designed yet. Animations are at most 0.6 s and become instant when Reduce Motion is on. The one exception is a costume variant's start-up animation (Req 11.10): it plays once per cold launch after unlock, a tap skips it, and it never plays with Reduce Motion on. See `docs/costume-launch/`. Every tap gives haptic and visual feedback inside 100 ms because writes run off the main thread and the UI updates optimistically (Req 11.4 to 11.8).
- The Circle list shows each person, their label and their enabled categories, and is one tap from Today (Req 8.14).
- Wording is friendly and plain. There are no streaks and no guilt copy (Req 11.9). A lint test scans the copy catalogue for banned terms.

#### Navigation map

Tracker mode (a person tracking their own cycle):

- First run: Welcome → Your word → Your cycle → About you → Today. Every step after Welcome can be skipped (Req 1.1 to 1.9).
- Tabs: Today, Calendar, Insights, Circle. Circle is one tap from Today (Req 8.14).
- Today → Settings (button, top right), a sheet with its own pages: word, trackers, reminders and the privacy summary. Today → Daily entry ("Fill in today").
- Daily entry → Settings, opened on its trackers page ("Manage trackers").
- Calendar → Daily entry for a tapped day, today or earlier only (Req 2.5, 5.3). Its back link then reads "Calendar".
- Circle → Add a person → Preview → Invite → back to Circle, where the person shows as invited.
- Circle → Add a person → Invite, when "Create invite" is tapped without a preview.
- Circle → a person (person detail) → Preview, or → Invite when a new invite is made; "Done" on that invite returns to person detail. Removing the person returns to Circle.
- Circle → Invite, from a person's card ("Try again" or "Make a new invite"); "Done" returns to Circle.
- Circle → "Shared with me" (the row at the bottom of Circle, shown only while the phone has a connection as someone's Viewer) → back to Circle (Req 8.13).
- A tap on a Viewer reminder notification → Circle → "Shared with me", behind the app lock when it is on.
- An invite link → the recipient's screens, in a sheet over the tabs.

Viewer-only mode: one screen, "Shared with me", with no tab bar (Req 8.12). It is the same screen tracker mode opens from Circle. While a recipient's invite is in progress, its screens take the whole screen in place of it. Settings opens from it in a sheet. [`docs/app-architecture.md`](../../../docs/app-architecture.md) lists every route and sheet as built.

#### Visual system

##### Theme tokens

A theme is one value. These are the design's ten colour tokens for the six neutral themes, light appearance only. The code adds eight more that the design implies but does not name: `card`, `fieldBorder`, `link`, `onAccentPrimary`, `primaryFill`, `onPrimary`, `navSelected` and `onNavSelected`. [`Packages/CycleTheme/README.md`](../../../Packages/CycleTheme/README.md) lists all 18 with their rules and the contrast pairs the tests enforce. Two rules matter most: `accent` is a fill, never text on `ground` or `card` (coloured text uses `link`), and control borders use `fieldBorder`, not `edge`. Dark values exist in the code but are provisional; dark appearance is not designed yet (see "Not designed yet").

| Token | Use | Dusk | Lagoon | Moss | Saffron | Sky | Plum |
|---|---|---|---|---|---|---|---|
| `ground` | Screen background | `#EEF0FA` | `#E8F3F2` | `#EEF3E8` | `#FAF3E3` | `#EAF1FA` | `#F3EEF7` |
| `ink` | Main text, primary button fill | `#1E2148` | `#0F2E2E` | `#1F2D17` | `#2F2410` | `#12253D` | `#2A1838` |
| `muted` | Secondary text | `#4F557A` | `#476563` | `#52604A` | `#6A5A3A` | `#4A5D75` | `#5F4E6E` |
| `accent` | Hero shape, selected tab, today in the calendar | `#3B3FB6` | `#0F6E6E` | `#3F6B2E` | `#8C5300` | `#1D5FA8` | `#6B3F8A` |
| `soft` | Shape behind the hero, info panels, step bar track | `#DADDF5` | `#CDE6E3` | `#DCE7D0` | `#F2E2BC` | `#D3E2F4` | `#E4D8EE` |
| `line` | Dividers | `#E3E5F3` | `#DCEBE9` | `#E2E9D9` | `#EFE5CC` | `#DDE7F3` | `#EAE1F0` |
| `edge` | History bars. Field and outline-button borders use `fieldBorder` instead (see "Accessibility") | `#B9BDDB` | `#A9CBC7` | `#BCCDAE` | `#DCC79A` | `#ADC4E2` | `#CDBBDB` |
| `onAccent` | Secondary text and outlines on `accent` | `#E4E5FA` | `#D4ECEA` | `#E1EBD8` | `#F6E7C8` | `#DCE8F6` | `#EADFF2` |
| `nav` | Tab bar fill | `#1E2148` | `#0F2E2E` | `#1F2D17` | `#2F2410` | `#12253D` | `#2A1838` |
| `navMuted` | Unselected tab labels and icons | `#B4B8E0` | `#A9CFCB` | `#BFD0B0` | `#E0CFA8` | `#A9C2E0` | `#CDB8DD` |

Cards and fields (`card`) are white (`#FFFFFF`) in every neutral theme in light appearance, and the primary button's text (`onPrimary` on `primaryFill`, which is `ink`) and `onAccentPrimary` are white there. `onAccent`, for other text on `accent`, is a pale tint of the accent (Dusk `#E4E5FA`). The costume variants have their own `card` colours, and in dark appearance the primary button inverts.

##### Tracker and category colours

These do not change with the theme, except that a costume variant may replace them with its own set while it is active. Each costume variant has one, matched to its look. A replacement set meets the same contrast pairs listed in `FixedColors.swift`, and the same colour still marks a tracker, its category and that category in a Viewer's view on the same phone. `soft` is the card or chip fill; `strong` is the dot, the selected option fill and the switch-on fill. Text on `strong` uses the set's `onStrong` colour and passes 4.5:1 in every case. `onStrong` is white in the standard set; the Coffin uses night (`#140E17`) and the Shower a pale grey (`#F2F0EC`).

| Tracker | Share category | `soft` | `strong` |
|---|---|---|---|
| Flow (shown as "{Word} flow") | Bleed days | `#FBE3D6` | `#C2410C` |
| Pain, symptoms (not mocked) | Pain and symptoms | `#FCEBCF` | `#B45309` |
| Mood | Mood and energy | `#FBF3C9` | `#8A6D00` |
| Energy, physical activity (not mocked) | Mood and energy | `#E1F2D3` | `#3F7A1F` |
| Sleep | Mood and energy | `#DCE8FA` | `#1D5FA8` |
| Discharge, digestion and stool (not mocked) | Pain and symptoms | `#D7F0EC` | `#0F7669` |
| Sex drive, sexual activity (not mocked) | Sexual activity and sex drive | `#F3DDF0` | `#8E3A80` |
| Pregnancy test (not mocked) | (none: never shared) | `#ECEBE6` | `#55534B` |
| Medication and hormones | Medication and hormones | `#E0E6F8` | `#3B4BA8` |
| Notes | Notes | `#ECEBE6` | `#55534B` |
| (none) | Cycle phase and prediction | `#E3E4F8` | `#4A4FC4` |

Where a category covers several trackers (Mood and energy, Pain and symptoms), the category chip uses the colour of its first tracker: Mood for "Mood and energy" and Pain for "Pain and symptoms". The tracker-to-category mapping follows the category mapping table above (sleep sits under Mood and energy, discharge under Pain and symptoms). The trackers added later borrow the colours of a tracker in the same category until they are designed: symptoms takes pain's, physical activity energy's, and digestion and stool discharge's. The pregnancy test, which is in no category, takes the neutral notes colours.

Two more fixed colours: the dot on the "Log {word} today" button is `#F08A5D`, and each family has an unselected option border (`optionBorder`) that reaches at least 3:1 against its `soft` colour and the card. It replaced the mockup's `#E2B9A4` for flow (see "Accessibility"); the standard flow border is `#CC6135`.

##### Type

- Display: Fraunces (semibold, 600) for screen titles, the hero number, section titles and large codes.
- Text: DM Sans (400 to 700) for everything else.
- Two costume variants change only the display face: the Coffin uses Cormorant Garamond Bold and the Shower Bebas Neue. The Elevator uses Fraunces.
- Both are published under the SIL Open Font License, so they can be bundled with the app; include the licence files. They are bundled in `Packages/CycleTheme/Sources/CycleTheme/Fonts`, with each licence beside its font.
- Sizes in the mockups, at the default text size: screen title 30, hero number 92 (84 for "Day 1"), hero subline 24, section title 20, body 15 to 17, labels and chips 13 to 15, tab labels 11. The build fixes one size per role: body 17, smaller body 15, labels 13, chips 14, large codes 34 (`Typography.style(_:)`). All text must scale with Dynamic Type (`Font.custom(_:size:relativeTo:)`).

##### Shape and spacing

- Screen side padding 16 to 24 pt in the mockups; the build uses 20 (`ThemeShapes.standard`). Top padding leaves the system status bar clear; the mockups draw no status bar.
- Corner radii: cards 24, small cards and fields 14 to 18, chips and option buttons fully rounded, primary buttons fully rounded (height 56 to 64). The build uses cards 24, small cards 16, fields 14 and a primary button height of 56, in every theme.
- The hero is an organic blob: an `accent` shape over a slightly rotated `soft` shape. Approximate radii, as CSS percentages: front `58% 42% 52% 48% / 46% 54% 46% 54%`, back `46% 54% 41% 59% / 55% 43% 57% 45%` rotated −8°.
- Every touch target is at least 44 × 44 pt (`ThemeShapes.minimumTouchTarget`). Screens apply it themselves; no theme test checks it.
- Icons are simple line icons. They must come from the SF Symbols allow-list (no hearts, flowers or figures).

#### Screens

Each item names the artboard on the canvas, what the screen shows, how it behaves and the requirements it covers. `{word}` is the user's chosen word and `{Word}` is the same word capitalised; `{label}` is the user's label for a person.

##### Welcome (artboard "1 · Welcome") — Req 1.1, 1.6, 9.9

- Hero blob with the three calendar marks and the app name. The name is "CycleTracker" for now (Diya, 26 November 2026); the real name comes later.
- Heading "Track your cycle, your way." Body: "No account and no email. What you log stays on this phone unless you choose to share it."
- Primary button "Get started". Text link "How we look after your data" opens the privacy summary (`PrivacySummaryView`) in a sheet. It had no mockup.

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
- Free-text fields "Your name" (placeholder "What should we call you?") and "Pronouns" (placeholder "Type them however you like"). Each takes at most 40 characters, like the Viewer's display name, and stops taking input there; spaces at either end are trimmed when it is stored. Settings' "You" uses the same limit.
- Panel with a lock icon: "No account, no email. Nothing leaves this phone unless you add someone to your Circle."
- "Finish" and "Skip" both go to Today in its no-prediction state.

##### Today (artboards "Today (tap to log)" and "Today states") — Req 2.1, 2.3, 2.7, 4.2 to 4.5, 4.7, 7.6 to 7.8, 11.1, 11.3

Layout, top to bottom:

1. Date line (muted) and the title "Today". Settings button (label "Settings") on the right.
2. Hero blob. Default content: "Your next {word} is", "16–18", "days away", and a pill "27 to 29 November".
3. Chips: "Cycle day 11" and "Last {word} 1–5 Nov" with a bleed-colour dot, in the user's word. During a bleed it reads the same, with the bleed so far ("Last {word} 11 Nov" on its first day).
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
| Just logged (Req 2.1, 2.3, 2.7) | "{Word} logged today", "Day 1", pill "Next {word} around 7–9 Dec". | Flow card "How heavy? Optional" with Spotting, Light, Medium, Heavy; one tap saves and shows "Saved"; tap again clears. The log button stays in its place (Req 11.1); the mockup hides it. A toast above the tab bar: "{Word} logged for today" with an "Undo" button, shown for at least five seconds (`LogViewModel` keeps the undo for six). |
| Later than usual (Req 4.5, 7.6) | "Day", "43", "Later than usual", "Your recent cycles ran 26 to 41 days; today is day 43." No warning colour or icon. | An outline button "More reasons", at its own width and centred on the screen under the hero. At the largest text sizes on a narrow phone its label wraps, still centred. |
| More reasons (Req 4.5, 7.5) | — | Bottom sheet: "Some reasons a cycle runs long", "Cycles change for lots of reasons. A few common ones:", then a list: stress or a big change in your life; travel, shift work or a new routine; being unwell; changes in sleep, eating or exercise; pregnancy; starting, stopping or changing hormones or medication; cycles naturally shifting over the years. Closing line: "Sometimes there's no clear reason. If something feels off, a health professional can help." Button "Close". No pregnancy test prompt. |
| Predictions paused (Req 4.7, 10.6) | Pause icon, "Predictions are paused", "You can still log anything. Turn predictions back on in Settings whenever you like." | "The "expected soon" reminder is off while paused. Other reminders carry on." Chips and log button stay. |
| One-time offer to pause (Req 7.7, 7.8) | "Day", "92", "since your last logged {word}". | Card "Pause predictions?" with "It's been a while since a {word} was logged. Pausing hides predicted dates and the "expected soon" reminder.", buttons "Pause predictions" and "Not now", and "We'll only ask this once. You can pause or resume any time in Settings." "Not now", dismissing or ignoring all count as declined. |

The later-than-usual message and "More reasons" always show while the state holds; there is no control to hide them. `StoredSettings.hiddenLaterRange`, which an earlier build wrote when the message was hidden, stays in the schema and is no longer read, so no migration is needed.

The log button once today is logged (Req 2.1, 2.7, 11.1): it keeps the log button's place and look, not dimmed, and reads "✓ Logged today" with a smaller line under it, "Tap again to remove". It stays tappable all day. A tap removes today's bleed day, exactly as turning off "{Word} on this day" in the daily entry does: the flow level goes with it and the day's other values stay. The same kind of toast then says "{Word} removed for today" with "Undo", for the same six seconds, in case of a mis-tap; Undo puts back exactly what was there, flow level included. VoiceOver reads "Logged today", a button, with the hint "Removes today's {word}. You can undo it for a few seconds."; the smaller line is not read on its own.

##### Daily entry (artboard "Daily entry (full scroll)") — Req 3.1, 3.2, 3.5 to 3.8, 8.7, 11.2

- Back link "Today", or "Calendar" when opened from a Calendar day. Title is the date (for example "Wednesday 11 November"). Subtitle "Each answer saves as you tap. Tap again to clear it."
- One card per tracker that is switched on, filled with its `soft` colour and marked with a `strong` dot. A selected option fills with `strong` and white text. After a tap, the card shows "Saved" (announced to VoiceOver).
- The cards, in this order (Req 3.1), with their options. The first six were proposed for the team to confirm (open question 1); the trackers added later and the longer mood and discharge lists were decided by Diya on 25 November 2026. A tracker that takes any number of choices says "Pick any" under its title and stores a set in `tracker_value.value`. A choice marked "stands alone" clears the card's other choices when it is picked, and picking any other choice clears it (Req 3.9):

| Tracker | Choice | Options |
|---|---|---|
| {Word} flow | one | Spotting, Light, Medium, Heavy |
| Pain | one | None, Mild, Moderate, Strong |
| Symptoms (on by default) | any number ("Pick any") | Cramps, Headache, Backache, Tender chest, Acne, Fatigue, Cravings, Hot flushes, Brain fog, No symptoms (stands alone) |
| Mood | any number ("Pick any") | Calm, Happy, Confident, Sensitive, Low, Irritable, Anxious, Stressed, Mood swings, Unmotivated |
| Energy | one | Low, Okay, High |
| Sleep | one | Poor, Okay, Good |
| Physical activity (off by default) | any number ("Pick any") | Walking, Running, Cycling, Swimming, Yoga or stretching, Strength training, Dancing, Team sports, Rest day (stands alone) |
| Discharge | any number ("Pick any") | None (stands alone), Sticky, Creamy, Watery, Stretchy, Clumpy, Unusual colour, Unusual smell, Other |
| Digestion and stool (off by default) | any number ("Pick any") | Nausea, Bloating, Gas, Constipation, Diarrhoea, Heartburn, Stomach ache, Loss of appetite, All normal (stands alone) |
| Sex drive (off by default) | one | Low, Okay, High |
| Sexual activity (off by default) | Yes or No; with a yes, any number of choices and tags | Yes, No; then Solo, Partnered, Oral, Anal, Touch, Toys, Orgasm, No orgasm, and the user's own tags |
| Pregnancy test (off by default) | one | Positive, Negative, Unclear |

- Each option is a button that carries the selected trait when chosen, so VoiceOver reads it as selected or not. Options wrap onto as many lines as they need, and a label longer than the card wraps inside its button, so nothing is cut off at the largest text sizes.
- Pregnancy test: under its title, "Only you can see this for now. Sharing is coming in a future update." It belongs to no share category and is never projected (see "Sharing categories"). Nothing in the app prompts, reminds or suggests anyone to take a test (Req 7.5).

- Medication and hormones: a list of the user's named items (the sample shows "Testosterone gel" and "Iron tablet"), each with a "Mark taken" / "Taken" toggle, and "Add an item".
- Note: a text field and a switch "Share this note", described as "Only people who can see notes will see it" (Req 8.7).
- Footer: "Sex drive and sexual activity are switched off. You can turn them on, or switch any tracker off, in Settings." and a "Manage trackers" link. The sex drive and sexual activity cards are not mocked yet.
- Sexual activity, as built: "Yes" and "No", then, under "Tags (optional)", the built-in choices Solo, Partnered, Oral, Anal, Touch, Toys, Orgasm and No orgasm, followed by the user's own tags and "Add a tag". "No" records that it didn't happen; tapping the chosen answer clears it, as on the other cards. Choices and tags belong to a yes: tapping one, or adding a tag, records the yes, any number can be picked together, and choosing "No" removes the day's choices and tags. There is no protection field and no question about a partner's gender (Req 3.5). A No counts as an entry on the Calendar, is exported ("no" in CSV, `"happened": false` in JSON) and is not shared (see "Sharing categories").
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

##### Circle (artboard "Circle") — Req 8.1, 8.2, 8.13, 8.14, 8.15, 8.18

- Title "Circle". Intro: "Nothing is shared until you switch it on, one person and one category at a time."
- Approval card, shown when someone redeems an invite: "{label} accepted your invite", "They chose the name {display name}. Check their screen shows the same code before you approve.", the check code in large type, and buttons "Approve" and "Decline" (Req 8.18). The check code is four digits; the mockup shows three. "Decline" ends the invite at once.
- A card per person: a round avatar with their initial, the label, a status ("Active" or "Invited · waiting for them to accept"), and a chip for each category that is switched on, in that category's colour. Tapping a card opens person detail (`PersonDetailScreen`, built without a mockup from the Circle artboards' parts).
- Primary button "Add a person".
- Text button "Stop all sharing" with "Removes everyone at once. Nobody is told." It asks first, in a sheet built without a mockup that follows the delete everything confirmation.
- A "Shared with me" section at the bottom, below "Stop all sharing", shown only while the phone has at least one connection as someone's Viewer (Req 8.13). It is not in the mockup. Under the heading "Shared with me", one row names who shares, for example "Alex and Jo share with you", and opens "Shared with me" (below). The names are the owners' names from the last copies received. Before a connection's first copy arrives, or when its owner gave no name, the row can't name them and says "Someone shares with you" (or "Alex and someone else share with you" with other names). The row reads what the phone has stored and fetches nothing. The section keeps what can only be read apart from the Circle's controls. It covers a tracker who accepted someone's invite and a Viewer who chose "Start tracking", whose connections show there once onboarding is done. In tracker mode Settings stays on Today.

##### Add a person (artboard "Add a person") — Req 8.2, 8.3, 8.5, 8.6

- Back link "Circle". Title "Add a person".
- Field "What do you call them?" (placeholder "A name, or however you think of them"), helper "Only you see this label." The app never suggests "partner".
- "What they can see", with a live count "{n} of 7 on" and "Everything starts off. Change it any time."
- Seven switch rows, all off at first. Each row has a tile in the category's colour, the name and a one-line description:
  - Cycle phase and prediction: "Cycle day and your next predicted dates"
  - Bleed days (shown as "{Word} days"): "The days you log a {word}"
  - Mood and energy: "Mood, energy, sleep and activity"
  - Pain and symptoms: "Pain, symptoms, discharge and digestion"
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
- While the screen is open and the app is active, the invite is polled every 2 seconds, more often than the Circle tab's 5, because the owner is watching for the redeem (Diya, 26 November 2026). Once it is redeemed, the Circle's approval card shows at the top, above step 1, with Approve and Decline (or "Couldn't confirm this person" with Reject), so an owner who stays on this screen sees that the person accepted.

##### Shared with me (artboard "Shared with me (viewer)") — Req 8.10 to 8.13, 8.16, 12.3, 12.4

- One screen, shown two ways. In viewer-only mode it is the only destination, with no tab bar, a Settings button by the title and the footer below. In tracker mode it is pushed from the row at the bottom of Circle, with the back link "Circle" in place of the Settings button (Settings is on Today) and no footer. The cards, their states and the syncing are the same both ways: it syncs only while it is open and the app is active.
- Title "Shared with me", and "What people choose to share with you. Nothing here can be changed from your phone."
- One card per person who shares, in the order the connections were made: avatar, the owner's name with their pronouns after it if they gave any (for example "Morgan · they/them"; not in the mockup), and "Updated just now" or "Last updated 2 hours ago" (the time of the Viewer's last sync).
- Each shared category is a panel in its category colour, with the latest three days, each as the date then its values joined by " · ", such as "20 November · Calm, Happy · Energy: Okay · Physical activity: Walking". Several choices are joined with commas, in option order. Sexual activity shows its choices, then its tags, or "Yes" when there are none. The panels are written with the owner's word (the sample owner Alex uses "visitor": "Next visitor in 5–8 days"). The next-bleed line counts days only while the whole predicted range is ahead ("in 1 day" for a count of one). From the range's first day to its last it says "Next visitor expected any day now", and once the range has passed it is left out.
- Offline: a banner inside the card, "You're offline. This is what {name} last shared." (Req 12.3)
- Checking: "Checking for changes…" in place of the time, with grey placeholder lines (Req 12.4).
- Nothing to show: "Nothing to show right now." The mockup gives this card the same "Updated" line as any other card, which is not required in the first version. This one card covers a category switched off, nothing logged, and the Viewer having been removed (Req 8.10, 8.16).
- Footer, in viewer-only mode only: "Want to track your own cycle?" and "Start tracking".

#### Accessibility

Contrast was calculated for every text and colour pair in sections 4.1 and 4.2:

- All text pairs pass 4.5:1. The lowest are Lagoon `muted` on `soft` (4.8:1) and Lagoon `onAccent` on `accent` (4.9:1).
- White on every tracker `strong` colour passes, lowest 4.9:1 (Mood).
- **Fixed in the build** (this was a "fix before build"): the borders of unselected option buttons and text fields were about 1.8:1 against white (`edge` and `#E2B9A4`), and WCAG 2.2 asks for 3:1 for the visual boundary of a control. Text fields, outline buttons and unselected options on theme surfaces now use the `fieldBorder` token, and each tracker family has an `optionBorder` (in the standard set, its `strong` colour mixed with white). Both reach at least 3:1, and the theme tests check them.
- The mockups use real buttons, switches and labelled fields. In SwiftUI: option buttons get the selected trait, the share switches are toggles, the hero reads as one element, "Saved" and the undo toast are announced, and codes are read one character at a time.
- Colour is never the only signal: calendar marks differ by shape, and every category chip carries its name.
- A WCAG audit with assistive technology is still needed (see "Manual checks").

#### Motion

Not mocked. Built as proposed, within Req 11.4, 11.5 and 11.8 (`ThemeMotion.standard` in `Packages/CycleTheme/Sources/CycleTheme/Motion.swift`): logging 0.4 s, toast and sheet 0.25 s, small fades 0.2 s, taps instant, and a 0.4 s shake for a wrong passcode. Every duration is capped at 0.6 s, animations ease in and out with no springs, and Reduce Motion makes them instant. The design's proposal was:

- Logging: the hero content cross-fades to the "Day 1" state while the blob scales from 0.96 to 1, about 400 ms in total.
- Toast and bottom sheet slide in over about 250 ms.
- Option and switch taps change state at once, with haptic feedback.
- With Reduce Motion on, every change is instant.

#### Not designed yet

These had no mockup in the design round. Most are now built, following the Dusk system and the screens around them:

| Item | As built |
|---|---|
| Insights, in both states: averages, and "N more cycles needed" (Req 6) | `InsightsView` |
| Settings: word, themes, trackers, reminders, app lock, pause predictions, export, privacy summary, delete everything (Req 3.2, 7.2, 9, 10) | `SettingsScreen`, a sheet with its own pages. Viewer-only mode leaves out the tracker sections and export. |
| Lock screen shield and the task-switcher snapshot (Req 9.4, 9.5) | `LockScreenView`, `LockShieldView` and `SceneShield` (see `docs/app-architecture.md`) |
| Privacy summary screen (Req 9.9) | `PrivacySummaryView` |
| Delete everything: the confirmation and the offline "sharing has not ended yet" message (Req 9.7, 9.8, 9.10) | `SettingsDeleteConfirmView` and `SettingsDeleteProgressScreen` |
| Person detail: switches, preview after the invite, and remove person (Req 8.8, 8.9, 8.16) | `PersonDetailScreen` |
| "Stop all sharing" confirmation (Req 8.15) | A sheet from `CircleScreen` |
| The Viewer's first run, including "Couldn't connect yet" and "Remove this invite" on both waiting screens (Req 8.4, 8.12, 8.17) | `RecipientInviteScreen` |
| Sex drive, sexual activity, symptoms, physical activity, digestion and stool, and pregnancy test cards, with their colours, and adding a medication item (Req 3.1, 3.5, 3.8, 3.9) | The daily entry cards in `DailyEntryCards.swift`: sex drive, sexual activity and medication from 16 November, the other four at step 25e |
| The Kiroween costume theme (Req 7.9) | Designed in a later round in [`docs/costume-launch/`](../../../docs/costume-launch/README.md), and built as three variants plus Shuffle. Whether to offer it without blood imagery is still open. |

Still not designed:

- Dark appearance for all six themes (Req 11.6). The build ships provisional dark values, derived from the light tokens so that every contrast rule passes, with two known gaps (`accent` on the dark `card`, and the switch thumb on the dark `link`); see `Packages/CycleTheme/README.md`.
- Error states from the "Error Handling" table.
- Layout at the largest Dynamic Type sizes. Each screen has its own layout at accessibility text sizes, and several render tests check them, but none has been designed.

### Sharing Service API

| Call | Who | Answers |
|---|---|---|
| `POST /accounts` | anyone | `204`. Registers the signing key from `X-Key` and `agreementPub` from the body. Idempotent. |
| `POST /invites` | owner | `204`, also for an exact repeat from the same owner with the same `redeemHash` (see "Repeated writes"). The body carries `inviteId` and `redeemHash`. `409 duplicateId` for any other request with an id the service already holds. |
| `GET /invites/{id}` | owner or recipient | `200` with that party's view. The owner sees `state` and, while the invite is `bound`, the recipient's `agreementPub`, `bindMac` and `sealedName`. The recipient sees `state` and, once the invite is `active`, `grantId`, `wrappedKey` and `grantKeyMac`. The recipient can read an active invite for 30 days after approval, whatever the 7-day `expiresAt` says. The read checks that limit itself against the invite's `ttl`, and does not rely on TTL having deleted the item. The owner's read of an active invite has the same 30-day limit, so neither party can read an invite the other no longer can. Otherwise the generic invite error. |
| `POST /invites/{id}/redeem` | recipient | `204`, also for an exact repeat from the same recipient with the same `bindMac`, while the invite is `bound` and before `expiresAt`, or while it is `active` and within the 30 days after approval (see "Repeated writes"). Otherwise the generic invite error, which is the same for expired, used and unknown invites. The body carries `redeemKey`, `agreementPub`, `bindMac` and `sealedName`. |
| `POST /invites/{id}/reject` | owner | `204`, or the generic invite error, which includes a `bindMac` that does not match the invite's. The body carries the `bindMac` of the bind being rejected. |
| `POST /invites/{id}/approve` | owner | `204`, also for an exact repeat while the invite is `active` with the same `grantId` and `bindMac` (see "Repeated writes"). Otherwise the generic invite error, which includes a `bindMac` that does not match the invite's, `409 duplicateId` for a grant id already in use, or `413 tooLarge`. The body carries the `bindMac` of the bind the owner checked, `grantId`, `wrappedKey`, `grantKeyMac`, and the first copy as `blob` with its `seq`. |
| `DELETE /invites/{id}` | owner | `204`, or the generic invite error. This is "Decline", and it works on a pending or bound invite. |
| `PUT /grants/{id}/snapshot` | grant owner only | `204` stored. `409 staleSeq` with `current`, `403 notOwner`, `410 grantGone` or `413 tooLarge`. A grant the service doesn't hold also gets `410 grantGone`, because deleting a Viewer's account deletes the grants made to it. When more than one refusal applies, the first in this order wins: the body (`badRequest`, `tooLarge`), then `notOwner`, then `grantGone`, then `staleSeq`. An id that isn't a UUID gets `410 grantGone` before the body is read. Grant ids are random UUIDs, so telling `notOwner` from `grantGone` gives away nothing useful. |
| `GET /grants/{id}/snapshot` | grant Viewer only | `200` with the body `{"blob": "<base64url>"}` and an ETag. The body holds nothing else, because the `seq` is inside the sealed blob. `304` with the ETag when `If-None-Match` still matches (see "ETag and polling"). `204` with no body and no ETag in every empty case: revoked, removed, sharing stopped, owner being deleted, nothing uploaded, or not this caller's grant. |
| `DELETE /grants/{id}` | owner | `204`. Removes one person. Every caller gets `204` for every id, including someone who isn't the grant's owner, an unknown id and an id that isn't a UUID, and then nothing changes. One answer for everyone means the call can't be used to find out whether a grant id exists. |
| `DELETE /grants` | owner | `204`. Stops all sharing with a generation bump. |
| `DELETE /account` | anyone | `204`, including a retry after the purge. |
| `GET /privacy`, `GET /i`, `GET /.well-known/apple-app-site-association`, `GET /health` | public | Plain responses, with no signature needed: the privacy page, the invite landing page, the universal-links file and a health check. |

#### Request signing

Every call except the public routes is signed with the account's Ed25519 identity key. There are no sessions and no login.

- Headers: `X-Key` is the signing public key (its 32 raw bytes), `X-Time` is the time in Unix seconds, and `X-Sig` is the signature. `X-Key` and `X-Sig` are base64url without padding, like every binary value.
- The signed string is `METHOD\nPATH\nX-Time\nhex(SHA-256(body))`, joined with single line feeds. `PATH` has no query string, because the API uses none, and `SyncClient` puts ids in it in lower case. The service checks the signature against the path exactly as received, before it lower-cases anything. The hex is lower case. A call with no body hashes the empty string.
- The account id is `base64url(SHA-256(signingPub))`. The service derives it from `X-Key`, so it checks a signature without looking anything up.
- A time more than 5 minutes from the service's clock gets `clockSkew`, so the app can ask the user to check the phone's date and time.
- A replay inside the 5-minute window does no harm for every call but one, because every other write is conditional or safe to repeat. The exception is stop all sharing: a replayed `DELETE /grants` adds one to the generation again, which ends any grant approved since the original call. That is accepted. A replay needs a copy of the signed request, which TLS protects and nothing logs, and it can only end sharing, never start it or reveal anything. The owner's own retries are covered by a rule on the phone (see "Repeated writes").

#### Bodies, ids and expiry

- Bodies are JSON with camelCase fields. Binary values (keys, MACs, hashes, sealed names and blobs) are base64url without padding. Field names follow the stored fields in "Data Models", for example `inviteId`, `redeemHash`, `redeemKey`, `agreementPub`, `bindMac`, `sealedName`, `grantId`, `wrappedKey`, `grantKeyMac`, `blob` and `seq`.
- Invite and grant ids are random UUIDs made on the owner's phone. They travel in their text form, which `GrantID` already requires.
- Ids are lower case on the wire, in paths, bodies and responses. `UUID.uuidString` is upper case, so `SyncClient` lower-cases it before sending. The service lower-cases any id it receives before it uses it as a key, and every response uses lower case. The signature is checked against the path exactly as received, before any id in it is lower-cased (see "Request signing").
- `grantKeyMac` and the snapshot's associated data use the UUID's 16 raw bytes, like every id in `ShareCrypto`, so letter case does not affect them.
- The service refuses an id it already holds with `duplicateId`, except for an exact repeat (see "Repeated writes").
- The service sets the 7-day invite expiry from its own clock when the invite is created. The phone's clock plays no part in it.

#### Errors

Every error body is `{"error": "<code>"}`, with the code from this fixed list:

| Code | Status | When |
|---|---|---|
| `unauthorized` | 401 | A signature header is missing or malformed, or the signature does not verify. |
| `clockSkew` | 401 | `X-Time` is more than 5 minutes from the service's clock. |
| `badRequest` | 400 | The body is not valid JSON, or a field is missing, has the wrong type or decodes to the wrong length. |
| `notFound` | 404 | Unknown route. |
| `inviteUnavailable` | 404 | The generic invite error. Its status and body are identical, byte for byte, for unknown, expired, used and dead invites, for a refused invite event, and for a caller who is not a party to the invite. |
| `notOwner` | 403 | A snapshot write from an account that is not the grant's owner (Req 8.11). |
| `staleSeq` | 409 | The service holds a copy whose `seq` is at least as high. The body adds a `current` field with that `seq`. |
| `duplicateId` | 409 | An invite or grant id the service already holds, unless the request is an exact repeat of a write that succeeded (see "Repeated writes"). |
| `grantGone` | 410 | The grant is revoked or removed, the owner stopped all sharing, the owner's account is being deleted, or the service holds no such grant. |
| `tooLarge` | 413 | A blob over the size limit. |
| `internal` | 500 | Anything else. |

The client treats network failures, `429` (the API's throttling) and any `5xx` as retryable with backoff.

#### Size limit

- A blob longer than 393,244 bytes, after base64url decoding, gets `413 tooLarge`. That is 96 buckets of 4 KiB plus the 28-byte seal overhead. It keeps a copy's item under DynamoDB's 400 KB item limit.
- The same check applies to the first copy sent with approve. That copy is all empty, so a `413` there is only a service-side guard.
- On the phone, `413` maps to a new `SnapshotUploadOutcome.tooLarge`. The outbox drops the job, as it does for `notOwner`, so it does not retry forever. The next change to that person's view tries again. Neither person is told. This matches "Out of scope for the first version" in `requirements.md`.

#### Invite link

The link is `https://<api host>/i#<inviteId>.<token>`, with the token in base64url. The part after `#` never reaches a server, so neither the Sharing Service nor anything that logs URLs sees the token.

- `InviteLink` in `CycleStore` is the one place that makes and reads it. The owner's phone makes it from `SyncClient`'s `CreatedInvite`, with the invite id in lower case.
- The recipient's phone reads it strictly: `https`, this build's API host with no port or user, exactly `/i` with no query, and a fragment of a UUID and a base64url token of at least 16 bytes, joined by one `.`. It ignores anything else.
- The Associated Domains entitlement is `applinks:<api host>`, with `?mode=developer` in Debug builds only. `.onOpenURL` in `AppRootView` receives universal links and hands a valid link to the app composition, which holds it in memory only until a session can store it. A link for another build's host is ignored, so a Debug phone ignores production links and the reverse. There is no custom URL scheme.
- The Sharing Service serves the universal-links file at `/.well-known/apple-app-site-association` (app id `5T9HH2XGH7.co.larkwin.cycletracker`, path `/i`), and a plain install page at `/i`. [`docs/app-architecture.md`](../../../docs/app-architecture.md), "Invite links", traces the host from the xcconfig files to the entitlement and lists the tests that also hard-code it.

#### ETag and polling

- The ETag is the copy's `seq` in quotes, for example `"42"`. The Viewer's app sends it back in `If-None-Match`.
- `If-None-Match` matches when it is `*`, the ETag, the ETag's weak form (`W/"42"`), or a comma-separated list that holds one of them. A `304` carries the ETag, as HTTP asks.
- "Shared with me" polls every 15 seconds while it is open.
- The owner's invite screen polls `GET /invites/{id}` every 2 seconds while open, and the Circle tab and the recipient's waiting screen every 5 seconds, and once when the app opens, after any pending stop all sharing is sent. The recipient's poll at app open follows "Invite secrets". There is no push.

#### The writes that carry the rules

Expiry is checked inside each write's condition. TTL only cleans up later. The recipient's read of an active invite checks the invite's `ttl` itself (see `GET /invites/{id}`).

- Create (`POST /invites`): one `PutItem` on condition `attribute_not_exists`. It stores the invite as `pending`, with `expiresAt` set from the service's clock and `ttl` set to `expiresAt`. Every invite therefore has a `ttl`, so an invite that is still `bound` when it expires, for example after the recipient removed it from their phone, does not keep the recipient's key and sealed name on the service indefinitely. When the condition fails, the service reads the invite. If the caller is its owner and its `redeemHash` matches, the request is an exact repeat and answers `204`. Otherwise it answers `409 duplicateId`. Create does not check that the owner has registered an account: approve requires an active account at the expected generation, so an invite from an unregistered key can never become a grant, and TTL removes it after 7 days.
- Redeem: one `UpdateItem` on the invite, on condition that `state = pending AND expiresAt > :now AND redeemHash = :hash AND ownerId <> :rid`, where `:hash` is SHA-256 of the `redeemKey` sent and `:rid` is the caller. The invite's owner cannot redeem their own invite, because a grant never has the same account as its owner and its Viewer; the owner gets the generic invite error. It sets `bound` and stores the recipient's id and key, `bindMac`, `sealedName` and `GSI2PK = VIEWER#<recipientId>`, the `byViewer` key (see "Data Models"). The first redeem wins. When the condition fails, the service reads the invite. If it is `bound` to the caller with the same `bindMac` and `expiresAt` has not passed, or `active` with the caller as recipient and the same `bindMac` within the 30 days after approval, the redeem is an exact repeat and answers `204` (see "Repeated writes"). Otherwise it answers the generic invite error.
- Reject: on condition that the caller is the owner, the invite is `bound`, it has not expired and `bindMac = :bindMac`, where `:bindMac` is the `bindMac` sent in the body. That last condition stops a reject retried after a lost response from rejecting a newer bind the owner never checked. The update adds one to `failedBinds` and removes all of the recipient's data from the invite: `recipientId`, `recipientPub`, `bindMac`, `sealedName` and `GSI2PK`. The third rejection sets `dead`. Otherwise the invite goes back to `pending`, so the rejected recipient's next poll gets the generic invite error, and its phone offers to enter the code again (see "Invite flow").
- Decline (`DELETE /invites/{id}`): on condition that the caller is the owner, the invite is `pending` or `bound` and it has not expired, the invite becomes `dead`. Declining a `bound` invite also removes all of the recipient's data from the invite: `recipientId`, `recipientPub`, `bindMac`, `sealedName` and `GSI2PK`, as a rejected bind does.
- Approve: one `TransactWriteItems` that:
  - moves the invite from `bound` to `active`, on condition that the caller is the owner, it has not expired and `bindMac = :bindMac`, records `grantId` on it, and moves its `ttl` from `expiresAt` to 30 days after approval;
  - puts the grant, on condition `attribute_not_exists`, and its first copy;
  - runs a `ConditionCheck` that the owner's account is `active` and at the expected `generation`.

  The `bindMac` condition means a grant only ever goes to the bind the owner checked. When the transaction is cancelled, the service reads the invite. If it is `active`, the caller is its owner, and its `grantId` and `bindMac` match the request, the approve is an exact repeat and answers `204`. Otherwise the invite's own conditions win: when any of them fails, the answer is the generic invite error, even if the grant id is also taken, because an approve for a bind the owner didn't check can't succeed with any grant id. A cancelled transaction answers `duplicateId` only when the invite's conditions held and the grant id is taken. When the owner's account is not `active` at the expected generation, the answer is the generic invite error. A cancellation that none of the conditions explains answers `500 internal`.
- `PUT` a copy: one transaction. It updates the grant on condition that the caller is the owner, the grant is not revoked, `seq < :seq` and the generation matches, then puts the copy. A `ConditionCheck` on the owner's account goes in the same transaction. The service reads the grant and the owner's account first. A grant that no longer exists is `grantGone` for any caller; otherwise it refuses in the order `notOwner`, `grantGone`, `staleSeq`. When the transaction is cancelled anyway, it reads them again to choose among those answers, and answers `500 internal` when nothing in the state explains the cancellation.
- `GET` a copy: a strongly consistent `Query` on `GRANT#<id>`, which returns the grant and its copy together, plus a `GetItem` on the owner's account. Then `canRead` decides between the copy and the empty result.
- Remove one person (`DELETE /grants/{id}`): one transaction sets `revoked` on the grant, on condition that the caller is its owner, with a `ConditionCheck` that the owner's account is `active`. Then the copy is deleted. When the transaction is cancelled (another caller, an unknown grant, or an owner whose account is `deleting`), nothing changes, and the call still answers `204`. A repeat from the owner sets `revoked` again and deletes the copy again, so a retry finishes a removal whose copy delete failed.
- Stop all sharing (`DELETE /grants`): add one to the account's `generation`, on condition that the account is `active`, which kills every read at once. Then delete the copies of the grants found through `byOwner` that are now dead: revoked, made at an older generation, or whose grant item is gone. A grant's generation never changes after approve, so a grant approved just after the bump is live and keeps its copy. Deleting it would break that grant. Unprocessed deletes are retried with backoff. If some still remain, the call answers `500 internal`, and the phone's retry finishes them. While the account is `deleting`, or when there is no account, nothing changes, and the call still answers `204`. Reads have already stopped, and the account's purge deletes the grants anyway.
- `DELETE /account`:
  1. Set `status = deleting`, which kills reads at once.
  2. Delete the invites, grants and copies found through `byOwner` and `byViewer`, retrying unprocessed items. Then query both indexes again and delete anything new, until both come back empty, for up to 3 more passes (see "Delete everything" for what can still escape).
  3. Delete the account.

  A call that finds no account, including a retry after the purge, still runs step 2, then answers `204`. The signature has already been checked against `X-Key`, so the caller holds that key. Step 2 then deletes anything still tied to it, such as an invite the key created or redeemed before it registered, which neither call requires an account for. Deleting everything tied to the key is what the privacy promise asks.

#### Repeated writes

`POST /invites`, redeem and approve answer `204` when they repeat a write that already succeeded, from the same caller with the same content:

- a repeat `POST /invites` from the same owner with the same `redeemHash`;
- a repeat redeem from the same recipient with the same `bindMac`, while the invite is `bound` or `active`, within the limits below;
- a repeat approve while the invite is `active` with the same `grantId` and `bindMac`.

Anything else that finds the id taken still gets `duplicateId` or the generic invite error. After an error or a timeout, the app retries the same call, with no lookup first. Every write stays safe for the phone to repeat. For stop all sharing, that depends on the first of the phone-side rules below.

A repeat redeem has two limits:

- While the invite is `bound`, it answers `204` only before `expiresAt`. A recipient who enters the same code again after a `bound` invite expired gets the generic invite error, instead of returning to the waiting screen and getting that error from every poll.
- While the invite is `active` with the same recipient and `bindMac`, it answers `204` only within the 30 days after approval. A recipient whose redeem response was lost while the owner approved still gets `204`, keeps its invite secrets and receives the grant key from its next poll.

A repeated reject is not recognised. It finds the invite `pending`, `dead` after a third rejection, or `bound` to a newer redeem with a different `bindMac`, and gets the generic invite error. Because a reject must match the invite's `bindMac`, the repeat never rejects that newer bind. The owner's phone keeps its invite secrets, and the next poll of `GET /invites/{id}` decides (see "Invite secrets").

Four more rules apply on the owner's phone. None of them changes an answer from the service.

- A retried stop all sharing (`DELETE /grants`) adds one to the generation again, which would end any grant approved between the two calls. So the owner's phone sends no approve while a `DELETE /grants` is unconfirmed, that is, sent but not yet answered `204`. It sends any approve it held once `DELETE /grants` answers `204`. Each account is one phone, so nothing else can approve in between. The phone stores an unconfirmed `DELETE /grants` before it sends it, in `settings.stop_all_pending_since`, so the rule survives a relaunch: after a relaunch it sends `DELETE /grants` again before any approve.
- An approve is an exact repeat only with the same `grantId`. So the owner's phone makes one grant id per bind, that is, per invite and `bindMac`, and stores it with the Circle member, in `circle_member.grant_id` and `grant_bind_mac` with the status `bound`, before the first approve is sent. Every retry of that approve, after an error, a timeout or a relaunch, sends the same id. A new id is made only for a different bind, or after `duplicateId`. A poll that finds the invite `active` after an approve whose answer never arrived makes the member active with the stored grant id.
- When the response to an upload that succeeded is lost, the retry gets `409 staleSeq` with `current` equal to the `seq` it sent. `SyncClient` treats that answer as stored. Only the owner's phone writes a grant's copies, and its `seq` only goes up, so the copy the service holds is the one just sent.
- The outbox sends at most one upload per grant at a time, and sends a retry only after the previous attempt has answered or timed out. When two uploads to the same grant overlap, the one whose transaction is cancelled can get `500 internal`. With this rule, an overlap needs a retry to meet an attempt that timed out on the phone but is still running on the service.

#### Compatibility

Once a build with sharing reaches testers, the service must keep accepting the request formats of every installed build.

## Data Models

### On device (SQLCipher)

| Table | Columns |
|---|---|
| `day_entry` | `day` (PK), `bleed_flow` (null, spotting, light, medium, heavy; null means no flow was given; a row exists only for a bleed day), `has_bleed` bool (1 on every row the store writes), `origin` (user, onboarding), `updated_at` |
| `tracker_def` | `id`, `builtin_kind`, `enabled`. For a built-in tracker `id` equals `builtin_kind`; `name` and `icon` wait for custom trackers. One row per built-in tracker. The symptoms, digestion and stool, physical activity and pregnancy test rows come from a later migration (v9), on with symptoms only, so stores made before it get those trackers with their defaults |
| `tracker_value` | `(tracker_id, day)` PK, `value`. A one-choice tracker stores the option's raw value. A several-choice tracker (mood, symptoms, physical activity, discharge, digestion and stool) stores a JSON array of raw values in option order, never empty. Discharge was one choice before; a stored bare value still reads as a one-item selection, so no migration rewrites it. For sexual activity the row is a yes, `{"tags":[...]}` with optional user-defined tags and, when any are picked, `"choices":[...]`, or a No, `{"happened":false,"tags":[]}`, which records that it didn't happen and has no choices (Req 3.5) |
| `medication_item` / `medication_taken` | item `name` and `position`; `(item_id, day)` |
| `note` | `id`, `day`, `text`, `shareable` bool (default false), `position` |
| `pause_span` | `from_day`, `to_day` (null while open) |
| `settings` | period word, name, pronouns, theme, `costume_last_pick` (the costume variant Shuffle picked at the last cold launch, as a theme id, so the next launch picks a different one; null until Shuffle first picks), reminder settings, typical length, `offer_state`, `app_lock_enabled` and `biometrics_enabled` (always 0: nothing sets or uses them; the app lock's state lives only in the Keychain, and the export takes it from `AppLock`), `onboarding_completed_day`, `app_mode`, `later_hidden_from` and `later_hidden_to` (unused since step 25c), `stop_all_pending_since` (set before `DELETE /grants` is sent, cleared once it answers `204`; see "Repeated writes") |
| `circle_member` | `id`, `label` (local only), `grant_id`, `grant_bind_mac` (the `bindMac` of the bind `grant_id` was made for; see "Repeated writes"), `categories` bitset, `position`, `status` (invited; bound, once a grant id is stored for an approve; active, once approve answered `204`) |
| `invite_local` | One row per open invite, on the owner's phone and on the recipient's phone: `invite_id` (PK), `role` (owner, recipient), `member_id` (owner only: the Circle member the invite is for), `redeem_accepted` (recipient only: the redeem answered `204`, and no poll has dropped the code since). It holds no secrets and no expiry (see "Invite secrets" below). |
| `viewer_connection` | `connection_id`, `grant_id`, `owner_display` (last known name and word, kept after the snapshot is cleared), `cache_blob` (the sealed blob exactly as the service returned it), `last_synced_at`, `last_seq`, `position` |
| `outbox` | `grant_id` (PK, so jobs coalesce), `reason`, `enqueued_at`, `revision` (bumped by each change folded into the job; a flush removes the job only if the revision it read is unchanged) |
| `grant_upload` | `grant_id`, `last_seq` (the last snapshot `seq` used, written before each upload and never lowered; rows are never deleted), `uploaded_digest` (digest of the last projection the service accepted) |
| `viewer_reminder` | `connection_id` (at most one row per connection, deleted with it), `is_on`, `days_before`, `hour`, `minute`, `custom_text` (see "Viewer reminders") |
| `delete_intent` | Not a table: a JSON file, `Application Support/delete-intent.json`, holding `hasAccount` and `phase` (see `docs/security-model.md`) |

Keychain items, all under the service `CycleTracker.secrets` with `WhenUnlockedThisDeviceOnly`: `db_key`; the identity private keys `identity_signing_key` and `identity_agreement_key`; `grant_key.<grant id>`, one per grant (owner side) or per connection (viewer side); the app lock's `passcode_hash`, `passcode_attempts` and `biometrics_state`; and `invite.<invite id>`, one per open invite. `docs/security-model.md` lists when each is created and deleted.

Invite secrets:

- Each phone keeps one Keychain item per open invite, `invite.<invite id>`, holding the invite token and the code. When the phone needs the invite keys, it derives them from these with `deriveInviteKeys` and keeps them in memory only, because `InviteKeys` is made only by that function. `redeemKey` and `redeemHash` are derived from the token.
- The owner's phone needs the keys to check `bindMac`, open `sealedName` and make `grantKeyMac`. It needs the token to rebuild the link and `redeemHash` if `POST /invites` has to be sent again. It deletes the Keychain item and the `invite_local` row once approve answers `204`, which includes the `204` for an exact repeat, after a decline, when the invite answers with the generic invite error, or when the owner removes the person the invite is for or stops all sharing. Removing a person declines their invite first when the service can be reached, and deletes the secrets whatever the decline got. A reject that gets the generic invite error is the exception: it may be the retry of a reject that succeeded, so the phone keeps the item and the row, and the next poll of `GET /invites/{id}` decides.
- The recipient's phone needs the token for `redeemKey`, and the keys for `bindMac`, `sealedName` and the `grantKeyMac` check. When its waiting screen gets the generic invite error from a poll, it keeps the token and drops only the entered code, so the recipient can enter the code again. It deletes the Keychain item and the `invite_local` row once the `grantKeyMac` check has run (after storing the grant key, if the check passed), when a redeem itself gets the generic invite error, or when the recipient taps "Remove this invite" on a waiting screen. A poll that gets the generic invite error does not delete them.
- The recipient's phone records that its redeem was accepted: `invite_local.redeem_accepted` is set on the redeem's `204` and cleared when a poll drops the code. Its Keychain item also keeps the display name the redeem sent. At app open, an invite with an accepted redeem is polled. One without it, with a code and display name stored, has its redeem sent again, because its redeem may never have reached the service, and a poll would then get the generic invite error and drop a code that may be right. One with no code waits at code entry, and nothing is sent.
- Neither phone stores the expiry. The service sets it from its own clock, and `GET /invites/{id}` does not return it to either party, so a phone learns that an invite has expired only from the generic invite error.

### On the service (ciphertext and metadata only)

One DynamoDB table holds everything:

- String keys `PK` and `SK`, billed on demand.
- Two secondary indexes: `GSI1` (`byOwner`, on `GSI1PK`) and `GSI2` (`byViewer`, on `GSI2PK`).
- TTL on the `ttl` attribute. Expiry is enforced inside each write's condition, and TTL only cleans up later.
- Point-in-time recovery is off, so deleted ciphertext is not kept for up to 35 days.
- The table is retained if the stack is deleted.

| Item | PK | SK | What it holds | Indexes |
|---|---|---|---|---|
| Account | `ACCOUNT#<id>` | `META` | `signingPub`, `agreementPub`, `status` (`active`, `deleting`), `generation` | — |
| Invite | `INVITE#<id>` | `META` | `ownerId`, `redeemHash`, `state` (`pending`, `bound`, `active`, `dead`), `failedBinds`, `expiresAt`, the recipient's id and key (`recipientId`, `recipientPub`), `bindMac`, `sealedName`, `grantId`, `ttl` (create sets it to `expiresAt`, approve moves it to 30 days after approval, and the recipient's read of an active invite checks it) | `GSI1PK = OWNER#<ownerId>`, and `GSI2PK = VIEWER#<recipientId>` while the invite is `bound` or `active` |
| Grant | `GRANT#<id>` | `META` | `ownerId`, `viewerId`, `wrappedKey`, `grantKeyMac`, `revoked`, `generation`, `seq`, `etag` | `GSI1PK = OWNER#<ownerId>`, `GSI2PK = VIEWER#<viewerId>` |
| Copy | `GRANT#<id>` | `SNAPSHOT` | `blob` (the sealed, padded snapshot), `seq`, `updatedAt` | — |

- The account id is `base64url(SHA-256(signingPub))`.
- The Invite item carries `GSI2PK` while it is `bound` or `active`, because deleting an account also deletes the invites it redeemed, including those never approved, and the service needs a way to find them. A rejected bind, and a decline of a `bound` invite, remove all of the recipient's data from the invite: `recipientId`, `recipientPub`, `bindMac`, `sealedName` and `GSI2PK`. Otherwise an invite that is no longer bound to that recipient could keep its key and sealed name where deleting that recipient's account cannot find them.
- Binary values (keys, MACs, hashes, sealed names and blobs) are stored as DynamoDB binary. As base64url text, a blob at the size limit would push its item past the 400 KB limit.
- Times (`expiresAt`, `ttl` and the copy's `updatedAt`) are stored as Unix seconds, because DynamoDB TTL needs them. They are only stored, never sent, so their format is not part of the contract.

Not present on the service, by design: labels, category settings, names, pronouns, period word, any log value, the invite token and the invite code.

### Export schema

`{ "version": 2, "days": [...], "trackers": [...], "trackerValues": [...], "medications": [...], "notes": [...], "pauses": [...], "settings": {...}, "circle": [{ "label", "categories" }] }`. The CSV export has 25 fixed columns, and its `record` column says what each row holds: one `version` row, one `day` row per day with a column per tracker, then `tracker`, `medication`, `pause`, `setting` and `circle` rows. It uses RFC 4180 quoting for commas, quotes and newlines. The full layout is documented on `ExportCodec.encodeCSV`. Version 2 adds the symptoms, physical activity, digestion and stool, pregnancy test and sexual activity choice columns, writes discharge as a list, and orders trackers as the daily entry does. Every tracker is exported, the pregnancy test included: the file is the user's own. The app has no import, so it reads only the current version.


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

For any ledger and any operation that removes access or switches a category off, the grant ledger's effects for that operation contain no notice addressed to the affected Viewer. The only effect a Viewer can get is `GrantEffect.silentDataChanged`, a data-changed signal with no content, and it is the same for a removal as for a category change.

**Validates: Requirements 8.16**

### Property 28: Viewer cache follows the last sync

For any sequence of sync-success, sync-empty and offline events, the cached snapshot is visible exactly when the last online sync returned a snapshot, and `lastSyncedAt` equals the time of the last successful sync, where a sync-empty event counts as successful. Offline events never change either value. The connection and the owner's last known name stay listed after a sync-empty event. A sync-success whose `seq` is lower than the last accepted one, or equal to it when that snapshot is no longer held, is a replay and changes nothing.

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
| The service answers `clockSkew` | The phone's clock is more than 5 minutes off. Ask the user to check the phone's date and time. Local features are unaffected, and sharing calls retry with backoff. |
| An upload gets `tooLarge` | The outbox drops the job, as it does for `notOwner`, so it does not retry forever. The next change to that person's view tries again. Neither person is told. |
| Viewer sync returns empty for a known connection | Delete cache and grant key. Keep the connection listed under its last known name. Show the same empty card as "nothing shared". No explanation. |
| Viewer offline | Show cached data marked with the last-synced time (Req 12.3). |
| Snapshot fails to open (tamper, wrong key) | Discard it. Keep showing the previous cache. Retry on the next sync. Do not tell the Viewer anything that distinguishes this from "nothing shared". |
| Snapshot `seq` older than last seen | Ignore it. This blocks replay by the service. The same `seq` is accepted only while that snapshot is still held, so after an empty result only a higher `seq` is accepted. |
| Invite expired, used or unknown | One generic "This invite can't be used" screen when a redeem gets the generic invite error. A waiting screen that gets it after an accepted redeem shows "Couldn't connect yet" instead, with a way to enter the code again and a "Remove this invite" button (see "Wrong invite code"). |
| Wrong invite code | Recipient: the redeem is accepted, then the waiting screen gets the generic invite error and shows "Couldn't connect yet. Check the code with the person who invited you, then enter it again.", with a way to enter the code again and a "Remove this invite" button. The phone keeps the token and drops the code. "Remove this invite" deletes the invite's Keychain item and `invite_local` row on the phone, returns the recipient to where they started, and does not contact the service. On a phone with nothing else on it, such as a new install made only to accept this invite, it leads to the start screen a new install shows, and nothing else on the phone changes. Owner: asked to reject the bind. After three rejected binds the invite is dead, the owner is told to make a new one, and the recipient's next redeem gets "This invite can't be used". |
| Invite redeemed on a device that reports the MAC invalid | Owner sees "Couldn't confirm this person" with a reject button. |
| The Viewer's `grantKeyMac` check fails | Handled like any failed invite: the generic "This invite can't be used" screen. The grant key is not unwrapped, and nothing is stored. |
| Lost response on creating, redeeming or approving an invite | The app retries the same call. An exact repeat of a write that succeeded answers `204`, so the retry reads as success (see "Repeated writes"). |
| Recipient opens the app more than 30 days after approval | `GET /invites/{id}` answers with the generic invite error, so the recipient never receives the grant key. The waiting screen shows "Couldn't connect yet" with a "Remove this invite" button, and entering the code again gets "This invite can't be used". The owner's Circle still shows the person as connected. This is accepted for the first version: the owner can remove the person and invite them again. |
| Delete: local cleanup is interrupted | The database key is already destroyed, so no data is readable. Show "Finishing deletion" and retry the cleanup on every launch from the persisted intent. |
| Delete: server step fails or the device is offline | Show no data. Say that the phone is erased and sharing has not ended yet, and retry with backoff until it does (Req 9.10). |
| Database file present but its key is missing (restored from a backup) | The file is unreadable by design. Delete it and start as a fresh install. The privacy summary already says data cannot be recovered (Req 9.9). |
| Keychain items present but no database (app reinstalled) | Detect the first launch after install and delete the leftover keys before anything else runs. |
| Passcode attempts fail repeatedly | Escalating delay. Biometric fallback remains. There is no recovery path, and the privacy summary says so. |
| Biometrics change or are unavailable | Fall back to the passcode. |
| Time zone or clock change | Days are civil dates. A device date earlier than the latest logged bleed makes new bleeds on dates after it still valid, and `derive` takes the date as input, so it stays deterministic. |
| Export file errors | Export writes to a temporary file and shows a system share sheet. Failure shows a plain error and leaves the data untouched. The first version has no import. |

## Testing Strategy

Property-based testing applies to `CycleCore` and `ShareCrypto`, which are pure and data-heavy. It does not apply to the UI, the Keychain, OS notifications, the real service or network, so those use example, snapshot and integration tests.

### Property-based tests

- Library: SwiftCheck, hosted in the XCTest target of the `CycleCore` package. We will not write a property-testing framework ourselves.
- Each correctness property above, except the deferred Property 13, is implemented by exactly one property test.
- Each test runs at least 100 iterations (`maxSuccessfulTests: 100`, and 500 for Properties 1, 2, 9 and 26).
- Each test carries a comment tag in this form: `// Feature: we-want-to-build-an, Property N: <property text>`.
- Generators: day sets with gaps, long runs, ten-year spans and empty sets; pause spans that overlap, touch and miss cycles; arbitrary Unicode strings for words, names, labels and notes, including words like "the" and "cycle"; ledger operation sequences; event sequences with failures for the invite, viewer cache and delete state machines.
- Reference models: Properties 12, 24, 26, 28 and 33 compare the implementation to an obviously correct, simple model.
- The state machines in Properties 24, 26, 28 and 33 run as pure reducers, so the tests need no network. For Properties 24, 26 and 33 the service implements the same transitions with conditional writes, and its tests replay the same transition tables (`fixtures/transitions/`) against it, so the client reducers and the service are checked against one source. Property 28 (the Viewer cache) is client-only and has no shared fixture.

### Unit and example tests

- The word screen offers period, bleed and a typed word, preselects "bleed", and refuses "cycle" in any letter case (Req 1.8, 1.11).
- Onboarding is four screens at most, offers skip on every question, asks no excluded questions, and starts with no prediction (Req 1.1 to 1.4, 1.6, 1.8).
- Copy lint over the whole catalogue: no banned gendered terms, no streak or guilt wording, no diagnosis, no "fertile" or "ovulation", "pregnan" appears only in the "More reasons" list and in the pregnancy test tracker's own strings (its name, its choices and its Settings row), and nothing prompts anyone to take a test (Req 1.2, 1.3, 4.6, 6.3, 6.4, 7.1, 7.5, 11.9).
- Defaults: sex drive, sexual activity, digestion and stool, physical activity and the pregnancy test are off, and symptoms is on; default theme is not pink; at least four themes; no heart, flower or figure symbols in the allow-list (Req 3.8, 7.3, 7.4).
- Calendar mark shapes are pairwise distinct (Req 5.2).
- Theme tokens: in all six neutral themes every text and background pair is at least 4.5:1, white on every tracker `strong` colour is at least 4.5:1, and the borders of fields and unselected options are at least 3:1 (Req 11.7).
- Viewer cards: with a network path, a card shows the checking state until the first sync completes (Req 12.4).
- The privacy summary is at most 200 words and contains the lost-phone statement. The delete dialog contains "cannot be undone" (Req 9.8, 9.9).
- Animation constant is at most 0.6 s, and Reduce Motion disables it (Req 11.4, 11.5). Start-up animations are excluded and have their own checks (Req 11.10).
- Navigation has exactly four destinations, and the Circle list is two taps from Today (Req 8.14, 11.3).
- Ten years of data derives in under 50 ms on a mid-range device. Logging a tap updates the visible state in under 100 ms (Req 11.8).
- Service authorization: a Viewer `PUT snapshot` returns 403 (Req 8.11).

### Integration tests

- A Swift integration test runs two `SyncClient`s, each with its own keys, against the deployed dev stack `SharingDev`: invite, redeem and approve; upload and fetch a snapshot; remove the person and expect the empty result; stop all sharing; and delete the account. It is skipped unless `SHARING_DEV_URL` is set, so routine `swift test` runs stay offline (Req 8.4, 8.9).
- The service's own tests replay every fixture scenario in `fixtures/transitions/` whose `appliesTo` includes `service` against the handler with DynamoDB Local, including the concurrent steps and the injected faults. They include the test that a Viewer's `PUT /grants/{id}/snapshot` returns `403` (Req 8.11).
- Revocation of an offline Viewer: data stays visible with the last-synced time, then clears on reconnect (Req 12.3).
- Revocation with the app in the background, through the background refresh task, is verified as best effort and is not a pass criterion.
- Delete in airplane mode makes the data unreadable at once and ends sharing after reconnecting. Delete with a forced server failure shows no data and retries. Delete with a forced local cleanup failure retries on relaunch. Kill the app at each step (Req 9.7, 9.10).
- Network allow-list: the app contacts only the Sharing Service host, and no analytics or advertising SDK is linked (Req 9.3).
- Fresh install in viewer-only mode shows no tracking screens and creates no `LogStore` (Req 8.12).
- Airplane mode: logging, calendar, insights and predictions all work (Req 12.1).

### UI tests

`CycleTrackerUITests` drives the running Debug app on a simulator with XCUITest, and CI runs it on every pull request. Each test starts as a new install (`-UITestReset`), and takes its labels from the copy catalogue. `docs/ui-conventions.md`, "UI tests", has the details.

- Onboarding: four screens, every question skipped, ending on Today with no prediction (Req 1.1 to 1.6).
- Logging: log today, undo, log again (Req 2.1, 2.7).
- Navigation: the four tabs and Settings from Today (Req 8.14, 11.3).
- App lock: with a passcode set, leaving and returning shows the lock and nothing behind it, until the passcode (Req 9.4, 9.5).
- Delete everything: confirmation, then the start screen of a new install (Req 9.7, 9.8).
- An Xcode accessibility audit of nine screens. It reports only, until the issues it found are tidied up (Req 11.7).

### Manual checks

- WCAG 2.2 AA: contrast, touch target size and VoiceOver labelling need an audit with assistive technology and an accessibility specialist. Automated Xcode accessibility audits catch only part of this (Req 11.7).
- Timing of a full daily entry under 15 seconds, measured with real users on the entry flow only (Req 11.2).
- Home screen fits without scrolling at the default text size and at larger sizes (Req 11.1).
- A two-simulator test on the Release build of the full share, remove, stop-all and offline-delete flows, including that a removed Viewer's copy clears within one minute with the app in the foreground (Req 8.9), followed up on a real iPhone for what a simulator can't show: links tapped in other apps, airplane mode, Face ID, reminders on the lock screen and background updates.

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

### Settled on 19 November 2026

Diya and Ian settled the Sharing Service contract after a review of the sharing flow. Each answer is folded into the sections named below. `docs/sharing-service/sharing-service-aws-build-plan.md` records the discussion.

| Subject | Answer | Folded into |
|---|---|---|
| The Viewer checks the grant key came from the owner | Yes. Approve carries `grantKeyMac`, and the recipient's phone checks it in constant time before it unwraps or stores the grant key. | Invite flow, ShareCrypto, Sharing Service API, Data Models, Error Handling |
| Redeem without the invite token | Yes. Both phones derive `redeemKey` from the token, the service stores only `redeemHash`, and the token never reaches the service. | Invite flow (including Residual risk), ShareCrypto, Sharing and encryption |
| Copies over the size limit | Out of scope for the first version. A blob over 393,244 bytes gets `413 tooLarge`, and the outbox drops the job. | Sharing Service API, "Size limit"; Error Handling |
| Request bodies | JSON with camelCase fields, and binary values in base64url without padding. | Sharing Service API, "Bodies, ids and expiry" |
| Request signing | Ed25519 over method, path, time and body hash, with a 5-minute window, `clockSkew` for a clock that is off, and no sessions. | Sharing Service API, "Request signing"; Sharing and encryption |
| Ids and expiry | The owner's phone makes random UUIDs, the service refuses duplicates, and the service sets the 7-day expiry from its own clock. | Sharing Service API, "Bodies, ids and expiry" |
| Invite link | `https://<api host>/i#<inviteId>.<token>`, so the token stays in the part no server receives. | Sharing Service API, "Invite link" |
| ETag and polling | The ETag is the copy's `seq` in quotes. "Shared with me" polls every 15 seconds, the owner's invite screen every 2 seconds (changed from 5 on 26 November 2026), the Circle and the recipient's waiting screen every 5 seconds, and open invites once at app open. | Sharing Service API, "ETag and polling" |
| Errors | `{"error": "<code>"}` from a fixed list, with one generic invite error that is identical for every unusable invite. | Sharing Service API, "Errors" |
| Deleting an account | It deletes everything tied to the account, including grants made to it and invites it redeemed that were never approved. | Delete everything; Sharing Service API, "The writes that carry the rules" |
| Push, sessions and device tokens removed | All removed from the first version. Every request is signed instead, and Viewers poll. | Architecture, Sharing and encryption, Revocation and offline Viewers, Data Models, Error Handling, Testing Strategy |
| Service versions | Exact versions in `package.json` with a lockfile, and Node 24 in `.nvmrc`. | Architecture |
| Compatibility with installed builds | Once a build with sharing reaches testers, the service keeps accepting the request formats of every installed build. | Sharing Service API, "Compatibility" |
| Repeated writes | `POST /invites`, redeem and approve answer `204` for an exact repeat of a write that succeeded, from the same caller with the same content, and the app retries with no lookup first. | Sharing Service API (call table, "Errors", "The writes that carry the rules", "Repeated writes"); Data Models, "Invite secrets"; Error Handling |
| Invite index | The Invite item carries `GSI2PK = VIEWER#<recipientId>` while it is `bound` or `active`. A rejected bind, and a decline of a `bound` invite, remove `GSI2PK` from the invite with the rest of the recipient's data. | Sharing Service API, "The writes that carry the rules"; Data Models |
| Letter case of the body hash | The body hash in the signed string is lower-case hex. | Sharing Service API, "Request signing" |
| Letter case of ids | Ids are lower case on the wire, and the service checks the signature against the path as received, before it lower-cases anything. | Sharing Service API, "Request signing" and "Bodies, ids and expiry" |
| Body field names | Confirmed as listed: `inviteId`, `redeemHash`, `redeemKey`, `agreementPub`, `bindMac`, `sealedName`, `grantId`, `wrappedKey`, `grantKeyMac`, `blob` and `seq`. | Sharing Service API (call table, "Bodies, ids and expiry") |
| What a recipient sees after a rejected bind | "Couldn't connect yet" with a way to enter the code again and a "Remove this invite" button. The phone keeps the token, drops the code, and deletes the invite secrets only once the `grantKeyMac` check has run, when a redeem itself gets the generic invite error, or when the recipient taps "Remove this invite". | Invite flow; Viewer-only mode; UI, "Not designed yet"; Data Models, "Invite secrets"; Error Handling |
| How long a recipient has to pick up an approved connection | 30 days after approval, checked by the read itself. After that the recipient gets the generic invite error, and the owner's Circle still shows the person as connected. | Sharing Service API (call table, "The writes that carry the rules"); Data Models; Error Handling |
| Limits on a repeated redeem | A repeat redeem answers `204` while the invite is `bound` only before `expiresAt`, and while it is `active` with the same recipient and `bindMac` only within the 30 days after approval. | Sharing Service API (call table, "The writes that carry the rules", "Repeated writes") |
| Clearing the recipient after a reject or decline | A rejected bind, and a decline of a `bound` invite, remove `recipientId`, `recipientPub`, `bindMac`, `sealedName` and `GSI2PK` from the invite. | Invite flow; Sharing Service API, "The writes that carry the rules"; Data Models |
| A reject that gets the generic invite error | The owner's phone keeps its invite secrets, and the next poll of `GET /invites/{id}` decides. | Sharing Service API, "Repeated writes"; Data Models, "Invite secrets" |
| Remove this invite | Both of the recipient's waiting screens have a "Remove this invite" button that deletes the invite's Keychain item and `invite_local` row on the phone, returns to where the recipient started, and does not contact the service. | Invite flow; Viewer-only mode; UI, "Not designed yet"; Data Models, "Invite secrets"; Error Handling |
| A reject or approve names the bind | Reject and approve carry the `bindMac` of the bind the owner checked, and the write's condition requires it to match the invite's `bindMac`, so a grant only ever goes to the bind the owner checked. A mismatch gets the generic invite error. | Invite flow (diagram and "Recipient binding"); Sharing Service API (call table, "The writes that carry the rules", "Repeated writes") |
| Every invite has a ttl | Create sets `ttl` to `expiresAt`, and approve moves it to 30 days after approval, so no invite keeps a recipient's key and sealed name on the service indefinitely. | Sharing Service API, "The writes that carry the rules"; Data Models (Invite row) |
| Where Remove this invite leads on a new install | On a phone with nothing else on it, such as a new install made only to accept this invite, it leads to the start screen a new install shows, and nothing else on the phone changes. | Invite flow; Viewer-only mode; Error Handling ("Wrong invite code") |

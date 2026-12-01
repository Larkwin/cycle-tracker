# Sharing protocol

What goes over the wire between the app and the Sharing Service, and how it is encrypted, down to the byte. It is for anyone building a compatible client or changing the format, and for reviewers checking the privacy claims.

As built on 28 November 2026. The reasons behind each choice are in [`design.md`](../.kiro/specs/we-want-to-build-an/design.md): "Sharing and encryption", "Invite flow", "ShareCrypto" and "Sharing Service API". That last section is the full API (every call, answer and error). This page doesn't repeat it.

The reference code:

- `Packages/CycleCore/Sources/CycleCore/ShareCrypto.swift`: every primitive below.
- `Packages/CycleCore/Sources/CycleCore/ViewerSnapshot.swift` and `Projection.swift`: the snapshot.
- `Packages/CycleStore/Sources/CycleStore/SyncClient.swift`, `SharingIdentity.swift` and `InviteLink.swift`: requests, signing and the invite link.
- `Services/sharing/src/`: the service.

## Conventions

- Every binary value on the wire (keys, MACs, hashes, sealed names, blobs) is **base64url without padding**. Both sides refuse padding and any spelling that doesn't encode back to itself (`decodeBase64url` in `Services/sharing/src/http.ts`, `Base64URL` in `SharingIdentity.swift`).
- Bodies are JSON objects with camelCase fields. A call with no body must send none.
- Ids are random UUIDs made on the owner's phone, **lower case** on the wire. The service lower-cases any id before using it.
- Inside crypto inputs, an id is the UUID's 16 raw bytes (`id.uuid`), in the order of its text form. Letter case plays no part.
- `||` below means byte concatenation.
- Every key and hash is 32 bytes unless stated.

## Keys

| Key | What it is | Where it lives |
|---|---|---|
| Identity signing key | Ed25519. Its public key is the account. | Keychain, this device only |
| Identity agreement key | X25519. Grant keys are wrapped to its public key (`agreementPub`). | Keychain, this device only |
| Account id | `base64url(SHA-256(signingPub))`. The service derives it from `X-Key`. | Nowhere: always derived |
| Grant key | 256 random bits, one per grant (`ShareCrypto.makeGrantKey`) | Keychain on the owner's phone and the Viewer's phone |
| Invite token | 16 random bytes (`InviteSecrets.makeToken`). Must be at least 16 bytes (`ShareCrypto.minimumInviteTokenByteCount`). | Keychain on both phones while the invite is open. Never sent to the service. |
| Invite code | 8 symbols from `23456789ABCDEFGHJKLMNPQRSTUVWXYZ`, 40 random bits, shown as `XXXX-XXXX` (`InviteSecrets.makeCode`) | Keychain on both phones while the invite is open |

## Request signing

Every call except the public pages (`/health`, `/privacy`, `/i`, `/.well-known/apple-app-site-association`) carries three headers:

- `X-Key`: the 32-byte Ed25519 signing public key, base64url without padding.
- `X-Time`: Unix seconds, as decimal digits.
- `X-Sig`: the 64-byte Ed25519 signature, base64url without padding, over `METHOD\nPATH\nX-Time\nhex(SHA-256(body))`.

Details:

- The hex is lower case. A call with no body hashes the empty string.
- `PATH` has no query string and is signed exactly as sent. The client sends ids in lower case.
- The service checks the signature first, then the time. A bad signature gets `401 unauthorized`. A good signature more than 300 seconds from the service's clock gets `401 clockSkew`.
- There are no sessions.

design.md "Request signing" has the same rules and the replay analysis. The code is `RequestSigner` in `SharingIdentity.swift` and `authenticate` in `Services/sharing/src/auth.ts`.

## Invite secrets

### Code normalisation

`ShareCrypto.normalizedInviteCode`: remove whitespace and `-`, upper-case, then Unicode NFC. So `abcd-efgh` and `ABCDEFGH` are the same code. An empty result is refused (`invalidInviteCode`).

### Invite keys

`ShareCrypto.deriveInviteKeys(token:code:)`:

1. `ikm = PBKDF2-HMAC-SHA256(password = UTF-8(normalised code), salt = token, iterations = 600,000, length = 32)`.
2. Three keys from `ikm` with HKDF-SHA256, an empty salt and 32 bytes of output each:

| Key | HKDF info | Used for |
|---|---|---|
| `macKey` | `CycleCore.ShareCrypto.inviteMAC.v1` | `bindMac` |
| `nameKey` | `CycleCore.ShareCrypto.inviteName.v1` | `sealedName` |
| `grantKeyMacKey` | `CycleCore.ShareCrypto.grantKeyMAC.v1` | `grantKeyMac` |

### Redeem key and hash

The service never sees the token, because the token is the salt that stretches the code.

- `redeemKey = HKDF-SHA256(ikm = token, salt = empty, info = "CycleCore.ShareCrypto.inviteRedeem.v1", length = 32)`. No PBKDF2: the token already has 128 random bits.
- `redeemHash = SHA-256(redeemKey)`.
- `POST /invites` sends `redeemHash`. The redeem sends `redeemKey`, and the service checks `SHA-256(redeemKey)` against `redeemHash` inside its conditional write.

### MACs, the sealed name and the check code

| Value | Formula | Checked by |
|---|---|---|
| `bindMac` | `HMAC-SHA256(macKey, agreementPub || inviteId)`, where `agreementPub` is the recipient's raw 32-byte X25519 public key | The owner's phone, in constant time (`verifyInviteMAC`) |
| `grantKeyMac` | `HMAC-SHA256(grantKeyMacKey, inviteId || grantId || wrappedKey)`, where `wrappedKey` is the 80 bytes exactly as sent | The Viewer's phone, in constant time, before it unwraps or stores the grant key (`verifyGrantKeyMac`) |
| `sealedName` | ChaChaPoly under `nameKey`, associated data = `inviteId`'s 16 bytes, plaintext = the display name's UTF-8 padded to 256-byte buckets (see "Padding") | The owner's phone (`openName`) |
| Check code | The first 4 bytes of `SHA-256("CycleCore.ShareCrypto.checkCode.v1" || agreementPub || inviteId)` as a big-endian UInt32, mod 10,000, zero-padded to four digits | People: both phones show it before approval. It does not depend on the invite code. |

The service accepts a `sealedName` of 28 + 256·k bytes for k = 1 to 4, so 284, 540, 796 or 1,052 bytes (`isSealedNameLength` in `http.ts`). That limits a name to 1,020 bytes of UTF-8. The app also stops at 40 characters (`ViewerDisplayName` in CycleFeatures).

### The invite link

`https://<api host>/i#<inviteId>.<token>`: the invite id in lower case, and the token in base64url. The part after `#` never reaches a server. `InviteLink` in CycleStore is the only code that makes or reads it, and it reads strictly: `https`, this build's host, no port or user, path exactly `/i`, no query, and a fragment of exactly a UUID and a token of at least 16 bytes joined by one `.`.

## Grant key wrap

`ShareCrypto.wrapGrantKey(_:to:)`:

- HPKE (RFC 9180) base mode, ciphersuite `Curve25519_SHA256_ChachaPoly` (DHKEM X25519 with HKDF-SHA256, HKDF-SHA256, ChaCha20-Poly1305).
- Recipient key: the Viewer's `agreementPub`. Info: `CycleCore.ShareCrypto.grantKeyWrap.v1`. No associated data.
- Plaintext: the 32-byte grant key.
- Output: `encapsulatedKey (32) || ciphertext (32) || tag (16)`, 80 bytes. The service refuses any other length (`WRAPPED_KEY_BYTES`).
- `unwrapGrantKey` throws one error, `unwrapFailed`, for every failure.

The owner sends `wrappedKey` and `grantKeyMac` with approve. The recipient reads both from `GET /invites/{id}` once the invite is `active`.

## Padding

`ShareCrypto.pad` and `unpad`, used for snapshots and names:

```text
padded = length (4 bytes, big-endian UInt32) || data || zero bytes
```

The total is rounded up to the next multiple of the bucket: **4,096 bytes for snapshots**, **256 for names**. An exact fit still gets the 4-byte prefix, so a 4,092-byte plaintext fills one bucket and a 4,093-byte one needs two.

`unpad` accepts only the exact output of `pad`: a length that is a multiple of the bucket, a prefix that gives exactly that padded length, and all-zero padding. Anything else fails.

## Snapshots

### Sealing

`ShareCrypto.seal(_ snapshot: ViewerSnapshot, grantKey:grantId:)`:

1. Plaintext: the snapshot as JSON from Swift's `JSONEncoder` with `.sortedKeys`, so equal snapshots give equal bytes. It is compact, and `/` is written as `\/`, as `JSONEncoder` does by default.
2. Pad to the next 4,096-byte bucket.
3. ChaChaPoly (ChaCha20-Poly1305, IETF) under the grant key, with a random 12-byte nonce. Associated data: `grantId (16 bytes) || schema (UInt32, big-endian)`.
4. Blob: `nonce (12) || ciphertext (4,096·k) || tag (16)`. The size is always 28 + 4,096·k.

The service refuses a blob over 393,244 bytes (96 buckets plus 28) with `413 tooLarge` (`MAX_BLOB_BYTES` in `http.ts`). That keeps the item under DynamoDB's 400 KB limit.

### Opening and the schema fallback

`ShareCrypto.open(_:grantKey:grantId:)`:

- It tries each of `ViewerSnapshot.readableSchemas`, `[2, 1]`, as the schema in the associated data.
- The first that authenticates is decoded, and the decoded `schema` field must equal that schema.
- Every failure throws the one error `openFailed`: wrong key, grant id or schema, a changed byte, bad padding, JSON that doesn't decode, or a mismatched `schema` field.
- A blob that doesn't open is not a sync result. `ViewerStore` sends `ViewerCache` no event, so the card keeps what it showed, and the next poll tries again.
- There are no signatures. Only holders of the grant key can seal, and the grant key check at approve proves it came from the owner. This holds only while a grant's key never changes after approval.

### JSON shape (schema 2)

The types are in `ViewerSnapshot.swift`. Their `Codable` conformances are mostly synthesised by Swift, which fixes the shape:

- **Top level:** `schema` (Int), `seq` (UInt64), `owner`, `slots`.
- **`owner`** (`OwnerDisplay`): `name` and `pronouns`, each left out when not set, and `periodWord`, the owner's resolved word (`Lexicon.word`, so `"bleed"` when none is chosen).
- **`slots`**: a JSON object keyed by `ShareCategory` raw value (through `CodingKeyRepresentable`). An encoded snapshot always has all seven keys.
- **Each slot** is a `CategoryPayload`, an enum with associated values:
  - The shape is `{"<case>": {"<label>": …}}`, for example `{"bleedDays": {"days": [...]}}`.
  - `.empty` is `{"empty": {}}`.
  - A slot with nothing to show is always `.empty`, never an empty list. A slot the Viewer may not see is also `.empty`, so the Viewer can't tell withheld from not logged.
- **`LocalDay`** is an Int: days since 2000-01-01 in the owner's calendar. 2000-01-02 is 1, and 2026-11-28 is 9828.
- **`predictedRange`** is a `ClosedRange<LocalDay>`, encoded as `[low, high]`.
- Optional fields are left out when nil. List fields are always written, even when empty.
- Several-choice lists are in the option's declaration order (`Symptom.allCases` and so on). Tags and medication names are sorted. Day lists are sorted by day.
- Option values are the enums' raw values in `Trackers.swift`. `PainLevel.noPain` and `Discharge.noDischarge` are `"none"`.

| Case | Label | Items |
|---|---|---|
| `cycleAndPrediction` | `cycle` | `currentCycleDay`, `phase` (`bleeding`, `after`, `beforeNext`), `predictedRange` |
| `bleedDays` | `days` | `day`, `flow` (`spotting`, `light`, `medium`, `heavy`; left out when none was logged or the flow tracker is off) |
| `moodAndEnergy` | `days` | `day`, `mood` [ ], `energy`, `sleep`, `physicalActivity` [ ] |
| `painAndSymptoms` | `days` | `day`, `pain`, `symptoms` [ ], `discharge` [ ], `digestion` [ ] |
| `sexualActivityAndSexDrive` | `days` | `day`, `sexDrive`, `sexualActivity` (`{"choices": [...], "tags": [...]}`; only days it happened, never a "No") |
| `medicationAndHormones` | `days` | `day`, `taken` (item names, sorted, each once) |
| `notes` | `notes` | `day`, `text` (only notes marked shareable) |

Phase (`phase` in `Projection.swift`), with `CyclePhase.beforeNextDays = 7`:

- `bleeding` when today is a bleed day.
- Otherwise `beforeNext` from 7 days before the predicted range onwards, including inside it and after it.
- Otherwise `after`, which includes every non-bleed day while there is no predicted range.
- Left out when today is before the first bleed start.
- `predictedRange` is set for an estimate and for a range that has passed, and left out while there is no prediction, including while paused. The early, irregular and later-than-usual labels are not shared.

The window is the last 90 days, today included (`ViewerSnapshot.windowDays`). The pregnancy test is in no category and never appears.

An example, pretty-printed here. The real bytes are compact. Some days are left out for brevity.

```json
{
  "owner": { "name": "Sam", "periodWord": "visitor", "pronouns": "they/them" },
  "schema": 2,
  "seq": 17,
  "slots": {
    "bleedDays": { "bleedDays": { "days": [
      { "day": 9810, "flow": "medium" },
      { "day": 9811, "flow": "heavy" },
      { "day": 9812 }
    ] } },
    "cycleAndPrediction": { "cycleAndPrediction": { "cycle": {
      "currentCycleDay": 19, "phase": "after", "predictedRange": [9836, 9840]
    } } },
    "medicationAndHormones": { "empty": {} },
    "moodAndEnergy": { "moodAndEnergy": { "days": [
      { "day": 9826, "energy": "high", "mood": ["calm", "happy"], "physicalActivity": ["walking"], "sleep": "good" }
    ] } },
    "notes": { "notes": { "notes": [ { "day": 9827, "text": "Long walk, felt good" } ] } },
    "painAndSymptoms": { "empty": {} },
    "sexualActivityAndSexDrive": { "empty": {} }
  }
}
```

Today here is 9828 (28 November 2026). The cycle started on 9810 (10 November), so today is day 19. The range 9836 to 9840 (6 to 10 December) is 8 days away, so the phase is `after`.

### Reading older copies

A schema 1 copy predates symptoms, digestion, physical activity and the sexual activity choices, and holds `discharge` as one value.

- The day types decode a missing list as empty: custom `init(from:)` on `SharedMoodAndEnergyDay`, `SharedPainAndSymptomsDay` and `SharedSexualActivity`.
- They read a single `discharge` value as a one-item list.
- A missing slot decodes as `.empty`.
- An option value the Viewer's build doesn't know fails to decode, so the whole copy is refused (`ProjectionTests.testADayThatLacksTheNewFieldsDecodes`).

### Bumping the snapshot schema

Any change a Viewer on the current build couldn't decode needs a new schema. That includes a new field that is not a list, a renamed key or case, a changed type, and a new option value in any tracker that is shared.

1. Raise `ViewerSnapshot.currentSchema`.
2. Put the new number at the front of `ViewerSnapshot.readableSchemas`, and keep the old ones, so owners whose app hasn't updated stay readable.
3. Decode every new list field with `decodeIfPresent … ?? []` in a custom `init(from:)`. Decode any field whose type changed in both its old and new forms (see `discharge`).
4. Never rename a case, an associated-value label, a property or a raw value. Add new ones instead.
5. Extend `ProjectionTests` with a sealed copy at each older schema, as `testASchema1CopyStillOpensWithTheNewFieldsEmpty` does.
6. Update design.md ("CycleCore (pure)", category mapping) and this page.

A Viewer on an older build can't open a copy at a newer schema. Its card keeps the last copy it could open, until that Viewer updates. Weigh that before shipping a build that writes the new schema.

## Sequence numbers

- Each grant has one counter on the owner's phone, `grant_upload.last_seq`, taken through `Outbox.nextSeq(for:)`. The first is 1.
- The first copy sent with approve takes its `seq` from the same counter.
- The owner puts the same value in the sealed snapshot's `seq` and in the request body's `seq`.
- The service compares only the body value. It refuses an upload unless the new `seq` is strictly greater than the stored one, answering `409 staleSeq` with `current`.
- The Viewer trusts only the `seq` inside the blob, because only that copy is authenticated. `ViewerCache` accepts a snapshot when its `seq` is higher than the last accepted one, or equal to it while that snapshot is still held. After an empty result, only a strictly higher `seq` is accepted. So a service that replays an old blob can't bring back data the owner has since withheld.
- **Range:** Swift's `seq` is a `UInt64`. The service accepts only a JSON number that is a whole number from 0 to 2^53 − 1 (`readSeq` in `http.ts`) and answers anything else with `400 badRequest`. Keep `seq` within 2^53 − 1.

## ETag

- The ETag of a copy is its stored `seq` in double quotes, for example `"17"` (`etagFor` in `Services/sharing/src/routes/grants.ts`).
- `If-None-Match` matches when it is `*`, the ETag, or its weak form `W/"17"`, alone or in a comma-separated list. A match answers `304` with the ETag and no body.
- `GET /grants/{id}/snapshot` answers `200` with `{"blob": "<base64url>"}` and the ETag, or `204` with no body and no ETag in every case the Viewer can't read: revoked, removed, sharing stopped, owner being deleted, nothing uploaded, or not this caller's grant.
- The app keeps ETags in memory only (`ViewerStore`). The first fetch after a launch downloads the blob in full. A `304` with no snapshot and ETag held is ignored.

## Snapshot lifecycle

```mermaid
sequenceDiagram
  participant LS as LogStore
  participant UC as ShareUploadCoordinator
  participant CC as CycleCore
  participant OB as Outbox
  participant SC as SyncClient
  participant S as Sharing Service
  participant VE as ViewerSyncEngine
  participant VS as ViewerStore
  participant VC as ViewerCache

  LS->>UC: observe() emits the new raw log
  UC->>CC: derive(days, pauses, settings, today), then project(state, days, owner, grant, trackers, today)
  UC->>UC: compare each grant's snapshot digest with the last one
  UC->>OB: enqueue(grant, reason), one job per grant, revision + 1
  UC->>OB: flush()
  OB->>OB: read the jobs, then the log
  OB->>CC: derive and project again from the log as it is now
  OB->>OB: nextSeq: grant_upload.last_seq + 1, in its own transaction
  OB->>CC: ShareCrypto.seal(snapshot, grantKey, grantId), through SnapshotSealer
  OB->>SC: upload(seq, blob)
  SC->>S: PUT /grants/{id}/snapshot {seq, blob}
  S->>S: one transaction: grant live and owned by the caller, seq greater than stored, owner active
  S-->>SC: 204 (or 409 staleSeq, 403 notOwner, 410 grantGone, 413 tooLarge)
  SC-->>OB: uploaded
  OB->>OB: store the digest, delete the job only if its revision is unchanged

  Note over VE,S: On the Viewer's phone, on each poll or sync
  VE->>VS: etag(for: connection)
  VE->>SC: fetchSnapshot(grant, If-None-Match: held ETag)
  SC->>S: GET /grants/{id}/snapshot
  S-->>SC: 200 {blob} + ETag, 304, or 204
  SC-->>VE: snapshot, notModified, or empty
  VE->>VS: apply(result)
  VS->>CC: ShareCrypto.open(blob, grantKey, grantId), schemas 2 then 1, through SnapshotOpener
  VS->>VC: apply(.syncOK(snapshot, at:)), refused if the seq is a replay
  VS->>VS: store the sealed blob, publish the new card
  Note over VS,VC: On 204: apply(.syncEmpty(at:)), delete the cached blob, then the grant key
```

## Client timing and retries

These are the wire-level rules in `SyncClient` and `Outbox`. The polling cadences, timers and upload triggers are in [`sharing-lifecycle.md`](sharing-lifecycle.md) ("Timers and triggers").

- **Requests.** `SharingServiceConfiguration.makeSession()` makes an ephemeral `URLSession` with no cache, no cookies and a 30-second request timeout, so a `304` reaches the client as a `304`.
- **What is retryable.** No response (network failure, timeout, lost response), `429` and any `5xx` throw `SyncClientError.retryable`. `401 clockSkew` throws `.clockSkew`. Both count as retryable.
- **Retries inside `SyncClient`.** Up to 4 attempts in all (`retryAttempts`), with backoff and no lookup in between, for:
  - `POST /accounts`
  - `POST /invites`
  - `POST /invites/{id}/redeem`
  - `POST /invites/{id}/approve`
  - `DELETE /grants`

  An exact repeat of a write that succeeded answers `204`, so a retry after a lost response reads as success. Every other call is sent once per call, and its caller decides when to try again.
- **Registration.** `ensureAccount()` sends `POST /accounts` once per `SyncClient` instance, so usually once per launch: a session, and its client, is rebuilt when the mode changes. The service treats a repeat as a no-op.
- **Backoff.** `DeleteBackoff.standard`, also named `OutboxBackoff`: the wait after `n` failures is `min(2 s × 2^(n−1), 300 s) × (1 − 0.5·u)`, with `u` random in `[0, 1)`. So about 2, 4, 8 … seconds, up to 5 minutes, each between half and all of that. `SyncClient`'s retries use it. `ShareUploadCoordinator` (CycleFeatures) uses it to retry a failed outbox pass while online. Delete everything uses it too.
- **Uploads.**
  - At most one upload per grant is in flight. A second waits until the first has answered or timed out.
  - Outbox jobs carry no snapshot. A flush reads the jobs, then the log, and builds each snapshot from the log as it is then.
  - A job is deleted after a `204` only if its `revision` is unchanged, so a change that arrived during the upload is uploaded on the next pass.
  - Each attempt takes a new `seq` from `grant_upload.last_seq`, written in its own transaction before the upload. A crash can burn a `seq`, which is harmless, but never reuses one. Rows are never deleted, so a counter never restarts.
  - `409 staleSeq` with `current` equal to the `seq` sent reads as stored: the response to a successful upload was lost.
  - Any other `staleSeq` raises the counter to at least `current` and tries once more with a new `seq`. A second stale answer keeps the job for a later pass.
  - `403 notOwner` and `410 grantGone` drop the job. `413 tooLarge` drops it unless a change arrived meanwhile.
- **Stop all sharing.** `DELETE /grants` is stored in `settings.stop_all_pending_since` before it is sent. No approve is sent while one is unconfirmed (design.md, "Repeated writes").

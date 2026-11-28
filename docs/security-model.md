# On-device security model

How the iPhone app protects data on the device, as the code does it today: every Keychain item, the database key, the files, the launch order, the app lock and delete everything. It ends with which checks the Sharing Service makes, which the phone makes, and the known gaps. It is for developers and reviewers new to the code. As built on 28 November 2026.

The reasons behind the design are in [`design.md`](../.kiro/specs/we-want-to-build-an/design.md): see "Sharing and encryption", "Invite flow", "Revocation and offline Viewers", "Delete everything" and "Viewer-only mode". The package that holds most of this code is described in [`Packages/CycleStore/README.md`](../Packages/CycleStore/README.md).

## Keychain items

### How they are stored

- Every secret goes through one `SecretStore`. The app uses `KeychainSecretStore` (`Packages/CycleStore/Sources/CycleStore/SecretStore.swift`).
- Each item is a generic password under one service, `CycleTracker.secrets`, in the data protection keychain. The item's account is its name in the table below.
- Every item uses `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`. Items are never synced to iCloud, never restored onto another phone, and can't be read while the phone is locked. `KeychainSecretStore.Accessibility` also has `.afterFirstUnlockThisDeviceOnly`, but nothing uses it.
- Keychain items survive deleting the app. `FirstLaunchCleanup` deals with that (see "Launch").
- A failed read throws. It never counts as "no item", so a locked phone can't make the app throw away a key that still exists.
- CryptoKit keys are stored as their `rawRepresentation`, not as `SecKey` items.

### The items

| Item | Holds | Created | Deleted |
|---|---|---|---|
| `db_key` | 32 random bytes: the SQLCipher key | `StoreBootstrap`, when there is no key, before the database file exists | `DeleteExecutor.confirm` (the step that makes the log unreadable), and again in local cleanup |
| `identity_signing_key` | Ed25519 private key. Its presence means "this phone has an account" | `SharingIdentity.loadOrCreate`, called by `SyncClient.ensureAccount` before `POST /accounts`. Stored before the agreement key | Only at the end of delete everything, after the service confirms `DELETE /account` |
| `identity_agreement_key` | X25519 private key. Grant keys are wrapped to its public key | `SharingIdentity.loadOrCreate`, right after the signing key | Delete-everything local cleanup |
| `grant_key.<grant id>` | 32 raw bytes: one grant's ChaChaPoly key | Owner: `SyncClient.approve`, which reuses a stored key on a retry. Viewer: `ViewerStore.addConnection`, called by `GrantKeyCheck.run` once the check passes | Owner: `approve` gets the generic invite error or `duplicateId`; CycleFeatures `CircleViewModel`, through `SharingSession.discardGrant`, when a person is removed, when all sharing is stopped, and when a grant made for an earlier bind is replaced or cleared. Viewer: an empty result (`ViewerStore.apply`), `ViewerStore.removeConnection`, and on `ViewerStore` load if an interrupted run left the key behind |
| `invite.<invite id>` | JSON: the invite token, the code, and on the recipient's phone the display name the redeem sent | Owner: `InviteSecrets.addOwnerInvite`, from `SyncClient.createInvite`, before `POST /invites` is sent. Recipient: `InviteSecrets.addRecipientInvite` when the link is opened; the code and name are added later | `InviteSecrets.apply`, as `InviteSecretRules` decides. A recipient poll that gets the generic invite error drops only the code |
| `passcode_hash` | 53 bytes: version, PBKDF2 iteration count, 16-byte salt, 32-byte hash (`PasscodeRecord`) | `AppLock.setPasscode`; replaced by `changePasscode` | `AppLock.removePasscode`, last of the three lock items |
| `passcode_attempts` | 37 bytes: version, failure count, wall-clock time, boot session, time since boot (`AttemptRecord`) | Before each passcode check is run | A correct passcode or a biometric match; `setPasscode`; `removePasscode` |
| `biometrics_state` | Version byte 1, then the biometric enrolment hash from when biometrics were turned on | `AppLock.enableBiometrics` | `disableBiometrics`, `removePasscode`, `setPasscode`, and an unlock that finds the enrolment changed |

Two more rules delete every item:

- `FirstLaunchCleanup` removes every item on the first launch after an install.
- Delete everything removes every item except `identity_signing_key` during local cleanup, then that one once the service confirms. The list is `SecretAccount.keptUntilAccountDeleted` (`SecretInventory.swift`). A new kind of secret needs no registration: anything not on that list is removed.

### What "when unlocked" means for background work

- While the phone is locked, nothing can read `db_key`. A process launched in the background while the phone is locked can't open the database. `StoreBootstrap.open()` throws instead of treating the key as missing, and the app shows a neutral retry screen (`.unavailable` in CycleFeatures `AppComposition`) until the scene becomes active.
- Grant keys can't be read while locked either, so no snapshot can be sealed or opened.
- So sharing work runs only while protected data is available. `Outbox.flush()` stops at once, touching nothing, while `ProtectedDataAvailability.isAvailable()` is false, and keeps every job. The app passes CycleFeatures `SystemProtectedDataAvailability`, which reads `UIApplication.isProtectedDataAvailable`. `BackgroundShareSync` checks it too.
- Nothing changes an accessibility class to work around this. The cost is in "Known gaps".
- Once the database is open, its key stays in the app's memory: `AppDatabase` keeps the passphrase in its `prepareDatabase` closure, which every new pooled connection runs. A process that is already running keeps reading the database after the phone locks.

## The database

- One SQLCipher database, through a patched GRDB (`Packages/GRDB.swift`; see [`spike-grdb-sqlcipher.md`](spike-grdb-sqlcipher.md)).
- The key is used in SQLCipher's raw-key form, `x'<64 hex digits>'` (`DatabaseKey.sqlCipherPassphrase`). SQLCipher then skips its own PBKDF2 step, because a random 256-bit key needs no stretching.
- `AppDatabase` sets the key in `Configuration.prepareDatabase`, so the writer and every reader connection use it.
- A file the key doesn't open fails with `SQLITE_NOTADB` (`AppDatabase.isKeyRejected`).
- `DatabaseKey` and `PasscodeRecord` print as "redacted", so key bytes can't end up in a log or a test failure.

### Files

| Path, under `Application Support` | What it is | Protection |
|---|---|---|
| `CycleStore/log.sqlite`, with `-wal`, `-shm` and `-journal` | The database | SQLCipher. The code sets no file protection class, so the iOS default applies. Not excluded from backups; restored onto another phone it can't be read, because `db_key` is not restored |
| `install-marker` | An empty file: "the app has launched since it was installed" | Kept outside the database folder, so deleting the database never deletes it. Delete everything never touches it |
| `delete-intent.json` | The delete-everything record, `{"hasAccount":…,"phase":…}` | Written atomically with `completeUntilFirstUserAuthentication`, and excluded from backups (see "Delete everything") |

Delete everything also empties `Library/Caches` and `tmp`, where export files are written (`StoreLocation.defaultCacheDirectories()`, iOS only).

## Launch

The order is in CycleFeatures `AppComposition`, whose header comment lists every step. The security-relevant part:

1. `DeleteExecutor.resume()`. If a delete is in progress, the app shows the delete progress screen and never opens the database.
2. `StoreBootstrap.open()`. It runs `FirstLaunchCleanup` first, then reads `db_key`, then opens or creates the database.
3. `AppLock`, made only now, so a passcode left by an earlier install is already gone before the lock reads it.
4. The mode, from `settings` (`AppModeRecord`), then the sessions.

### First launch after an install

iOS deletes the app's container when the app is deleted, but keeps its Keychain items. `FirstLaunchCleanup.run()` uses the install marker in the container to tell the cases apart:

| Install marker | Database file | What happens |
|---|---|---|
| Present | Either | A normal launch. Nothing happens |
| Absent | Absent | First launch after an install. Every Keychain item is left over from an earlier install, so all are deleted, then the marker is written |
| Absent | Present | Not a fresh install, because a reinstall would have removed the file. The marker is written and the secrets are kept, so a lost marker can never destroy a working key |

Secrets are deleted before the marker is written, so a crash in between only repeats the deletion.

### Opening the database

| `db_key` | Database file | What `StoreBootstrap.open()` does | Outcome |
|---|---|---|---|
| Missing | Absent | Makes a key, stores it, then creates the database | `created` |
| Missing | Present | The file can never be read (for example restored from a backup without its key). Deletes it, then as above | `startedFresh(.keyMissing)` |
| Present | Absent | Creates the database with that key | `created` |
| Present | Present, opens | Opens it | `opened` |
| Present | Present, key rejected | Deletes the files, then makes a new key and database | `startedFresh(.keyRejected)` |

- A stored item that is not exactly 32 bytes counts as missing, so the database is deleted.
- A Keychain read that throws changes nothing and is passed up.
- The key is always stored before the database file is created, so a file never exists without the key that made it.

## App lock

The code is `AppLock`, `LockAttempts.swift`, `PasscodeHasher` and `Biometrics.swift` in CycleStore.

### Where the state is

- Only in the Keychain: `passcode_hash`, `passcode_attempts` and `biometrics_state`. The lock is on exactly when `passcode_hash` exists.
- The `settings` columns `app_lock_enabled` and `biometrics_enabled` are always 0. `LogReader` reads and writes them with the rest of `StoredSettings`, but nothing sets them, and nothing uses them to decide whether to lock. Settings shows `AppLock.isEnabled` and `isBiometricsEnabled`, and the export takes its lock flags from `AppLock` too.
- The lock decision has to work before any view model exists, and the Keychain can't disagree with itself the way a database flag could disagree with the hash.

### When it locks

- At launch, whenever a passcode is set. `AppLock` starts locked and opens only once the Keychain says there is no passcode. If the Keychain can't be read, it stays locked and reads again when the scene becomes active.
- When the scene goes to the background, at once. `AppLock` supports a grace period, but the app makes it with `AppLock.live()`, whose grace period is 0.
- On `lock()`, for a "Lock now" control.
- A passcode or biometric check that finishes after the app was locked again does not open it (`lockEpoch`).
- While locked, `UnlockedScope` sets its content to nil before `lock()` returns, which drops every view model. Each unlock builds new ones.

### The shield

- `isShielded` is true whenever the scene is `.inactive` or `.background`, with or without a passcode. Covering on `.inactive` keeps the task switcher's card and snapshot blank, and covers the screen behind system prompts such as Face ID.
- The shield is a window above the app's own, so it covers sheets too (design.md, "LogStore and view models").

### Passcode

- At least 4 characters, of any kind (`PasscodeHasher.minimumLength`).
- Normalised to Unicode canonical composition, so the same characters typed two ways match.
- PBKDF2-HMAC-SHA256, 600,000 iterations, 16-byte random salt, run off the main actor. The iteration count is stored in the record, so a later version can raise it.
- Compared in constant time.

### Wrong passcodes

`EscalatingDelay.standard`:

| Wrong passcodes in a row | Wait before the next try |
|---|---|
| 1 to 4 | None |
| 5 | 1 minute |
| 6 | 5 minutes |
| 7 | 15 minutes |
| 8 and every one after | 1 hour |

- There is no erase after too many failures, and no recovery path.
- Each attempt is counted as failed before it is checked, so killing the app mid-check can't skip the count.
- A try during a wait returns `tooSoon` without being checked or counted.
- Within one boot of the phone, the wait is measured on time since boot, which the user can't change. Across a restart, only the wall clock is available. A wall clock earlier than the last failure counts as no time passed: the wait starts again.
- An attempt record that can't be decoded fails closed: a one-hour wait, starting now.

### Biometrics

- Face ID, Touch ID or Optic ID, with the biometrics-only policy. The device-passcode policy is not used, because it would let anyone who knows the phone's passcode open the app.
- Turning biometrics on takes one successful prompt and stores the device's enrolment hash.
- Every biometric unlock compares the hash. If faces or fingers were added or removed since, the unlock is refused, biometrics are turned off and the passcode is needed. Apple warns the hash can also change across a major iOS update.
- A match works during a passcode wait, and clears the run of wrong passcodes.
- Setting a new passcode turns biometrics off, so they are never on by surprise.

### Permanent lockout

A `passcode_hash` item that can't be decoded throws `AppLockError.unreadablePasscodeRecord`, and no passcode can match it. A forgotten passcode is the same. There is no recovery path (design.md, "Error Handling"). Deleting the app is the only way out, and that loses the data: the database goes with the container, and first-launch cleanup removes the key.

## Delete everything

The phases, the server step and the user's guarantee are in design.md, "Delete everything". `DeleteExecutor` and `DeleteIntentFile` add these details.

### Order

1. **Launch.** `resume()` runs before `StoreBootstrap.open()`. With a record present, the app shows only the delete progress screen and never opens the database. The server step uses `SharingAccountDeleter`, which needs no database.
2. **Confirm.** `confirm(closing:)`:
   - reads whether `identity_signing_key` exists ("has an account");
   - saves the record in `localErased`;
   - removes `db_key`.

   It throws only if the first two steps fail, and then nothing has changed.
3. **Local cleanup**, retried until it succeeds. Every step succeeds when its target is already gone:
   - remove `db_key` again;
   - close the open database;
   - delete the database and its `-wal`, `-shm` and `-journal` files;
   - empty `Library/Caches` and `tmp`;
   - remove every Keychain item except `identity_signing_key`, or every item when there is no account.

   That includes the passcode items, so **the app lock is off** after delete everything. It also includes the agreement key, grant keys and invite items. `install-marker` is never touched: without it, the next launch's first-launch cleanup would delete the identity key the server step still needs.
4. **Record.** With an account, the record is saved as `awaitingServer`. Without one, the record is deleted and the saga is `erased`.
5. **Server step**, retried until it succeeds. `DELETE /account`, signed with the identity key. A `204` counts as confirmed. If no signing key is stored, nothing is sent and the step counts as confirmed.
6. **Record again.** The record is saved as `erased` before the last secret goes, so a relaunch finishes the removal and never calls the service without the key.
7. **Finish.** Every remaining item is removed, then the record. Only now does the status show `erased`, and only then can the user start again. Until then the status keeps showing the phase before.

### Retries

- `DeleteBackoff.standard`: about 2, 4, 8 seconds and so on, doubling up to 5 minutes. Each wait is between half and all of that value.
- Waits run on the continuous clock, which keeps counting while the phone sleeps.
- `retryNow()` cuts a wait short. The app calls it when it returns to the foreground and on "Try again". The code comments also say the root should call it when a network path comes back, but nothing does yet, so after reconnecting the server step can wait up to 5 minutes (an open item in [`end-of-cycle-checks.md`](end-of-cycle-checks.md)).
- A record that can't be decoded still means the user confirmed. The delete starts again from `localErased`, reading the account check again.

### The intent file

- Atomic writes: the old record or the new one, never a mix.
- `completeUntilFirstUserAuthentication`, not complete protection. The record holds only a phase and a flag, and it has to be readable on any launch, including a background launch while the phone is locked, so no launch misses a delete in progress.
- Excluded from backups. Restored onto another phone, an `awaitingServer` record could never finish, because the identity key is not restored with it.

Viewer-only mode runs the same steps.

## Who enforces what

### Only the Sharing Service

- **Signatures, then time.** Every non-public call is checked for an Ed25519 signature over `METHOD\nPATH\nX-Time\nhex(SHA-256(body))`, with the path exactly as received. Only then is the time checked: more than 300 seconds from the service's clock is `clockSkew` (`Services/sharing/src/auth.ts`, `authenticate`, `MAX_CLOCK_SKEW_SECONDS`).
- **Account id.** The account id is `base64url(SHA-256(signingPub))`, derived from `X-Key` (`accountIdFor`).
- **Invite conditions** (`Services/sharing/src/store.ts`):
  - A redeem succeeds only while the invite is pending and unexpired, with a matching `redeemHash`, and from someone other than the invite's owner (`ownerId <> :rid`).
  - A reject needs the owner, a bound and unexpired invite, a matching `bindMac`, and `failedBinds` unchanged since the service read it. That makes it a compare-and-set, so two racing rejects can't count once. The third rejection makes the invite dead (`MAX_FAILED_BINDS` in `routes/invites.ts`).
  - A decline needs the owner and a pending or bound invite that has not expired.
- **Pick-up window.** The recipient can collect an active invite for 30 days after approval (`PICK_UP_SECONDS` in `routes/invites.ts`). The read checks the invite's `ttl` itself.
- **Uploads** (`routes/grants.ts`, `uploadGeneration`; `store.ts`, `putCopy`):
  - Only the grant's owner (`notOwner`).
  - Only to a live grant: not revoked, owner account active, generation unchanged (`grantGone`).
  - Only with a strictly higher `seq` (`staleSeq`).
- **Sizes** (`Services/sharing/src/http.ts`):
  - A blob is 1 to 393,244 bytes (`MAX_BLOB_BYTES`, 96 buckets of 4 KiB plus 28 bytes of seal overhead).
  - A sealed name is 1 to 4 buckets of 256 bytes plus the overhead (`isSealedNameLength`).
  - Keys, hashes and MACs are exactly 32 bytes, and a wrapped key exactly 80 (`KEY_BYTES`, `MAC_BYTES`, `WRAPPED_KEY_BYTES`).
- **Answers that give nothing away:**
  - Reading a copy the caller may not read answers `204` with no body, the same as a grant with nothing uploaded (`routes/grants.ts`, `canRead`).
  - Every refused invite call gets the same generic invite error (`inviteUnavailable`).
  - `DELETE /grants/{id}` answers `204` to every caller for every id.

### Only the phone

- **The owner checks the bind.** The owner's phone checks `bindMac`, and opens the sealed name, before showing the approval card (`SyncClient.pollOwnerInvite`). A bind that fails is `bindFailedCheck`, and nothing is sent until the owner rejects it.
- **The Viewer checks the grant key.** The Viewer's phone checks `grantKeyMac` before it unwraps or stores the grant key (`GrantKeyCheck`).
- **The invite token never leaves the phones.** Only `redeemHash` and `redeemKey`, derived from it, are sent. The link carries the token after `#` (`InviteLink`).
- **Category settings and labels stay on the owner's phone.** The service never sees them (`GrantLedger.swift`; `circle_member` in the local database).
- **What a Viewer's copy can hold** is decided by `project` (`Packages/CycleCore/Sources/CycleCore/Projection.swift`):
  - only the last 90 days (`ViewerSnapshot.windowDays`);
  - nothing from a tracker that is switched off;
  - notes only when marked shareable;
  - never the pregnancy test, which is in no category.
- **Padding.** Snapshots are padded to 4 KiB buckets and names to 256-byte buckets before sealing (`ShareCrypto`).
- **Replays.** The Viewer refuses a replayed copy (`ViewerCache`). It accepts a higher `seq`, or the same `seq` while it still holds that copy. The highest `seq` survives an empty result.
- **Revocation on the phone.** On an empty result, the Viewer deletes the cached blob, then the grant key (`ViewerStore.apply`).

### Both, checked against the same fixtures

The invite state machine, the grant ledger and the delete saga are written once as tables in `fixtures/transitions/` (`invite.json`, `grant-ledger.json`, `delete-saga.json`). The CycleCore reducer tests (`InviteFixtureTests`, `GrantLedgerFixtureTests`, `DeleteSagaFixtureTests`) and the service's `Services/sharing/test/fixture-replay.test.ts` both replay them. See `fixtures/transitions/README.md`.

## Known gaps

- **Deleting the app during delete everything (open question).** If the app is deleted, or deleted and reinstalled, while the delete is in `awaitingServer`:
  - the intent file goes with the container;
  - on the next install, first-launch cleanup deletes every Keychain item, `identity_signing_key` included;
  - so `DELETE /account` is never sent, and the account and its grants stay live on the service, and Viewers can still read the last copy they were sent.

  Neither design.md "Delete everything" nor its error handling table covers this. The team has not yet decided whether it is an accepted gap or something to fix. It is an open item in [`end-of-cycle-checks.md`](end-of-cycle-checks.md), with the options.
- **Deleting the app without delete everything.** For the same reason, deleting the app leaves the account live on the service, with its grants and last copies, as a lost phone does. Nothing on the phone can end it afterwards, because the identity key is deleted at the next install. Req 9.9 says data can't be recovered from a lost or replaced phone. It says nothing about sharing on one.
- **No sharing work while the phone is locked.** Every secret is "when unlocked", so the outbox and background sync do nothing until the next unlock. An edit made just before the phone is locked may reach Viewers only after it is next unlocked. A Viewer's phone learns of a revocation only while it is unlocked.
- **The unused lock columns.** `settings.app_lock_enabled` and `biometrics_enabled` are always 0. Code that read them to decide whether to lock would disagree with the Keychain.
- **Signed path and base URL.** `SignedHTTP` signs the request path alone but sends it to the base URL plus that path. That works only while the base URL has no path of its own, which is true today (`SharingServiceBaseURL` in `Config/CycleTracker-Info.plist` is `https://<host>`). A custom domain with a base path would break every signature.
- **Biometrics after an iOS update.** A major iOS update can change the enrolment hash. The user then enters the passcode once and turns biometrics on again.
- **Replayed stop all sharing.** A `DELETE /grants` replayed within the 5-minute window ends grants approved since. This is accepted; see design.md, "Request signing".

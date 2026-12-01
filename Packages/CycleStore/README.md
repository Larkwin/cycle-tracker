# CycleStore

What this package holds, where each part lives, how the database schema changes, and how to test it. It is for developers new to the code. As built on 28 November 2026.

Keys, the launch order, the app lock and the delete-everything details are in [`docs/security-model.md`](../../docs/security-model.md). The reasons behind the design are in [`design.md`](../../.kiro/specs/we-want-to-build-an/design.md).

## What the package owns

- The app's one SQLCipher database: its schema, its migrations, the `LogStore` writes and the one observation over the log.
- Every secret on the device, through one `SecretStore` (the Keychain in the app).
- Opening the database at launch (`StoreBootstrap`), and the first launch after an install (`FirstLaunchCleanup`).
- The app lock: passcode, escalating delay, biometrics, and the scope that drops view models while locked.
- Delete everything: the executor and its intent file.
- The phone's side of sharing: `SyncClient`, the owner's `Outbox`, the Viewer's `ViewerStore`, invite secrets, the grant key check, snapshot sealing and invite links.

Pure rules live in CycleCore and are called from here, for example `ShareCrypto`, `ViewerCache`, `DeleteSaga`, `project` and `derive`.

## What it leaves to CycleFeatures

CycleStore holds no timers and decides nothing about when to act. CycleFeatures does that:

| Concern | Where |
|---|---|
| Launch order, and which mode the app starts in | `AppComposition` |
| When to add outbox jobs (comparing projection digests) and when to flush; retries with `OutboxBackoff` | `ShareUploadCoordinator` |
| Background refresh, and the iOS protected-data check | `BackgroundShareSync`, `SystemProtectedDataAvailability` |
| Wiring the sharing services | `SharingSession` |
| Storing a grant id and `bindMac` on the Circle member before the first approve; removing the owner's grant key when a person is removed or sharing stops (`SharingSession.discardGrant`); the owner's invite screen polls every 2 seconds | `CircleViewModel` |
| "Shared with me" polls every 15 seconds | `SharedWithMeViewModel` |
| The recipient's waiting screens | `RecipientInviteViewModel` |
| Viewer reminders | `ViewerReminderScheduler` |

## File map

### Storage

| File | What it holds |
|---|---|
| `AppDatabase.swift` | `AppDatabase`, the open and migrated connection pool; `StoreLocation`, the file paths |
| `Schema.swift` | The migrations, v1 to v10 |
| `LogStore.swift` | The `LogStore` protocol, `RawLog`, `StoredSettings`, `CircleMember`, `AppMode` |
| `GRDBLogStore.swift` | `LogStore` on the database. Each write is one transaction |
| `LogReader.swift` | Reading rows back into CycleCore types; `TrackerValueCoding` (the JSON in `tracker_value.value`); `CategoryBits` (the fixed bit for each share category) |
| `SettingsRecordStore.swift` | The `settings` row without a `LogStore`, for viewer-only mode |
| `AppModeRecord.swift` | Reads and saves `settings.app_mode` at launch, without a `LogStore` |

### Secrets and the app lock

| File | What it holds |
|---|---|
| `SecretStore.swift` | `SecretStore`, `KeychainSecretStore`, `InMemorySecretStore`, `SecretAccount.databaseKey` |
| `SecretInventory.swift` | The sharing secrets' item names; `ListableSecretStore`; `keptUntilAccountDeleted` |
| `DatabaseKey.swift` | The 256-bit SQLCipher key and its raw-key form |
| `StoreBootstrap.swift` | Finds or makes the key and opens the database |
| `FirstLaunchCleanup.swift` | Deletes secrets an earlier install left; `InstallMarker` |
| `AppLock.swift` | `AppLock`, plus the `passcode_hash`, `passcode_attempts` and `biometrics_state` item names |
| `LockAttempts.swift` | `EscalatingDelay`, `AttemptRecord`, and the clocks that measure a wait |
| `PasscodeHasher.swift` | PBKDF2 passcode records |
| `Biometrics.swift` | `BiometricAuthenticator` over `LocalAuthentication`, and a stub |
| `UnlockedScope.swift` | Builds view models only while unlocked, and drops them on lock |

### Delete everything

| File | What it holds |
|---|---|
| `DeleteExecutor.swift` | `DeleteExecutor`, `DeleteBackoff`, `AccountDeleting` |
| `DeleteIntentFile.swift` | The `delete_intent` record as a JSON file, and the cache folders |

### Sharing client

| File | What it holds |
|---|---|
| `SyncClient.swift` | `SyncClient` (every Sharing Service call), `SharingServiceConfiguration`, `SharingAccountDeleter`, `SignedHTTP` |
| `SharingIdentity.swift` | The identity keys, `RequestSigner`, `Base64URL` |
| `SharingTransport.swift` | `SnapshotUploading`, `SnapshotFetching`, `ProtectedDataAvailability`, and what each upload and fetch outcome means |
| `Outbox.swift` | The owner's persisted upload queue and the per-grant `seq` counter |
| `ShareProjection.swift` | What each Circle member sees, and the digest used to spot changes |
| `SnapshotSealing.swift` | `GrantKeys`, `SnapshotSealer`, `SnapshotOpener` |
| `ViewerStore.swift` | The Viewer's connections, cached blobs and reminders |
| `InviteSecrets.swift` | Invite secrets, and `InviteSecretRules`, the one place that decides when they go |
| `InviteLink.swift` | Makes and strictly reads `https://<host>/i#<inviteId>.<token>` |
| `GrantKeyCheck.swift` | The Viewer's `grantKeyMac` check before a grant key is stored |

## Conventions

- Every write method is one database transaction. It commits whole or changes nothing.
- Ids are stored as upper-case UUID text (`UUID.uuidString`). `SyncClient` lower-cases them on the wire.
- Every secret goes through the one `SecretStore`, under one Keychain service. That is how first-launch cleanup and delete everything find all of them. Never store a secret anywhere else.
- Viewer-only mode opens `AppDatabase` but makes no `LogStore`. `SettingsRecordStore`, `AppModeRecord`, `ViewerStore` and `InviteSecrets` work without one.
- Values that are storage must not change: CycleCore raw values (the schema's CHECK lists hold them) and the bits in `CategoryBits`.

## Migrations

`Schema.migrator` registers them in order. Each runs once per database.

| Id | What it does |
|---|---|
| v1 | The first schema. Tables `day_entry`, `tracker_def` (10 built-in rows; sex drive and sexual activity start off), `tracker_value`, `medication_item`, `medication_taken`, `note`, `pause_span` (at most one open span, by a partial unique index), `settings` (one row, `id = 1`), `circle_member`, `invite_local` (first shape), `viewer_connection`, `outbox` |
| v2 | `settings.later_hidden_from` and `later_hidden_to`. Unused since step 25c, but kept so no migration is needed |
| v3 | `outbox.revision`; the `grant_upload` table (last `seq` and last accepted digest per grant, rows never deleted); `viewer_connection.position` |
| v4 | Drops and recreates `invite_local` as `invite_id`, `role`, `member_id`, with no secrets and no expiry. The token and code moved to the Keychain |
| v5 | `settings.stop_all_pending_since` |
| v6 | `invite_local.redeem_accepted` (recipient rows only) |
| v7 | `circle_member.grant_bind_mac` |
| v8 | `settings.costume_last_pick` |
| v9 | Four `tracker_def` rows from step 25e, with `INSERT OR IGNORE`: symptoms on; physical activity, digestion and pregnancy test off. Written as v8 on the step 25e branch and renumbered when main was merged in on 26 November |
| v10 | The `viewer_reminder` table, one row per connection at most |

`Schema.swift` also lists where the schema differs from design.md's table, and why.

### How GRDB tracks migrations

- GRDB records each applied migration's **identifier string** (`"v8"`) in the `grdb_migrations` table. It does not record what the migration did.
- On open, `migrate` runs every registered identifier that is not recorded yet, in registration order.
- An identifier already recorded is skipped, whatever its code is now.
- A recorded identifier this build doesn't know (for example from a branch with more migrations) is ignored. It is not an error.

So the real hazard is **one identifier meaning different things on two branches**. On 26 November both the step 25e branch and main added a "v8": trackers on the branch, the costume pick on main. A store that ran the branch's v8 has "v8" recorded, so it never runs main's v8. Its `settings` table then has no `costume_last_pick`, and reading or writing settings fails. Only a reset fixes such a store (see "Reset, update, screenshot" in the root README).

### Adding a migration

1. Add a function and register it at the end of `Schema.migrator`, with the next identifier.
2. Before merging, check main and every open branch for the same identifier. If two branches collide, renumber the one that has not shipped, and say so in its doc comment as v9's does.
3. Never edit, reorder or renumber a migration that has shipped. Add a new one.
4. Write literal SQL and literal values, never values computed from CycleCore types, so the migration does the same thing whenever it runs. New tables are `STRICT`.
5. Give a new column a default, or allow NULL, so existing rows stay valid.
6. Add a new table to `Schema.tables`.
7. In `SchemaTests`, update the two lists of applied migrations, and add a test for the new migration, for example migrate `upTo:` the one before, write rows, then migrate.
8. For a new `settings` column, update `StoredSettings`, `LogReader.fetchSettings` and `LogReader.writeSettings`. The write must stay an upsert, never `INSERT OR REPLACE`: replacing the row would reset columns `StoredSettings` doesn't hold, such as `stop_all_pending_since`.
9. A new CycleCore case stored in a CHECK column needs a migration too. `SchemaTests.testEveryCycleCoreOptionFitsTheSchema` fails until there is one. A new built-in tracker needs its `tracker_def` row from a migration, as v9 does, because `tracker_value.tracker_id` references it.
10. Update the table in design.md, "Data Models > On device (SQLCipher)".

## Tests

- Run `swift test` in `Packages/CycleStore`, or `xcodebuild test -scheme CycleStore` with an iOS simulator destination. The root README has the full commands.
- macOS is listed in `Package.swift` only so that `swift test` runs on the Mac. `StoreLocation.defaultCacheDirectories()` is empty on macOS, so tests never empty the Mac's shared cache folders.
- The data protection keychain needs entitlements that `swift test` doesn't have. Tests use `InMemorySecretStore` instead of `KeychainSecretStore`. Other stand-ins: `InMemoryInstallMarker`, `StubBiometricAuthenticator`, `ManualLockClock` and `AlwaysAvailableProtectedData`.
- `SharingDevIntegrationTests` runs two `SyncClient`s against the deployed `SharingDev` stack. It is skipped unless `SHARING_DEV_URL` is set, and refuses `SharingProd`'s host. It deletes both accounts at the end, also when a step fails. The command is in the file's header.
- `EncryptionTests` checks that GRDB is linked against SQLCipher and that no plaintext reaches any file.
- Link SQLite only once. `Packages/GRDB.swift` is GRDB patched to link SQLCipher. Nothing in the app may use the system SQLite: no `import SQLite3`, no `libsqlite3.tbd`, and no package that depends on upstream GRDB. See [`docs/spike-grdb-sqlcipher.md`](../../docs/spike-grdb-sqlcipher.md) for why, and for how to update GRDB.

# Spike: GRDB with SQLCipher through Swift Package Manager

**Status:** done on 13 November 2026 (task 1.2). SQLCipher works through SPM. The fallback (plain GRDB with iOS file protection) is not needed.

## Decision

`LogStore` uses **GRDB 7.12.0 linked against SQLCipher 4.20.0 Community Edition**, both through Swift Package Manager. GRDB comes from a patched local copy, because upstream GRDB only links SQLCipher from a modified `Package.swift`.

## What I tried

- **GRDB.swift v7.12.0**, the latest tag. Since 7.10.0 (February 2026) GRDB supports SQLCipher with SPM, but you have to fork it and edit its `Package.swift`. The edits are marked in that file by comments containing "GRDB+SQLCipher" ([GRDB README, Encryption](https://github.com/groue/GRDB.swift#encryption), [release announcement](https://forums.swift.org/t/grdb-v7-10-0-android-linux-windows-and-sqlcipher-swiftpm/84754)). The author expects this to need a fork for years, until Xcode supports package traits.
- **SQLCipher.swift 4.20.0** from Zetetic ([sqlcipher/SQLCipher.swift](https://github.com/sqlcipher/SQLCipher.swift)), the official SPM distribution. It is a binary target: a signed, dynamic `SQLCipher.xcframework` (49 MB zip) with iOS device, iOS Simulator and macOS slices. Xcode embeds it automatically.
- I did not use third-party GRDB+SQLCipher forks. The ones I found pin older GRDB versions or belong to other companies' apps.

The spike is in [`spikes/grdb-sqlcipher/`](../spikes/grdb-sqlcipher):

| File | Purpose |
|---|---|
| `grdb-sqlcipher.patch` | Exactly the upstream "GRDB+SQLCipher" edits to `Package.swift`, nothing else |
| `scripts/fetch-grdb-sqlcipher.sh [dest]` | Downloads GRDB v7.12.0, keeps `Package.swift`, `LICENSE`, `GRDB/` and `Sources/` (4.9 MB, no `.git`), applies the patch. Safe to re-run. |
| `Package.swift` | Spike package that depends on `Vendor/GRDB.swift` by path |
| `Sources/EncryptedStoreSpike/EncryptedStore.swift` | Opens a `DatabasePool` with a random 32-byte key |
| `Tests/EncryptedStoreSpikeTests/EncryptedStoreTests.swift` | The checks below (Swift Testing) |

To rerun: `cd spikes/grdb-sqlcipher && scripts/fetch-grdb-sqlcipher.sh && swift test`.

## Results

Toolchain: Xcode 27.2 (27B52), Swift 6.4.2, macOS 27.2.1 on arm64. The active developer directory on this Mac is the Command Line Tools, so every command ran with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.

| Check | Result |
|---|---|
| Resolve and build on macOS (`swift build`) | Builds. GRDB emits Sendable warnings only. The first resolve downloads the 49 MB SQLCipher binary and was slow here. |
| Build for iOS Simulator and iOS device (`xcodebuild`, generic destinations) | `BUILD SUCCEEDED` for both |
| `PRAGMA cipher_version` | `4.20.0 community`, SQLite 3.54.1 |
| Write a row, close, reopen with the same key, read it | Passes |
| File header is not `SQLite format 3`, and the row's text is absent from the database and WAL files | Passes |
| Open with the wrong key | Fails: `SQLite error 26: file is not a database` (`SQLITE_NOTADB`) |
| Open with no key, which is the state after the key is destroyed | Fails with the same error |
| Test binary links the system `libsqlite3` | No. It links only `@rpath/SQLCipher.framework`. |

The tests ran on macOS only. No iOS Simulator runtime is installed (`xcrun simctl list runtimes` is empty), so nothing ran on iOS. The iOS builds compile the same code against the iOS slices of SQLCipher. The first full link into an iOS app, and the first run on a simulator, happen in task 6.1.

GRDB checks the key when it opens a connection. `DatabasePool(path:configuration:)` itself throws `DatabaseError` with `resultCode == .SQLITE_NOTADB` for a wrong or missing key. `LogStore` can use this to detect "database file present but key missing" and start fresh, as the design's error handling requires.

## What later tasks should use

Task 6.1 vendors the patched GRDB next to `CycleCore` and commits it:

```sh
spikes/grdb-sqlcipher/scripts/fetch-grdb-sqlcipher.sh Packages/GRDB.swift
```

From a Swift package in `Packages/` (for example a persistence package that holds `LogStore`):

```swift
dependencies: [
    .package(path: "../GRDB.swift"),
],
targets: [
    .target(
        name: "LogStore",
        dependencies: [.product(name: "GRDB", package: "GRDB.swift")]
    ),
]
```

From the Xcode app project: add `Packages/GRDB.swift` as a local package and link the `GRDB` product to the app target.

The package identity is `GRDB.swift`, the same as upstream. If the team later prefers a GitHub fork, only the `.package(...)` line changes, for example `.package(url: "https://github.com/Larkwin/GRDB.swift.git", exact: "7.12.0-sqlcipher")`. That fork does not exist yet.

Rules that follow from the spike:

- **Link SQLite only once.** Nothing else in the app may use the system SQLite: no `import SQLite3`, no `libsqlite3.tbd`, and no package that depends on upstream GRDB (GRDBQuery, GRDBSnapshotTesting, SQLiteData). Two SQLite copies cause linker conflicts or the runtime error "GRDB is not linked against SQLCipher". The design uses none of these.
- **Use a raw key.** Generate 32 random bytes and pass them as SQLCipher's raw-key form `x'<64 hex digits>'` through `db.usePassphrase(_: Data)` in `Configuration.prepareDatabase`. SQLCipher then skips its PBKDF2 step (256,000 iterations by default in SQLCipher 4), which would otherwise run on every connection. `EncryptedStore.swift` shows the code.
- **Updating GRDB:** change `GRDB_VERSION` in the script and regenerate. If the patch no longer applies, redo the "GRDB+SQLCipher" edits by hand and regenerate the patch with `git diff`.
- **Licences:** GRDB is MIT and SQLCipher Community Edition is BSD-style. The script keeps GRDB's `LICENSE` file.

## Fallback, not taken

If SQLCipher had failed: upstream GRDB (`.package(url: "https://github.com/groue/GRDB.swift.git", from: "7.12.0")`) with the database directory set to `FileProtectionType.complete`. That fallback has two costs. The database could not be read while the phone is locked, which blocks background outbox flushes. Delete everything would also have no single key to destroy, so Req 9.7 would depend on deleting files.

Content from the linked sources was rephrased for compliance with licensing restrictions.

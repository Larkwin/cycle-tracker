// Delete everything: intent before key, key before cleanup, retries with
// backoff, resume after a kill, identity key kept until the server confirms
// (task 6.10; design.md, "Delete everything" and "Error Handling"; Req 9.7,
// 9.8, 9.10).
@testable import CycleStore
import CycleCore
import Foundation
import XCTest

final class DeleteExecutorTests: XCTestCase {
    // MARK: Confirm

    @MainActor
    func testConfirmWritesTheIntentThenDestroysTheKeyAndANoAccountDeleteEndsErased() async throws {
        let f = try Fixture(self, hasAccount: false)
        let database = try await f.openPopulatedDatabase()
        let oldKey = try XCTUnwrap(f.secrets.data(for: SecretAccount.databaseKey))
        let executor = f.makeExecutor()
        XCTAssertEqual(try executor.resume(), .intact)
        XCTAssertTrue(executor.status.dataVisible)

        try executor.confirm(closing: database)

        // When confirm returns, before any cleanup has run: the intent was
        // written first, then the key destroyed, and no file is touched yet.
        XCTAssertEqual(f.log.entries, ["intent.save localErased", "secret.remove db_key"])
        XCTAssertEqual(try f.intentFile.load(), DeleteSaga(phase: .localErased, hasAccount: false))
        XCTAssertTrue(AppDatabase.exists(at: f.directory.databaseURL))
        XCTAssertFalse(try f.secrets.accounts.contains { try f.secrets.data(for: $0) == oldKey })
        XCTAssertThrowsError(try AppDatabase(url: f.directory.databaseURL, key: DatabaseKey.random())) {
            XCTAssertTrue(AppDatabase.isKeyRejected($0), "\($0)")
        }
        XCTAssertEqual(executor.status, DeleteStatus(phase: .localErased, dataVisible: false,
                                                     sharingHasNotEnded: false, failedAttempts: 0))

        await executor.waitUntilIdle()

        XCTAssertEqual(executor.status, DeleteStatus(phase: .erased, dataVisible: false,
                                                     sharingHasNotEnded: false, failedAttempts: 0))
        XCTAssertEqual(f.log.entries, [
            "intent.save localErased", "secret.remove db_key",
            // Local cleanup.
            "secret.remove db_key", "secret.remove grant_key.g1",
            "secret.remove invite.\(Fixture.ownerInviteID.uuidString)",
            "secret.remove invite.\(Fixture.recipientInviteID.uuidString)",
            "secret.remove passcode_hash",
            // No account: straight to erased.
            "intent.remove",
        ])
        try f.assertEverythingErased()
        XCTAssertEqual(f.server.calls, 0)
        // The database this process had open is closed too.
        do {
            _ = try await GRDBLogStore(database: database).snapshot()
            XCTFail("the closed database still answered a read")
        } catch {}
    }

    @MainActor
    func testConfirmChangesNothingWhenTheIntentCannotBeWritten() async throws {
        let f = try Fixture(self, hasAccount: false)
        let database = try await f.openPopulatedDatabase()
        defer { try? database.close() }
        // A regular file where the intent's folder should be.
        let blocker = f.directory.url.appendingPathComponent("blocker")
        try Data().write(to: blocker)
        let executor = f.makeExecutor(intent: DeleteIntentFile(url: blocker.appendingPathComponent("delete-intent.json")))

        XCTAssertThrowsError(try executor.confirm(closing: database))

        XCTAssertEqual(executor.status, .intact)
        XCTAssertNotNil(try f.secrets.data(for: SecretAccount.databaseKey))
        let log = try await GRDBLogStore(database: database).snapshot()
        XCTAssertEqual(log.days[day0]?.bleed?.flow, .heavy)
    }

    // MARK: With an account

    @MainActor
    func testTheIdentityKeyStaysUntilTheServerConfirmsAndRetriesBackOff() async throws {
        let f = try Fixture(self, hasAccount: true)
        f.server.script = Array(repeating: .failure(FakeAccountServer.Offline()), count: 5)
        f.sleeper.onSleep = { [secrets = f.secrets, intentFile = f.intentFile, log = f.waits] number in
            let phase = (try? intentFile.load())?.phase.rawValue ?? "none"
            let stored = secrets.accounts.joined(separator: ",")
            log.append("wait \(number): intent=\(phase) secrets=\(stored)")
        }
        let database = try await f.openPopulatedDatabase()
        let executor = f.makeExecutor()
        try executor.resume()

        try executor.confirm(closing: database)
        XCTAssertEqual(executor.status, DeleteStatus(phase: .localErased, dataVisible: false,
                                                     sharingHasNotEnded: true, failedAttempts: 0))
        await executor.waitUntilIdle()

        // Exponential, capped at 8 s by the fixture's backoff, no jitter.
        XCTAssertEqual(f.sleeper.requests, [1, 2, 4, 8, 8].map { Duration.seconds($0) })
        // During every wait: local cleanup is done, the record says
        // awaitingServer, and only the identity signing key is left.
        XCTAssertEqual(f.waits.entries, (1...5).map {
            "wait \($0): intent=awaitingServer secrets=identity_signing_key"
        })
        XCTAssertEqual(f.server.identityKeyPresentAtEachCall, Array(repeating: true, count: 6))
        XCTAssertEqual(Array(f.log.entries.suffix(4)), [
            "intent.save awaitingServer",
            // The server confirmed on the sixth call.
            "intent.save erased", "secret.removeAll", "intent.remove",
        ])
        XCTAssertFalse(f.log.entries.contains("secret.remove identity_signing_key"))
        XCTAssertTrue(f.log.entries.contains("secret.remove identity_agreement_key"))
        XCTAssertEqual(executor.status, DeleteStatus(phase: .erased, dataVisible: false,
                                                     sharingHasNotEnded: false, failedAttempts: 0))
        try f.assertEverythingErased()
    }

    /// Req 9.10: offline, the phone stays erased and says sharing has not
    /// ended; a retry trigger (network back) ends it at once.
    @MainActor
    func testOfflineWaitsWithSharingNotEndedUntilARetryTrigger() async throws {
        let f = try Fixture(self, hasAccount: true)
        f.server.script = [.failure(FakeAccountServer.Offline())]
        f.sleeper.mode = .untilCancelled
        let database = try await f.openPopulatedDatabase()
        let executor = f.makeExecutor()
        try executor.resume()

        try executor.confirm(closing: database)
        try await waitUntil { f.sleeper.requests.count == 1 }

        XCTAssertEqual(executor.status, DeleteStatus(phase: .awaitingServer, dataVisible: false,
                                                     sharingHasNotEnded: true, failedAttempts: 1))
        XCTAssertEqual(f.secrets.accounts, [SecretAccount.identitySigningKey])
        XCTAssertEqual(try f.intentFile.load(), DeleteSaga(phase: .awaitingServer, hasAccount: true))
        XCTAssertFalse(AppDatabase.exists(at: f.directory.databaseURL))

        executor.retryNow()
        await executor.waitUntilIdle()

        XCTAssertEqual(f.server.calls, 2)
        XCTAssertEqual(executor.status.phase, .erased)
        XCTAssertFalse(executor.status.sharingHasNotEnded)
        try f.assertEverythingErased()
    }

    @MainActor
    func testAnAccountThatIsAlreadyGoneCountsAsConfirmed() async throws {
        let f = try Fixture(self, hasAccount: true)
        f.server.script = [.success(.alreadyGone)]
        let database = try await f.openPopulatedDatabase()
        let executor = f.makeExecutor()

        try executor.confirm(closing: database)
        await executor.waitUntilIdle()

        XCTAssertEqual(f.server.calls, 1)
        XCTAssertEqual(f.sleeper.requests, [])
        XCTAssertEqual(executor.status.phase, .erased)
        try f.assertEverythingErased()
    }

    // MARK: Failures and relaunch

    @MainActor
    func testAFailedFileCleanupIsRetried() async throws {
        let f = try Fixture(self, hasAccount: false)
        let database = try await f.openPopulatedDatabase()
        try database.close()
        // A read-only folder makes deleting the database files fail.
        let folder = f.directory.databaseURL.deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        addTeardownBlock { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        f.sleeper.onSleep = { [secrets = f.secrets, intentFile = f.intentFile, log = f.waits, url = f.directory.databaseURL] _ in
            let phase = (try? intentFile.load())?.phase.rawValue ?? "none"
            let key = (try? secrets.data(for: SecretAccount.databaseKey)) != nil
            log.append("intent=\(phase) dbKey=\(key) dbFile=\(AppDatabase.exists(at: url))")
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        }
        let executor = f.makeExecutor()

        try executor.confirm()
        await executor.waitUntilIdle()

        XCTAssertEqual(f.waits.entries, ["intent=localErased dbKey=false dbFile=true"])
        XCTAssertEqual(f.sleeper.requests, [.seconds(1)])
        XCTAssertEqual(executor.status, DeleteStatus(phase: .erased, dataVisible: false,
                                                     sharingHasNotEnded: false, failedAttempts: 0))
        try f.assertEverythingErased()
    }

    /// The app was killed after the intent was written, with or without the
    /// key already destroyed. The next launch destroys the key before anything
    /// else, then finishes.
    @MainActor
    func testRelaunchResumesFromTheIntentAfterAKill() async throws {
        for keyAlreadyDestroyed in [false, true] {
            let f = try Fixture(self, hasAccount: true)
            let database = try await f.openPopulatedDatabase()
            try database.close()
            try f.intentFile.save(XCTUnwrap(DeleteSaga(phase: .localErased, hasAccount: true)))
            if keyAlreadyDestroyed {
                try f.secrets.removeData(for: SecretAccount.databaseKey)
            }
            let executor = f.makeExecutor()

            XCTAssertEqual(try executor.resume(), .localErased)
            XCTAssertNil(try f.secrets.data(for: SecretAccount.databaseKey))
            XCTAssertEqual(executor.status, DeleteStatus(phase: .localErased, dataVisible: false,
                                                         sharingHasNotEnded: true, failedAttempts: 0))
            await executor.waitUntilIdle()

            XCTAssertEqual(f.server.identityKeyPresentAtEachCall, [true])
            XCTAssertEqual(executor.status.phase, .erased)
            try f.assertEverythingErased()
        }
    }

    /// Killed after the server confirmed but before the identity key went:
    /// the relaunch finishes without calling the service again.
    @MainActor
    func testRelaunchAfterTheServerConfirmedOnlyFinishes() async throws {
        let f = try Fixture(self, hasAccount: true)
        try f.secrets.setData(Data(repeating: 2, count: 32), for: SecretAccount.identitySigningKey)
        try f.intentFile.save(XCTUnwrap(DeleteSaga(phase: .erased, hasAccount: true)))
        let executor = f.makeExecutor()

        XCTAssertEqual(try executor.resume(), .awaitingServer)
        XCTAssertFalse(executor.status.dataVisible)
        await executor.waitUntilIdle()

        XCTAssertEqual(f.server.calls, 0)
        XCTAssertEqual(executor.status.phase, .erased)
        XCTAssertEqual(f.secrets.accounts, [])
        XCTAssertNil(try f.intentFile.load())
    }

    @MainActor
    func testAnUndecodableIntentStillDeletes() async throws {
        let f = try Fixture(self, hasAccount: false)
        let database = try await f.openPopulatedDatabase()
        try database.close()
        try Data("{\"phase\":".utf8).write(to: f.intentURL)
        let executor = f.makeExecutor()

        XCTAssertEqual(try executor.resume(), .localErased)
        await executor.waitUntilIdle()

        XCTAssertEqual(executor.status.phase, .erased)
        try f.assertEverythingErased()
    }

    @MainActor
    func testStartAgainOnlyAfterErased() async throws {
        let f = try Fixture(self, hasAccount: false)
        let executor = f.makeExecutor()
        executor.startAgain()
        XCTAssertEqual(executor.status, .intact)

        try executor.confirm()
        executor.startAgain()
        XCTAssertEqual(executor.status.phase, .localErased)
        await executor.waitUntilIdle()
        executor.startAgain()
        XCTAssertEqual(executor.status, .intact)
    }

    // MARK: Parts

    func testBackoffIsExponentialCappedAndJittered() {
        let backoff = DeleteBackoff()
        XCTAssertEqual((1...10).map { backoff.delay(afterFailures: $0, unit: 0) },
                       [2, 4, 8, 16, 32, 64, 128, 256, 300, 300].map { Duration.seconds($0) })
        XCTAssertEqual(backoff.delay(afterFailures: 5_000, unit: 0), .seconds(300))
        XCTAssertEqual(backoff.delay(afterFailures: 3, unit: 0.5), .seconds(6))
        let jittered = backoff.delay(afterFailures: 3, unit: 0.999_999)
        XCTAssertGreaterThan(jittered, .seconds(4))
        XCTAssertLessThan(jittered, .seconds(8))
    }

    func testIntentFileRoundTripsAndRemovesIdempotently() throws {
        let directory = try TemporaryDirectory(for: self)
        let file = DeleteIntentFile(url: directory.url.appendingPathComponent("delete-intent.json"))
        XCTAssertNil(try file.load())

        try file.save(XCTUnwrap(DeleteSaga(phase: .awaitingServer, hasAccount: true)))
        XCTAssertEqual(try String(contentsOf: file.url, encoding: .utf8),
                       #"{"hasAccount":true,"phase":"awaitingServer"}"#)
        XCTAssertEqual(try file.load(), DeleteSaga(phase: .awaitingServer, hasAccount: true))
        XCTAssertEqual(try file.url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)

        try file.remove()
        try file.remove()
        XCTAssertNil(try file.load())
    }
}

// MARK: - Fixture

/// One test's device: a temp folder with the database, the install marker on
/// disk, the intent file and a cache folder, and secrets in memory.
@MainActor
private final class Fixture {
    /// The open invites `openPopulatedDatabase` adds, one on each side.
    nonisolated static let ownerInviteID = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
    nonisolated static let recipientInviteID = UUID(uuidString: "00000000-0000-4000-8000-000000000002")!

    let directory: TemporaryDirectory
    let hasAccount: Bool
    let secrets = InMemorySecretStore()
    /// Writes to the secret store and the intent record, in order.
    let log = OperationLog()
    /// What the sleeper hooks saw during each wait.
    let waits = OperationLog()
    let server: FakeAccountServer
    let sleeper = TestSleeper()

    init(_ testCase: XCTestCase, hasAccount: Bool) throws {
        directory = try TemporaryDirectory(for: testCase)
        self.hasAccount = hasAccount
        server = FakeAccountServer(secrets: secrets)
    }

    var intentURL: URL { directory.url.appendingPathComponent("delete-intent.json") }
    var intentFile: DeleteIntentFile { DeleteIntentFile(url: intentURL) }
    var cacheURL: URL { directory.url.appendingPathComponent("caches", isDirectory: true) }

    func makeExecutor(intent: DeleteIntentFile? = nil) -> DeleteExecutor {
        DeleteExecutor(databaseURL: directory.databaseURL,
                       intent: LoggingIntentStore(base: intent ?? intentFile, log: log),
                       secrets: LoggingSecretStore(base: secrets, log: log),
                       server: server,
                       cacheDirectories: [cacheURL],
                       backoff: DeleteBackoff(initial: .seconds(1), multiplier: 2, maximum: .seconds(8), jitter: 0.5),
                       sleeper: sleeper,
                       jitter: { 0 })
    }

    /// Opens the database the way the app does, logs a bleed day, and adds the
    /// secrets and cache files a user of sharing has.
    func openPopulatedDatabase() async throws -> AppDatabase {
        let result = try StoreBootstrap(databaseURL: directory.databaseURL, secrets: secrets,
                                        marker: FileInstallMarker(url: directory.markerURL)).open()
        try await GRDBLogStore(database: result.database).setBleed(day0, flow: .heavy)
        try secrets.setData(Data(repeating: 1, count: 32), for: SecretAccount.grantKey("g1"))
        try secrets.setData(Data("hash".utf8), for: "passcode_hash")
        // An open invite on each side: its Keychain item and its row.
        let invites = InviteSecrets(database: result.database, secrets: secrets)
        try invites.addOwnerInvite(Self.ownerInviteID, memberID: UUID(), token: Data(0..<16), code: "ABCD-EFGH")
        try invites.addRecipientInvite(Self.recipientInviteID, token: Data(16..<32))
        if hasAccount {
            try secrets.setData(Data(repeating: 2, count: 32), for: SecretAccount.identitySigningKey)
            try secrets.setData(Data(repeating: 3, count: 32), for: SecretAccount.identityAgreementKey)
        }
        try FileManager.default.createDirectory(at: cacheURL, withIntermediateDirectories: true)
        try Data("2026-11-01,heavy".utf8).write(to: cacheURL.appendingPathComponent("export.csv"))
        return result.database
    }

    /// Nothing is left but the install marker and the empty folders.
    func assertEverythingErased(file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(secrets.accounts, [], file: file, line: line)
        XCTAssertNil(try intentFile.load(), file: file, line: line)
        XCTAssertEqual(try directory.allFiles().map(\.lastPathComponent), ["install-marker"], file: file, line: line)
    }
}

/// A list of strings that any thread can append to.
private final class OperationLog: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []

    func append(_ entry: String) {
        lock.withLock { items.append(entry) }
    }

    var entries: [String] { lock.withLock { items } }
}

/// Records every write to the secrets in `log`.
private struct LoggingSecretStore: ListableSecretStore {
    let base: InMemorySecretStore
    let log: OperationLog

    func data(for account: String) throws -> Data? { try base.data(for: account) }
    func setData(_ data: Data, for account: String) throws {
        log.append("secret.set \(account)")
        try base.setData(data, for: account)
    }
    func removeData(for account: String) throws {
        log.append("secret.remove \(account)")
        try base.removeData(for: account)
    }
    func removeAll() throws {
        log.append("secret.removeAll")
        try base.removeAll()
    }
    func allAccounts() throws -> [String] { try base.allAccounts() }
}

/// Records every write to the intent record in `log`.
private struct LoggingIntentStore: DeleteIntentStore {
    let base: DeleteIntentFile
    let log: OperationLog

    func load() throws -> DeleteSaga? { try base.load() }
    func save(_ saga: DeleteSaga) throws {
        log.append("intent.save \(saga.phase)")
        try base.save(saga)
    }
    func remove() throws {
        log.append("intent.remove")
        try base.remove()
    }
}

/// `DELETE /account` with scripted results. Each call takes the next one;
/// once the script is used up, calls answer `.deleted`.
private final class FakeAccountServer: AccountDeleting, @unchecked Sendable {
    struct Offline: Error {}

    private let lock = NSLock()
    private let secrets: InMemorySecretStore
    private var pending: [Result<AccountDeletionOutcome, any Error>] = []
    private var keyPresent: [Bool] = []

    init(secrets: InMemorySecretStore) {
        self.secrets = secrets
    }

    var script: [Result<AccountDeletionOutcome, any Error>] {
        get { lock.withLock { pending } }
        set { lock.withLock { pending = newValue } }
    }

    /// Whether the identity signing key was stored when each call arrived.
    var identityKeyPresentAtEachCall: [Bool] { lock.withLock { keyPresent } }
    var calls: Int { identityKeyPresentAtEachCall.count }

    func deleteAccount() async throws -> AccountDeletionOutcome {
        let result: Result<AccountDeletionOutcome, any Error> = lock.withLock {
            keyPresent.append((try? secrets.data(for: SecretAccount.identitySigningKey)) != nil)
            return pending.isEmpty ? .success(.deleted) : pending.removeFirst()
        }
        return try result.get()
    }
}

/// Records each requested wait. `immediate` returns at once; `untilCancelled`
/// waits until `retryNow()` cancels it.
private final class TestSleeper: DeleteRetrySleeper, @unchecked Sendable {
    enum Mode { case immediate, untilCancelled }

    private let lock = NSLock()
    private var currentMode = Mode.immediate
    private var waits: [Duration] = []
    private var hook: (@Sendable (Int) -> Void)?

    var mode: Mode {
        get { lock.withLock { currentMode } }
        set { lock.withLock { currentMode = newValue } }
    }

    /// Runs at the start of each wait with its number, counted from 1.
    var onSleep: (@Sendable (Int) -> Void)? {
        get { lock.withLock { hook } }
        set { lock.withLock { hook = newValue } }
    }

    var requests: [Duration] { lock.withLock { waits } }

    func sleep(for duration: Duration) async throws {
        let (mode, hook, number) = lock.withLock {
            waits.append(duration)
            return (currentMode, self.hook, waits.count)
        }
        hook?(number)
        if mode == .untilCancelled {
            try await Task.sleep(for: .seconds(3_600))
        }
    }
}

/// Polls `condition` on the main actor until it holds. Fails after `timeout`.
@MainActor
private func waitUntil(timeout: Duration = .seconds(5), file: StaticString = #filePath, line: UInt = #line,
                       _ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now + timeout
    while !condition() {
        guard ContinuousClock.now < deadline else {
            XCTFail("Timed out waiting for the condition", file: file, line: line)
            throw CancellationError()
        }
        try await Task.sleep(for: .milliseconds(2))
    }
}

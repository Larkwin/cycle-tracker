import CycleCore
import Foundation
import Observation

// Delete everything: the executor that makes the device match the `DeleteSaga`
// reducer (design.md, "Delete everything" and "Error Handling"; Req 9.7, 9.8,
// 9.10; Property 33).
//
// Order of operations:
//
// 1. Confirm (`confirm(closing:)`):
//    a. Read whether there is an account: the identity signing key is stored.
//    b. Write the intent record in `localErased`. If a or b fails, nothing has
//       changed and `confirm` throws.
//    c. Destroy the database key. From here the log data is unreadable and the
//       status says `dataVisible == false`.
// 2. Local cleanup, retried with backoff until it succeeds:
//    destroy the database key again (in case 1c failed or the app was killed
//    before it), close the open database, delete the database files (with WAL,
//    SHM and journal), delete the contents of the cache folders, and delete
//    every secret except `SecretAccount.keptUntilAccountDeleted` (all of them
//    without an account). `install-marker` is never touched.
//    Then, with an account, save the intent in `awaitingServer`. Without one,
//    delete the intent and reach `erased`.
// 3. Server step, with an account, retried with backoff until it succeeds:
//    `DELETE /account`. `.deleted` and `.alreadyGone` both count as confirmed.
//    Save the intent in `erased`, so a relaunch never calls the service again
//    without the identity key.
// 4. Finish: delete every remaining secret (the identity signing key), then
//    the intent record. Only now does the status show `erased`, and the user
//    can start again.
//
// A crash at any point leaves an intent record that `resume()` picks up at the
// next launch, or no record and nothing left to do.

// MARK: - Server step

/// What `DELETE /account` reported.
public enum AccountDeletionOutcome: Sendable, Equatable {
    /// The service erased the account: its grants ended and its snapshots,
    /// invites and push tokens are purged.
    case deleted
    /// The service has no such account, for example on a retry after a lost
    /// response, or when registration never reached it. Counts as success.
    case alreadyGone
}

/// The server step of delete everything. `SyncClient` (task 7.3) implements it.
public protocol AccountDeleting: Sendable {
    /// Calls `DELETE /account`, authenticated with the identity signing key
    /// stored under `SecretAccount.identitySigningKey`.
    ///
    /// Return `.deleted` only when the service answers that the purge is
    /// complete, and `.alreadyGone` when it says the account does not exist.
    /// Throw for anything else: offline, timeout, a server error or a lost
    /// response. The executor then retries with backoff. The call is
    /// idempotent on the service, so a retry is always safe.
    func deleteAccount() async throws -> AccountDeletionOutcome
}

// MARK: - Retry timing

/// Exponential backoff with a cap and jitter, for the retries of delete
/// everything.
///
/// After `n` consecutive failures the next attempt waits
/// `min(initial × multiplier^(n−1), maximum) × (1 − jitter × u)`, where `u` in
/// `0..<1` is random. With the defaults the waits are about 2, 4, 8 … seconds,
/// up to 5 minutes, and each is between half and all of that value.
public struct DeleteBackoff: Sendable, Equatable {
    public let initial: Duration
    public let multiplier: Double
    public let maximum: Duration
    /// The share of each wait that is random, in `0...1`.
    public let jitter: Double

    public init(initial: Duration = .seconds(2), multiplier: Double = 2,
                maximum: Duration = .seconds(300), jitter: Double = 0.5) {
        precondition(initial > .zero && maximum >= initial, "need 0 < initial <= maximum")
        precondition(multiplier >= 1, "multiplier must be at least 1")
        precondition((0...1).contains(jitter), "jitter must be in 0...1")
        self.initial = initial
        self.multiplier = multiplier
        self.maximum = maximum
        self.jitter = jitter
    }

    public static let standard = DeleteBackoff()

    /// The wait before the next attempt after `failures` consecutive failures
    /// (counted from 1). `unit` in `0..<1` picks the jitter; 0 gives the full
    /// capped value.
    public func delay(afterFailures failures: Int, unit: Double) -> Duration {
        let exponent = Double(max(failures, 1) - 1)
        let capped = min(initial.inSeconds * pow(multiplier, exponent), maximum.inSeconds)
        let u = unit.isFinite ? min(max(unit, 0), 1) : 0
        return .seconds(capped * (1 - jitter * u))
    }
}

/// Waits between retries. Injected so that tests control time.
public protocol DeleteRetrySleeper: Sendable {
    /// Suspends for `duration`. Throws `CancellationError` when the task is
    /// cancelled, which is how `retryNow()` cuts a wait short.
    func sleep(for duration: Duration) async throws
}

/// Sleeps on the continuous clock, which keeps counting while the device sleeps.
public struct ContinuousClockSleeper: DeleteRetrySleeper {
    public init() {}

    public func sleep(for duration: Duration) async throws {
        try await Task.sleep(for: duration, clock: .continuous)
    }
}

private extension Duration {
    var inSeconds: Double {
        Double(components.seconds) + Double(components.attoseconds) * 1e-18
    }
}

// MARK: - Status

/// What the Settings screen (task 8.10) shows about delete everything.
public struct DeleteStatus: Equatable, Sendable {
    /// The last phase the device fully matches. It reads `erased` only once
    /// every secret and the intent record are gone, so the user can start again.
    public let phase: DeletePhase
    /// Whether the app may show any log data. False from confirmation onwards
    /// (Req 9.7).
    public let dataVisible: Bool
    /// True while there is an account and the service has not confirmed
    /// `DELETE /account`. Viewers may still read the last snapshot they
    /// received, and the screen must say that sharing has not ended yet
    /// (Req 9.10).
    public let sharingHasNotEnded: Bool
    /// Consecutive failed attempts at the current step. 0 after a success.
    public let failedAttempts: Int

    public init(phase: DeletePhase, dataVisible: Bool, sharingHasNotEnded: Bool, failedAttempts: Int) {
        self.phase = phase
        self.dataVisible = dataVisible
        self.sharingHasNotEnded = sharingHasNotEnded
        self.failedAttempts = failedAttempts
    }

    /// The status of an app with nothing deleted.
    public static let intact = DeleteStatus(phase: .intact, dataVisible: true,
                                            sharingHasNotEnded: false, failedAttempts: 0)
}

// MARK: - Executor

/// Carries out delete everything and retries it until it finishes.
///
/// The app makes one at launch, calls `resume()` before `StoreBootstrap.open()`,
/// and opens the log store only when the phase is `intact`. Settings calls
/// `confirm(closing:)`. Network path changes and returning to the foreground
/// call `retryNow()` (task 10.1).
@MainActor
@Observable
public final class DeleteExecutor {
    /// Observable status for the Settings screen.
    public private(set) var status: DeleteStatus = .intact

    public let databaseURL: URL
    public let cacheDirectories: [URL]
    private let intent: any DeleteIntentStore
    private let secrets: any ListableSecretStore
    private let server: any AccountDeleting
    private let backoff: DeleteBackoff
    private let sleeper: any DeleteRetrySleeper
    private let jitter: @Sendable () -> Double

    /// The reducer state. It matches the intent record whenever one exists.
    @ObservationIgnored private var saga = DeleteSaga(hasAccount: false)
    /// The saga is `erased` but the remaining secrets or the intent record may
    /// still exist.
    @ObservationIgnored private var finishPending = false
    @ObservationIgnored private var failures = 0
    /// The database that was open at confirmation, closed during cleanup.
    @ObservationIgnored private var openDatabase: AppDatabase?
    @ObservationIgnored private var driver: Task<Void, Never>?
    @ObservationIgnored private var backoffWait: Task<Void, Never>?
    /// `retryNow()` arrived during an attempt: skip the wait if it fails.
    @ObservationIgnored private var retryRequested = false

    /// - Parameters:
    ///   - databaseURL: the main database. Its file and companion files are deleted.
    ///   - intent: where the `delete_intent` record is kept, outside the database.
    ///   - secrets: the app's one secret store.
    ///   - server: the `DELETE /account` call.
    ///   - cacheDirectories: folders whose contents are deleted. Must not hold
    ///     the intent record, the database or `install-marker`.
    ///   - jitter: random numbers in `0..<1` for `backoff`.
    public init(databaseURL: URL,
                intent: any DeleteIntentStore,
                secrets: any ListableSecretStore,
                server: any AccountDeleting,
                cacheDirectories: [URL] = [],
                backoff: DeleteBackoff = .standard,
                sleeper: any DeleteRetrySleeper = ContinuousClockSleeper(),
                jitter: @escaping @Sendable () -> Double = { Double.random(in: 0..<1) }) {
        self.databaseURL = databaseURL
        self.intent = intent
        self.secrets = secrets
        self.server = server
        self.cacheDirectories = cacheDirectories
        self.backoff = backoff
        self.sleeper = sleeper
        self.jitter = jitter
    }

    /// The app's real locations, with secrets in the Keychain.
    public static func live(server: any AccountDeleting) throws -> DeleteExecutor {
        DeleteExecutor(databaseURL: try StoreLocation.defaultDatabaseURL(),
                       intent: DeleteIntentFile(url: try StoreLocation.defaultDeleteIntentURL()),
                       secrets: KeychainSecretStore(),
                       server: server,
                       cacheDirectories: StoreLocation.defaultCacheDirectories())
    }

    // MARK: Entry points

    /// Launch entry point: resumes a delete that a crash or kill interrupted.
    ///
    /// Call it before `StoreBootstrap.open()`. When it returns anything but
    /// `intact`, show no data and do not open the store. A record that cannot
    /// be decoded still means the user confirmed, so the delete starts again
    /// from `localErased`.
    ///
    /// - Throws: when the record or the account check cannot be read. Open
    ///   nothing and call it again later.
    @discardableResult
    public func resume() throws -> DeletePhase {
        guard saga.phase == .intact else { return status.phase }
        var restored: DeleteSaga
        do {
            guard let loaded = try intent.load() else { return status.phase }
            restored = loaded
        } catch is DecodingError {
            restored = DeleteSaga(hasAccount: try hasAccount())
            restored.apply(.confirm)
        }
        restored.apply(.relaunch)
        saga = restored
        finishPending = restored.phase == .erased
        failures = 0
        // The record may have been written just before a kill, with the key
        // still stored. Local cleanup also retries this.
        if !saga.dbKeyExists {
            try? secrets.removeData(for: SecretAccount.databaseKey)
        }
        publish()
        startDriving()
        return status.phase
    }

    /// The user confirmed delete everything on the screen that says it cannot
    /// be undone (Req 9.8).
    ///
    /// When it returns, the database key is destroyed, so the log data is
    /// unreadable whether or not the device is online, and the status hides it
    /// (Req 9.7). Cleanup and the server step continue in the background.
    ///
    /// - Parameter database: the open app database, if any. It is closed during
    ///   cleanup so that this process cannot read it either. Tear down
    ///   everything that reads it first.
    /// - Throws: only when nothing has changed, because the account check or
    ///   the intent write failed. The data is then still there and visible.
    public func confirm(closing database: AppDatabase? = nil) throws {
        guard saga.phase == .intact else { return }
        var next = DeleteSaga(hasAccount: try hasAccount())
        next.apply(.confirm)
        try intent.save(next)
        saga = next
        openDatabase = database
        failures = 0
        publish()
        // The single operation that makes the log data unreadable. When it
        // fails, local cleanup tries it again before anything else.
        try? secrets.removeData(for: SecretAccount.databaseKey)
        startDriving()
    }

    /// Retry trigger for network path changes and returning to the foreground.
    /// Cuts a waiting retry short. Does nothing when no delete is in progress.
    public func retryNow() {
        if let backoffWait {
            backoffWait.cancel()
        } else if driver != nil {
            retryRequested = true
        } else if saga.phase == .localErased || saga.phase == .awaitingServer || finishPending {
            startDriving()
        }
    }

    /// Returns to `intact` after `erased`, so that what the user creates next
    /// can be deleted too. Does nothing in any other phase.
    public func startAgain() {
        guard status.phase == .erased else { return }
        saga = DeleteSaga(hasAccount: false)
        failures = 0
        publish()
    }

    /// Waits until the work stops: the saga is `intact` or fully `erased`.
    /// Never returns while a retry waits on a sleeper that does not return.
    func waitUntilIdle() async {
        await driver?.value
    }

    // MARK: Driving the saga

    private func startDriving() {
        guard driver == nil else { return }
        driver = Task { [weak self] in
            await self?.drive()
        }
    }

    private func drive() async {
        defer { driver = nil }
        while true {
            switch saga.phase {
            case .intact:
                return
            case .localErased:
                do {
                    try performLocalCleanup()
                    try completeLocalCleanup()
                } catch {
                    saga.apply(.localCleanupFailed)
                    await waitAfterFailure()
                }
            case .awaitingServer:
                do {
                    _ = try await server.deleteAccount()
                } catch {
                    saga.apply(.serverFailed)
                    await waitAfterFailure()
                    continue
                }
                do {
                    try recordServerConfirmed()
                } catch {
                    await waitAfterFailure()
                }
            case .erased:
                guard finishPending else { return }
                do {
                    try finishErase()
                } catch {
                    await waitAfterFailure()
                }
            }
        }
    }

    private func hasAccount() throws -> Bool {
        try secrets.data(for: SecretAccount.identitySigningKey) != nil
    }

    /// Idempotent: each step succeeds when its target is already gone.
    private func performLocalCleanup() throws {
        try secrets.removeData(for: SecretAccount.databaseKey)
        if let openDatabase {
            try openDatabase.close()
            self.openDatabase = nil
        }
        try AppDatabase.removeFiles(at: databaseURL)
        for directory in cacheDirectories {
            try Self.removeContents(of: directory)
        }
        let kept = saga.hasAccount ? SecretAccount.keptUntilAccountDeleted : []
        for account in try secrets.allAccounts() where !kept.contains(account) {
            try secrets.removeData(for: account)
        }
    }

    /// Persists the next phase before adopting it. Without an account the next
    /// phase is `erased`, and the record is deleted instead.
    private func completeLocalCleanup() throws {
        var next = saga
        next.apply(.localCleanupDone)
        if next.intentExists {
            try intent.save(next)
        } else {
            try intent.remove()
        }
        saga = next
        failures = 0
        publish()
    }

    /// Saves the record in `erased` before any secret goes, so that a relaunch
    /// after a kill finishes the removal and does not call the service again
    /// without the identity key.
    private func recordServerConfirmed() throws {
        var next = saga
        next.apply(.serverConfirmed)
        try intent.save(next)
        saga = next
        finishPending = true
        failures = 0
    }

    /// Deletes the remaining secrets and then the record.
    private func finishErase() throws {
        try secrets.removeAll()
        try intent.remove()
        finishPending = false
        failures = 0
        publish()
    }

    private func waitAfterFailure() async {
        failures += 1
        publish()
        if retryRequested {
            retryRequested = false
            return
        }
        let delay = backoff.delay(afterFailures: failures, unit: jitter())
        let sleeper = self.sleeper
        let wait = Task { _ = try? await sleeper.sleep(for: delay) }
        backoffWait = wait
        await wait.value
        backoffWait = nil
    }

    private func publish() {
        // While the last removals are pending, keep showing the phase before
        // `erased`, so the user cannot start again before they are done.
        let phase: DeletePhase = (saga.phase == .erased && finishPending)
            ? (saga.hasAccount ? .awaitingServer : .localErased)
            : saga.phase
        let next = DeleteStatus(
            phase: phase,
            dataVisible: saga.dataVisible,
            sharingHasNotEnded: saga.hasAccount && (saga.phase == .localErased || saga.phase == .awaitingServer),
            failedAttempts: failures
        )
        if next != status {
            status = next
        }
    }

    private static func removeContents(of directory: URL) throws {
        let items: [URL]
        do {
            items = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return
        }
        for item in items {
            do {
                try FileManager.default.removeItem(at: item)
            } catch let error as CocoaError where error.code == .fileNoSuchFile {
                continue
            }
        }
    }
}

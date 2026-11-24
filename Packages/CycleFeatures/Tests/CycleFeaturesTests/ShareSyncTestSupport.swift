import CryptoKit
import CycleCore
import CycleFeatures
import CycleStore
import Foundation
import XCTest

// Fakes for the sharing sync tests (task 6.8): the network path, the log
// store, the service's two calls, and protected data.

/// An encrypted app database in a temporary folder, with no `LogStore`.
func makeDatabase(_ testCase: XCTestCase) throws -> AppDatabase {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("cyclefeatures-sync-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    testCase.addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
    return try StoreBootstrap(databaseURL: folder.appendingPathComponent("db/log.sqlite"),
                              secrets: InMemorySecretStore(), marker: InMemoryInstallMarker()).open().database
}

/// A network path the test switches. New streams get the current value first.
final class FakePathMonitor: NetworkPathMonitoring, @unchecked Sendable {
    private let lock = NSLock()
    private var current: Bool?
    private var continuations: [UUID: AsyncStream<Bool>.Continuation] = [:]

    init(_ initial: Bool? = nil) {
        current = initial
    }

    var subscribers: Int { lock.withLock { continuations.count } }

    func pathUpdates() -> AsyncStream<Bool> {
        let (stream, continuation) = AsyncStream.makeStream(of: Bool.self)
        let id = UUID()
        let value = lock.withLock { () -> Bool? in
            continuations[id] = continuation
            return current
        }
        continuation.onTermination = { [weak self] _ in
            self?.lock.withLock { _ = self?.continuations.removeValue(forKey: id) }
        }
        if let value { continuation.yield(value) }
        return stream
    }

    func send(_ satisfied: Bool) {
        let targets = lock.withLock { () -> [AsyncStream<Bool>.Continuation] in
            current = satisfied
            return Array(continuations.values)
        }
        for continuation in targets { continuation.yield(satisfied) }
    }
}

/// A `LogStore` whose log the test sets. Only `observe()` and `snapshot()` work.
final class FakeLogStore: LogStore, @unchecked Sendable {
    struct Unsupported: Error {}

    private let lock = NSLock()
    private var current: RawLog
    private var continuations: [UUID: AsyncStream<RawLog>.Continuation] = [:]

    init(_ log: RawLog = RawLog()) {
        current = log
    }

    var log: RawLog { lock.withLock { current } }

    func set(_ log: RawLog) {
        let targets = lock.withLock { () -> [AsyncStream<RawLog>.Continuation] in
            current = log
            return Array(continuations.values)
        }
        for continuation in targets { continuation.yield(log) }
    }

    func update(_ change: (inout RawLog) -> Void) {
        var next = log
        change(&next)
        set(next)
    }

    func observe() -> AsyncStream<RawLog> {
        let (stream, continuation) = AsyncStream.makeStream(of: RawLog.self, bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        let value = lock.withLock { () -> RawLog in
            continuations[id] = continuation
            return current
        }
        continuation.onTermination = { [weak self] _ in
            self?.lock.withLock { _ = self?.continuations.removeValue(forKey: id) }
        }
        continuation.yield(value)
        return stream
    }

    func snapshot() async throws -> RawLog { log }

    func setBleed(_ day: LocalDay, flow: FlowLevel?) async throws { throw Unsupported() }
    func clearBleed(_ day: LocalDay) async throws { throw Unsupported() }
    func setTracker(_ id: TrackerID, day: LocalDay, value: TrackerValue?) async throws { throw Unsupported() }
    func setOnboardingBleedStart(_ day: LocalDay?) async throws { throw Unsupported() }
    func restoreBleed(_ day: LocalDay, to bleed: Bleed?) async throws { throw Unsupported() }
    func setTrackerEnabled(_ id: TrackerID, enabled: Bool) async throws { throw Unsupported() }
    func addMedication(named name: String) async throws -> MedicationItem { throw Unsupported() }
    func renameMedication(_ id: UUID, to name: String) async throws { throw Unsupported() }
    func setMedicationTaken(_ id: UUID, day: LocalDay, taken: Bool) async throws { throw Unsupported() }
    func addNote(day: LocalDay, text: String, shareable: Bool) async throws -> Note { throw Unsupported() }
    func setNoteText(_ id: UUID, text: String) async throws { throw Unsupported() }
    func setNoteShareable(_ id: UUID, shareable: Bool) async throws { throw Unsupported() }
    func deleteNote(_ id: UUID) async throws { throw Unsupported() }
    func startPause(on day: LocalDay) async throws { throw Unsupported() }
    func endPause(on day: LocalDay) async throws { throw Unsupported() }
    func updateSettings(_ change: @escaping @Sendable (inout StoredSettings) throws -> Void) async throws {
        throw Unsupported()
    }
    func addCircleMember(label: String, categories: Set<ShareCategory>) async throws -> CircleMember {
        throw Unsupported()
    }
    func setCircleCategories(_ categories: Set<ShareCategory>, for member: UUID) async throws { throw Unsupported() }
    func setCircleMemberState(_ status: CircleMember.Status, grantID: GrantID?, grantBindMac: Data?,
                              for member: UUID) async throws { throw Unsupported() }
    func removeCircleMember(_ member: UUID) async throws { throw Unsupported() }
}

/// Records uploads. The next `failNext(n)` uploads throw, the next ones after
/// those answer the outcomes given to `answerNext`, and the rest succeed.
final class RecordingUploader: SnapshotUploading, @unchecked Sendable {
    struct Offline: Error {}

    private let lock = NSLock()
    private var sent: [SealedSnapshot] = []
    private var failuresLeft = 0
    private var outcomes: [SnapshotUploadOutcome] = []

    var uploads: [SealedSnapshot] { lock.withLock { sent } }

    func failNext(_ count: Int) {
        lock.withLock { failuresLeft = count }
    }

    func answerNext(_ answers: SnapshotUploadOutcome...) {
        lock.withLock { outcomes.append(contentsOf: answers) }
    }

    func upload(_ snapshot: SealedSnapshot) async throws -> SnapshotUploadOutcome {
        try lock.withLock {
            sent.append(snapshot)
            if failuresLeft > 0 {
                failuresLeft -= 1
                throw Offline()
            }
            return outcomes.isEmpty ? .uploaded : outcomes.removeFirst()
        }
    }
}

/// Answers each grant's fetches with the answer set for it, and throws for a
/// grant with none. While `hold` is set, each fetch waits until `release()`.
final class ScriptedFetcher: SnapshotFetching, @unchecked Sendable {
    enum Answer {
        case outcome(SnapshotFetchOutcome)
        case fail
        /// Never answers: waits until the fetch's task is cancelled, then
        /// throws `CancellationError`, like a request sent as the network
        /// went.
        case stall
    }

    struct Unreachable: Error {}

    private let lock = NSLock()
    private var answers: [GrantID: Answer] = [:]
    private var calls: [GrantID] = []
    private var etags: [SnapshotETag?] = []
    private var held: [CheckedContinuation<Void, Never>] = []
    private var holding = false
    private var stalled: [UUID: CheckedContinuation<Void, Never>] = [:]
    private var cancelled = 0

    /// Fetches waiting in `.stall`.
    var stalling: Int { lock.withLock { stalled.count } }
    /// Stalled fetches that ended because their task was cancelled.
    var cancellations: Int { lock.withLock { cancelled } }

    /// The answer for every fetch of `grant` from now on.
    func answer(_ grant: GrantID, with answer: Answer) {
        lock.withLock { answers[grant] = answer }
    }

    var fetches: [GrantID] { lock.withLock { calls } }
    var sentETags: [SnapshotETag?] { lock.withLock { etags } }
    var waiting: Int { lock.withLock { held.count } }

    var hold: Bool {
        get { lock.withLock { holding } }
        set { lock.withLock { holding = newValue } }
    }

    func release() {
        let continuations = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            holding = false
            defer { held.removeAll() }
            return held
        }
        for continuation in continuations { continuation.resume() }
    }

    func fetchSnapshot(grant: GrantID, ifNoneMatch etag: SnapshotETag?) async throws -> SnapshotFetchOutcome {
        lock.withLock {
            calls.append(grant)
            etags.append(etag)
        }
        if hold {
            await withCheckedContinuation { continuation in
                let wait = lock.withLock { () -> Bool in
                    guard holding else { return false }
                    held.append(continuation)
                    return true
                }
                if !wait { continuation.resume() }
            }
        }
        switch lock.withLock({ answers[grant] }) {
        case .outcome(let outcome): return outcome
        case .fail, nil: throw Unreachable()
        case .stall: try await stall()
        }
    }

    /// Waits until the calling task is cancelled, then throws.
    private func stall() async throws -> Never {
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                // Cancelled before this point: the handler found nothing to resume.
                let alreadyCancelled = lock.withLock { () -> Bool in
                    if Task.isCancelled { return true }
                    stalled[id] = continuation
                    return false
                }
                if alreadyCancelled { continuation.resume() }
            }
        } onCancel: {
            lock.withLock { stalled.removeValue(forKey: id) }?.resume()
        }
        lock.withLock { cancelled += 1 }
        throw CancellationError()
    }
}

/// Protected data availability that a test switches.
final class SwitchableAvailability: ProtectedDataAvailability, @unchecked Sendable {
    private let lock = NSLock()
    private var value: Bool

    init(_ available: Bool) {
        value = available
    }

    var available: Bool {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }

    func isAvailable() async -> Bool { available }
}

/// A grant id the sealing seam accepts.
func makeGrantID() -> GrantID {
    GrantID(rawValue: UUID().uuidString)
}

/// A log with one active Circle member holding `grant`.
func sharedLog(grant: GrantID, categories: Set<ShareCategory>, bleeds: [LocalDay] = []) -> RawLog {
    var log = RawLog()
    for day in bleeds {
        log.days[day] = DayEntry(bleed: Bleed(flow: .medium))
    }
    log.circle = [CircleMember(id: UUID(), label: "Sam", grantID: grant, categories: categories, status: .active)]
    return log
}

/// Waits until `condition` holds, polling on the caller's actor. Fails the
/// test after `timeout`.
func eventually(_ message: String, timeout: Duration = .seconds(5),
                isolation: isolated (any Actor)? = #isolation,
                file: StaticString = #filePath, line: UInt = #line,
                _ condition: () async throws -> Bool) async throws {
    let deadline = ContinuousClock.now + timeout
    while try await !condition() {
        guard ContinuousClock.now < deadline else {
            XCTFail("Timed out waiting for \(message)", file: file, line: line)
            throw TimedOut()
        }
        try await Task.sleep(for: .milliseconds(2))
    }
}

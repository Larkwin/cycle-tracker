import CycleCore
import CycleFeatures
import CycleStore
import Foundation
import Observation
import XCTest

/// A real `GRDBLogStore` on a new encrypted database in a temporary folder,
/// with its key in memory. The folder is removed when the test ends.
func makeEncryptedStore(_ testCase: XCTestCase) throws -> GRDBLogStore {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("cyclefeatures-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    testCase.addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
    let bootstrap = StoreBootstrap(databaseURL: folder.appendingPathComponent("db/log.sqlite"),
                                   secrets: InMemorySecretStore(), marker: InMemoryInstallMarker())
    return GRDBLogStore(database: try bootstrap.open().database)
}

/// A clock the test sets and moves, in a fixed time zone.
final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var date: Date
    let timeZone: TimeZone

    /// Starts at `hour:minute:second` local time on `day`.
    init(day: LocalDay, hour: Int, minute: Int = 0, second: Int = 0, timeZone: TimeZone) {
        self.timeZone = timeZone
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = LocalDayCalendar.components(of: day)
        date = calendar.date(from: DateComponents(year: parts.year, month: parts.month, day: parts.day,
                                                  hour: hour, minute: minute, second: second))!
    }

    var now: Date { lock.withLock { date } }

    func advance(by seconds: TimeInterval) {
        lock.withLock { date += seconds }
    }

    var dayClock: DayClock {
        DayClock(now: { self.now }, timeZone: { [timeZone] in timeZone })
    }
}

/// Stands in for `Task.sleep`: each sleep lasts until the test calls `fire()`,
/// and throws `CancellationError` when its task is cancelled first.
final class ManualTimer: @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: [UUID: CheckedContinuation<Void, any Error>] = [:]
    private var cancelledBeforeWaiting: Set<UUID> = []
    private var durations: [Duration] = []

    /// Every duration a sleep was asked for, in order.
    var requested: [Duration] { lock.withLock { durations } }
    /// Sleeps that have neither fired nor been cancelled.
    var waitingCount: Int { lock.withLock { waiting.count } }

    func sleep(for duration: Duration) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                let cancelled = lock.withLock { () -> Bool in
                    durations.append(duration)
                    if cancelledBeforeWaiting.remove(id) != nil { return true }
                    waiting[id] = continuation
                    return false
                }
                if cancelled { continuation.resume(throwing: CancellationError()) }
            }
        } onCancel: {
            let continuation = lock.withLock { () -> CheckedContinuation<Void, any Error>? in
                if let continuation = waiting.removeValue(forKey: id) { return continuation }
                cancelledBeforeWaiting.insert(id)
                return nil
            }
            continuation?.resume(throwing: CancellationError())
        }
    }

    /// Ends every waiting sleep, as if its time had passed.
    func fire() {
        let continuations = lock.withLock { () -> [CheckedContinuation<Void, any Error>] in
            defer { waiting.removeAll() }
            return Array(waiting.values)
        }
        for continuation in continuations { continuation.resume() }
    }
}

/// Passes every call to a real store, and records the name of each write so a
/// test can check that nothing was written. It changes no behaviour.
final class RecordingLogStore: LogStore, @unchecked Sendable {
    let base: any LogStore
    private let lock = NSLock()
    private var names: [String] = []

    init(_ base: any LogStore) {
        self.base = base
    }

    /// The writes called so far, in order.
    var writes: [String] { lock.withLock { names } }

    private func record(_ name: String) {
        lock.withLock { names.append(name) }
    }

    func setBleed(_ day: LocalDay, flow: FlowLevel?) async throws {
        record("setBleed")
        try await base.setBleed(day, flow: flow)
    }

    func clearBleed(_ day: LocalDay) async throws {
        record("clearBleed")
        try await base.clearBleed(day)
    }

    func setTracker(_ id: TrackerID, day: LocalDay, value: TrackerValue?) async throws {
        record("setTracker")
        try await base.setTracker(id, day: day, value: value)
    }

    func observe() -> AsyncStream<RawLog> { base.observe() }

    func setOnboardingBleedStart(_ day: LocalDay?) async throws {
        record("setOnboardingBleedStart")
        try await base.setOnboardingBleedStart(day)
    }

    func restoreBleed(_ day: LocalDay, to bleed: Bleed?) async throws {
        record("restoreBleed")
        try await base.restoreBleed(day, to: bleed)
    }

    func setTrackerEnabled(_ id: TrackerID, enabled: Bool) async throws {
        record("setTrackerEnabled")
        try await base.setTrackerEnabled(id, enabled: enabled)
    }

    func addMedication(named name: String) async throws -> MedicationItem {
        record("addMedication")
        return try await base.addMedication(named: name)
    }

    func renameMedication(_ id: UUID, to name: String) async throws {
        record("renameMedication")
        try await base.renameMedication(id, to: name)
    }

    func setMedicationTaken(_ id: UUID, day: LocalDay, taken: Bool) async throws {
        record("setMedicationTaken")
        try await base.setMedicationTaken(id, day: day, taken: taken)
    }

    func addNote(day: LocalDay, text: String, shareable: Bool) async throws -> Note {
        record("addNote")
        return try await base.addNote(day: day, text: text, shareable: shareable)
    }

    func setNoteText(_ id: UUID, text: String) async throws {
        record("setNoteText")
        try await base.setNoteText(id, text: text)
    }

    func setNoteShareable(_ id: UUID, shareable: Bool) async throws {
        record("setNoteShareable")
        try await base.setNoteShareable(id, shareable: shareable)
    }

    func deleteNote(_ id: UUID) async throws {
        record("deleteNote")
        try await base.deleteNote(id)
    }

    func startPause(on day: LocalDay) async throws {
        record("startPause")
        try await base.startPause(on: day)
    }

    func endPause(on day: LocalDay) async throws {
        record("endPause")
        try await base.endPause(on: day)
    }

    func updateSettings(_ change: @escaping @Sendable (inout StoredSettings) throws -> Void) async throws {
        record("updateSettings")
        try await base.updateSettings(change)
    }

    func addCircleMember(label: String, categories: Set<ShareCategory>) async throws -> CircleMember {
        record("addCircleMember")
        return try await base.addCircleMember(label: label, categories: categories)
    }

    func setCircleCategories(_ categories: Set<ShareCategory>, for member: UUID) async throws {
        record("setCircleCategories")
        try await base.setCircleCategories(categories, for: member)
    }

    func setCircleMemberState(_ status: CircleMember.Status, grantID: GrantID?, grantBindMac: Data?,
                              for member: UUID) async throws {
        record("setCircleMemberState")
        try await base.setCircleMemberState(status, grantID: grantID, grantBindMac: grantBindMac, for: member)
    }

    func removeCircleMember(_ member: UUID) async throws {
        record("removeCircleMember")
        try await base.removeCircleMember(member)
    }

    func snapshot() async throws -> RawLog { try await base.snapshot() }
}

struct TimedOut: Error {}

/// Waits on the main actor until `condition` holds. Fails the test after `timeout`.
@MainActor
func waitUntil(_ message: @autoclosure () -> String = "condition", timeout: Duration = .seconds(5),
               file: StaticString = #filePath, line: UInt = #line,
               _ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now + timeout
    while !condition() {
        guard ContinuousClock.now < deadline else {
            XCTFail("Timed out waiting for \(message())", file: file, line: line)
            throw TimedOut()
        }
        try await Task.sleep(for: .milliseconds(2))
    }
}

/// Records each value of `LogViewModel.state` that is published, using
/// Observation, from when it is made until `stop()`.
@MainActor
final class StateRecorder {
    private(set) var values: [LogState] = []
    private let model: LogViewModel
    private var stopped = false

    init(_ model: LogViewModel) {
        self.model = model
        track()
    }

    func stop() {
        stopped = true
    }

    private func track() {
        guard !stopped else { return }
        let value = withObservationTracking {
            model.state
        } onChange: { [weak self] in
            Task { @MainActor in self?.track() }
        }
        if let value, values.last != value { values.append(value) }
    }
}

extension CostumeShuffler {
    /// Shuffle that takes the costume after the last pick, in Settings order,
    /// so tests are repeatable. It never repeats the last pick.
    static let inOrder = CostumeShuffler(shuffleValue: "costumeShuffle") { last in
        let costumes = ["costumeElevator", "costumeVampire", "costumeSlasher"]
        guard let last, let index = costumes.firstIndex(of: last) else { return costumes[0] }
        return costumes[(index + 1) % costumes.count]
    }
}

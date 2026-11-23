// The owner's side of sharing sync: what is enqueued, and when the outbox is
// flushed (task 6.8; Req 8.9, 12.2).
import CryptoKit
import CycleCore
@testable import CycleFeatures
import CycleStore
import Foundation
import XCTest

private let zone = TimeZone(identifier: "Europe/London")!
private let start = LocalDayCalendar.day(year: 2026, month: 11, day: 20)

/// One owner with one active Circle member, a real outbox on an encrypted
/// database, and fakes for the log, the service and the network.
@MainActor
private final class OwnerHarness {
    let clock = TestClock(day: start, hour: 9, timeZone: zone)
    let log = FakeLogStore()
    let secrets = InMemorySecretStore()
    let uploader = RecordingUploader()
    let path: FakePathMonitor
    let timer = ManualTimer()
    let availability: SwitchableAvailability
    let database: AppDatabase
    let grant = makeGrantID()
    private(set) var outbox: Outbox!
    private(set) var coordinator: ShareUploadCoordinator!
    private var runner: Task<Void, Never>?

    init(_ testCase: XCTestCase, online: Bool?, available: Bool = true) throws {
        path = FakePathMonitor(online)
        availability = SwitchableAvailability(available)
        database = try makeDatabase(testCase)
        try GrantKeys.store(ShareCrypto.makeGrantKey(), for: grant, in: secrets)
        relaunch()
    }

    /// A new outbox and coordinator on the same database, as after a relaunch.
    func relaunch() {
        runner?.cancel()
        let dayClock = clock.dayClock
        outbox = Outbox(database: database, log: log, today: { dayClock.today() },
                        sealer: SnapshotSealer(secrets: secrets), uploader: uploader, availability: availability)
        let timer = self.timer
        coordinator = ShareUploadCoordinator(store: log, outbox: outbox, pathMonitor: path, clock: dayClock,
                                             sleep: { try await timer.sleep(for: $0) }, jitter: { 0 },
                                             notificationCenter: NotificationCenter(), refreshNotifications: [])
    }

    func run() {
        let coordinator = self.coordinator!
        runner = Task { await coordinator.run() }
    }

    func stop() async {
        runner?.cancel()
        await runner?.value
        runner = nil
    }

    func opened(_ index: Int) throws -> ViewerSnapshot {
        try SnapshotOpener(secrets: secrets).open(uploader.uploads[index].blob, for: grant)
    }

    /// The projection of the current log, as the Viewer should receive it.
    func expected(seq: UInt64) throws -> ViewerSnapshot {
        var snapshot = try XCTUnwrap(ShareProjection.snapshot(for: grant, in: log.log, today: clock.dayClock.today()))
        snapshot.seq = seq
        return snapshot
    }

    func pending() async throws -> Int {
        try await outbox.pendingCount()
    }
}

@MainActor
final class ShareUploadCoordinatorTests: XCTestCase {
    func testAVisibleChangeIsUploadedAtOnceWhileOnline() async throws {
        let h = try OwnerHarness(self, online: true)
        h.log.set(sharedLog(grant: h.grant, categories: [.bleedDays], bleeds: [start - 1]))
        h.run()

        try await eventually("the first snapshot") { h.uploader.uploads.count == 1 }
        XCTAssertEqual(try h.opened(0), try h.expected(seq: 1))

        h.log.update { $0.days[start] = DayEntry(bleed: Bleed(flow: .heavy)) }
        try await eventually("the change") { h.uploader.uploads.count == 2 }
        XCTAssertEqual(try h.opened(1), try h.expected(seq: 2))
        await h.coordinator.waitUntilIdle()
        let left = try await h.pending()
        XCTAssertEqual(left, 0)
        await h.stop()
    }

    func testAChangeNoViewerCanSeeUploadsNothing() async throws {
        let h = try OwnerHarness(self, online: true)
        h.log.set(sharedLog(grant: h.grant, categories: [.bleedDays], bleeds: [start - 1]))
        h.run()
        try await eventually("the first snapshot") { h.uploader.uploads.count == 1 }

        // A private note and a value in a category this person does not see.
        h.log.update { $0.days[start - 4] = DayEntry(pain: .strong, notes: [Note(id: UUID(), text: "private")]) }
        try await Task.sleep(for: .milliseconds(100))
        await h.coordinator.waitUntilIdle()
        XCTAssertEqual(h.uploader.uploads.count, 1)
        let left = try await h.pending()
        XCTAssertEqual(left, 0)
        await h.stop()
    }

    /// Property 30's setting by example: edits while offline, then one upload
    /// per grant of the final state once a path appears.
    func testOfflineChangesWaitForAPathAndThenGoOutOnceAsTheFinalState() async throws {
        let h = try OwnerHarness(self, online: false)
        h.log.set(sharedLog(grant: h.grant, categories: [.bleedDays]))
        h.run()
        for offset in 0..<4 {
            h.log.update { $0.days[start - 8 + offset] = DayEntry(bleed: Bleed(flow: .light)) }
        }
        h.log.update { $0.circle[0].categories.insert(.cycleAndPrediction) }
        h.log.update { $0.settings.name = "Alex" }
        try await eventually("a job") { try await h.pending() == 1 }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(h.uploader.uploads.isEmpty, "nothing is sent without a path")

        h.path.send(true)
        try await eventually("the upload") { h.uploader.uploads.count == 1 }
        await h.coordinator.waitUntilIdle()
        XCTAssertEqual(h.uploader.uploads.count, 1)
        XCTAssertEqual(try h.opened(0), try h.expected(seq: 1))
        XCTAssertEqual(try h.opened(0).owner.name, "Alex")
        let left = try await h.pending()
        XCTAssertEqual(left, 0)
        await h.stop()
    }

    func testARetryableFailureIsRetriedWithBackoff() async throws {
        let h = try OwnerHarness(self, online: false)
        h.uploader.failNext(2)
        h.log.set(sharedLog(grant: h.grant, categories: [.bleedDays], bleeds: [start]))
        h.run()
        try await eventually("a job") { try await h.pending() == 1 }
        h.path.send(true)

        try await eventually("the first wait") { h.timer.waitingCount == 1 }
        XCTAssertEqual(h.timer.requested, [.seconds(2)])
        h.timer.fire()
        try await eventually("the second wait") { h.timer.requested.count == 2 && h.timer.waitingCount == 1 }
        XCTAssertEqual(h.timer.requested, [.seconds(2), .seconds(4)])
        h.timer.fire()
        try await eventually("the third attempt") { h.uploader.uploads.count == 3 }
        await h.coordinator.waitUntilIdle()

        XCTAssertEqual(h.uploader.uploads.map(\.seq), [1, 2, 3])
        XCTAssertEqual(h.coordinator.lastReport?.results[h.grant], .uploaded(seq: 3))
        XCTAssertEqual(h.timer.waitingCount, 0)
        let left = try await h.pending()
        XCTAssertEqual(left, 0)
        await h.stop()
    }

    func testATooLargeCopyIsNotRetriedAndTheNextChangeTriesAgain() async throws {
        let h = try OwnerHarness(self, online: true)
        h.uploader.answerNext(.tooLarge)
        h.log.set(sharedLog(grant: h.grant, categories: [.bleedDays], bleeds: [start - 1]))
        h.run()

        try await eventually("the refused upload") { h.uploader.uploads.count == 1 }
        await h.coordinator.waitUntilIdle()
        // The path report can ask for one more, empty pass, so the last report
        // may not hold the refusal; what was sent and what is left show it.
        try await Task.sleep(for: .milliseconds(100))
        await h.coordinator.waitUntilIdle()
        XCTAssertEqual(h.uploader.uploads.count, 1, "a 413 is not retried")
        XCTAssertEqual(h.timer.waitingCount, 0, "a 413 is not retried on a timer")
        XCTAssertEqual(h.coordinator.lastReport?.needsRetry, false)
        let afterRefusal = try await h.pending()
        XCTAssertEqual(afterRefusal, 0, "the job is dropped")

        // Coming back to the foreground with the same view sends nothing.
        await h.coordinator.refresh()
        await h.coordinator.waitUntilIdle()
        XCTAssertEqual(h.uploader.uploads.count, 1)

        // The next change to the person's view tries again.
        h.log.update { $0.days[start] = DayEntry(bleed: Bleed(flow: .heavy)) }
        try await eventually("the next upload") { h.uploader.uploads.count == 2 }
        await h.coordinator.waitUntilIdle()
        XCTAssertEqual(try h.opened(1), try h.expected(seq: 2))
        let left = try await h.pending()
        XCTAssertEqual(left, 0)
        await h.stop()
    }

    func testAPathBecomingSatisfiedCutsABackoffShort() async throws {
        let h = try OwnerHarness(self, online: false)
        h.uploader.failNext(1)
        h.log.set(sharedLog(grant: h.grant, categories: [.bleedDays], bleeds: [start]))
        h.run()
        try await eventually("a job") { try await h.pending() == 1 }
        h.path.send(true)
        try await eventually("the wait") { h.timer.waitingCount == 1 }

        h.path.send(false)
        h.path.send(true)
        try await eventually("the retry") { h.uploader.uploads.count == 2 }
        await h.coordinator.waitUntilIdle()
        XCTAssertEqual(h.timer.waitingCount, 0)
        XCTAssertEqual(h.coordinator.lastReport?.results[h.grant], .uploaded(seq: 2))
        await h.stop()
    }

    func testAFlushWaitsForAPathAfterAFailureWhileOffline() async throws {
        let h = try OwnerHarness(self, online: true)
        h.uploader.failNext(1)
        h.log.set(sharedLog(grant: h.grant, categories: [.bleedDays], bleeds: [start]))
        h.path.send(false)
        h.run()
        // Offline from the start: nothing is tried, and nothing waits on a timer.
        try await eventually("a job") { try await h.pending() == 1 }
        await h.coordinator.waitUntilIdle()
        XCTAssertTrue(h.uploader.uploads.isEmpty)

        h.path.send(true)
        try await eventually("the failed attempt") { h.uploader.uploads.count == 1 }
        try await eventually("the backoff") { h.timer.waitingCount == 1 }
        // The path goes away during the wait: the retry waits for it instead.
        h.path.send(false)
        try await eventually("offline") { h.coordinator.isOnline == false }
        h.timer.fire()
        await h.coordinator.waitUntilIdle()
        XCTAssertEqual(h.uploader.uploads.count, 1)
        XCTAssertEqual(h.timer.waitingCount, 0)

        h.path.send(true)
        try await eventually("the retry") { h.uploader.uploads.count == 2 }
        await h.coordinator.waitUntilIdle()
        let left = try await h.pending()
        XCTAssertEqual(left, 0)
        await h.stop()
    }

    func testNothingIsFlushedWhileProtectedDataIsUnavailable() async throws {
        let h = try OwnerHarness(self, online: true, available: false)
        h.log.set(sharedLog(grant: h.grant, categories: [.bleedDays], bleeds: [start]))
        h.run()
        try await eventually("a job") { try await h.pending() == 1 }
        await h.coordinator.waitUntilIdle()
        XCTAssertTrue(h.uploader.uploads.isEmpty)
        XCTAssertEqual(h.coordinator.lastReport?.stopped, .unavailable)
        XCTAssertEqual(h.timer.waitingCount, 0, "a locked phone is not retried on a timer")

        h.availability.available = true
        await h.coordinator.refresh()
        try await eventually("the upload after unlock") { h.uploader.uploads.count == 1 }
        await h.stop()
    }

    func testARelaunchUploadsOnlyWhatChangedSinceTheLastUpload() async throws {
        let h = try OwnerHarness(self, online: true)
        h.log.set(sharedLog(grant: h.grant, categories: [.cycleAndPrediction, .bleedDays], bleeds: [start - 3]))
        h.run()
        try await eventually("the first snapshot") { h.uploader.uploads.count == 1 }
        await h.coordinator.waitUntilIdle()
        await h.stop()

        h.relaunch()
        h.run()
        try await Task.sleep(for: .milliseconds(100))
        await h.coordinator.waitUntilIdle()
        XCTAssertEqual(h.uploader.uploads.count, 1, "an unchanged view is not uploaded again")

        // The next morning the cycle day has moved on.
        h.clock.advance(by: 24 * 3600)
        await h.coordinator.refresh()
        try await eventually("the new day's snapshot") { h.uploader.uploads.count == 2 }
        let opened = try h.opened(1)
        XCTAssertEqual(opened, try h.expected(seq: 2))
        XCTAssertEqual(cycleDay(try h.opened(0)), 4)
        XCTAssertEqual(cycleDay(opened), 5)
        await h.stop()
    }

    func testTheBackgroundRunFlushesAndReportsWhetherAnythingIsLeft() async throws {
        let h = try OwnerHarness(self, online: nil)
        h.log.set(sharedLog(grant: h.grant, categories: [.bleedDays], bleeds: [start]))
        let done = await h.coordinator.performBackgroundSync()
        XCTAssertTrue(done)
        XCTAssertEqual(h.uploader.uploads.count, 1)

        h.uploader.failNext(1)
        h.log.update { $0.days[start - 1] = DayEntry(bleed: Bleed()) }
        let failed = await h.coordinator.performBackgroundSync()
        XCTAssertFalse(failed)
        let left = try await h.pending()
        XCTAssertEqual(left, 1, "the job waits for the next run")
    }

    private func cycleDay(_ snapshot: ViewerSnapshot) -> Int? {
        guard case .cycleAndPrediction(let cycle) = snapshot[.cycleAndPrediction] else { return nil }
        return cycle.currentCycleDay
    }
}

/// The pure change detection.
final class ShareChangeDetectorTests: XCTestCase {
    func testReportsOnlyChangesTheGrantCanSeeWithTheirReason() {
        let grant = makeGrantID()
        var log = sharedLog(grant: grant, categories: [.bleedDays], bleeds: [start - 2])
        var detector = ShareChangeDetector()

        XCTAssertEqual(detector.changes(in: log, today: start), [grant: .shareStarted])
        XCTAssertEqual(detector.changes(in: log, today: start), [:], "nothing changed")

        log.days[start - 9] = DayEntry(mood: [.calm], notes: [Note(id: UUID(), text: "mine")])
        XCTAssertEqual(detector.changes(in: log, today: start), [:], "not in a shared category")

        log.days[start] = DayEntry(bleed: Bleed(flow: .light))
        XCTAssertEqual(detector.changes(in: log, today: start), [grant: .logChanged])

        log.trackers.enabled.remove(.flow)
        XCTAssertEqual(detector.changes(in: log, today: start), [grant: .trackersChanged])

        log.settings.periodWord = "visitor"
        XCTAssertEqual(detector.changes(in: log, today: start), [grant: .ownerDisplayChanged])

        log.circle[0].categories = [.bleedDays, .cycleAndPrediction]
        XCTAssertEqual(detector.changes(in: log, today: start), [grant: .categoriesChanged])

        XCTAssertEqual(detector.changes(in: log, today: start + 1), [grant: .dayChanged])
    }

    func testStartsFromTheUploadedDigestsAndForgetsOnRequest() {
        let grant = makeGrantID()
        let log = sharedLog(grant: grant, categories: [.bleedDays], bleeds: [start])
        let uploaded = ShareProjection.digest(of: ShareProjection.snapshot(for: grant, in: log, today: start)!)

        var detector = ShareChangeDetector(uploadedDigests: [grant: uploaded])
        XCTAssertEqual(detector.changes(in: log, today: start), [:])
        detector.forget([grant])
        XCTAssertEqual(detector.changes(in: log, today: start), [grant: .shareStarted])
    }

    func testPeopleNotYetApprovedAreIgnored() {
        let grant = makeGrantID()
        var log = sharedLog(grant: grant, categories: Set(ShareCategory.allCases), bleeds: [start])
        log.circle[0].status = .bound
        var detector = ShareChangeDetector()
        XCTAssertEqual(detector.changes(in: log, today: start), [:])
        log.circle[0].status = .active
        XCTAssertEqual(detector.changes(in: log, today: start), [grant: .shareStarted])
    }
}

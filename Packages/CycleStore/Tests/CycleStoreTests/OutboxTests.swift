// The owner's outbox: coalescing, flushing from the latest state, seq and
// failure handling (task 6.8; Req 8.9, 12.2).
@testable import CycleStore
import CycleCore
import Foundation
import GRDB
import XCTest

final class OutboxTests: XCTestCase {
    private let today: LocalDay = day0 + 20

    private func makeOutbox(_ test: TestStore, uploader: ScriptedUploader,
                            secrets: (any SecretStore)? = nil,
                            availability: any ProtectedDataAvailability = AlwaysAvailableProtectedData(),
                            database: AppDatabase? = nil, log: (any LogStore)? = nil) -> Outbox {
        let today = self.today
        return Outbox(database: database ?? test.store.database, log: log ?? test.store, today: { today },
                      sealer: SnapshotSealer(secrets: secrets ?? test.secrets), uploader: uploader,
                      availability: availability, clock: { Date(timeIntervalSince1970: 1_800_000_000) })
    }

    /// Opens an upload with the grant key, as the Viewer would.
    private func open(_ upload: SealedSnapshot, _ test: TestStore) throws -> ViewerSnapshot {
        try SnapshotOpener(secrets: test.secrets).open(upload.blob, for: upload.grantID)
    }

    /// What the grant sees now, with `seq`.
    private func expected(_ grant: GrantID, _ test: TestStore, seq: UInt64) async throws -> ViewerSnapshot {
        let log = try await test.store.snapshot()
        var snapshot = try XCTUnwrap(ShareProjection.snapshot(for: grant, in: log, today: today))
        snapshot.seq = seq
        return snapshot
    }

    private func sharedGrant(_ test: TestStore, categories: Set<ShareCategory> = [.bleedDays, .cycleAndPrediction])
        async throws -> GrantID
    {
        let grant = makeGrantID()
        try await test.addMember(grant: grant, categories: categories)
        try test.addGrantKey(for: grant)
        return grant
    }

    // MARK: Coalescing

    func testJobsCoalescePerGrantAndTheLatestReasonWins() async throws {
        let test = try TestStore(self)
        let first = try await sharedGrant(test)
        let second = try await sharedGrant(test)
        let uploader = ScriptedUploader()
        let outbox = makeOutbox(test, uploader: uploader)

        try await outbox.enqueue(first, reason: .logChanged)
        try await outbox.enqueue(first, reason: .trackersChanged)
        try await outbox.enqueue([first: .categoriesChanged, second: .logChanged])

        let jobs = try await outbox.pendingJobs()
        XCTAssertEqual(jobs.count, 2)
        let job = try XCTUnwrap(jobs.first { $0.grantID == first })
        XCTAssertEqual(job.reason, .categoriesChanged)
        XCTAssertEqual(job.revision, 3)
        XCTAssertEqual(jobs.first { $0.grantID == second }?.revision, 1)

        let report = await outbox.flush()
        XCTAssertEqual(report.results, [first: .uploaded(seq: 1), second: .uploaded(seq: 1)])
        XCTAssertEqual(report.remaining, 0)
        XCTAssertEqual(uploader.uploads.count, 2, "one upload per grant, however many changes")
        let emptyAfter = try await outbox.pendingJobs()
        XCTAssertTrue(emptyAfter.isEmpty)
    }

    // MARK: Building from the latest state

    func testAFlushUploadsTheProjectionOfTheStateAtFlushTime() async throws {
        let test = try TestStore(self)
        let grant = try await sharedGrant(test, categories: [.bleedDays])
        let uploader = ScriptedUploader()
        let outbox = makeOutbox(test, uploader: uploader)

        try await test.store.setBleed(today - 3, flow: .light)
        try await outbox.enqueue(grant, reason: .logChanged)
        // Changes after the enqueue, with no new enqueue, are still in the upload.
        try await test.store.setBleed(today - 2, flow: .heavy)
        try await test.setCategories([.bleedDays, .cycleAndPrediction], for: grant)
        try await test.store.updateSettings { $0.periodWord = "visitor"; $0.name = "Alex" }

        let report = await outbox.flush()
        XCTAssertEqual(report.results[grant], .uploaded(seq: 1))
        let upload = try XCTUnwrap(uploader.uploads.first)
        XCTAssertEqual(upload.seq, 1)
        let opened = try open(upload, test)
        let expectedSnapshot = try await expected(grant, test, seq: 1)
        XCTAssertEqual(opened, expectedSnapshot)
        XCTAssertEqual(opened.owner.periodWord, "visitor")
        XCTAssertEqual(opened.owner.name, "Alex")
        XCTAssertEqual(opened[.bleedDays], .bleedDays(days: [
            SharedBleedDay(day: today - 3, flow: .light), SharedBleedDay(day: today - 2, flow: .heavy),
        ]))
        XCTAssertNotEqual(opened[.cycleAndPrediction], .empty)

        let digests = try await outbox.uploadedDigests()
        XCTAssertEqual(digests[grant], ShareProjection.digest(of: expectedSnapshot))
    }

    func testAChangeDuringAnUploadCausesAnotherUpload() async throws {
        let test = try TestStore(self)
        let grant = try await sharedGrant(test, categories: [.bleedDays])
        let uploader = ScriptedUploader()
        let outbox = makeOutbox(test, uploader: uploader)
        try await test.store.setBleed(today - 1, flow: nil)
        try await outbox.enqueue(grant, reason: .logChanged)

        uploader.hold = true
        let flushing = Task { await outbox.flush() }
        try await eventually("the upload to start") { uploader.waiting == 1 }
        try await test.store.setBleed(today, flow: .medium)
        try await outbox.enqueue(grant, reason: .logChanged)
        uploader.release()

        let first = await flushing.value
        XCTAssertEqual(first.results[grant], .uploaded(seq: 1))
        XCTAssertEqual(first.remaining, 1, "the change that arrived during the upload keeps the job")

        let second = await outbox.flush()
        XCTAssertEqual(second.results[grant], .uploaded(seq: 2))
        XCTAssertEqual(second.remaining, 0)
        let uploads = uploader.uploads
        XCTAssertEqual(uploads.map(\.seq), [1, 2])
        XCTAssertEqual(try open(uploads[0], test)[.bleedDays], .bleedDays(days: [SharedBleedDay(day: today - 1)]))
        let latest = try open(uploads[1], test)
        let expectedLatest = try await expected(grant, test, seq: 2)
        XCTAssertEqual(latest, expectedLatest)
    }

    func testFlushesRunOneAtATime() async throws {
        let test = try TestStore(self)
        let grant = try await sharedGrant(test)
        let uploader = ScriptedUploader()
        let outbox = makeOutbox(test, uploader: uploader)
        try await outbox.enqueue(grant, reason: .logChanged)

        uploader.hold = true
        let first = Task { await outbox.flush() }
        try await eventually("the first upload to start") { uploader.waiting == 1 }
        let second = Task { await outbox.flush() }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(uploader.uploads.count, 1, "the second pass waits for the first")
        uploader.release()

        let firstReport = await first.value
        let secondReport = await second.value
        XCTAssertEqual(firstReport.results[grant], .uploaded(seq: 1))
        XCTAssertEqual(secondReport, OutboxFlushReport(remaining: 0))
        XCTAssertEqual(uploader.uploads.count, 1)
    }

    // MARK: Seq

    func testSeqStrictlyIncreasesAcrossARelaunch() async throws {
        let test = try TestStore(self)
        let grant = try await sharedGrant(test)
        let uploader = ScriptedUploader()
        let outbox = makeOutbox(test, uploader: uploader)
        for _ in 0..<2 {
            try await outbox.enqueue(grant, reason: .logChanged)
            _ = await outbox.flush()
        }
        try test.store.database.close()

        let reopened = try StoreBootstrap(databaseURL: test.directory.databaseURL, secrets: test.secrets,
                                          marker: test.marker).open()
        XCTAssertEqual(reopened.outcome, .opened)
        let store = GRDBLogStore(database: reopened.database)
        let relaunched = makeOutbox(test, uploader: uploader, database: reopened.database, log: store)
        let lastSeq = try await relaunched.lastSeq(for: grant)
        XCTAssertEqual(lastSeq, 2)
        try await relaunched.enqueue(grant, reason: .dayChanged)
        let report = await relaunched.flush()
        XCTAssertEqual(report.results[grant], .uploaded(seq: 3))
        XCTAssertEqual(uploader.uploads.map(\.seq), [1, 2, 3])
        let next = try await relaunched.nextSeq(for: grant)
        XCTAssertEqual(next, 4)
    }

    func testAStaleSeqMovesTheCounterPastTheServiceAndTriesAgain() async throws {
        let test = try TestStore(self)
        let grant = try await sharedGrant(test)
        let uploader = ScriptedUploader()
        uploader.enqueue(.outcome(.staleSeq(current: 41)))
        let outbox = makeOutbox(test, uploader: uploader)
        try await outbox.enqueue(grant, reason: .logChanged)

        let report = await outbox.flush()
        XCTAssertEqual(report.results[grant], .uploaded(seq: 42))
        XCTAssertEqual(uploader.uploads.map(\.seq), [1, 42])
        XCTAssertEqual(try open(uploader.uploads[1], test).seq, 42)
    }

    // MARK: Failures

    func testARetryableFailureKeepsTheJobForTheNextPass() async throws {
        let test = try TestStore(self)
        let grant = try await sharedGrant(test)
        let uploader = ScriptedUploader()
        uploader.enqueue(.fail)
        let outbox = makeOutbox(test, uploader: uploader)
        try await outbox.enqueue(grant, reason: .logChanged)

        let failed = await outbox.flush()
        XCTAssertEqual(failed.results[grant], .retryLater)
        XCTAssertTrue(failed.needsRetry)
        XCTAssertEqual(failed.remaining, 1)

        let retried = await outbox.flush()
        // The failed attempt used seq 1, so the retry carries 2.
        XCTAssertEqual(retried.results[grant], .uploaded(seq: 2))
        XCTAssertFalse(retried.needsRetry)
        XCTAssertEqual(retried.remaining, 0)
    }

    func testAGoneGrantOrA403DropsTheJob() async throws {
        let test = try TestStore(self)
        let gone = try await sharedGrant(test)
        let refused = try await sharedGrant(test)
        let uploader = ScriptedUploader()
        let outbox = makeOutbox(test, uploader: uploader)

        uploader.enqueue(.outcome(.grantGone))
        try await outbox.enqueue(gone, reason: .logChanged)
        let first = await outbox.flush()
        XCTAssertEqual(first.results[gone], .grantGone)
        XCTAssertEqual(first.remaining, 0)

        uploader.enqueue(.outcome(.notOwner))
        try await outbox.enqueue(refused, reason: .logChanged)
        let second = await outbox.flush()
        XCTAssertEqual(second.results[refused], .notOwner)
        XCTAssertEqual(second.remaining, 0)
        XCTAssertFalse(second.needsRetry)
    }

    func testATooLargeCopyDropsTheJobAndTheNextChangeQueuesANewUpload() async throws {
        let test = try TestStore(self)
        let grant = try await sharedGrant(test, categories: [.bleedDays])
        let uploader = ScriptedUploader()
        let outbox = makeOutbox(test, uploader: uploader)
        try await test.store.setBleed(today - 1, flow: .light)

        uploader.enqueue(.outcome(.tooLarge))
        try await outbox.enqueue(grant, reason: .logChanged)
        let refused = await outbox.flush()
        XCTAssertEqual(refused.results[grant], .tooLarge)
        XCTAssertEqual(refused.remaining, 0, "the job is dropped")
        XCTAssertFalse(refused.needsRetry, "a 413 is not retried with backoff")
        let digests = try await outbox.uploadedDigests()
        XCTAssertNil(digests[grant], "a refused copy is not recorded as uploaded")

        // Nothing goes out again until the view changes.
        let idle = await outbox.flush()
        XCTAssertEqual(idle, OutboxFlushReport(remaining: 0))
        XCTAssertEqual(uploader.uploads.count, 1)

        // The next change queues a new upload of the newest state.
        try await test.store.setBleed(today, flow: .heavy)
        try await outbox.enqueue(grant, reason: .logChanged)
        let next = await outbox.flush()
        XCTAssertEqual(next.results[grant], .uploaded(seq: 2))
        XCTAssertEqual(next.remaining, 0)
        XCTAssertEqual(uploader.uploads.map(\.seq), [1, 2])
        let expectedLatest = try await expected(grant, test, seq: 2)
        XCTAssertEqual(try open(uploader.uploads[1], test), expectedLatest)
    }

    func testATooLargeCopyKeepsTheJobWhenAChangeArrivedDuringTheUpload() async throws {
        let test = try TestStore(self)
        let grant = try await sharedGrant(test, categories: [.bleedDays])
        let uploader = ScriptedUploader()
        let outbox = makeOutbox(test, uploader: uploader)
        try await outbox.enqueue(grant, reason: .logChanged)

        uploader.enqueue(.outcome(.tooLarge))
        uploader.hold = true
        let flushing = Task { await outbox.flush() }
        try await eventually("the upload to start") { uploader.waiting == 1 }
        try await test.store.setBleed(today, flow: .medium)
        try await outbox.enqueue(grant, reason: .logChanged)
        uploader.release()

        let first = await flushing.value
        XCTAssertEqual(first.results[grant], .tooLarge)
        XCTAssertEqual(first.remaining, 1, "the change that arrived during the upload is tried")

        let second = await outbox.flush()
        XCTAssertEqual(second.results[grant], .uploaded(seq: 2))
        XCTAssertEqual(second.remaining, 0)
    }

    func testNothingIsUploadedForARemovedOrUnapprovedPerson() async throws {
        let test = try TestStore(self)
        let removed = try await sharedGrant(test)
        let waiting = makeGrantID()
        try await test.addMember(grant: waiting, categories: Set(ShareCategory.allCases), status: .bound)
        try test.addGrantKey(for: waiting)
        let uploader = ScriptedUploader()
        let outbox = makeOutbox(test, uploader: uploader)
        try await outbox.enqueue([removed: .logChanged, waiting: .logChanged])
        try await test.removeMember(grant: removed)

        let report = await outbox.flush()
        XCTAssertEqual(report.results, [removed: .notShared, waiting: .notShared])
        XCTAssertEqual(report.remaining, 0)
        XCTAssertTrue(uploader.uploads.isEmpty)
    }

    func testAJobThatCannotBeSealedIsDropped() async throws {
        let test = try TestStore(self)
        let noKey = makeGrantID()
        try await test.addMember(grant: noKey, categories: [.bleedDays])
        let notUUID: GrantID = "g1"
        try await test.addMember(grant: notUUID, categories: [.bleedDays])
        try test.addGrantKey(for: notUUID)
        let uploader = ScriptedUploader()
        let outbox = makeOutbox(test, uploader: uploader)
        try await outbox.enqueue([noKey: .shareStarted, notUUID: .shareStarted])

        let report = await outbox.flush()
        XCTAssertEqual(report.results, [
            noKey: .sealingFailed(.grantKeyMissing(noKey)),
            notUUID: .sealingFailed(.grantIDNotUUID(notUUID)),
        ])
        XCTAssertEqual(report.remaining, 0)
        XCTAssertTrue(uploader.uploads.isEmpty)
    }

    // MARK: Store unavailable

    func testNothingIsFlushedWhileProtectedDataIsUnavailable() async throws {
        let test = try TestStore(self)
        let grant = try await sharedGrant(test)
        let uploader = ScriptedUploader()
        let availability = SwitchableAvailability(false)
        let outbox = makeOutbox(test, uploader: uploader, availability: availability)
        try await outbox.enqueue(grant, reason: .logChanged)

        let locked = await outbox.flush()
        XCTAssertEqual(locked, OutboxFlushReport(stopped: .unavailable))
        XCTAssertTrue(uploader.uploads.isEmpty)
        let seqWhileLocked = try await outbox.lastSeq(for: grant)
        XCTAssertNil(seqWhileLocked, "no seq is taken while locked")
        let pending = try await outbox.pendingCount()
        XCTAssertEqual(pending, 1)

        availability.available = true
        let unlocked = await outbox.flush()
        XCTAssertEqual(unlocked.results[grant], .uploaded(seq: 1))
    }

    func testAnUnreadableKeychainStopsThePassAndKeepsEveryJob() async throws {
        let test = try TestStore(self)
        let first = try await sharedGrant(test)
        let second = try await sharedGrant(test)
        let uploader = ScriptedUploader()
        let outbox = makeOutbox(test, uploader: uploader, secrets: UnreadableSecretStore(base: test.secrets))
        try await outbox.enqueue([first: .logChanged, second: .logChanged])

        let report = await outbox.flush()
        XCTAssertEqual(report.stopped, .unavailable)
        XCTAssertTrue(report.results.isEmpty)
        XCTAssertTrue(uploader.uploads.isEmpty)
        let jobs = try await outbox.pendingJobs()
        XCTAssertEqual(Set(jobs.map(\.grantID)), [first, second])
        XCTAssertEqual(jobs.map(\.revision), [1, 1])
    }
}

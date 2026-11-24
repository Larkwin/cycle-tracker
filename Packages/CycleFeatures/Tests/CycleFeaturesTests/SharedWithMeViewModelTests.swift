// "Shared with me": sync before render, offline, reconnecting and polling
// (task 6.8; Req 8.9, 12.2, 12.3, 12.4).
import CryptoKit
import CycleCore
import CycleFeatures
import CycleStore
import Foundation
import XCTest

/// A Viewer with no `LogStore`: the database, the secrets, a `ViewerStore`,
/// and fakes for the service, the network and the poll timer.
@MainActor
private final class ViewerHarness {
    let database: AppDatabase
    let secrets = InMemorySecretStore()
    let store: ViewerStore
    let fetcher = ScriptedFetcher()
    let path: FakePathMonitor
    let timer = ManualTimer()
    let clock = TestClock(day: LocalDayCalendar.day(year: 2026, month: 11, day: 20), hour: 9,
                          timeZone: TimeZone(identifier: "Europe/London")!)
    let engine: ViewerSyncEngine
    let model: SharedWithMeViewModel
    private var runner: Task<Void, Never>?

    init(_ testCase: XCTestCase, online: Bool?) throws {
        database = try makeDatabase(testCase)
        store = try ViewerStore(database: database, secrets: secrets)
        path = FakePathMonitor(online)
        let clock = self.clock
        engine = ViewerSyncEngine(store: store, fetcher: fetcher, now: { clock.now })
        let timer = self.timer
        model = SharedWithMeViewModel(engine: engine, pathMonitor: path, sleep: { try await timer.sleep(for: $0) })
    }

    func connect() async throws -> (id: UUID, grant: GrantID, key: SymmetricKey) {
        let grant = makeGrantID()
        let key = ShareCrypto.makeGrantKey()
        let id = try await store.addConnection(grantID: grant, grantKey: key)
        return (id, grant, key)
    }

    func run() {
        let model = self.model
        runner = Task { await model.run() }
    }

    func stop() async {
        runner?.cancel()
        await runner?.value
        runner = nil
    }

    var card: SharedWithMeCard? { model.cards.first }
}

private func snapshot(seq: UInt64, bleedDay: LocalDay = 9_000) -> ViewerSnapshot {
    ViewerSnapshot(seq: seq, owner: OwnerDisplay(name: "Morgan", pronouns: "they/them",
                                                 lexicon: Lexicon(periodWord: "visitor")),
                   slots: [.bleedDays: .bleedDays(days: [SharedBleedDay(day: bleedDay, flow: .light)])])
}

/// The owner's upload for `grant`, sealed with the shared key.
private func sealed(_ snapshot: ViewerSnapshot, grant: GrantID, key: SymmetricKey) throws -> Data {
    let ownerSecrets = InMemorySecretStore()
    try GrantKeys.store(key, for: grant, in: ownerSecrets)
    return try SnapshotSealer(secrets: ownerSecrets).seal(snapshot, for: grant).blob
}

@MainActor
final class SharedWithMeViewModelTests: XCTestCase {
    func testCardsShowCheckingUntilTheirFirstFetchCompletes() async throws {
        let h = try ViewerHarness(self, online: true)
        let connection = try await h.connect()
        // Data cached by an earlier session.
        let old = snapshot(seq: 1)
        try await h.store.apply(.snapshot(blob: try sealed(old, grant: connection.grant, key: connection.key),
                                          etag: nil), to: connection.id, at: h.clock.now)
        let new = snapshot(seq: 2, bleedDay: 9_001)
        h.fetcher.answer(connection.grant, with: .outcome(.snapshot(
            blob: try sealed(new, grant: connection.grant, key: connection.key), etag: nil)))
        h.fetcher.hold = true

        h.run()
        try await eventually("the fetch") { h.fetcher.waiting == 1 }
        try await eventually("a card") { h.model.cards.count == 1 }
        let checking = try XCTUnwrap(h.card)
        XCTAssertTrue(checking.isChecking)
        XCTAssertNil(checking.card.slots, "older data is not presented as current (Req 12.4)")
        XCTAssertTrue(checking.sharedCategories.isEmpty)
        XCTAssertFalse(checking.showsNothing)
        XCTAssertEqual(checking.owner?.name, "Morgan")

        h.clock.advance(by: 2)
        h.fetcher.release()
        try await eventually("the result") { h.card?.card.freshness == .current }
        XCTAssertEqual(h.card?.card.slots, new.slots)
        XCTAssertEqual(h.card?.sharedCategories, [.bleedDays])
        XCTAssertEqual(h.card?.lexicon.word, "visitor")
        XCTAssertEqual(h.card?.lastSyncedAt, h.clock.now)
        await h.stop()
    }

    func testPollsEveryFifteenSecondsAndStopsWhenStopped() async throws {
        let h = try ViewerHarness(self, online: true)
        let connection = try await h.connect()
        h.fetcher.answer(connection.grant, with: .outcome(.empty))

        h.run()
        try await eventually("the first fetch") { h.fetcher.fetches.count == 1 }
        for round in 2...3 {
            try await eventually("the poll wait") { h.timer.waitingCount == 1 }
            h.timer.fire()
            try await eventually("fetch \(round)") { h.fetcher.fetches.count == round }
        }
        try await eventually("the next wait") { h.timer.waitingCount == 1 }
        XCTAssertEqual(h.timer.requested, [.seconds(15), .seconds(15), .seconds(15)])
        XCTAssertEqual(SharedWithMeViewModel.pollInterval, .seconds(15))

        await h.stop()
        XCTAssertEqual(h.timer.waitingCount, 0, "the poll wait was cancelled")
        h.timer.fire()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(h.fetcher.fetches.count, 3)
        XCTAssertEqual(h.path.subscribers, 0)
    }

    func testOfflineShowsTheLastDataAndReconnectingChecksAgain() async throws {
        let h = try ViewerHarness(self, online: true)
        let connection = try await h.connect()
        let shared = snapshot(seq: 1)
        h.fetcher.answer(connection.grant, with: .outcome(.snapshot(
            blob: try sealed(shared, grant: connection.grant, key: connection.key), etag: nil)))
        h.run()
        try await eventually("the first sync") { h.card?.card.freshness == .current }
        let syncedAt = h.clock.now

        h.clock.advance(by: 3600)
        h.path.send(false)
        try await eventually("offline") { h.card?.isOffline == true }
        XCTAssertEqual(h.card?.card.slots, shared.slots, "the last data received (Req 12.3)")
        XCTAssertEqual(h.card?.lastSyncedAt, syncedAt)

        // Meanwhile the owner removed this person.
        h.fetcher.answer(connection.grant, with: .outcome(.empty))
        h.fetcher.hold = true
        h.path.send(true)
        try await eventually("checking again") { h.card?.isChecking == true }
        h.fetcher.release()
        try await eventually("the empty result") { h.card?.showsNothing == true }
        XCTAssertEqual(h.card?.card.freshness, .current)
        XCTAssertEqual(h.card?.owner?.name, "Morgan", "listed under the last known name (Req 8.16)")
        XCTAssertNil(try GrantKeys.load(for: connection.grant, from: h.secrets))
        await h.stop()
    }

    /// Back online, a fetch sent as the network went, which never answers,
    /// is cancelled and a fresh check starts at once: no wait for its
    /// timeout or for the next poll (step 25c).
    func testComingBackOnlineCancelsAStalledFetchAndChecksAtOnce() async throws {
        let h = try ViewerHarness(self, online: true)
        let connection = try await h.connect()
        h.fetcher.answer(connection.grant, with: .stall)
        h.run()
        try await eventually("the stalled fetch") { h.fetcher.stalling == 1 }

        h.path.send(false)
        try await eventually("offline") { h.card?.isOffline == true }
        XCTAssertEqual(h.fetcher.stalling, 1, "going offline leaves the fetch to the network")
        XCTAssertEqual(h.fetcher.cancellations, 0)

        let shared = snapshot(seq: 1)
        h.fetcher.answer(connection.grant, with: .outcome(.snapshot(
            blob: try sealed(shared, grant: connection.grant, key: connection.key), etag: nil)))
        h.path.send(true)
        try await eventually("the stalled fetch cancelled") { h.fetcher.cancellations == 1 }
        try await eventually("the fresh result") { h.card?.card.freshness == .current }
        XCTAssertEqual(h.fetcher.fetches.count, 2)
        XCTAssertEqual(h.fetcher.stalling, 0)
        XCTAssertEqual(h.card?.card.slots, shared.slots)
        XCTAssertEqual(h.timer.requested, [.seconds(15)], "the poll timer never fired")

        // The cancelled round leaves the next ones working: a poll fetches again.
        h.timer.fire()
        try await eventually("the next poll") { h.fetcher.fetches.count == 3 }
        await h.stop()
    }

    func testAFailedFetchWithAPathIsNotOffline() async throws {
        let h = try ViewerHarness(self, online: true)
        let connection = try await h.connect()
        try await h.store.apply(.snapshot(blob: try sealed(snapshot(seq: 1), grant: connection.grant,
                                                           key: connection.key), etag: nil),
                                to: connection.id, at: h.clock.now)
        h.fetcher.answer(connection.grant, with: .fail)

        h.run()
        try await eventually("the fetch") { h.fetcher.fetches.count == 1 }
        try await eventually("the poll wait") { h.timer.waitingCount == 1 }
        XCTAssertEqual(h.card?.isChecking, true, "the service failed; the card keeps checking")
        XCTAssertEqual(h.card?.isOffline, false)
        await h.stop()
    }

    func testWithNoPathTheCachedDataShowsAndNothingIsFetched() async throws {
        let h = try ViewerHarness(self, online: false)
        let connection = try await h.connect()
        let shared = snapshot(seq: 4)
        try await h.store.apply(.snapshot(blob: try sealed(shared, grant: connection.grant, key: connection.key),
                                          etag: nil), to: connection.id, at: h.clock.now)

        h.run()
        try await eventually("offline") { h.card?.isOffline == true }
        XCTAssertEqual(h.card?.card.slots, shared.slots)
        try await eventually("the poll wait") { h.timer.waitingCount == 1 }
        h.timer.fire()
        try await eventually("the next wait") { h.timer.requested.count == 2 }
        XCTAssertTrue(h.fetcher.fetches.isEmpty)
        await h.stop()
    }

    func testPollsSendTheETagAndA304KeepsTheCardCurrent() async throws {
        let h = try ViewerHarness(self, online: true)
        let connection = try await h.connect()
        let shared = snapshot(seq: 1)
        let etag = SnapshotETag(rawValue: "\"v1\"")
        h.fetcher.answer(connection.grant, with: .outcome(.snapshot(
            blob: try sealed(shared, grant: connection.grant, key: connection.key), etag: etag)))
        h.run()
        try await eventually("the first sync") { h.card?.card.freshness == .current }

        h.fetcher.answer(connection.grant, with: .outcome(.notModified))
        h.clock.advance(by: 15)
        try await eventually("the poll wait") { h.timer.waitingCount == 1 }
        h.timer.fire()
        try await eventually("the second sync") { h.card?.lastSyncedAt == h.clock.now }
        XCTAssertEqual(h.fetcher.sentETags, [nil, etag])
        XCTAssertEqual(h.card?.card.slots, shared.slots)
        await h.stop()
    }

    func testRefreshChecksNowAndReturnsWhenDone() async throws {
        let h = try ViewerHarness(self, online: true)
        let first = try await h.connect()
        let second = try await h.connect()
        h.fetcher.answer(first.grant, with: .outcome(.empty))
        h.fetcher.answer(second.grant, with: .outcome(.snapshot(
            blob: try sealed(snapshot(seq: 1), grant: second.grant, key: second.key), etag: nil)))
        h.run()
        try await eventually("the first round") { h.fetcher.fetches.count == 2 }

        await h.model.refresh()
        XCTAssertGreaterThanOrEqual(h.fetcher.fetches.count, 4)
        try await eventually("both cards current") {
            h.model.cards.map(\.card.freshness) == [.current, .current]
        }
        XCTAssertEqual(h.model.cards.map(\.id), [first.id, second.id], "in the order the connections were made")
        XCTAssertEqual(h.model.cards.map(\.showsNothing), [true, false])
        await h.stop()
    }
}

/// The background run, in both modes.
@MainActor
final class BackgroundShareSyncTests: XCTestCase {
    func testTheTaskIdentifierFollowsTheBundleIdentifier() {
        XCTAssertEqual(BackgroundShareSync.taskIdentifier(bundleIdentifier: "co.larkwin.cycletracker"),
                       "co.larkwin.cycletracker.share-sync")
    }

    func testDoesNothingWhileProtectedDataIsUnavailable() async throws {
        let h = try ViewerHarness(self, online: true)
        let connection = try await h.connect()
        h.fetcher.answer(connection.grant, with: .outcome(.empty))
        let availability = SwitchableAvailability(false)
        let background = BackgroundShareSync(availability: availability)
        background.viewer = h.engine

        let locked = await background.perform()
        XCTAssertFalse(locked)
        XCTAssertTrue(h.fetcher.fetches.isEmpty)

        availability.available = true
        let unlocked = await background.perform()
        XCTAssertTrue(unlocked)
        XCTAssertEqual(h.fetcher.fetches, [connection.grant])
        let connections = await h.store.connections
        XCTAssertEqual(connections.first?.card.freshness, .current)
    }

    func testReportsFailureWhenAFetchFails() async throws {
        let h = try ViewerHarness(self, online: true)
        let connection = try await h.connect()
        h.fetcher.answer(connection.grant, with: .fail)
        let background = BackgroundShareSync(availability: SwitchableAvailability(true))
        background.viewer = h.engine
        let done = await background.perform()
        XCTAssertFalse(done)
    }

    func testWithNoParticipantsThereIsNothingToDo() async {
        let background = BackgroundShareSync(availability: SwitchableAvailability(true))
        let done = await background.perform()
        XCTAssertTrue(done)
    }
}

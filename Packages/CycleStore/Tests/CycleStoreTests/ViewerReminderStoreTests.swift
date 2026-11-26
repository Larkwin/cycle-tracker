// A Viewer's reminder about one owner, as the Viewer store keeps it (step 25f;
// Req 10.7 to 10.11).
@testable import CycleStore
import CryptoKit
import CycleCore
import Foundation
import GRDB
import XCTest

final class ViewerReminderStoreTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let reminder = ViewerReminderConfig(isOn: true, daysBefore: 3, time: TimeOfDay(hour: 8, minute: 30),
                                                customText: "Plan the week")

    private struct Viewer {
        let directory: TemporaryDirectory
        let secrets: InMemorySecretStore
        let marker: InMemoryInstallMarker
        let database: AppDatabase
        let store: ViewerStore

        init(_ testCase: XCTestCase) throws {
            directory = try TemporaryDirectory(for: testCase)
            secrets = InMemorySecretStore()
            marker = InMemoryInstallMarker()
            database = try StoreBootstrap(databaseURL: directory.databaseURL, secrets: secrets, marker: marker)
                .open().database
            store = try ViewerStore(database: database, secrets: secrets)
        }

        func reopened() throws -> ViewerStore {
            try database.close()
            let database = try StoreBootstrap(databaseURL: directory.databaseURL, secrets: secrets, marker: marker)
                .open().database
            return try ViewerStore(database: database, secrets: secrets)
        }
    }

    /// A copy with the owner's cycle and prediction, and bleed days.
    private func withPrediction(seq: UInt64) -> ViewerSnapshot {
        ViewerSnapshot(seq: seq, owner: OwnerDisplay(name: "Sam", lexicon: Lexicon(periodWord: "visitor")),
                       slots: [.cycleAndPrediction: .cycleAndPrediction(cycle: SharedCycle(
                                   currentCycleDay: 9, phase: .after, predictedRange: (day0 + 20)...(day0 + 24))),
                               .bleedDays: .bleedDays(days: [SharedBleedDay(day: day0, flow: .light)])])
    }

    /// Bleed days only: the cycle and prediction slot is empty.
    private func bleedDaysOnly(seq: UInt64) -> ViewerSnapshot {
        ViewerSnapshot(seq: seq, owner: OwnerDisplay(name: "Sam", lexicon: Lexicon(periodWord: "visitor")),
                       slots: [.bleedDays: .bleedDays(days: [SharedBleedDay(day: day0, flow: .light)])])
    }

    private func sealed(_ snapshot: ViewerSnapshot, for grant: GrantID, key: SymmetricKey) throws -> Data {
        let ownerSecrets = InMemorySecretStore()
        try GrantKeys.store(key, for: grant, in: ownerSecrets)
        return try SnapshotSealer(secrets: ownerSecrets).seal(snapshot, for: grant).blob
    }

    private func connect(_ viewer: Viewer) async throws -> (UUID, GrantID, SymmetricKey) {
        let grant = makeGrantID()
        let key = ShareCrypto.makeGrantKey()
        let id = try await viewer.store.addConnection(grantID: grant, grantKey: key)
        return (id, grant, key)
    }

    private func deliver(_ snapshot: ViewerSnapshot, _ viewer: Viewer, _ id: UUID, _ grant: GrantID,
                         _ key: SymmetricKey) async throws {
        let blob = try sealed(snapshot, for: grant, key: key)
        let outcome = try await viewer.store.apply(.snapshot(blob: blob, etag: SnapshotETag(rawValue: "e\(snapshot.seq)")),
                                                   to: id, at: t0)
        XCTAssertEqual(outcome, .synced)
    }

    private func connection(_ store: ViewerStore, _ id: UUID) async throws -> ViewerConnection {
        let connections = await store.connections
        return try XCTUnwrap(connections.first { $0.id == id })
    }

    private func storedRows(_ database: AppDatabase) throws -> Int {
        try database.writer.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM viewer_reminder") ?? 0 }
    }

    // MARK: Setting

    func testAReminderNeedsTheOwnersCycleAndPrediction() async throws {
        let viewer = try Viewer(self)
        let (id, grant, key) = try await connect(viewer)

        // Nothing held yet.
        do {
            try await viewer.store.setReminder(reminder, for: id)
            XCTFail("set with nothing held")
        } catch ViewerStoreError.noSharedPrediction {}

        // Bleed days alone are not enough.
        try await deliver(bleedDaysOnly(seq: 1), viewer, id, grant, key)
        let withoutCycle = try await connection(viewer.store, id)
        XCTAssertNil(withoutCycle.sharedCycle)
        do {
            try await viewer.store.setReminder(reminder, for: id)
            XCTFail("set from bleed days alone")
        } catch ViewerStoreError.noSharedPrediction {}
        XCTAssertEqual(try storedRows(viewer.database), 0)

        try await deliver(withPrediction(seq: 2), viewer, id, grant, key)
        try await viewer.store.setReminder(reminder, for: id)
        let set = try await connection(viewer.store, id)
        XCTAssertEqual(set.reminder, reminder)
        XCTAssertEqual(set.sharedCycle?.predictedRange, (day0 + 20)...(day0 + 24))
    }

    func testAReminderSurvivesARelaunchAndAChange() async throws {
        let viewer = try Viewer(self)
        let (id, grant, key) = try await connect(viewer)
        try await deliver(withPrediction(seq: 1), viewer, id, grant, key)
        try await viewer.store.setReminder(reminder, for: id)
        var changed = reminder
        changed.daysBefore = 1
        changed.customText = nil
        try await viewer.store.setReminder(changed, for: id)
        XCTAssertEqual(try storedRows(viewer.database), 1)

        let reopened = try viewer.reopened()
        let loaded = try await connection(reopened, id)
        XCTAssertEqual(loaded.reminder, changed)
        // Loaded at checking, but the held copy still plans the reminder.
        XCTAssertEqual(loaded.card.freshness, .checking)
        XCTAssertNotNil(loaded.sharedCycle)
    }

    // MARK: Forgetting

    func testACopyWithoutTheCategoryForgetsTheReminderAndSharingItAgainShowsItOff() async throws {
        let viewer = try Viewer(self)
        let (id, grant, key) = try await connect(viewer)
        try await deliver(withPrediction(seq: 1), viewer, id, grant, key)
        try await viewer.store.setReminder(reminder, for: id)

        try await deliver(bleedDaysOnly(seq: 2), viewer, id, grant, key)
        let forgotten = try await connection(viewer.store, id)
        XCTAssertNil(forgotten.reminder)
        XCTAssertNil(forgotten.sharedCycle)
        XCTAssertEqual(try storedRows(viewer.database), 0)

        // Shared again: the reminder is not back on by itself.
        try await deliver(withPrediction(seq: 3), viewer, id, grant, key)
        let again = try await connection(viewer.store, id)
        XCTAssertNil(again.reminder)
        XCTAssertNotNil(again.sharedCycle)
    }

    func testTheEmptyResultForgetsTheReminder() async throws {
        let viewer = try Viewer(self)
        let (id, grant, key) = try await connect(viewer)
        try await deliver(withPrediction(seq: 1), viewer, id, grant, key)
        try await viewer.store.setReminder(reminder, for: id)

        let outcome = try await viewer.store.apply(.empty, to: id, at: t0)
        XCTAssertEqual(outcome, .emptied)
        let emptied = try await connection(viewer.store, id)
        XCTAssertNil(emptied.reminder)
        XCTAssertNil(emptied.sharedCycle)
        XCTAssertEqual(try storedRows(viewer.database), 0)
    }

    func testAPausedPredictionKeepsTheReminder() async throws {
        let viewer = try Viewer(self)
        let (id, grant, key) = try await connect(viewer)
        try await deliver(withPrediction(seq: 1), viewer, id, grant, key)
        try await viewer.store.setReminder(reminder, for: id)

        // Paused: the cycle day is still shared, with no range.
        let paused = ViewerSnapshot(seq: 2, owner: OwnerDisplay(name: "Sam"),
                                    slots: [.cycleAndPrediction: .cycleAndPrediction(cycle: SharedCycle(
                                        currentCycleDay: 30, phase: .after, predictedRange: nil))])
        try await deliver(paused, viewer, id, grant, key)
        let kept = try await connection(viewer.store, id)
        XCTAssertEqual(kept.reminder, reminder)
        XCTAssertNotNil(kept.sharedCycle)
        XCTAssertNil(kept.sharedCycle?.predictedRange)
    }

    func testRemovingTheConnectionDeletesTheReminder() async throws {
        let viewer = try Viewer(self)
        let (id, grant, key) = try await connect(viewer)
        try await deliver(withPrediction(seq: 1), viewer, id, grant, key)
        try await viewer.store.setReminder(reminder, for: id)

        try await viewer.store.removeConnection(id)
        XCTAssertEqual(try storedRows(viewer.database), 0)
        let left = await viewer.store.connections
        XCTAssertTrue(left.isEmpty)
    }
}

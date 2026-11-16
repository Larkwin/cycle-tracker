// The Viewer's cached connections (task 6.8; Req 8.9, 8.11, 8.16, 12.3, 12.4).
@testable import CycleStore
import CryptoKit
import CycleCore
import Foundation
import GRDB
import XCTest

final class ViewerStoreTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    /// A viewer-only setup: the app database and the secrets, no LogStore.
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

        /// Closes the database and opens everything again, like a relaunch.
        func reopened() throws -> (AppDatabase, ViewerStore) {
            try database.close()
            let database = try StoreBootstrap(databaseURL: directory.databaseURL, secrets: secrets, marker: marker)
                .open().database
            return (database, try ViewerStore(database: database, secrets: secrets))
        }
    }

    private func snapshot(seq: UInt64, name: String = "Morgan", bleedDay: LocalDay = day0) -> ViewerSnapshot {
        ViewerSnapshot(seq: seq, owner: OwnerDisplay(name: name, pronouns: "they/them",
                                                     lexicon: Lexicon(periodWord: "visitor")),
                       slots: [.bleedDays: .bleedDays(days: [SharedBleedDay(day: bleedDay, flow: .light)])])
    }

    /// What the owner's app would upload: sealed with the shared grant key.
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

    private func card(_ store: ViewerStore, _ id: UUID) async throws -> ViewerCard {
        let connections = await store.connections
        return try XCTUnwrap(connections.first { $0.id == id }?.card)
    }

    private func storedBlob(_ database: AppDatabase, _ id: UUID) throws -> Data? {
        try database.writer.read { db in
            try Data.fetchOne(db, sql: "SELECT cache_blob FROM viewer_connection WHERE connection_id = ?",
                              arguments: [id.uuidString])
        }
    }

    // MARK: Loading

    func testConnectionsLoadAtCheckingInTheOrderTheyWereMade() async throws {
        let viewer = try Viewer(self)
        let (first, firstGrant, firstKey) = try await connect(viewer)
        let (second, _, _) = try await connect(viewer)
        try await viewer.store.apply(.snapshot(blob: try sealed(snapshot(seq: 1), for: firstGrant, key: firstKey),
                                               etag: nil), to: first, at: t0)
        let synced = try await card(viewer.store, first)
        XCTAssertEqual(synced.freshness, .current)

        let (_, reopened) = try viewer.reopened()
        let connections = await reopened.connections
        XCTAssertEqual(connections.map(\.id), [first, second])
        XCTAssertEqual(connections.map(\.card.freshness), [.checking, .checking])
        // Nothing cached is shown before a sync (Req 12.4).
        XCTAssertEqual(connections.map(\.card.slots), [nil, nil])
        XCTAssertEqual(connections[0].card.owner?.name, "Morgan")
        XCTAssertEqual(connections[0].card.lastSyncedAt, t0)
    }

    // MARK: Sync results

    func testSyncOKOpensTheBlobAndCachesItEncrypted() async throws {
        let viewer = try Viewer(self)
        let (id, grant, key) = try await connect(viewer)
        let shared = snapshot(seq: 3)
        let blob = try sealed(shared, for: grant, key: key)

        let outcome = try await viewer.store.apply(.snapshot(blob: blob, etag: SnapshotETag(rawValue: "e3")),
                                                   to: id, at: t0)
        XCTAssertEqual(outcome, .synced)
        let shown = try await card(viewer.store, id)
        XCTAssertEqual(shown.freshness, .current)
        XCTAssertEqual(shown.slots, shared.slots)
        XCTAssertEqual(shown.owner, shared.owner)
        XCTAssertEqual(shown.lastSyncedAt, t0)
        let etag = await viewer.store.etag(for: id)
        XCTAssertEqual(etag, SnapshotETag(rawValue: "e3"))

        // At rest the cache is the sealed blob, not the snapshot.
        let stored = try XCTUnwrap(try storedBlob(viewer.database, id))
        XCTAssertEqual(stored, blob)
        XCTAssertNil(stored.range(of: Data("visitor".utf8)))
    }

    func testSyncEmptyClearsTheSnapshotAndDeletesTheGrantKey() async throws {
        let viewer = try Viewer(self)
        let (id, grant, key) = try await connect(viewer)
        try await viewer.store.apply(.snapshot(blob: try sealed(snapshot(seq: 1), for: grant, key: key), etag: nil),
                                     to: id, at: t0)
        XCTAssertNotNil(try GrantKeys.load(for: grant, from: viewer.secrets))

        let later = t0.addingTimeInterval(60)
        let outcome = try await viewer.store.apply(.empty, to: id, at: later)
        XCTAssertEqual(outcome, .emptied)
        let shown = try await card(viewer.store, id)
        // The same view as an owner who shares nothing (Req 8.16), under the last known name.
        XCTAssertEqual(shown.freshness, .current)
        XCTAssertEqual(shown.slots.map { $0.values.allSatisfy { $0 == .empty } }, true)
        XCTAssertEqual(shown.slots?.count, ShareCategory.allCases.count)
        XCTAssertEqual(shown.owner?.name, "Morgan")
        XCTAssertEqual(shown.lastSyncedAt, later)
        XCTAssertNil(try GrantKeys.load(for: grant, from: viewer.secrets), "no readable copy is kept (Req 8.9)")
        XCTAssertNil(try storedBlob(viewer.database, id))
        let connections = await viewer.store.connections
        XCTAssertEqual(connections.map(\.id), [id], "the connection stays listed")
    }

    func testOfflineKeepsTheDataWithItsLastSyncedTime() async throws {
        let viewer = try Viewer(self)
        let (id, grant, key) = try await connect(viewer)
        let shared = snapshot(seq: 1)
        try await viewer.store.apply(.snapshot(blob: try sealed(shared, for: grant, key: key), etag: nil),
                                     to: id, at: t0)

        await viewer.store.markOffline()
        let shown = try await card(viewer.store, id)
        XCTAssertEqual(shown.freshness, .offline)
        XCTAssertEqual(shown.slots, shared.slots)
        XCTAssertEqual(shown.lastSyncedAt, t0)

        await viewer.store.markNeedsCheck()
        let checking = try await card(viewer.store, id)
        XCTAssertEqual(checking.freshness, .checking)
        XCTAssertNil(checking.slots)
    }

    func testAnOlderSeqIsIgnored() async throws {
        let viewer = try Viewer(self)
        let (id, grant, key) = try await connect(viewer)
        let newer = snapshot(seq: 5, bleedDay: day0 + 1)
        try await viewer.store.apply(.snapshot(blob: try sealed(newer, for: grant, key: key), etag: nil),
                                     to: id, at: t0)

        let replay = try sealed(snapshot(seq: 4), for: grant, key: key)
        let outcome = try await viewer.store.apply(.snapshot(blob: replay, etag: nil), to: id,
                                                   at: t0.addingTimeInterval(15))
        XCTAssertEqual(outcome, .discarded)
        let shown = try await card(viewer.store, id)
        XCTAssertEqual(shown.slots, newer.slots)
        XCTAssertEqual(shown.lastSyncedAt, t0)
    }

    func testABlobThatFailsToOpenProducesNoEvent() async throws {
        let viewer = try Viewer(self)
        let (id, grant, key) = try await connect(viewer)
        var tampered = try sealed(snapshot(seq: 1), for: grant, key: key)
        tampered[tampered.count / 2] ^= 0x01
        let wrongKey = try sealed(snapshot(seq: 1), for: grant, key: ShareCrypto.makeGrantKey())

        for blob in [tampered, wrongKey, Data()] {
            let outcome = try await viewer.store.apply(.snapshot(blob: blob, etag: SnapshotETag(rawValue: "x")),
                                                       to: id, at: t0)
            XCTAssertEqual(outcome, .discarded)
        }
        let shown = try await card(viewer.store, id)
        XCTAssertEqual(shown.freshness, .checking, "the card keeps what it showed")
        XCTAssertNil(shown.lastSyncedAt)
        XCTAssertNotNil(try GrantKeys.load(for: grant, from: viewer.secrets))
        let etag = await viewer.store.etag(for: id)
        XCTAssertNil(etag)
    }

    func testNotModifiedConfirmsTheHeldSnapshot() async throws {
        let viewer = try Viewer(self)
        let (id, grant, key) = try await connect(viewer)
        let shared = snapshot(seq: 2)
        try await viewer.store.apply(.snapshot(blob: try sealed(shared, for: grant, key: key),
                                               etag: SnapshotETag(rawValue: "e2")), to: id, at: t0)
        await viewer.store.markNeedsCheck()

        let later = t0.addingTimeInterval(15)
        let outcome = try await viewer.store.apply(.notModified, to: id, at: later)
        XCTAssertEqual(outcome, .synced)
        let shown = try await card(viewer.store, id)
        XCTAssertEqual(shown.freshness, .current)
        XCTAssertEqual(shown.slots, shared.slots)
        XCTAssertEqual(shown.lastSyncedAt, later)

        // A 304 with nothing held is not a sync result.
        let (other, _, _) = try await connect(viewer)
        let none = try await viewer.store.apply(.notModified, to: other, at: later)
        XCTAssertEqual(none, .discarded)
    }

    // MARK: Persistence

    func testEverythingButFreshnessSurvivesAReopen() async throws {
        let viewer = try Viewer(self)
        let (kept, keptGrant, keptKey) = try await connect(viewer)
        let (emptied, emptiedGrant, emptiedKey) = try await connect(viewer)
        let shared = snapshot(seq: 7)
        try await viewer.store.apply(.snapshot(blob: try sealed(shared, for: keptGrant, key: keptKey), etag: nil),
                                     to: kept, at: t0)
        try await viewer.store.apply(.snapshot(blob: try sealed(snapshot(seq: 2, name: "Riley"), for: emptiedGrant,
                                                                key: emptiedKey), etag: nil),
                                     to: emptied, at: t0)
        try await viewer.store.apply(.empty, to: emptied, at: t0.addingTimeInterval(30))

        let (_, reopened) = try viewer.reopened()
        // Offline right after launch: the last data shows, with its time (Req 12.3).
        await reopened.markOffline()
        let keptCard = try await card(reopened, kept)
        XCTAssertEqual(keptCard.slots, shared.slots)
        XCTAssertEqual(keptCard.lastSyncedAt, t0)
        let emptiedCard = try await card(reopened, emptied)
        XCTAssertEqual(emptiedCard.owner?.name, "Riley")
        XCTAssertEqual(emptiedCard.slots.map { $0.values.allSatisfy { $0 == .empty } }, true)
        XCTAssertEqual(emptiedCard.lastSyncedAt, t0.addingTimeInterval(30))

        // Replay protection survives too.
        let replay = try sealed(snapshot(seq: 6), for: keptGrant, key: keptKey)
        let outcome = try await reopened.apply(.snapshot(blob: replay, etag: nil), to: kept,
                                               at: t0.addingTimeInterval(60))
        XCTAssertEqual(outcome, .discarded)
    }

    func testALeftoverKeyIsDeletedAtLoad() async throws {
        let viewer = try Viewer(self)
        let (id, grant, key) = try await connect(viewer)
        try await viewer.store.apply(.empty, to: id, at: t0)
        // As if the app was killed after the row was saved but before the key went.
        try GrantKeys.store(key, for: grant, in: viewer.secrets)

        _ = try viewer.reopened()
        XCTAssertNil(try GrantKeys.load(for: grant, from: viewer.secrets))
    }

    // MARK: Connections

    func testConnectionsAreAddedOncePerGrantAndRemovedWithTheirKey() async throws {
        let viewer = try Viewer(self)
        let (id, grant, key) = try await connect(viewer)
        XCTAssertEqual(try GrantKeys.load(for: grant, from: viewer.secrets).map { $0 == key }, true)
        do {
            try await viewer.store.addConnection(grantID: grant, grantKey: ShareCrypto.makeGrantKey())
            XCTFail("a second connection for the same grant was added")
        } catch let error as ViewerStoreError {
            XCTAssertEqual(error, .connectionExists(grant))
        }
        XCTAssertEqual(try GrantKeys.load(for: grant, from: viewer.secrets).map { $0 == key }, true,
                       "the refused add leaves the key alone")

        try await viewer.store.removeConnection(id)
        let connections = await viewer.store.connections
        XCTAssertTrue(connections.isEmpty)
        XCTAssertNil(try GrantKeys.load(for: grant, from: viewer.secrets))
    }

    func testUpdatesPublishTheListAfterEachChange() async throws {
        let viewer = try Viewer(self)
        let recorder = Recorder(await viewer.store.updates())
        let first = try await recorder.value(number: 1)
        XCTAssertTrue(first.isEmpty)
        let (id, grant, key) = try await connect(viewer)
        let added = try await recorder.value(number: 2)
        XCTAssertEqual(added.map(\.id), [id])
        try await viewer.store.apply(.snapshot(blob: try sealed(snapshot(seq: 1), for: grant, key: key), etag: nil),
                                     to: id, at: t0)
        let synced = try await recorder.value(number: 3)
        XCTAssertEqual(synced.first?.card.freshness, .current)
        await recorder.stop()
    }
}

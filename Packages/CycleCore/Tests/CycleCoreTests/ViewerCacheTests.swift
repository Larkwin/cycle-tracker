import CycleCore
import Foundation
import XCTest

/// Unit tests for `ViewerCache` (task 4.14, Req 8.9, 8.16, 12.3, 12.4).
final class ViewerCacheTests: XCTestCase {
    private let t1 = Date(timeIntervalSince1970: 1_800_000_000)
    private let t2 = Date(timeIntervalSince1970: 1_800_000_015)
    private let t3 = Date(timeIntervalSince1970: 1_800_000_030)
    private let t4 = Date(timeIntervalSince1970: 1_800_000_045)

    private let sam = OwnerDisplay(name: "Sam", pronouns: "they/them", lexicon: Lexicon(periodWord: "period"))

    private func snapshot(seq: UInt64, owner: OwnerDisplay? = nil, bleedDay: LocalDay? = 9_000) -> ViewerSnapshot {
        var slots: [ShareCategory: CategoryPayload] = [:]
        if let bleedDay {
            slots[.bleedDays] = .bleedDays(days: [SharedBleedDay(day: bleedDay, flow: .medium)])
        }
        return ViewerSnapshot(seq: seq, owner: owner ?? sam, slots: slots)
    }

    private func cacheAfter(_ events: [SyncEvent]) -> ViewerCache {
        var cache = ViewerCache()
        for event in events {
            cache.apply(event)
        }
        return cache
    }

    private var allEmpty: [ShareCategory: CategoryPayload] {
        Dictionary(uniqueKeysWithValues: ShareCategory.allCases.map { ($0, CategoryPayload.empty) })
    }

    func testNewCacheHoldsNothingAndIsChecking() {
        let cache = ViewerCache()

        XCTAssertNil(cache.visible)
        XCTAssertNil(cache.lastSyncedAt)
        XCTAssertNil(cache.owner)
        XCTAssertNil(cache.lastSeq)
        XCTAssertEqual(cache.freshness, .checking)
        XCTAssertTrue(cache.keepsGrantKey)
        XCTAssertNil(cache.card.slots)
    }

    func testSyncOKCachesTheSnapshotAndTheOwner() {
        let shared = snapshot(seq: 3)
        let cache = cacheAfter([.syncOK(shared, at: t1)])

        XCTAssertEqual(cache.visible, CachedSnapshot(snapshot: shared, syncedAt: t1))
        XCTAssertEqual(cache.lastSyncedAt, t1)
        XCTAssertEqual(cache.owner, sam)
        XCTAssertEqual(cache.lastSeq, 3)
        XCTAssertEqual(cache.freshness, .current)
        XCTAssertTrue(cache.keepsGrantKey)
        XCTAssertEqual(cache.card.slots, shared.slots)
        XCTAssertEqual(cache.card.owner, sam)
    }

    func testSyncEmptyClearsTheSnapshotButKeepsTheConnectionAndOwner() {
        let cache = cacheAfter([.syncOK(snapshot(seq: 3), at: t1), .syncEmpty(at: t2)])

        XCTAssertNil(cache.visible)
        XCTAssertFalse(cache.keepsGrantKey)
        XCTAssertEqual(cache.owner, sam)
        XCTAssertEqual(cache.lastSeq, 3)
        XCTAssertEqual(cache.lastSyncedAt, t2)
        XCTAssertEqual(cache.card.owner, sam)
        XCTAssertEqual(cache.card.slots, allEmpty)
        XCTAssertEqual(cache.card.freshness, .current)
    }

    func testRemovedViewerSeesTheSameCardAsWhenNothingIsShared() {
        // Removed: data was shared, then the sync returned the empty result.
        // Nothing shared: the owner approved and never switched a category on.
        let removedEvents: [SyncEvent] = [.syncOK(snapshot(seq: 7), at: t1), .syncEmpty(at: t2)]
        let nothingSharedEvents: [SyncEvent] = [.syncOK(snapshot(seq: 1, bleedDay: nil), at: t2)]

        for trailing in [[], [SyncEvent.offline], [.needsCheck]] {
            let removed = cacheAfter(removedEvents + trailing)
            let nothingShared = cacheAfter(nothingSharedEvents + trailing)
            XCTAssertEqual(removed.card, nothingShared.card, "after \(trailing)")
        }
    }

    func testOfflineChangesNothingButFreshness() {
        let shared = snapshot(seq: 3)
        for events in [[], [.syncOK(shared, at: t1)], [.syncOK(shared, at: t1), .syncEmpty(at: t2)]] as [[SyncEvent]] {
            let before = cacheAfter(events)
            let after = cacheAfter(events + [.offline, .offline])

            XCTAssertEqual(after.visible, before.visible)
            XCTAssertEqual(after.lastSyncedAt, before.lastSyncedAt)
            XCTAssertEqual(after.owner, before.owner)
            XCTAssertEqual(after.lastSeq, before.lastSeq)
            XCTAssertEqual(after.keepsGrantKey, before.keepsGrantKey)
            XCTAssertEqual(after.freshness, .offline)
        }

        // Offline, the last data received stays on the card with its time (Req 12.3).
        let offline = cacheAfter([.syncOK(shared, at: t1), .offline])
        XCTAssertEqual(offline.card.slots, shared.slots)
        XCTAssertEqual(offline.card.lastSyncedAt, t1)
    }

    func testOlderSeqIsIgnored() {
        let current = snapshot(seq: 5, bleedDay: nil)
        let replay = snapshot(seq: 4, owner: OwnerDisplay(name: "Old name"))

        let before = cacheAfter([.syncOK(current, at: t1)])
        var after = before
        after.apply(.syncOK(replay, at: t2))

        XCTAssertEqual(after, before)
        XCTAssertEqual(after.visible?.snapshot, current)
        XCTAssertEqual(after.lastSyncedAt, t1)
        XCTAssertEqual(after.owner, sam)
    }

    func testEqualSeqIsAcceptedWhileItsSnapshotIsHeld() {
        let shared = snapshot(seq: 5)
        let cache = cacheAfter([.syncOK(shared, at: t1), .offline, .syncOK(shared, at: t2)])

        XCTAssertEqual(cache.visible, CachedSnapshot(snapshot: shared, syncedAt: t2))
        XCTAssertEqual(cache.lastSyncedAt, t2)
        XCTAssertEqual(cache.freshness, .current)
    }

    func testReplayAfterSyncEmptyCannotBringBackRemovedData() {
        let lastBeforeRemoval = snapshot(seq: 5)
        let removed = cacheAfter([.syncOK(lastBeforeRemoval, at: t1), .syncEmpty(at: t2)])

        for replay in [lastBeforeRemoval, snapshot(seq: 4)] {
            var after = removed
            after.apply(.syncOK(replay, at: t3))
            XCTAssertEqual(after, removed, "seq \(replay.seq)")
            XCTAssertNil(after.visible)
            XCTAssertFalse(after.keepsGrantKey)
        }

        // A snapshot the owner made later is still accepted.
        let newer = snapshot(seq: 6, owner: OwnerDisplay(name: "Sam R"))
        var later = removed
        later.apply(.syncOK(newer, at: t4))
        XCTAssertEqual(later.visible, CachedSnapshot(snapshot: newer, syncedAt: t4))
        XCTAssertEqual(later.owner, newer.owner)
        XCTAssertTrue(later.keepsGrantKey)
    }

    func testHigherSeqReplacesTheSnapshotAndTheOwnerDisplay() {
        let renamed = OwnerDisplay(name: "Sam R", lexicon: Lexicon(periodWord: "moon"))
        let withdrawn = snapshot(seq: 2, owner: renamed, bleedDay: nil)
        let cache = cacheAfter([.syncOK(snapshot(seq: 1), at: t1), .syncOK(withdrawn, at: t2)])

        XCTAssertEqual(cache.visible, CachedSnapshot(snapshot: withdrawn, syncedAt: t2))
        XCTAssertEqual(cache.owner, renamed)
        XCTAssertEqual(cache.lastSeq, 2)
        XCTAssertEqual(cache.card.slots, allEmpty)
    }

    func testLastSyncedAtMovesOnSyncOKAndSyncEmptyButNotOffline() {
        let steps: [(SyncEvent, Date?)] = [
            (.offline, nil),
            (.syncOK(snapshot(seq: 1), at: t1), t1),
            (.offline, t1),
            (.needsCheck, t1),
            (.syncEmpty(at: t2), t2),
            (.offline, t2),
            // A removed Viewer's time keeps moving with each empty result.
            (.syncEmpty(at: t3), t3),
        ]
        var cache = ViewerCache()
        for (index, (event, expected)) in steps.enumerated() {
            cache.apply(event)
            XCTAssertEqual(cache.lastSyncedAt, expected, "step \(index)")
        }
    }

    func testNeedsCheckHidesCachedDataUntilASyncFinishes() {
        let shared = snapshot(seq: 5)
        var cache = cacheAfter([.syncOK(shared, at: t1), .needsCheck])

        XCTAssertEqual(cache.card.freshness, .checking)
        XCTAssertNil(cache.card.slots)
        XCTAssertEqual(cache.card.owner, sam)
        XCTAssertEqual(cache.visible?.snapshot, shared)

        // A replay is not a check.
        cache.apply(.syncOK(snapshot(seq: 4), at: t2))
        XCTAssertEqual(cache.card.freshness, .checking)

        cache.apply(.syncOK(shared, at: t3))
        XCTAssertEqual(cache.card.freshness, .current)
        XCTAssertEqual(cache.card.slots, shared.slots)
    }

    func testPersistedFormRoundTripsAndStartsChecking() throws {
        let histories: [[SyncEvent]] = [
            [],
            [.syncEmpty(at: t1)],
            [.syncOK(snapshot(seq: 3), at: t1)],
            [.syncOK(snapshot(seq: 3), at: t1), .syncEmpty(at: t2), .offline],
        ]
        for events in histories {
            let original = cacheAfter(events)

            let data = try JSONEncoder().encode(original)
            let decoded = try JSONDecoder().decode(ViewerCache.self, from: data)

            var expected = original
            expected.apply(.needsCheck)
            XCTAssertEqual(decoded, expected, "after \(events)")
        }

        let held = cacheAfter([.syncOK(snapshot(seq: 3), at: t1)])
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(held)) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["owner", "snapshot", "lastSyncedAt", "lastSeq"])
    }

    func testRestoringRefusesStatesTheReducerNeverProduces() throws {
        let shared = snapshot(seq: 3)
        XCTAssertNotNil(ViewerCache(owner: sam, snapshot: shared, lastSyncedAt: t1, lastSeq: 3))
        XCTAssertNotNil(ViewerCache(owner: sam, snapshot: nil, lastSyncedAt: t1, lastSeq: 3))
        XCTAssertNotNil(ViewerCache(owner: nil, snapshot: nil, lastSyncedAt: t1, lastSeq: nil))

        XCTAssertNil(ViewerCache(owner: sam, snapshot: shared, lastSyncedAt: nil, lastSeq: 3))
        XCTAssertNil(ViewerCache(owner: sam, snapshot: shared, lastSyncedAt: t1, lastSeq: 4))
        XCTAssertNil(ViewerCache(owner: OwnerDisplay(), snapshot: shared, lastSyncedAt: t1, lastSeq: 3))
        XCTAssertNil(ViewerCache(owner: nil, snapshot: nil, lastSyncedAt: t1, lastSeq: 3))
        XCTAssertNil(ViewerCache(owner: sam, snapshot: nil, lastSyncedAt: t1, lastSeq: nil))
        XCTAssertNil(ViewerCache(owner: sam, snapshot: nil, lastSyncedAt: nil, lastSeq: 3))

        let corrupt = #"{"owner": {"periodWord": "bleed"}, "lastSyncedAt": 0}"#
        XCTAssertThrowsError(try JSONDecoder().decode(ViewerCache.self, from: Data(corrupt.utf8)))
    }
}

// Feature: we-want-to-build-an, Property 28: Viewer cache follows the last sync
// Validates: Requirements 8.9, 8.16, 12.3
//
// design.md, "Correctness Properties" and "Revocation and offline Viewers";
// task 4.15. ViewerCacheTests has the scripted cases; Property 28 has no
// shared fixture. This test feeds random sync results, offline spells and
// re-checks to `ViewerCache`, with small sequence numbers so replays are
// common, and compares the cache after every event with a model kept as the
// list of syncs it accepted.

import CycleCore
import Foundation
import SwiftCheck
import XCTest

/// On a failure, the XCTest message shows the first failing sequence. The
/// shrunk sequence is printed in the test log after "*** Failed!".
final class Property28ViewerCacheTests: XCTestCase {
    /// design.md, "Property-based tests" asks for at least 100 iterations.
    /// This runs 500, like the other sharing properties.
    private let arguments = CheckerArguments(maxAllowableSuccessfulTests: 500)

    func testViewerCacheFollowsTheLastSync() {
        property("the cache shows the last successful sync's snapshot, offline changes nothing, and replays are refused", arguments: arguments)
            <- forAllShrink(CacheScenario.arbitrary, shrinker: CacheScenario.shrink) { scenario in
                let run = CacheRun(scenario)
                // Floors about half the lowest rate six runs of 500 reached
                // (shown after each line).
                return run.result
                    .cover(run.refusedAnOlderSeq, percentage: 34, label: "a lower seq was refused") // 68–72%
                    .cover(run.refusedAfterEmpty, percentage: 11, label: "an equal seq was refused after an empty result") // 22–29%
                    .cover(run.acceptedAnEqualSeq, percentage: 9, label: "an equal seq was accepted while held") // 18–23%
                    .cover(run.wentOfflineHolding, percentage: 22, label: "the device went offline holding a snapshot") // 44–49%
                    .cover(run.emptyAfterASnapshot, percentage: 32, label: "an empty result followed a snapshot") // 64–68%
                    .cover(run.clockWentBack, percentage: 17, label: "a sync carried an earlier time than the last") // 35–42%
            }
    }
}

// MARK: - Generator

private struct CacheScenario: CustomStringConvertible {
    var events: [SyncEvent]

    static let start = Date(timeIntervalSince1970: 1_794_571_200)

    var description: String {
        events.enumerated().map { "  \($0.offset + 1). \(Self.describe($0.element))" }.joined(separator: "\n")
    }

    static func describe(_ event: SyncEvent) -> String {
        switch event {
        case let .syncOK(snapshot, at):
            "syncOK seq \(snapshot.seq) from \(snapshot.owner.name ?? "nobody") at +\(Int(at.timeIntervalSince(start)))s"
        case let .syncEmpty(at): "syncEmpty at +\(Int(at.timeIntervalSince(start)))s"
        case .offline: "offline"
        case .needsCheck: "needsCheck"
        }
    }

    /// Three owner displays, so a later snapshot can rename the owner.
    private static let owners = [
        OwnerDisplay(name: "Sam", pronouns: "they/them", lexicon: Lexicon(periodWord: "moon time")),
        OwnerDisplay(name: "Sam R.", pronouns: nil, lexicon: Lexicon()),
        OwnerDisplay(name: nil, pronouns: nil, lexicon: Lexicon(periodWord: "period")),
    ]

    /// A snapshot with a seq from 0 to 6, so repeats and lower ones are
    /// common, sharing nothing, a note, or bleed days.
    private static var snapshot: Gen<ViewerSnapshot> {
        let slots = Gen<[ShareCategory: CategoryPayload]>.fromElements(of: [
            [:],
            [.notes: .notes(notes: [SharedNote(day: 9_811, text: "Rest day")])],
            [.bleedDays: .bleedDays(days: [SharedBleedDay(day: 9_801, flow: .medium)])],
        ])
        return Gen<(Int, OwnerDisplay, [ShareCategory: CategoryPayload])>
            .zip(Gen<Int>.choose((0, 6)), Gen<OwnerDisplay>.fromElements(of: owners), slots)
            .map { ViewerSnapshot(seq: UInt64($0.0), owner: $0.1, slots: $0.2) }
    }

    /// The clock mostly moves on by up to 15 minutes, and now and then back
    /// by up to an hour.
    private static var tick: Gen<TimeInterval> {
        Gen<TimeInterval>.frequency([
            (8, Gen<Int>.choose((0, 900)).map { TimeInterval($0) }),
            (1, Gen<Int>.choose((1, 3_600)).map { -TimeInterval($0) }),
        ])
    }

    private enum Kind { case ok, empty, offline, check }

    static var arbitrary: Gen<CacheScenario> {
        let kind = Gen<Kind>.frequency([
            (5, Gen<Kind>.pure(.ok)), (2, Gen<Kind>.pure(.empty)), (2, Gen<Kind>.pure(.offline)), (1, Gen<Kind>.pure(.check)),
        ])
        let step = Gen<(Kind, ViewerSnapshot, TimeInterval)>.zip(kind, snapshot, tick)
        return Gen<Int>.choose((1, 25)).flatMap { step.proliferate(withSize: $0) }.map { steps in
            var now = start
            return CacheScenario(events: steps.map { kind, snapshot, tick in
                now = now.addingTimeInterval(tick)
                switch kind {
                case .ok: return .syncOK(snapshot, at: now)
                case .empty: return .syncEmpty(at: now)
                case .offline: return .offline
                case .check: return .needsCheck
                }
            })
        }
    }

    /// Each half of the events, then the events with one left out.
    static func shrink(_ scenario: CacheScenario) -> [CacheScenario] {
        let events = scenario.events
        var smaller: [CacheScenario] = []
        if events.count > 1 {
            smaller.append(CacheScenario(events: Array(events[..<(events.count / 2)])))
            smaller.append(CacheScenario(events: Array(events[(events.count / 2)...])))
        }
        for index in events.indices {
            var fewer = events
            fewer.remove(at: index)
            smaller.append(CacheScenario(events: fewer))
        }
        return smaller
    }
}

// MARK: - Reference model

/// Property 28 kept as the syncs the cache accepted, oldest first, and the
/// freshness the last event left.
///
/// A sync is successful whether it returned a snapshot or the empty result.
/// A returned snapshot is a replay when an accepted one had a higher seq, or
/// the same seq while the last accepted sync was empty. Replays are not
/// accepted and change nothing.
private struct CacheModel {
    enum Sync {
        case snapshot(ViewerSnapshot, at: Date)
        case empty(at: Date)
    }

    private(set) var accepted: [Sync] = []
    private(set) var freshness = ViewerFreshness.checking

    private var highestSeq: UInt64? {
        accepted.compactMap { if case .snapshot(let snapshot, _) = $0 { snapshot.seq } else { nil } }.max()
    }

    private var lastWasEmpty: Bool {
        if case .empty = accepted.last { return true }
        return false
    }

    /// Whether the model accepts `event`. Offline and re-check events are not syncs.
    mutating func apply(_ event: SyncEvent) -> Bool {
        switch event {
        case let .syncOK(snapshot, at):
            if let highest = highestSeq, snapshot.seq < highest || (snapshot.seq == highest && lastWasEmpty) {
                return false
            }
            accepted.append(.snapshot(snapshot, at: at))
            freshness = .current
            return true
        case let .syncEmpty(at):
            accepted.append(.empty(at: at))
            freshness = .current
            return true
        case .offline:
            freshness = .offline
            return false
        case .needsCheck:
            freshness = .checking
            return false
        }
    }

    /// The snapshot from the last sync, when that sync returned one.
    var visible: CachedSnapshot? {
        if case .snapshot(let snapshot, let at) = accepted.last { return CachedSnapshot(snapshot: snapshot, syncedAt: at) }
        return nil
    }

    var lastSyncedAt: Date? {
        switch accepted.last {
        case .snapshot(_, let at), .empty(let at): at
        case nil: nil
        }
    }

    /// The owner as of the last snapshot accepted, kept after empty results.
    var owner: OwnerDisplay? {
        accepted.reversed().lazy.compactMap { if case .snapshot(let snapshot, _) = $0 { snapshot.owner } else { nil } }.first
    }

    var lastSeq: UInt64? { highestSeq }
}

// MARK: - One run of a scenario

private struct CacheRun {
    private(set) var failure: String?
    private(set) var refusedAnOlderSeq = false
    private(set) var refusedAfterEmpty = false
    private(set) var acceptedAnEqualSeq = false
    private(set) var wentOfflineHolding = false
    private(set) var emptyAfterASnapshot = false
    private(set) var clockWentBack = false

    var result: TestResult {
        failure.map { TestResult.failed($0) } ?? TestResult.succeeded
    }

    /// The slots of an owner who shares nothing.
    private static let nothingShared = ViewerSnapshot(owner: OwnerDisplay()).slots

    init(_ scenario: CacheScenario) {
        var cache = ViewerCache()
        var model = CacheModel()

        for (index, event) in scenario.events.enumerated() {
            let before = cache
            let lastSeqBefore = model.lastSeq
            let heldBefore = model.visible != nil
            let lastTimeBefore = model.lastSyncedAt
            cache.apply(event)
            let accepted = model.apply(event)
            var problems: [String] = []

            if cache.visible != model.visible {
                problems.append("visible is \(Self.describe(cache.visible)), but the last sync gives \(Self.describe(model.visible))")
            }
            if cache.lastSyncedAt != model.lastSyncedAt {
                problems.append("lastSyncedAt is \(String(describing: cache.lastSyncedAt)), not \(String(describing: model.lastSyncedAt))")
            }
            if cache.owner != model.owner {
                problems.append("the owner is \(Self.describe(cache.owner)), not \(Self.describe(model.owner)) from the last snapshot")
            }
            if cache.lastSeq != model.lastSeq {
                problems.append("lastSeq is \(String(describing: cache.lastSeq)), not \(String(describing: model.lastSeq))")
            }
            if cache.freshness != model.freshness {
                problems.append("freshness is \(cache.freshness), not \(model.freshness)")
            }
            if cache.keepsGrantKey != (cache.visible != nil || cache.lastSyncedAt == nil) {
                problems.append("keepsGrantKey is \(cache.keepsGrantKey) with visible \(Self.describe(cache.visible))")
            }

            switch event {
            case .offline:
                // Offline never changes what is held or when it was synced (Req 12.3).
                if cache.visible != before.visible || cache.lastSyncedAt != before.lastSyncedAt {
                    problems.append("going offline changed the cached snapshot or lastSyncedAt")
                }
                wentOfflineHolding = wentOfflineHolding || before.visible != nil
            case let .syncOK(snapshot, at):
                if !accepted {
                    // A replay changes nothing, not even freshness.
                    if cache != before { problems.append("a replay of seq \(snapshot.seq) changed the cache") }
                    if let last = lastSeqBefore {
                        refusedAnOlderSeq = refusedAnOlderSeq || snapshot.seq < last
                        refusedAfterEmpty = refusedAfterEmpty || (snapshot.seq == last && !heldBefore)
                    }
                } else {
                    acceptedAnEqualSeq = acceptedAnEqualSeq || snapshot.seq == lastSeqBefore
                    clockWentBack = clockWentBack || lastTimeBefore.map { at < $0 } ?? false
                }
            case let .syncEmpty(at):
                emptyAfterASnapshot = emptyAfterASnapshot || heldBefore
                clockWentBack = clockWentBack || lastTimeBefore.map { at < $0 } ?? false
                // A removed Viewer's card is the card of an owner who shares
                // nothing: same name, same freshness, every slot empty (Req 8.16).
                if cache.card.slots != Self.nothingShared {
                    problems.append("after an empty result the card shows \(String(describing: cache.card.slots))")
                }
                if before.owner != nil && cache.card.owner != before.owner {
                    problems.append("an empty result dropped the owner's name")
                }
            case .needsCheck:
                if cache.card.slots != nil { problems.append("the card shows data while checking") }
            }

            // The stored form loads back to the same cache, at checking (Req 12.4).
            if let restored = Self.reloaded(cache) {
                if restored.visible != cache.visible || restored.lastSyncedAt != cache.lastSyncedAt
                    || restored.lastSeq != cache.lastSeq || restored.owner != cache.owner || restored.freshness != .checking
                {
                    problems.append("the stored form loads back to a different cache")
                }
            } else {
                problems.append("the stored form does not load")
            }

            if let problem = problems.first {
                failure = "After event \(index + 1) (\(CacheScenario.describe(event))): \(problem)\n\(scenario)"
                return
            }
        }
    }

    private static func reloaded(_ cache: ViewerCache) -> ViewerCache? {
        guard let data = try? JSONEncoder().encode(cache) else { return nil }
        return try? JSONDecoder().decode(ViewerCache.self, from: data)
    }

    private static func describe(_ owner: OwnerDisplay?) -> String {
        owner.map { $0.name.map { "\"\($0)\"" } ?? "an owner with no name" } ?? "nobody"
    }

    private static func describe(_ cached: CachedSnapshot?) -> String {
        cached.map { "seq \($0.snapshot.seq) synced at +\(Int($0.syncedAt.timeIntervalSince(CacheScenario.start)))s" } ?? "nothing"
    }
}

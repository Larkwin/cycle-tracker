// Feature: we-want-to-build-an, Property 27: Removal produces no notice
// Validates: Requirements 8.16
//
// design.md, "Correctness Properties" and "Revocation and offline Viewers";
// task 4.12. The generators are in TestSupport.swift, and GrantLedgerTests
// has the scripted cases. This test replays random op sequences and checks
// the effects of every op, then of every way to end each live grant in the
// last ledger.

import CycleCore
import SwiftCheck
import XCTest

/// On a failure, the XCTest message shows the first failing op sequence. The
/// shrunk sequence is printed in the test log after "*** Failed!".
final class Property27SilentRemovalTests: XCTestCase {
    /// design.md, "Property-based tests" asks for at least 100 iterations.
    /// This runs 500, as Property 26 does, so the coverage floors below can
    /// sit well under the measured rates and still mean something.
    private let arguments = CheckerArguments(maxAllowableSuccessfulTests: 500)

    func testRemovalProducesNoNotice() {
        property("a removed or switched-off Viewer gets only the content-free signal, the same as for any other change", arguments: arguments)
            <- forAllShrink(LedgerScenario.arbitrary, shrinker: LedgerScenario.shrink) { scenario in
                let run = SilentRemovalRun(scenario)
                // The cover lines fail the test if the generator stops reaching
                // the cases the property is about. Each floor is about half the
                // lowest rate six runs of 500 reached (shown after each line),
                // so a normal run doesn't fail on chance.
                return run.result
                    .cover(run.removedALiveGrant, percentage: 19, label: "an op removed a live grant") // 38–44%
                    // Rare inside a sequence, but the last-ledger check switches a
                    // category off on every live grant in every run.
                    .cover(run.switchedACategoryOff, percentage: 2, label: "an op switched a category off on a live grant") // 5–8%
                    .cover(run.stopAllOrDeleteEndedALiveGrant, percentage: 33, label: "stop-all or delete account ended a live grant") // 66–71%
                    .cover(run.finalLiveGrants >= 3, percentage: 23, label: "the last ledger held 3 live grants") // 46–53%
                    .cover(run.ownerWithTwoGrantsToOneViewer, percentage: 15, label: "an owner had two live grants to one Viewer") // 30–37%
            }
    }
}

// MARK: - One run of a scenario

/// Applies a scenario's ops one at a time, checks the effects of each op
/// before applying it, then checks every way to end each live grant in the
/// last ledger. Stops at the first failure.
private struct SilentRemovalRun {
    private(set) var failure: String?
    private(set) var removedALiveGrant = false
    private(set) var switchedACategoryOff = false
    private(set) var stopAllOrDeleteEndedALiveGrant = false
    private(set) var finalLiveGrants = 0
    private(set) var ownerWithTwoGrantsToOneViewer = false

    var result: TestResult {
        failure.map { TestResult.failed($0) } ?? TestResult.succeeded
    }

    init(_ scenario: LedgerScenario) {
        var ledger = scenario.startingLedger
        for (step, op) in scenario.ops.enumerated() {
            let problems = Self.signalsMatchWhatChanged(op, on: ledger)
                + Self.removalLooksLikeACategoryChange(op, on: ledger)
            if let problem = problems.first {
                failure = "Op \(step + 1) (\(LedgerScenario.describe(op))): \(problem)\n\(scenario)"
                return
            }
            record(op, on: ledger)
            ledger = ledger.apply(op)
        }

        if let problem = Self.everyWayToEndAccessIsSilent(ledger).first {
            failure = "In the last ledger: \(problem)\n\(scenario)"
            return
        }
        let live = ledger.grants.filter { ledger.isLive($0.key) }.values
        finalLiveGrants = live.count
        ownerWithTwoGrantsToOneViewer = Dictionary(grouping: live, by: { "\($0.owner)→\($0.viewer)" })
            .values.contains { $0.count > 1 }
    }

    // MARK: Checks

    /// "The only effect a Viewer can get is `GrantEffect.silentDataChanged`."
    ///
    /// The switch has no `default`, so a new kind of effect stops this test
    /// compiling until someone decides whether it is a notice. One that
    /// carries a reason, text or content would be (Req 8.16).
    private static func isContentFree(_ effect: GrantEffect) -> Bool {
        switch effect {
        case .silentDataChanged: true
        }
    }

    /// What a Viewer can read of a grant: its categories while it is live, and
    /// nothing otherwise. Written with `isLive` rather than `readableGrants`,
    /// which `effects(of:)` itself uses.
    private static func view(of id: GrantID, in ledger: GrantLedger) -> Set<ShareCategory>? {
        ledger.isLive(id) ? ledger.grants[id]?.categories : nil
    }

    /// Every effect is the content-free signal, and the signals go once each,
    /// sorted, to exactly the Viewers of the grants whose view changed. So a
    /// removed Viewer's app still learns to sync, and nobody else hears
    /// anything about it.
    private static func signalsMatchWhatChanged(_ op: GrantOp, on before: GrantLedger) -> [String] {
        let effects = before.effects(of: op)
        let after = before.apply(op)
        var problems = effects.filter { !isContentFree($0) }.map { "\($0) carries more than the data-changed signal" }

        let ids = Set(before.grants.keys).union(after.grants.keys)
        let changed = Set(ids.filter { view(of: $0, in: before) != view(of: $0, in: after) }
            .compactMap { (after.grants[$0] ?? before.grants[$0])?.viewer })
        let expected = changed.sorted().map { GrantEffect.silentDataChanged(viewer: $0) }
        if effects != expected {
            problems.append("the effects are \(effects), but they should be one signal each to \(changed.sorted())")
        }
        return problems
    }

    /// When the op removes a live grant or changes its categories, the other
    /// of the two, made on the same ledger, gives exactly the same effects.
    /// A removal therefore looks to the Viewer like any other update.
    private static func removalLooksLikeACategoryChange(_ op: GrantOp, on ledger: GrantLedger) -> [String] {
        switch op {
        case .remove(let id) where ledger.isLive(id):
            return sameSignal(for: id, in: ledger)
        case .setCategories(let id, let categories) where ledger.isLive(id):
            return sameSignal(for: id, in: ledger, alsoComparing: [categories])
        default:
            return []
        }
    }

    /// For each live grant in the last ledger: removing it, switching one of
    /// its categories off, and switching one on all send its Viewer the same
    /// single signal. For each owner of a live grant: stop all sharing and
    /// delete account send each of that owner's Viewers that signal once.
    private static func everyWayToEndAccessIsSilent(_ ledger: GrantLedger) -> [String] {
        let live = ledger.grants.keys.filter(ledger.isLive).sorted()
        var problems = live.flatMap { sameSignal(for: $0, in: ledger) }

        let owners = Set(live.compactMap { ledger.grants[$0]?.owner })
        for owner in owners.sorted() {
            let viewers = Set(live.compactMap { ledger.grants[$0] }.filter { $0.owner == owner }.map(\.viewer))
            let expected = viewers.sorted().map { GrantEffect.silentDataChanged(viewer: $0) }
            for op: GrantOp in [.stopAll(owner: owner), .deleteAccount(account: owner)] {
                let effects = ledger.effects(of: op)
                if effects != expected {
                    problems.append("\(LedgerScenario.describe(op)) gives \(effects), but each of \(viewers.sorted()) should get one signal")
                }
            }
        }
        return problems
    }

    /// Removing live grant `id`, and changing its categories to each of
    /// `alsoComparing` plus one fewer and one more than it has, each give the
    /// Viewer one signal and nothing else.
    private static func sameSignal(
        for id: GrantID,
        in ledger: GrantLedger,
        alsoComparing extra: [Set<ShareCategory>] = []
    ) -> [String] {
        guard let grant = ledger.grants[id] else { return [] }
        let expected = [GrantEffect.silentDataChanged(viewer: grant.viewer)]
        var problems: [String] = []

        let removal = ledger.effects(of: .remove(grant: id))
        if removal != expected {
            problems.append("removing \(id) (\(grant.owner)→\(grant.viewer)) gives \(removal), not \(expected)")
        }

        var changes = extra.filter { $0 != grant.categories }
        if let off = ShareCategory.allCases.first(where: grant.categories.contains) {
            changes.append(grant.categories.subtracting([off]))
        }
        if let on = ShareCategory.allCases.first(where: { !grant.categories.contains($0) }) {
            changes.append(grant.categories.union([on]))
        }
        for categories in changes {
            let change = ledger.effects(of: .setCategories(grant: id, categories: categories))
            if change != removal {
                problems.append(
                    "switching \(id) to [\(LedgerScenario.describe(categories))] gives \(change), but removing it gives \(removal)"
                )
            }
        }
        return problems
    }

    // MARK: Coverage

    private mutating func record(_ op: GrantOp, on ledger: GrantLedger) {
        let after = ledger.apply(op)
        switch op {
        case .remove(let id):
            removedALiveGrant = removedALiveGrant || (ledger.isLive(id) && !after.isLive(id))
        case .setCategories(let id, let categories):
            let switchedOff = ledger.grants[id].map { !$0.categories.isSubset(of: categories) } ?? false
            switchedACategoryOff = switchedACategoryOff || (ledger.isLive(id) && switchedOff)
        case .stopAll, .deleteAccount:
            stopAllOrDeleteEndedALiveGrant = stopAllOrDeleteEndedALiveGrant
                || ledger.grants.keys.contains { ledger.isLive($0) && !after.isLive($0) }
        case .add:
            break
        }
    }
}

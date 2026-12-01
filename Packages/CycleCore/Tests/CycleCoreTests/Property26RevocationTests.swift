// Feature: we-want-to-build-an, Property 26: Revocation removes access
// Validates: Requirements 8.2, 8.9, 8.13, 8.15
//
// design.md, "Correctness Properties" and "Revocation and offline Viewers";
// task 4.11. The generators are in TestSupport.swift. The scripted cases are in
// GrantLedgerFixtureTests and GrantLedgerTests. This test replays random op
// sequences instead, and compares every read after every op with a simple
// reference model, as design.md "Property-based tests" asks for Property 26.

import CycleCore
import SwiftCheck
import XCTest

/// On a failure, the XCTest message shows the first failing op sequence. The
/// shrunk sequence, usually a few ops long, is printed in the test log after
/// "*** Failed!".
final class Property26RevocationTests: XCTestCase {
    /// design.md, "Property-based tests": Property 26 runs 500 iterations.
    private let arguments = CheckerArguments(maxAllowableSuccessfulTests: 500)

    func testRevocationRemovesAccess() {
        property("a Viewer reads exactly the grants added and not since removed, stopped or deleted", arguments: arguments)
            <- forAllShrink(LedgerScenario.arbitrary, shrinker: LedgerScenario.shrink) { scenario in
                let run = RevocationRun(scenario)
                // The cover lines fail the test if the generator stops reaching
                // the cases the property is about. Each floor is about half of
                // what the generator reached in five runs of 500 (shown after
                // each line), so a normal run doesn't fail on chance.
                return run.result
                    .cover(run.removeEndedALiveGrant, percentage: 15, label: "remove ended a live grant") // 32–36%
                    .cover(run.stopAllEndedALiveGrant, percentage: 25, label: "stop-all ended a live grant") // 51–54%
                    .cover(run.liveGrantAfterStopAll, percentage: 20, label: "a grant made after its owner's stop-all was live") // 45–51%
                    .cover(run.deleteEndedALiveGrant, percentage: 15, label: "delete account ended a live grant") // 35–39%
                    .cover(run.changedAGrantWithALiveReverse, percentage: 30, label: "an op on A→B while B→A was live") // 57–60%
                    .cover(run.peakGrantCount >= 10, percentage: 15, label: "the ledger reached 10 grants") // 30–32%
            }
    }
}

// MARK: - One run of a scenario

/// Applies a scenario's ops one at a time to `GrantLedger` and to
/// `RevocationModel`, checks the property after every op, and stops at the
/// first failure. Also records which interesting cases the run reached.
private struct RevocationRun {
    private(set) var failure: String?
    private(set) var removeEndedALiveGrant = false
    private(set) var stopAllEndedALiveGrant = false
    private(set) var liveGrantAfterStopAll = false
    private(set) var deleteEndedALiveGrant = false
    private(set) var changedAGrantWithALiveReverse = false
    private(set) var peakGrantCount = 0

    var result: TestResult {
        failure.map { TestResult.failed($0) } ?? TestResult.succeeded
    }

    init(_ scenario: LedgerScenario) {
        var ledger = scenario.startingLedger
        var model = RevocationModel(accounts: Set(scenario.accounts))
        let grants = scenario.everyGrant

        for (step, op) in scenario.ops.enumerated() {
            let before = ledger
            ledger = ledger.apply(op)
            model.apply(op, step: step)

            let problems = Self.readsMatchTheModel(ledger, model, grants: grants)
                + Self.revokedGrantsReadEmpty(ledger, grants: grants)
                + Self.opChangesOnlyItsOwnersGrants(op, before: before, after: ledger)
            if let problem = problems.first {
                failure = """
                    After op \(step + 1) (\(LedgerScenario.describe(op))): \(problem)
                    \(scenario)
                    """
                return
            }
            record(op, before: before, after: ledger)
        }
    }

    // MARK: Checks

    /// Clause 1: a Viewer can read exactly the grants that were added and not
    /// since removed, not covered by a later stop-all, and whose owner is active.
    private static func readsMatchTheModel(_ ledger: GrantLedger, _ model: RevocationModel, grants: [GrantID]) -> [String] {
        var problems: [String] = []
        for viewer in LedgerScenario.everyAccount {
            for grant in grants {
                let canRead = ledger.canRead(viewer: viewer, grant: grant)
                if canRead != model.canRead(viewer: viewer, grant: grant) {
                    problems.append("canRead(\(viewer), \(grant)) is \(canRead), the model says \(!canRead)")
                }
                let categories = ledger.visibleCategories(viewer: viewer, grant: grant)
                let expected = model.visibleCategories(viewer: viewer, grant: grant)
                if categories != expected {
                    problems.append(
                        "\(viewer) sees [\(LedgerScenario.describe(categories))] in \(grant), "
                            + "the model says [\(LedgerScenario.describe(expected))]"
                    )
                }
            }
            let readable = ledger.readableGrants(viewer: viewer)
            let expected = model.readableGrants(viewer: viewer)
            if readable != expected {
                problems.append(
                    "readableGrants(\(viewer)) is \(readable.keys.sorted()), the model says \(expected.keys.sorted())"
                )
            }
        }
        return problems
    }

    /// Clause 2: a revoked grant returns an empty result to everyone, whatever
    /// categories it still holds.
    private static func revokedGrantsReadEmpty(_ ledger: GrantLedger, grants: [GrantID]) -> [String] {
        var problems: [String] = []
        for grant in grants where ledger.grants[grant]?.revoked == true {
            for viewer in LedgerScenario.everyAccount {
                if ledger.canRead(viewer: viewer, grant: grant)
                    || !ledger.visibleCategories(viewer: viewer, grant: grant).isEmpty
                    || ledger.readableGrants(viewer: viewer)[grant] != nil
                {
                    problems.append("revoked \(grant) still gives \(viewer) a result")
                }
            }
        }
        return problems
    }

    /// Clause 3: ops on the grant A→B do not change the grant B→A.
    ///
    /// Checked in a stronger form: an op changes no grant owned by anyone but
    /// the op's owner, neither its stored value nor whether it is live. A
    /// grant-scoped op (add, set categories, remove) changes no grant but its
    /// own. B→A is owned by B, so it is one of the grants this covers.
    private static func opChangesOnlyItsOwnersGrants(_ op: GrantOp, before: GrantLedger, after: GrantLedger) -> [String] {
        let ids = Set(before.grants.keys).union(after.grants.keys)
        let untouched: [GrantID]
        switch op {
        case .add(let target, _, _), .setCategories(let target, _), .remove(let target):
            untouched = ids.filter { $0 != target }.sorted()
        case .stopAll(let owner), .deleteAccount(let owner):
            untouched = ids.filter { (before.grants[$0] ?? after.grants[$0])?.owner != owner }.sorted()
        }
        return untouched.compactMap { id in
            guard before.grants[id] != after.grants[id] || before.isLive(id) != after.isLive(id) else { return nil }
            let pair = (before.grants[id] ?? after.grants[id]).map { " (\($0.owner)→\($0.viewer))" } ?? ""
            return "\(id)\(pair) changed, but the op does not name it or its owner"
        }
    }

    // MARK: Coverage

    private mutating func record(_ op: GrantOp, before: GrantLedger, after: GrantLedger) {
        let endedLive = before.grants.keys.contains { before.isLive($0) && !after.isLive($0) }
        switch op {
        case .add(let grant, let owner, _):
            if before.grants[grant] == nil, after.isLive(grant), (after.accounts[owner]?.generation ?? 0) > 0 {
                liveGrantAfterStopAll = true
            }
        case .remove(let grant):
            if before.isLive(grant), !after.isLive(grant) {
                removeEndedALiveGrant = true
            }
        case .stopAll:
            stopAllEndedALiveGrant = stopAllEndedALiveGrant || endedLive
        case .deleteAccount:
            deleteEndedALiveGrant = deleteEndedALiveGrant || endedLive
        case .setCategories:
            break
        }

        switch op {
        case .add(let grant, _, _), .setCategories(let grant, _), .remove(let grant):
            if let pair = after.grants[grant] ?? before.grants[grant],
               before.grants.contains(where: { id, other in
                   other.owner == pair.viewer && other.viewer == pair.owner && before.isLive(id)
               })
            {
                changedAGrantWithALiveReverse = true
            }
        case .stopAll, .deleteAccount:
            break
        }
        peakGrantCount = max(peakGrantCount, after.grants.count)
    }
}

// MARK: - Reference model

/// Property 26 read literally, with none of the ledger's generations, revoked
/// flags or account statuses.
///
/// A grant is readable when it was added, has not been removed since, no
/// stop-all by its owner came after the add, and its owner is an account the
/// ledger holds that has not deleted itself. Only the grant's Viewer can read it.
private struct RevocationModel {
    private struct Added {
        let owner: AccountID
        let viewer: AccountID
        /// The op index of the add, so a later stop-all can be told from an earlier one.
        let step: Int
    }

    private let accounts: Set<AccountID>
    private var added: [GrantID: Added] = [:]
    private var removed: Set<GrantID> = []
    private var stopAllSteps: [AccountID: [Int]] = [:]
    private var deleted: Set<AccountID> = []
    private var categories: [GrantID: Set<ShareCategory>] = [:]

    init(accounts: Set<AccountID>) {
        self.accounts = accounts
    }

    mutating func apply(_ op: GrantOp, step: Int) {
        switch op {
        case .add(let grant, let owner, let viewer):
            // A taken id, or an owner who is unknown or deleted, makes no grant.
            guard added[grant] == nil, isActive(owner) else { return }
            added[grant] = Added(owner: owner, viewer: viewer, step: step)
            categories[grant] = [] // A new person sees nothing (Req 8.6).
        case .setCategories(let grant, let chosen):
            // Taken whatever the grant's state. A grant that has stopped being
            // readable never becomes readable again, and `add` starts a new
            // grant with nothing shared, so the value only shows while readable.
            categories[grant] = chosen
        case .remove(let grant):
            // "Not since removed": a remove before the add removes nothing.
            if added[grant] != nil { removed.insert(grant) }
        case .stopAll(let owner):
            stopAllSteps[owner, default: []].append(step)
        case .deleteAccount(let account):
            deleted.insert(account)
        }
    }

    func canRead(viewer: AccountID, grant: GrantID) -> Bool {
        added[grant]?.viewer == viewer && isReadable(grant)
    }

    func visibleCategories(viewer: AccountID, grant: GrantID) -> Set<ShareCategory> {
        canRead(viewer: viewer, grant: grant) ? categories[grant] ?? [] : []
    }

    func readableGrants(viewer: AccountID) -> [GrantID: Set<ShareCategory>] {
        var readable: [GrantID: Set<ShareCategory>] = [:]
        for grant in added.keys where canRead(viewer: viewer, grant: grant) {
            readable[grant] = categories[grant] ?? []
        }
        return readable
    }

    private func isReadable(_ grant: GrantID) -> Bool {
        guard let made = added[grant] else { return false }
        let stoppedSince = (stopAllSteps[made.owner] ?? []).contains { $0 > made.step }
        return !removed.contains(grant) && !stoppedSince && isActive(made.owner)
    }

    private func isActive(_ account: AccountID) -> Bool {
        accounts.contains(account) && !deleted.contains(account)
    }
}

// Shared SwiftCheck generators for the CycleCore property tests (design.md,
// "Testing Strategy", "Property-based tests"; .kiro/steering/property-testing.md).
// Generators that more than one property needs live here, so every property
// meets the same edge cases.
//
// MARK: - Grant ledger op sequences
//
// "Ledger operation sequences" from design.md's generator list. Written for
// Property 26, and meant for Properties 27 and 29 as well.

import CycleCore
import SwiftCheck

/// A starting ledger and a sequence of ops to apply to it, in order.
///
/// The starting ledger holds a few active accounts and no grants. Every ledger
/// the service can hold is reached by some op sequence from that start, so
/// sequences up to the test size cover ledgers of any size the ledger can reach.
struct LedgerScenario: CustomStringConvertible {
    /// The accounts the starting ledger holds, each active at generation 0.
    var accounts: [AccountID]
    var ops: [GrantOp]

    /// Accounts a scenario can hold. Ops also name `unknownAccount` now and then.
    static let accountPool: [AccountID] = ["A", "B", "C", "D", "E"]
    /// An account no starting ledger holds, so ops naming it must be ignored.
    static let unknownAccount: AccountID = "Z"
    /// A grant id no op names, so reads of it must come back empty.
    static let unusedGrant: GrantID = "g-unused"

    var startingLedger: GrantLedger {
        GrantLedger(accounts: Dictionary(uniqueKeysWithValues: accounts.map { ($0, GrantLedger.Account()) }))
    }

    /// Every account a read check should ask about: the pool and the unknown one.
    static var everyAccount: [AccountID] { accountPool + [unknownAccount] }

    /// Every grant id the ops name, plus `unusedGrant`, sorted.
    var everyGrant: [GrantID] {
        var ids: Set<GrantID> = [Self.unusedGrant]
        for op in ops {
            switch op {
            case .add(let grant, _, _), .setCategories(let grant, _), .remove(let grant):
                ids.insert(grant)
            case .stopAll, .deleteAccount:
                break
            }
        }
        return ids.sorted()
    }

    var description: String {
        let steps = ops.enumerated().map { "  \($0.offset + 1). \(Self.describe($0.element))" }
        return (["accounts: \(accounts.map(\.rawValue).joined(separator: ", "))"] + steps)
            .joined(separator: "\n")
    }

    static func describe(_ op: GrantOp) -> String {
        switch op {
        case .add(let grant, let owner, let viewer):
            return "add \(grant) \(owner)→\(viewer)"
        case .setCategories(let grant, let categories):
            return "setCategories \(grant) [\(describe(categories))]"
        case .remove(let grant):
            return "remove \(grant)"
        case .stopAll(let owner):
            return "stopAll \(owner)"
        case .deleteAccount(let account):
            return "deleteAccount \(account)"
        }
    }

    /// Categories in `ShareCategory.allCases` order, so messages are stable.
    static func describe(_ categories: Set<ShareCategory>) -> String {
        ShareCategory.allCases.filter(categories.contains).map(\.rawValue).joined(separator: ", ")
    }
}

// MARK: - Generators

extension LedgerScenario {
    /// Two to five accounts and between half of `size` and `size` ops, so most
    /// runs are long enough to build a sizeable ledger and then end grants in it.
    ///
    /// The grant id pool grows with the size (at least four ids), so short
    /// sequences reuse ids, which the ledger must ignore on `add`, and long ones
    /// still make new grants after a stop-all.
    static var arbitrary: Gen<LedgerScenario> {
        Gen<LedgerScenario>.sized { size in
            let grants = (0..<max(4, size / 2)).map { GrantID("g\($0)") }
            return Gen<Int>.choose((2, accountPool.count)).flatMap { count in
                let accounts = Array(accountPool.prefix(count))
                let op = opGenerator(accounts: accounts, grants: grants)
                return Gen<Int>.choose((size / 2, size)).flatMap { length in
                    op.proliferate(withSize: length).map { LedgerScenario(accounts: accounts, ops: $0) }
                }
            }
        }
    }

    /// Weighted towards `add` and `setCategories` so ledgers fill up, with
    /// enough `remove`, `stopAll` and `deleteAccount` to end grants in every
    /// way. About one account name in ten is the unknown account.
    static func opGenerator(accounts: [AccountID], grants: [GrantID]) -> Gen<GrantOp> {
        let account = Gen<AccountID>.frequency([
            (9, Gen<AccountID>.fromElements(of: accounts)),
            (1, Gen<AccountID>.pure(unknownAccount)),
        ])
        let grant = Gen<GrantID>.fromElements(of: grants)
        return Gen<GrantOp>.frequency([
            (10, Gen<(GrantID, AccountID, AccountID)>.zip(grant, account, account)
                .map { GrantOp.add(grant: $0.0, owner: $0.1, viewer: $0.2) }),
            (8, Gen<(GrantID, Set<ShareCategory>)>.zip(grant, categories)
                .map { GrantOp.setCategories(grant: $0.0, categories: $0.1) }),
            (4, grant.map { GrantOp.remove(grant: $0) }),
            (2, account.map { GrantOp.stopAll(owner: $0) }),
            (1, account.map { GrantOp.deleteAccount(account: $0) }),
        ])
    }

    /// Any subset of the seven share categories, each in or out with even odds.
    static var categories: Gen<Set<ShareCategory>> {
        Bool.arbitrary.proliferate(withSize: ShareCategory.allCases.count).map { flags in
            Set(zip(ShareCategory.allCases, flags).filter(\.1).map(\.0))
        }
    }

    /// Smaller scenarios with the same accounts: each half of the ops, then the
    /// ops with one op left out.
    static func shrink(_ scenario: LedgerScenario) -> [LedgerScenario] {
        let ops = scenario.ops
        var smaller: [LedgerScenario] = []
        if ops.count > 1 {
            let middle = ops.count / 2
            smaller.append(LedgerScenario(accounts: scenario.accounts, ops: Array(ops[..<middle])))
            smaller.append(LedgerScenario(accounts: scenario.accounts, ops: Array(ops[middle...])))
        }
        for index in ops.indices {
            var fewer = ops
            fewer.remove(at: index)
            smaller.append(LedgerScenario(accounts: scenario.accounts, ops: fewer))
        }
        return smaller
    }
}

import CycleCore
import Foundation
import XCTest

/// Replays fixtures/transitions/grant-ledger.json against `GrantLedger.apply`,
/// `canRead`, `visibleCategories` and `Authorizer.canWriteSnapshot` (task 4.10).
///
/// The same file is replayed by the Sharing Service tests, so passing here means
/// the client ledger and the service agree on every listed step.
final class GrantLedgerFixtureTests: XCTestCase {
    private var fixture: GrantLedgerFixtureFile!

    override func setUpWithError() throws {
        fixture = try GrantLedgerFixtureFile.load()
    }

    func testFixtureCategoriesMatchShareCategoryInOrder() {
        XCTAssertEqual(fixture.machine, "grantLedger")
        XCTAssertEqual(fixture.constants.categories, ShareCategory.allCases.map(\.rawValue))
    }

    func testEveryClientScenario() throws {
        let scenarios = fixture.scenarios.filter { $0.appliesTo.contains("client") }
        XCTAssertFalse(scenarios.isEmpty, "grant-ledger.json has no client scenarios")

        for scenario in scenarios {
            var ledger = try scenario.initial.domain()
            for (index, fixtureStep) in scenario.steps.enumerated() {
                let name = "\(scenario.id), step \(index) (\(fixtureStep.event))"
                let op = try fixtureStep.event.domain()
                let expected = try fixtureStep.expect.state.domain()

                ledger = ledger.apply(op)

                XCTAssertEqual(ledger, expected, "\(name): state")
                // Later steps assume the fixture's state, so stop at the first mismatch.
                guard ledger == expected else { break }

                for read in fixtureStep.expect.reads ?? [] {
                    let viewer = AccountID(read.viewer)
                    let grant = GrantID(read.grant)
                    XCTAssertEqual(
                        ledger.canRead(viewer: viewer, grant: grant), read.canRead,
                        "\(name): canRead(\(read.viewer), \(read.grant))"
                    )
                    XCTAssertEqual(
                        ledger.visibleCategories(viewer: viewer, grant: grant),
                        try GrantLedgerFixtureFile.categories(read.categories),
                        "\(name): categories read by \(read.viewer) from \(read.grant)"
                    )
                }

                for write in fixtureStep.expect.writes ?? [] {
                    let grant = try XCTUnwrap(
                        ledger.grants[GrantID(write.grant)],
                        "\(name): write check on unknown grant \(write.grant)"
                    )
                    XCTAssertEqual(
                        Authorizer.canWriteSnapshot(account: AccountID(write.account), grant: grant), write.allowed,
                        "\(name): canWriteSnapshot(\(write.account), \(write.grant))"
                    )
                }
            }
        }
    }
}

// MARK: - Fixture types (test target only)

/// Decodable mirror of grant-ledger.json. Named for the grant ledger so it does
/// not collide with the other fixture readers in this test target.
private struct GrantLedgerFixtureFile: Decodable {
    struct Constants: Decodable {
        let categories: [String]
    }

    struct Scenario: Decodable {
        struct Step: Decodable {
            struct Expect: Decodable {
                let state: GrantLedgerFixtureState
                let reads: [Read]?
                let writes: [Write]?
            }

            let event: GrantLedgerFixtureEvent
            let expect: Expect
        }

        let id: String
        let appliesTo: [String]
        let initial: GrantLedgerFixtureState
        let steps: [Step]
    }

    struct Read: Decodable {
        let viewer: String
        let grant: String
        let canRead: Bool
        let categories: [String]
    }

    struct Write: Decodable {
        let account: String
        let grant: String
        let allowed: Bool
    }

    let machine: String
    let constants: Constants
    let scenarios: [Scenario]

    /// fixtures/transitions/grant-ledger.json at the repo root, found from this file:
    /// Packages/CycleCore/Tests/CycleCoreTests/GrantLedgerFixtureTests.swift.
    static func load() throws -> GrantLedgerFixtureFile {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // CycleCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // CycleCore
            .deletingLastPathComponent() // Packages
            .deletingLastPathComponent() // repo root
        let url = repoRoot.appendingPathComponent("fixtures/transitions/grant-ledger.json")
        return try JSONDecoder().decode(GrantLedgerFixtureFile.self, from: Data(contentsOf: url))
    }

    /// Maps fixture category names to `ShareCategory`. The fixtures compare
    /// category lists as sets.
    static func categories(_ names: [String]) throws -> Set<ShareCategory> {
        Set(try names.map { name in
            guard let category = ShareCategory(rawValue: name) else {
                throw GrantLedgerFixtureError(description: "no ShareCategory named \(name)")
            }
            return category
        })
    }
}

private struct GrantLedgerFixtureError: Error, CustomStringConvertible {
    let description: String
}

/// `{"accounts": {"A": {"status": "active", "generation": 0}}, "grants": {"g1": {...}}}`.
private struct GrantLedgerFixtureState: Decodable {
    struct Account: Decodable {
        let status: String
        let generation: Int
    }

    struct Grant: Decodable {
        let owner: String
        let viewer: String
        let revoked: Bool
        let generation: Int
        let categories: [String]
    }

    let accounts: [String: Account]
    let grants: [String: Grant]

    func domain() throws -> GrantLedger {
        var ledgerAccounts: [AccountID: GrantLedger.Account] = [:]
        for (id, account) in accounts {
            guard let status = GrantLedger.Account.Status(rawValue: account.status) else {
                throw GrantLedgerFixtureError(description: "unknown account status \(account.status)")
            }
            ledgerAccounts[AccountID(id)] = GrantLedger.Account(status: status, generation: account.generation)
        }
        var ledgerGrants: [GrantID: CycleCore.Grant] = [:]
        for (id, grant) in grants {
            ledgerGrants[GrantID(id)] = CycleCore.Grant(
                owner: AccountID(grant.owner),
                viewer: AccountID(grant.viewer),
                revoked: grant.revoked,
                generation: grant.generation,
                categories: try GrantLedgerFixtureFile.categories(grant.categories)
            )
        }
        return GrantLedger(accounts: ledgerAccounts, grants: ledgerGrants)
    }
}

/// `{"type": "add", "grant": "g1", "owner": "A", "viewer": "B"}` and friends.
private struct GrantLedgerFixtureEvent: Decodable, CustomStringConvertible {
    let type: String
    let grant: String?
    let owner: String?
    let viewer: String?
    let account: String?
    let categories: [String]?

    var description: String {
        let fields = [
            grant.map { "grant: \($0)" },
            owner.map { "owner: \($0)" },
            viewer.map { "viewer: \($0)" },
            account.map { "account: \($0)" },
            categories.map { "categories: \($0)" },
        ]
        return "\(type)(\(fields.compactMap { $0 }.joined(separator: ", ")))"
    }

    func domain() throws -> GrantOp {
        switch (type, grant, owner, viewer, account, categories) {
        case ("add", let grant?, let owner?, let viewer?, nil, nil):
            return .add(grant: GrantID(grant), owner: AccountID(owner), viewer: AccountID(viewer))
        case ("setCategories", let grant?, nil, nil, nil, let categories?):
            return .setCategories(grant: GrantID(grant), categories: try GrantLedgerFixtureFile.categories(categories))
        case ("remove", let grant?, nil, nil, nil, nil):
            return .remove(grant: GrantID(grant))
        case ("stopAll", nil, let owner?, nil, nil, nil):
            return .stopAll(owner: AccountID(owner))
        case ("deleteAccount", nil, nil, nil, let account?, nil):
            return .deleteAccount(account: AccountID(account))
        default:
            throw GrantLedgerFixtureError(description: "no GrantOp for \(self)")
        }
    }
}

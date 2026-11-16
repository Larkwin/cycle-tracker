import CycleCore
import Foundation
import XCTest

/// Replays fixtures/transitions/invite.json against `step` (task 4.7).
///
/// The same file is replayed by the Sharing Service tests, so passing here means
/// the client reducer and the service agree on every listed transition.
/// `step` returns only the next state, so these tests compare states and skip
/// `outcome` (fixtures/transitions/README.md, "Replaying in CycleCore").
final class InviteFixtureTests: XCTestCase {
    private var fixture: InviteFixtureFile!

    override func setUpWithError() throws {
        fixture = try InviteFixtureFile.load()
    }

    func testFixtureConstantsMatchTheMachine() {
        XCTAssertEqual(fixture.machine, "invite")
        XCTAssertEqual(fixture.constants.lifetimeSeconds, InviteState.lifetime)
        XCTAssertEqual(fixture.constants.maxFailedBinds, InviteState.maxFailedBinds)
    }

    func testEveryTableRow() throws {
        let table = fixture.table
        // 8 states (pending 0...2, bound 0...2, active, dead) x 5 events x 2 time classes.
        XCTAssertEqual(table.rows.count, 80)

        for (index, row) in table.rows.enumerated() {
            let name = "table row \(index) (\(row.from) + \(row.event) at \(row.time))"
            let now = try XCTUnwrap(table.probeTimes[row.time], "\(name): unknown time class")
            let from = try row.from.domain()
            let event = try row.event.domain()
            let expected = try row.to.domain()

            let actual = step(from, event, now: now, expiresAt: table.expiresAt)

            XCTAssertEqual(actual, expected, name)
        }
    }

    func testEveryClientScenario() throws {
        let scenarios = fixture.scenarios.filter { $0.appliesTo.contains("client") }
        XCTAssertFalse(scenarios.isEmpty, "invite.json has no client scenarios")

        for scenario in scenarios {
            XCTAssertEqual(
                scenario.context.expiresAt,
                InviteState.expiresAt(createdAt: scenario.context.createdAt),
                "\(scenario.id): expiresAt is not createdAt + 7 days"
            )

            var state = try scenario.initial.domain()
            for (index, fixtureStep) in scenario.steps.enumerated() {
                let event = try fixtureStep.event.domain()
                let expected = try fixtureStep.expect.state.domain()

                state = step(state, event, now: fixtureStep.now, expiresAt: scenario.context.expiresAt)

                XCTAssertEqual(state, expected, "\(scenario.id), step \(index) (\(fixtureStep.event) at \(fixtureStep.now))")
                // Later steps assume the fixture's state, so stop at the first mismatch.
                if state != expected { break }
            }
        }
    }
}

// MARK: - Fixture types (test target only)

/// Decodable mirror of invite.json. Named for invites so it does not collide
/// with the other fixture readers in this test target.
private struct InviteFixtureFile: Decodable {
    struct Constants: Decodable {
        let lifetimeSeconds: TimeInterval
        let maxFailedBinds: Int
    }

    struct Table: Decodable {
        let expiresAt: Date
        let probeTimes: [String: Date]
        let rows: [Row]
    }

    struct Row: Decodable {
        let from: InviteFixtureState
        let event: InviteFixtureEvent
        let time: String
        let to: InviteFixtureState
    }

    struct Scenario: Decodable {
        struct Context: Decodable {
            let createdAt: Date
            let expiresAt: Date
        }

        struct Step: Decodable {
            struct Expect: Decodable {
                let state: InviteFixtureState
            }

            let now: Date
            let event: InviteFixtureEvent
            let expect: Expect
        }

        let id: String
        let appliesTo: [String]
        let context: Context
        let initial: InviteFixtureState
        let steps: [Step]
    }

    let machine: String
    let constants: Constants
    let table: Table
    let scenarios: [Scenario]

    /// fixtures/transitions/invite.json at the repo root, found from this file:
    /// Packages/CycleCore/Tests/CycleCoreTests/InviteFixtureTests.swift.
    static func load() throws -> InviteFixtureFile {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // CycleCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // CycleCore
            .deletingLastPathComponent() // Packages
            .deletingLastPathComponent() // repo root
        let url = repoRoot.appendingPathComponent("fixtures/transitions/invite.json")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(InviteFixtureFile.self, from: Data(contentsOf: url))
    }
}

private struct InviteFixtureError: Error, CustomStringConvertible {
    let description: String
}

/// `{"kind": "pending", "failedBinds": 0}` and friends. `absent` appears only in
/// service scenarios and has no client equivalent, so mapping it throws.
private struct InviteFixtureState: Decodable, CustomStringConvertible {
    let kind: String
    let failedBinds: Int?

    var description: String {
        failedBinds.map { "\(kind)(\($0))" } ?? kind
    }

    func domain() throws -> InviteState {
        switch (kind, failedBinds) {
        case ("pending", let failedBinds?): return .pending(failedBinds: failedBinds)
        case ("bound", let failedBinds?): return .bound(failedBinds: failedBinds)
        case ("active", nil): return .active
        case ("dead", nil): return .dead
        default: throw InviteFixtureError(description: "no InviteState for \(self)")
        }
    }
}

/// `{"type": "redeem"}`, `{"type": "ownerApprove", "macValid": true}` and so on.
private struct InviteFixtureEvent: Decodable, CustomStringConvertible {
    let type: String
    let macValid: Bool?

    var description: String {
        macValid.map { "\(type)(macValid: \($0))" } ?? type
    }

    func domain() throws -> InviteEvent {
        switch (type, macValid) {
        case ("redeem", nil): return .redeem
        case ("ownerReject", nil): return .ownerReject
        case ("ownerApprove", let macValid?): return .ownerApprove(macValid: macValid)
        case ("ownerRevokeInvite", nil): return .ownerRevokeInvite
        default: throw InviteFixtureError(description: "no InviteEvent for \(self)")
        }
    }
}

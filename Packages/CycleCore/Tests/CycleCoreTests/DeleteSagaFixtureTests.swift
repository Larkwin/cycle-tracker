import CycleCore
import Foundation
import XCTest

/// Replays fixtures/transitions/delete-saga.json against `DeleteSaga` (task 4.16).
///
/// The same file is replayed by the Sharing Service tests, so passing here means
/// the client reducer and the service agree on every listed transition. The
/// `server` blocks in scenarios are for the service only and are not decoded.
final class DeleteSagaFixtureTests: XCTestCase {
    private var fixture: DeleteSagaFixtureFile!

    override func setUpWithError() throws {
        fixture = try DeleteSagaFixtureFile.load()
    }

    func testFixtureDescribesTheDeleteSaga() {
        XCTAssertEqual(fixture.machine, "deleteSaga")
    }

    func testEveryStateOutput() throws {
        // Every state the reducer can be in is listed exactly once.
        let listed = try fixture.stateOutputs.map { try $0.state.domain() }
        XCTAssertEqual(listed.count, 7)
        XCTAssertEqual(Set(listed), Set(allDeleteSagaStates()))

        for entry in fixture.stateOutputs {
            let saga = try entry.state.domain()
            XCTAssertEqual(DeleteSagaFixtureOutputs(of: saga), entry.outputs, "stateOutputs for \(entry.state)")
        }
    }

    func testEveryTableRow() throws {
        let rows = fixture.table.rows
        // 7 states x 6 events, each pair once.
        XCTAssertEqual(rows.count, 42)
        let pairs = try Set(rows.map { DeleteSagaFixturePair(from: try $0.from.domain(), event: try $0.event.domain()) })
        XCTAssertEqual(pairs.count, allDeleteSagaStates().count * DeleteEvent.allCases.count)

        let outputs = try fixture.outputsByState()
        for (index, row) in rows.enumerated() {
            let name = "table row \(index) (\(row.from) + \(row.event))"
            let expected = try row.to.domain()

            let actual = try replayDeleteSagaEvent(try row.event.domain(), on: try row.from.domain())

            XCTAssertEqual(actual, expected, name)
            let expectedOutputs = try XCTUnwrap(outputs[expected], "\(name): \(row.to) has no stateOutputs entry")
            XCTAssertEqual(DeleteSagaFixtureOutputs(of: actual), expectedOutputs, "\(name): outputs")
        }
    }

    func testEveryClientScenario() throws {
        let scenarios = fixture.scenarios.filter { $0.appliesTo.contains("client") }
        XCTAssertEqual(scenarios.count, 7, "delete-saga.json client scenarios")

        for scenario in scenarios {
            var saga = try scenario.initial.saga.domain()
            for (index, fixtureStep) in scenario.steps.enumerated() {
                let name = "\(scenario.id), step \(index) (\(fixtureStep.event))"
                let expected = try fixtureStep.expect.state.domain()

                saga = try replayDeleteSagaEvent(try fixtureStep.event.domain(), on: saga)

                XCTAssertEqual(saga, expected, name)
                if let expectedOutputs = fixtureStep.expect.outputs {
                    XCTAssertEqual(DeleteSagaFixtureOutputs(of: saga), expectedOutputs, "\(name): outputs")
                }
                // Later steps assume the fixture's state, so stop at the first mismatch.
                if saga != expected { break }
            }
        }
    }
}

// MARK: - Replay helpers

/// Every state the reducer can be in: each phase with and without an account,
/// except `awaitingServer` without one.
private func allDeleteSagaStates() -> [DeleteSaga] {
    DeletePhase.allCases.flatMap { phase in
        [true, false].compactMap { DeleteSaga(phase: phase, hasAccount: $0) }
    }
}

/// Applies `event` to a copy of `saga`. For `relaunch` the saga first goes
/// through its persisted form, which checks the state survives a restart
/// (fixtures/transitions/README.md, "Replaying in CycleCore", step 5).
private func replayDeleteSagaEvent(_ event: DeleteEvent, on saga: DeleteSaga) throws -> DeleteSaga {
    var next = saga
    if event == .relaunch {
        let data = try JSONEncoder().encode(saga)
        next = try JSONDecoder().decode(DeleteSaga.self, from: data)
        XCTAssertEqual(next, saga, "persisted form did not survive the relaunch")
    }
    next.apply(event)
    return next
}

private struct DeleteSagaFixturePair: Hashable {
    let from: DeleteSaga
    let event: DeleteEvent
}

// MARK: - Fixture types (test target only)

/// Decodable mirror of delete-saga.json. Named for the delete saga so it does
/// not collide with the other fixture readers in this test target.
private struct DeleteSagaFixtureFile: Decodable {
    struct StateOutput: Decodable {
        let state: DeleteSagaFixtureState
        let outputs: DeleteSagaFixtureOutputs
    }

    struct Table: Decodable {
        let rows: [Row]
    }

    struct Row: Decodable {
        let from: DeleteSagaFixtureState
        let event: DeleteSagaFixtureEvent
        let to: DeleteSagaFixtureState
    }

    struct Scenario: Decodable {
        /// `initial.server` is for the service only and is not decoded.
        struct Initial: Decodable {
            let saga: DeleteSagaFixtureState
        }

        /// `server` on a step is for the service only and is not decoded.
        struct Step: Decodable {
            struct Expect: Decodable {
                let state: DeleteSagaFixtureState
                let outputs: DeleteSagaFixtureOutputs?
            }

            let event: DeleteSagaFixtureEvent
            let expect: Expect
        }

        let id: String
        let appliesTo: [String]
        let initial: Initial
        let steps: [Step]
    }

    let machine: String
    let stateOutputs: [StateOutput]
    let table: Table
    let scenarios: [Scenario]

    /// `stateOutputs` keyed by the domain state.
    func outputsByState() throws -> [DeleteSaga: DeleteSagaFixtureOutputs] {
        var outputs: [DeleteSaga: DeleteSagaFixtureOutputs] = [:]
        for entry in stateOutputs {
            outputs[try entry.state.domain()] = entry.outputs
        }
        return outputs
    }

    /// fixtures/transitions/delete-saga.json at the repo root, found from this file:
    /// Packages/CycleCore/Tests/CycleCoreTests/DeleteSagaFixtureTests.swift.
    static func load() throws -> DeleteSagaFixtureFile {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // CycleCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // CycleCore
            .deletingLastPathComponent() // Packages
            .deletingLastPathComponent() // repo root
        let url = repoRoot.appendingPathComponent("fixtures/transitions/delete-saga.json")
        return try JSONDecoder().decode(DeleteSagaFixtureFile.self, from: Data(contentsOf: url))
    }
}

private struct DeleteSagaFixtureError: Error, CustomStringConvertible {
    let description: String
}

/// `{"phase": "localErased", "hasAccount": true}` and friends.
private struct DeleteSagaFixtureState: Decodable, CustomStringConvertible {
    let phase: String
    let hasAccount: Bool

    var description: String {
        "\(phase)(hasAccount: \(hasAccount))"
    }

    func domain() throws -> DeleteSaga {
        let domainPhase: DeletePhase
        switch phase {
        case "intact": domainPhase = .intact
        case "localErased": domainPhase = .localErased
        case "awaitingServer": domainPhase = .awaitingServer
        case "erased": domainPhase = .erased
        default: throw DeleteSagaFixtureError(description: "no DeletePhase for \(self)")
        }
        guard let saga = DeleteSaga(phase: domainPhase, hasAccount: hasAccount) else {
            throw DeleteSagaFixtureError(description: "no DeleteSaga for \(self)")
        }
        return saga
    }
}

/// `{"type": "confirm"}` and so on.
private struct DeleteSagaFixtureEvent: Decodable, CustomStringConvertible {
    let type: String

    var description: String { type }

    func domain() throws -> DeleteEvent {
        switch type {
        case "confirm": return .confirm
        case "localCleanupFailed": return .localCleanupFailed
        case "localCleanupDone": return .localCleanupDone
        case "serverFailed": return .serverFailed
        case "serverConfirmed": return .serverConfirmed
        case "relaunch": return .relaunch
        default: throw DeleteSagaFixtureError(description: "no DeleteEvent for \(self)")
        }
    }
}

/// `{"dataVisible": false, "dbKeyExists": false, "identityKeyExists": true, "intentExists": true}`.
private struct DeleteSagaFixtureOutputs: Decodable, Equatable, CustomStringConvertible {
    let dataVisible: Bool
    let dbKeyExists: Bool
    let identityKeyExists: Bool
    let intentExists: Bool

    var description: String {
        "dataVisible: \(dataVisible), dbKeyExists: \(dbKeyExists), "
            + "identityKeyExists: \(identityKeyExists), intentExists: \(intentExists)"
    }
}

extension DeleteSagaFixtureOutputs {
    /// The saga's outputs, in the fixture's shape.
    init(of saga: DeleteSaga) {
        self.init(
            dataVisible: saga.dataVisible,
            dbKeyExists: saga.dbKeyExists,
            identityKeyExists: saga.identityKeyExists,
            intentExists: saga.intentExists
        )
    }
}

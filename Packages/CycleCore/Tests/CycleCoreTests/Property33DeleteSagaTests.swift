// Feature: we-want-to-build-an, Property 33: Delete hides data at once and always finishes
// Validates: Requirements 9.7, 9.10
//
// design.md, "Correctness Properties" and "Delete everything"; task 4.17.
// delete-saga.json's table and scenarios are the scripted cases
// (DeleteSagaFixtureTests). This test drives `DeleteSaga` as the executor
// would, through a random, finite schedule of successes, local failures,
// server failures, crashes and stray events, then lets every later attempt
// succeed.

import CycleCore
import Foundation
import SwiftCheck
import XCTest

/// On a failure, the XCTest message shows the first failing schedule. The
/// shrunk schedule is printed in the test log after "*** Failed!".
final class Property33DeleteSagaTests: XCTestCase {
    /// design.md, "Property-based tests" asks for at least 100 iterations.
    /// This runs 500, like the other sharing properties.
    private let arguments = CheckerArguments(maxAllowableSuccessfulTests: 500)

    func testDeleteHidesDataAtOnceAndAlwaysFinishes() {
        property("no data shows after confirming, the saga always reaches erased, and with an account only through the server", arguments: arguments)
            <- forAllShrink(DeleteScenario.arbitrary, shrinker: DeleteScenario.shrink) { scenario in
                let run = DeleteRun(scenario)
                // Floors about half the lowest rate six runs of 500 reached
                // (shown after each line).
                return run.result
                    .cover(scenario.hasAccount, percentage: 19, label: "with an account") // 38–47%
                    .cover(!scenario.hasAccount, percentage: 23, label: "without an account") // 46–54%
                    .cover(run.crashedAwaitingServer, percentage: 6, label: "it crashed while waiting for the server") // 12–15%
                    .cover(run.crashedBeforeCleanup, percentage: 18, label: "it crashed before local cleanup finished") // 37–41%
                    .cover(run.serverFailures >= 3, percentage: 2, label: "the server failed three times or more") // 4–7%
                    .cover(run.ignoredAnEarlyConfirmation, percentage: 12, label: "a server confirmation arrived before it could count") // 24–30%
            }
    }
}

// MARK: - Generator

/// What happens on one turn of the executor.
private enum Turn: Hashable, CustomStringConvertible {
    /// The local cleanup or the server call succeeds, whichever is being tried.
    case attemptSucceeds
    /// The local cleanup or the server call fails, whichever is being tried.
    case attemptFails
    /// The app is killed. The saga is restored from its stored form and gets `relaunch`.
    case crash
    /// An event arrives out of turn, such as a late answer to an earlier call.
    case stray(DeleteEvent)

    var description: String {
        switch self {
        case .attemptSucceeds: "the attempt succeeds"
        case .attemptFails: "the attempt fails"
        case .crash: "crash"
        case .stray(let event): "stray \(event)"
        }
    }
}

private struct DeleteScenario: CustomStringConvertible {
    var hasAccount: Bool
    /// Events before the user confirms. None of them may start the delete.
    var beforeConfirming: [DeleteEvent]
    /// What each turn after confirming brings, in order. Once these run out,
    /// every attempt succeeds.
    var turns: [Turn]

    var description: String {
        "account: \(hasAccount), before confirming: \(beforeConfirming), turns: \(turns)"
    }

    static var arbitrary: Gen<DeleteScenario> {
        let noise = Gen<DeleteEvent>.fromElements(of: DeleteEvent.allCases.filter { $0 != .confirm })
        // Failures outnumber successes, so each phase usually sees a few,
        // and successes come early enough that the server step does too.
        let turn = Gen<Turn>.frequency([
            (2, Gen<Turn>.pure(.attemptSucceeds)),
            (4, Gen<Turn>.pure(.attemptFails)),
            (2, Gen<Turn>.pure(.crash)),
            (1, Gen<DeleteEvent>.fromElements(of: DeleteEvent.allCases).map { Turn.stray($0) }),
        ])
        return Gen<(Bool, Int, Int)>.zip(Bool.arbitrary, Gen<Int>.choose((0, 3)), Gen<Int>.choose((0, 20)))
            .flatMap { hasAccount, noiseCount, turnCount -> Gen<DeleteScenario> in
                Gen<([DeleteEvent], [Turn])>.zip(noise.proliferate(withSize: noiseCount), turn.proliferate(withSize: turnCount))
                    .map { DeleteScenario(hasAccount: hasAccount, beforeConfirming: $0.0, turns: $0.1) }
            }
    }

    /// Fewer turns, then no events before confirming, then no account.
    static func shrink(_ scenario: DeleteScenario) -> [DeleteScenario] {
        var smaller: [DeleteScenario] = scenario.turns.indices.map { index in
            var fewer = scenario
            fewer.turns.remove(at: index)
            return fewer
        }
        if !scenario.beforeConfirming.isEmpty {
            var quiet = scenario
            quiet.beforeConfirming = []
            smaller.append(quiet)
        }
        if scenario.hasAccount {
            var local = scenario
            local.hasAccount = false
            smaller.append(local)
        }
        return smaller
    }
}

// MARK: - One run of a scenario

/// Drives the saga as the executor does, checking every rule after every
/// event, and stops at the first failure.
private struct DeleteRun {
    private(set) var failure: String?
    private(set) var crashedAwaitingServer = false
    private(set) var crashedBeforeCleanup = false
    private(set) var serverFailures = 0
    private(set) var ignoredAnEarlyConfirmation = false

    var result: TestResult {
        failure.map { TestResult.failed($0) } ?? TestResult.succeeded
    }

    private static let order: [DeletePhase] = [.intact, .localErased, .awaitingServer, .erased]

    init(_ scenario: DeleteScenario) {
        var saga = DeleteSaga(hasAccount: scenario.hasAccount)
        var trace: [String] = []
        var serverConfirmedIt = false

        func check(_ before: DeletePhase, _ event: String) -> Bool {
            trace.append("\(event) → \(saga.phase)")
            var problems: [String] = []
            let phase = saga.phase
            if Self.rank(phase) < Self.rank(before) { problems.append("went back from \(before) to \(phase)") }
            if phase == .intact {
                if !saga.dataVisible || !saga.dbKeyExists { problems.append("intact, but the data is hidden or the key is gone") }
            } else if saga.dataVisible || saga.dbKeyExists {
                problems.append("\(phase), but data is still visible or the database key exists (Req 9.7)")
            }
            if saga.intentExists != (phase == .localErased || phase == .awaitingServer) {
                problems.append("the delete intent \(saga.intentExists ? "exists" : "is missing") in \(phase)")
            }
            if scenario.hasAccount {
                if saga.identityKeyExists != (phase != .erased) {
                    problems.append("the identity key \(saga.identityKeyExists ? "exists" : "is gone") in \(phase)")
                }
                if phase == .erased && !serverConfirmedIt {
                    problems.append("erased with an account but no server confirmation (Req 9.10)")
                }
            } else {
                if saga.identityKeyExists { problems.append("an identity key exists without an account") }
                if phase == .awaitingServer { problems.append("waiting for a server without an account") }
            }
            if let problem = problems.first {
                failure = "\(problem)\n\(scenario)\ntrace: \(trace.joined(separator: ", "))"
                return false
            }
            return true
        }

        func apply(_ event: DeleteEvent, _ label: String? = nil) -> Bool {
            let before = saga.phase
            if event == .serverConfirmed {
                if before == .awaitingServer { serverConfirmedIt = true }
                if before == .intact || before == .localErased { ignoredAnEarlyConfirmation = true }
            }
            saga.apply(event)
            return check(before, label ?? "\(event)")
        }

        // Before the user confirms, nothing may start the delete.
        for event in scenario.beforeConfirming {
            guard apply(event) else { return }
            if saga.phase != .intact {
                failure = "\(event) started the delete before the user confirmed\n\(scenario)"
                return
            }
        }
        guard apply(.confirm) else { return }

        // The turns are finite, so the saga must reach erased within one
        // attempt per turn plus the two clean steps after them.
        var turns = scenario.turns[...]
        var steps = 0
        while saga.phase != .erased {
            steps += 1
            if steps > scenario.turns.count + 2 {
                failure = "not erased after every turn and two clean attempts; stuck in \(saga.phase)\n\(scenario)"
                    + "\ntrace: \(trace.joined(separator: ", "))"
                return
            }
            let working = saga.phase
            switch turns.popFirst() {
            case .attemptFails?:
                let event: DeleteEvent = working == .awaitingServer ? .serverFailed : .localCleanupFailed
                if event == .serverFailed { serverFailures += 1 }
                guard apply(event) else { return }
            case .crash?:
                crashedAwaitingServer = crashedAwaitingServer || working == .awaitingServer
                crashedBeforeCleanup = crashedBeforeCleanup || working == .localErased
                // The stored form must bring back the same saga (Req 9.10:
                // retry on every launch from the persisted intent).
                guard let data = try? JSONEncoder().encode(saga),
                      let restored = try? JSONDecoder().decode(DeleteSaga.self, from: data), restored == saga
                else {
                    failure = "the saga in \(saga.phase) did not survive being stored and loaded\n\(scenario)"
                    return
                }
                saga = restored
                guard apply(.relaunch, "crash and relaunch") else { return }
            case .stray(let event)?:
                guard apply(event, "stray \(event)") else { return }
            case .attemptSucceeds?, nil:
                // Once the turns run out, every attempt succeeds.
                let event: DeleteEvent = working == .awaitingServer ? .serverConfirmed : .localCleanupDone
                guard apply(event) else { return }
            }
        }

        // Erased is absorbing.
        for event in DeleteEvent.allCases {
            guard apply(event, "\(event) after erased") else { return }
            if saga.phase != .erased {
                failure = "\(event) moved the saga out of erased\n\(scenario)"
                return
            }
        }
    }

    private static func rank(_ phase: DeletePhase) -> Int {
        order.firstIndex(of: phase) ?? -1
    }
}

// Feature: we-want-to-build-an, Property 24: Invites are single-use, expiring and bounded
// Validates: Requirements 8.4, 8.18
//
// design.md, "Correctness Properties" and "Invite flow"; task 4.8. The scripted
// cases are invite.json's table and scenarios (InviteFixtureTests). This test
// replays random sequences of redeem, reject, approve and decline at random
// times, compares each state with a simple model of the rules, and checks
// each clause of the property over the whole sequence.

import CycleCore
import Foundation
import SwiftCheck
import XCTest

/// On a failure, the XCTest message shows the first failing sequence. The
/// shrunk sequence is printed in the test log after "*** Failed!".
final class Property24InviteTests: XCTestCase {
    /// design.md, "Property-based tests" asks for at least 100 iterations.
    /// This runs 500, as Property 26 does, so the coverage floors below can
    /// sit well under the measured rates and still mean something.
    private let arguments = CheckerArguments(maxAllowableSuccessfulTests: 500)

    func testInvitesAreSingleUseExpiringAndBounded() {
        property("an invite becomes active at most once, only by an approval within seven days, and never after three rejected binds or a decline", arguments: arguments)
            <- forAllShrink(InviteScenario.arbitrary, shrinker: InviteScenario.shrink) { scenario in
                let run = InviteRun(scenario)
                // The cover lines fail the test if the generator stops reaching
                // the cases the property is about. Each floor is about half the
                // lowest rate six runs of 500 reached (shown after each line),
                // so a normal run doesn't fail on chance.
                return run.result
                    .cover(run.becameActive, percentage: 9, label: "the invite became active") // 19–25%
                    .cover(run.endedBy == .threeRejectedBinds, percentage: 3, label: "three rejected binds ended it") // 6–9%
                    .cover(run.endedBy == .sevenDays, percentage: 9, label: "seven days ended it") // 19–25%
                    .cover(run.endedBy == .decline, percentage: 9, label: "a decline ended it") // 19–26%
                    .cover(run.eventAtTheDeadline, percentage: 8, label: "an event came exactly at the deadline") // 16–20%
                    .cover(run.eventAfterTheEnd, percentage: 35, label: "an event came after it was active or dead") // 70–77%
                    .cover(run.clockWentBack, percentage: 32, label: "the clock went back") // 65–72%
            }
    }
}

// MARK: - Generator

/// A sequence of invite events, each at a moment, on an invite made at
/// `createdAt`.
private struct InviteScenario: CustomStringConvertible {
    struct Step {
        let event: InviteEvent
        let now: Date
    }

    var steps: [Step]

    /// invite.json's `createdAt`, 13 November 2026 12:00 UTC.
    static let createdAt = Date(timeIntervalSince1970: 1_794_571_200)
    /// Seven days, written out here rather than read from `InviteState.lifetime`,
    /// so the test checks that constant too (Req 8.4).
    static let sevenDays: TimeInterval = 7 * 24 * 60 * 60
    /// The first moment the invite can no longer be used.
    static var deadline: Date { createdAt.addingTimeInterval(sevenDays) }

    var description: String {
        steps.enumerated().map { index, step in
            "  \(index + 1). \(Self.describe(step.event)) at \(Self.describe(step.now))"
        }.joined(separator: "\n")
    }

    static func describe(_ event: InviteEvent) -> String {
        switch event {
        case .redeem: "redeem"
        case .ownerReject: "reject"
        case .ownerApprove(let macValid): macValid ? "approve" : "approve with a bad MAC"
        case .ownerRevokeInvite: "decline"
        }
    }

    /// The moment as days and time since `createdAt`, marked at the deadline.
    static func describe(_ now: Date) -> String {
        let seconds = Int(now.timeIntervalSince(createdAt))
        let magnitude = abs(seconds)
        let text = (seconds < 0 ? "-" : "+") + String(format: "%dd %02d:%02d:%02d", magnitude / 86_400,
                                                     magnitude % 86_400 / 3600, magnitude % 3600 / 60, magnitude % 60)
        return now == deadline ? text + " (the deadline)" : text
    }

    /// How the clock moves before each event.
    private enum ClockMove {
        case forward(TimeInterval)
        /// To this many seconds after `createdAt`, wherever the clock was.
        case jump(TimeInterval)
        /// The phone's clock set back.
        case back(TimeInterval)
    }

    /// Mostly forward by up to two hours, so most invites live long enough to
    /// be approved or rejected three times. Now and then the clock moves on by
    /// up to two days, lands one second before, on or after the deadline, or
    /// goes back up to two days.
    private static var clockMove: Gen<ClockMove> {
        Gen<ClockMove>.frequency([
            (14, Gen<Int>.choose((0, 2 * 3600)).map { ClockMove.forward(TimeInterval($0)) }),
            (3, Gen<Int>.choose((3600, 2 * 86_400)).map { ClockMove.forward(TimeInterval($0)) }),
            (1, Gen<TimeInterval>.fromElements(of: [sevenDays - 1, sevenDays, sevenDays + 1]).map { ClockMove.jump($0) }),
            (2, Gen<Int>.choose((1, 2 * 86_400)).map { ClockMove.back(TimeInterval($0)) }),
        ])
    }

    /// Weighted towards redeem and rejections, so binds happen often enough
    /// for three rejections, and away from decline, which ends the invite.
    private static var event: Gen<InviteEvent> {
        Gen<InviteEvent>.frequency([
            (6, Gen<InviteEvent>.pure(.redeem)),
            (3, Gen<InviteEvent>.pure(.ownerReject)),
            (3, Gen<InviteEvent>.pure(.ownerApprove(macValid: false))),
            (2, Gen<InviteEvent>.pure(.ownerApprove(macValid: true))),
            (1, Gen<InviteEvent>.pure(.ownerRevokeInvite)),
        ])
    }

    /// Redeems and rejections, with an occasional approval and no decline, as
    /// when someone keeps entering the wrong code. Without these, three
    /// rejected binds is rare enough that a run of 500 can miss it.
    private static var rejectionEvent: Gen<InviteEvent> {
        Gen<InviteEvent>.frequency([
            (4, Gen<InviteEvent>.pure(.redeem)),
            (2, Gen<InviteEvent>.pure(.ownerReject)),
            (2, Gen<InviteEvent>.pure(.ownerApprove(macValid: false))),
            (1, Gen<InviteEvent>.pure(.ownerApprove(macValid: true))),
        ])
    }

    /// One to thirty events. A quarter of scenarios draw their events from
    /// `rejectionEvent`, the rest from `event`. The clock starts at `createdAt`.
    static var arbitrary: Gen<InviteScenario> {
        Gen<(Int, Bool)>.zip(Gen<Int>.choose((1, 30)), Gen<Int>.choose((1, 4)).map { $0 == 1 }).flatMap { length, rejections -> Gen<InviteScenario> in
            let events = rejections ? rejectionEvent : event
            return Gen<(InviteEvent, ClockMove)>.zip(events, clockMove).proliferate(withSize: length).map { pairs in
                var now = createdAt
                let steps = pairs.map { event, move in
                    switch move {
                    case .forward(let seconds): now = now.addingTimeInterval(seconds)
                    case .jump(let offset): now = createdAt.addingTimeInterval(offset)
                    case .back(let seconds): now = now.addingTimeInterval(-seconds)
                    }
                    return Step(event: event, now: now)
                }
                return InviteScenario(steps: steps)
            }
        }
    }

    /// Each half of the steps, then the steps with one left out. Every step
    /// keeps its moment.
    static func shrink(_ scenario: InviteScenario) -> [InviteScenario] {
        let steps = scenario.steps
        var smaller: [InviteScenario] = []
        if steps.count > 1 {
            let middle = steps.count / 2
            smaller.append(InviteScenario(steps: Array(steps[..<middle])))
            smaller.append(InviteScenario(steps: Array(steps[middle...])))
        }
        for index in steps.indices {
            var fewer = steps
            fewer.remove(at: index)
            smaller.append(InviteScenario(steps: fewer))
        }
        return smaller
    }
}

// MARK: - One run of a scenario

/// Why an invite can no longer become active.
private enum InviteEnd: Equatable, CustomStringConvertible {
    case sevenDays, threeRejectedBinds, decline

    var description: String {
        switch self {
        case .sevenDays: "seven days had passed"
        case .threeRejectedBinds: "three binds were rejected"
        case .decline: "the owner declined"
        }
    }
}

/// Steps a new invite through a scenario with `step`, checking each state
/// against `InviteModel` and each clause of the property. Stops at the first
/// failure. Also records which interesting cases the run reached.
private struct InviteRun {
    private(set) var failure: String?
    private(set) var becameActive = false
    private(set) var endedBy: InviteEnd?
    private(set) var eventAtTheDeadline = false
    private(set) var eventAfterTheEnd = false
    private(set) var clockWentBack = false

    var result: TestResult {
        failure.map { TestResult.failed($0) } ?? TestResult.succeeded
    }

    init(_ scenario: InviteScenario) {
        let expiresAt = InviteState.expiresAt(createdAt: InviteScenario.createdAt)
        var state = InviteState.pending(failedBinds: 0)
        var model = InviteModel(deadline: InviteScenario.deadline)
        var activations = 0
        var rejectedBinds = 0
        var previousNow = InviteScenario.createdAt

        for (index, next) in scenario.steps.enumerated() {
            let before = state
            state = step(before, next.event, now: next.now, expiresAt: expiresAt)
            model.apply(next.event, at: next.now)

            var problems: [String] = []
            if state != model.state {
                problems.append("the state is \(state), but the rules give \(model.state)")
            }

            // Active and dead are absorbing.
            if before == .active || before == .dead {
                eventAfterTheEnd = true
                if state != before { problems.append("\(before) changed to \(state)") }
            }

            // At most one move to active, by an approval with a valid MAC of a
            // bound invite, before the deadline, and not after the invite ended.
            if state == .active && before != .active {
                activations += 1
                becameActive = true
                if activations > 1 { problems.append("the invite became active a second time") }
                if next.event != .ownerApprove(macValid: true) {
                    problems.append("\(InviteScenario.describe(next.event)) made it active")
                }
                if case .bound = before {} else { problems.append("it became active from \(before), with nobody bound") }
                if next.now >= InviteScenario.deadline { problems.append("it became active seven days or more after it was made") }
                if let endedBy { problems.append("it became active after \(endedBy)") }
            }

            // What ends the invite, counted without reading the machine's
            // failedBinds. A bind is rejected by a reject, or an approval with
            // a bad MAC, of a bound invite before the deadline.
            if before != .active && before != .dead && endedBy == nil {
                let isRejection = next.event == .ownerReject || next.event == .ownerApprove(macValid: false)
                if next.now >= InviteScenario.deadline {
                    endedBy = .sevenDays
                } else if next.event == .ownerRevokeInvite {
                    endedBy = .decline
                } else if case .bound = before, isRejection {
                    rejectedBinds += 1
                    if rejectedBinds == 3 { endedBy = .threeRejectedBinds }
                }
            }
            if let endedBy, state != .dead {
                problems.append("the state is \(state) although \(endedBy)")
            }

            switch state {
            case .pending(let failedBinds), .bound(let failedBinds):
                if failedBinds != rejectedBinds {
                    problems.append("failedBinds is \(failedBinds) after \(rejectedBinds) rejected binds")
                }
            case .active, .dead:
                break
            }

            eventAtTheDeadline = eventAtTheDeadline || next.now == InviteScenario.deadline
            clockWentBack = clockWentBack || next.now < previousNow
            previousNow = next.now

            if let problem = problems.first {
                failure = "Step \(index + 1) (\(InviteScenario.describe(next.event)) at "
                    + "\(InviteScenario.describe(next.now))): \(problem)\n\(scenario)"
                return
            }
        }
    }
}

// MARK: - Reference model

/// invite.json's rules as plain facts, with no failed-bind state in the cases.
///
/// Once the invite is used or over, nothing changes. Otherwise an event at or
/// after the deadline ends it, a decline ends it, a redeem means someone holds
/// the link, an approval with a valid MAC uses it if someone holds the link,
/// and a reject or a bad MAC sends that person away and counts a rejected
/// bind, the third of which ends it.
private struct InviteModel {
    let deadline: Date
    private var used = false
    private var over = false
    private var someoneHoldsTheLink = false
    private var rejectedBinds = 0

    init(deadline: Date) {
        self.deadline = deadline
    }

    mutating func apply(_ event: InviteEvent, at now: Date) {
        guard !used, !over else { return }
        guard now < deadline else {
            over = true
            return
        }
        switch event {
        case .redeem:
            someoneHoldsTheLink = true
        case .ownerApprove(macValid: true):
            if someoneHoldsTheLink { used = true }
        case .ownerReject, .ownerApprove(macValid: false):
            guard someoneHoldsTheLink else { return }
            someoneHoldsTheLink = false
            rejectedBinds += 1
            if rejectedBinds == 3 { over = true }
        case .ownerRevokeInvite:
            over = true
        }
    }

    var state: InviteState {
        if used { return .active }
        if over { return .dead }
        return someoneHoldsTheLink ? .bound(failedBinds: rejectedBinds) : .pending(failedBinds: rejectedBinds)
    }
}

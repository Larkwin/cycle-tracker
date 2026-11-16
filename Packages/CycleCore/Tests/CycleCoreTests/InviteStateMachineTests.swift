import CycleCore
import Foundation
import XCTest

/// Behaviour of `step` that invite.json does not cover. The fixture replay is in
/// InviteFixtureTests.
final class InviteStateMachineTests: XCTestCase {
    private let expiresAt = Date(timeIntervalSince1970: 1_800_000_000)
    private var beforeExpiry: Date { expiresAt.addingTimeInterval(-60) }

    private let allEvents: [InviteEvent] = [
        .redeem, .ownerReject, .ownerApprove(macValid: true), .ownerApprove(macValid: false), .ownerRevokeInvite,
    ]

    /// A state the machine never produces must not be able to reach `active`
    /// or accept more binds.
    func testOutOfRangeFailedBindsIsTreatedAsDead() {
        let corrupt: [InviteState] = [
            .pending(failedBinds: -1), .pending(failedBinds: 3), .pending(failedBinds: 99),
            .bound(failedBinds: -1), .bound(failedBinds: 3), .bound(failedBinds: 99),
        ]
        for state in corrupt {
            for event in allEvents {
                XCTAssertEqual(step(state, event, now: beforeExpiry, expiresAt: expiresAt), .dead, "\(state) + \(event)")
            }
        }
    }

    func testExpiresAtIsSevenDaysAfterCreation() {
        let createdAt = Date(timeIntervalSince1970: 1_799_000_000)
        XCTAssertEqual(InviteState.expiresAt(createdAt: createdAt).timeIntervalSince(createdAt), 604_800)
    }
}

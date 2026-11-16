import Foundation

// Invite state machine (design.md, "Invite flow"; Req 8.4, 8.17, 8.18).
//
// The rules below are also written down in fixtures/transitions/invite.json,
// which the client tests and the Sharing Service tests both replay.

/// Where an invite is in its life.
///
/// `failedBinds` counts the binds the owner has rejected so far. In a state
/// this machine produces it is always in `0..<InviteState.maxFailedBinds`,
/// because the rejection that would reach the limit makes the invite `dead`.
public enum InviteState: Equatable, Hashable, Sendable {
    /// Created and waiting for the invited person to redeem the link.
    case pending(failedBinds: Int)
    /// Someone redeemed the link. The owner has not approved or rejected yet.
    case bound(failedBinds: Int)
    /// The owner approved. The invite is used up. Absorbing.
    case active
    /// Expired, declined, withdrawn or rejected too often. Absorbing.
    case dead

    /// How long an invite can be used: seven days (Req 8.4).
    public static let lifetime: TimeInterval = 7 * 24 * 60 * 60

    /// The number of rejected binds that kills an invite.
    public static let maxFailedBinds = 3

    /// The expiry instant for an invite created at `createdAt`. The invite is
    /// usable while `now < expiresAt`, so it is already expired at this instant.
    public static func expiresAt(createdAt: Date) -> Date {
        createdAt.addingTimeInterval(lifetime)
    }
}

/// Something that happens to an invite.
public enum InviteEvent: Equatable, Hashable, Sendable {
    /// The invited person opens the link and enters the code.
    case redeem
    /// The owner rejects the current bind.
    case ownerReject
    /// The owner approves the current bind. `macValid` is the result of the
    /// owner's device checking the bind MAC. An invalid MAC counts as a reject.
    case ownerApprove(macValid: Bool)
    /// The owner withdraws the invite. "Decline" on the approval card is this event.
    case ownerRevokeInvite
}

/// Applies `event` to `state` and returns the next state.
///
/// - `active` and `dead` never change.
/// - On `pending` or `bound`, any event at or after `expiresAt` gives `dead`.
/// - `pending` + `redeem` gives `bound`. A second `redeem` on `bound` changes nothing.
/// - `bound` + valid approval gives `active`. A reject, or an approval with an
///   invalid MAC, returns the invite to `pending` with one more failed bind, or
///   kills it when that reaches `maxFailedBinds`.
/// - `ownerRevokeInvite` on `pending` or `bound` gives `dead`.
/// - Owner approve or reject on `pending` changes nothing.
///
/// A `pending` or `bound` state whose `failedBinds` is outside
/// `0..<maxFailedBinds` cannot come from this machine. It is treated as `dead`
/// so that a corrupt state can never become `active`.
public func step(_ state: InviteState, _ event: InviteEvent, now: Date, expiresAt: Date) -> InviteState {
    switch state {
    case .active, .dead:
        return state

    case .pending(let failedBinds):
        guard isLive(failedBinds: failedBinds, now: now, expiresAt: expiresAt) else { return .dead }
        switch event {
        case .redeem:
            return .bound(failedBinds: failedBinds)
        case .ownerReject, .ownerApprove:
            return state
        case .ownerRevokeInvite:
            return .dead
        }

    case .bound(let failedBinds):
        guard isLive(failedBinds: failedBinds, now: now, expiresAt: expiresAt) else { return .dead }
        switch event {
        case .redeem:
            return state
        case .ownerApprove(macValid: true):
            return .active
        case .ownerReject, .ownerApprove(macValid: false):
            let next = failedBinds + 1
            return next >= InviteState.maxFailedBinds ? .dead : .pending(failedBinds: next)
        case .ownerRevokeInvite:
            return .dead
        }
    }
}

private func isLive(failedBinds: Int, now: Date, expiresAt: Date) -> Bool {
    (0..<InviteState.maxFailedBinds).contains(failedBinds) && now < expiresAt
}

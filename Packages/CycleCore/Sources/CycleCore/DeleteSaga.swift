// Delete-everything saga (design.md, "Delete everything"; Req 9.7, 9.10).
//
// A phone and a server cannot commit together, so the phone is erased first
// and the server step (`DELETE /account`) is retried until it succeeds. This
// file is the pure reducer. The Keychain and file work, and the network call,
// belong to the app's executor, which makes the device match the outputs below.
//
// The rules below are also written down in fixtures/transitions/delete-saga.json,
// which the client tests and the Sharing Service tests both replay.

/// Where a delete-everything request is.
public enum DeletePhase: String, CaseIterable, Codable, Hashable, Sendable {
    /// Nothing has been deleted. The data is unchanged and visible.
    case intact
    /// The user confirmed. The delete intent is written and the database key is
    /// destroyed, so the log data is unreadable. Local file cleanup is not done yet.
    case localErased
    /// Local cleanup is done. `DELETE /account` has not succeeded yet, so
    /// sharing has not ended (Req 9.10). Occurs only with an account.
    case awaitingServer
    /// Everything is gone, on the phone and, with an account, on the service. Absorbing.
    case erased
}

/// Something that happens to a delete-everything request.
public enum DeleteEvent: CaseIterable, Hashable, Sendable {
    /// The user confirmed "delete everything" on the screen that says it cannot be undone.
    case confirm
    /// Deleting the database files, grant keys or caches failed or was interrupted.
    case localCleanupFailed
    /// The database files, grant keys and caches are deleted.
    case localCleanupDone
    /// `DELETE /account` did not succeed: the phone is offline, the call failed
    /// or the response was lost.
    case serverFailed
    /// `DELETE /account` answered ok: the account is erased, its grants ended
    /// and its blobs purged.
    case serverConfirmed
    /// The app was killed and started again, and the saga was restored from
    /// its persisted form.
    case relaunch
}

/// The delete-everything saga as a pure value.
///
/// - `intact` + `confirm` gives `localErased`.
/// - `localErased` + `localCleanupDone` gives `awaitingServer` with an account,
///   and `erased` without one.
/// - `awaitingServer` + `serverConfirmed` gives `erased`. With an account this
///   is the only way to reach `erased`.
/// - Every other event leaves the saga unchanged. That covers retries
///   (`localCleanupFailed`, `serverFailed`, `relaunch`), events that arrive in
///   the wrong phase, and everything in `erased`.
///
/// The outputs (`dataVisible`, `dbKeyExists`, `identityKeyExists`,
/// `intentExists`) are functions of the phase and `hasAccount`. The identity
/// signing key stays until `erased` because it authenticates `DELETE /account`.
///
/// `Codable` gives the persisted form, `{"phase": ..., "hasAccount": ...}`.
/// Decoding refuses `awaitingServer` without an account.
public struct DeleteSaga: Hashable, Sendable {
    /// Where the saga is.
    public private(set) var phase: DeletePhase
    /// Whether the user has a Sharing Service account, and so an identity key
    /// and a server step. Fixed when the saga starts.
    public let hasAccount: Bool

    /// A saga that has not started: `intact`.
    public init(hasAccount: Bool) {
        self.phase = .intact
        self.hasAccount = hasAccount
    }

    /// A saga restored at `phase`. Returns nil for `awaitingServer` without an
    /// account, which the reducer never produces.
    public init?(phase: DeletePhase, hasAccount: Bool) {
        guard hasAccount || phase != .awaitingServer else { return nil }
        self.phase = phase
        self.hasAccount = hasAccount
    }

    /// Applies `event`. See the type's documentation for the rules.
    public mutating func apply(_ event: DeleteEvent) {
        switch (phase, event) {
        case (.intact, .confirm):
            phase = .localErased
        case (.localErased, .localCleanupDone):
            phase = hasAccount ? .awaitingServer : .erased
        case (.awaitingServer, .serverConfirmed):
            phase = .erased
        default:
            break
        }
    }

    // MARK: - Outputs

    /// Whether the app may show any log data. False from confirmation onwards (Req 9.7).
    public var dataVisible: Bool { phase == .intact }

    /// Whether the database key is in the Keychain. Destroyed on confirmation,
    /// which makes the log data unreadable at once.
    public var dbKeyExists: Bool { phase == .intact }

    /// Whether the identity signing key is in the Keychain. Kept until `erased`
    /// because it authenticates `DELETE /account`. Never present without an account.
    public var identityKeyExists: Bool { hasAccount && phase != .erased }

    /// Whether the `delete_intent` record exists. Written on confirmation, so a
    /// relaunch resumes the saga, and deleted on reaching `erased`.
    public var intentExists: Bool { phase == .localErased || phase == .awaitingServer }
}

extension DeleteSaga: Codable {
    private enum CodingKeys: String, CodingKey {
        case phase
        case hasAccount
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let phase = try container.decode(DeletePhase.self, forKey: .phase)
        let hasAccount = try container.decode(Bool.self, forKey: .hasAccount)
        guard let saga = DeleteSaga(phase: phase, hasAccount: hasAccount) else {
            throw DecodingError.dataCorruptedError(
                forKey: .phase,
                in: container,
                debugDescription: "awaitingServer requires an account"
            )
        }
        self = saga
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(phase, forKey: .phase)
        try container.encode(hasAccount, forKey: .hasAccount)
    }
}

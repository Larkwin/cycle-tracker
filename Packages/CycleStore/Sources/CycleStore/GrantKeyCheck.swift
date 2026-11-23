import CryptoKit
import CycleCore
import Foundation

// The Viewer's grant key check (task 7.5; design.md, "Invite flow": "The
// Viewer checks the grant key came from the owner").
//
// When the recipient's poll of `GET /invites/{id}` finds the invite `active`,
// it carries the grant id, the wrapped grant key and `grantKeyMac`. Anyone
// could wrap a key to the Viewer's public key, so before the phone unwraps or
// stores anything it checks
// `grantKeyMac = HMAC-SHA256(grantKeyMacKey, inviteId || grantId || wrappedKey)`,
// keyed from the code and token only the two phones hold.
//
// - Pass: unwrap the key with the Viewer's agreement key, store it and add
//   the connection to `ViewerStore` (which stores the key first), then end the
//   invite secrets.
// - Fail, or anything that stops the check from running (no code stored, a
//   grant id that is not a UUID, a key that does not unwrap): nothing is
//   stored, the invite secrets end, and the recipient sees "This invite can't
//   be used", as for any failed invite.
// - A Keychain or database failure (for example while the phone is locked)
//   throws before the invite secrets change, so the next poll runs the check
//   again. A connection already made for the grant, by a run that stopped
//   before ending the secrets, counts as the pass it was.
//
// The invite secrets end through `InviteSecrets.apply(.grantKeyCheckRan, to:)`,
// the one place their rules live. `SyncClient` (task 7.3) calls `run`.

/// An active invite as the recipient's `GET /invites/{id}` returns it.
public struct ActiveInvite: Hashable, Sendable {
    public let inviteID: UUID
    public let grantID: UUID
    /// The 80-byte output of `ShareCrypto.wrapGrantKey`, exactly as received.
    public let wrappedKey: Data
    public let grantKeyMac: Data

    public init(inviteID: UUID, grantID: UUID, wrappedKey: Data, grantKeyMac: Data) {
        self.inviteID = inviteID
        self.grantID = grantID
        self.wrappedKey = wrappedKey
        self.grantKeyMac = grantKeyMac
    }
}

/// What the grant key check did.
public enum GrantKeyCheckOutcome: Hashable, Sendable {
    /// The check passed: the grant key is stored, the connection is in
    /// `ViewerStore`, and the invite secrets are gone.
    case connected(connectionID: UUID, grantID: GrantID)
    /// The check failed or could not run: nothing is stored, and the invite
    /// secrets are gone. Show "This invite can't be used".
    case failed
}

/// The Viewer's grant key check. See the file header.
public struct GrantKeyCheck: Sendable {
    private let invites: InviteSecrets
    private let viewerStore: ViewerStore
    private let iterations: UInt32

    /// - Parameter iterations: PBKDF2 iterations for the invite keys. Lower
    ///   only in tests.
    public init(invites: InviteSecrets, viewerStore: ViewerStore,
                iterations: UInt32 = ShareCrypto.defaultInviteIterations) {
        self.invites = invites
        self.viewerStore = viewerStore
        self.iterations = iterations
    }

    /// Checks `invite` and, if it passes, connects. `agreementKey` is this
    /// phone's X25519 identity key, the one the redeem sent as `agreementPub`.
    ///
    /// Deriving the invite keys runs PBKDF2 at 600,000 iterations, so call
    /// this off the main actor.
    public func run(_ invite: ActiveInvite,
                    agreementKey: Curve25519.KeyAgreement.PrivateKey) async throws -> GrantKeyCheckOutcome {
        guard let grantKey = try checkedGrantKey(invite, agreementKey: agreementKey) else {
            try invites.apply(.grantKeyCheckRan, to: invite.inviteID)
            return .failed
        }

        // Upper-case UUID text, like every id stored on the phone.
        let grantID = GrantID(rawValue: invite.grantID.uuidString)
        let connectionID: UUID
        do {
            connectionID = try await viewerStore.addConnection(grantID: grantID, grantKey: grantKey)
        } catch ViewerStoreError.connectionExists {
            // An earlier run stored the key and stopped before ending the
            // invite secrets. Keep that connection and its key.
            guard let existing = await viewerStore.connections.first(where: { $0.grantID == grantID }) else {
                throw ViewerStoreError.connectionExists(grantID)
            }
            connectionID = existing.id
        }
        // Only now, with the grant key stored, do the invite secrets end.
        try invites.apply(.grantKeyCheckRan, to: invite.inviteID)
        return .connected(connectionID: connectionID, grantID: grantID)
    }

    /// The unwrapped grant key when the check passes, nil when it fails or
    /// cannot run. Throws only when the Keychain cannot be read.
    private func checkedGrantKey(_ invite: ActiveInvite,
                                 agreementKey: Curve25519.KeyAgreement.PrivateKey) throws -> SymmetricKey? {
        let secret: InviteSecret?
        do {
            secret = try invites.secret(for: invite.inviteID)
        } catch InviteSecretsError.unreadableItem {
            secret = nil
        }
        guard let secret, let code = secret.code,
              let keys = try? ShareCrypto.deriveInviteKeys(token: secret.token, code: code, iterations: iterations),
              ShareCrypto.verifyGrantKeyMac(invite.grantKeyMac, keys: keys, inviteId: invite.inviteID,
                                            grantId: invite.grantID, wrappedKey: invite.wrappedKey)
        else {
            return nil
        }
        // Unwrapped only after the check passed.
        return try? ShareCrypto.unwrapGrantKey(invite.wrappedKey, with: agreementKey)
    }
}

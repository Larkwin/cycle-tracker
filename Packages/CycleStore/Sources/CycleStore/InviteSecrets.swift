import CryptoKit
import CycleCore
import Foundation
import GRDB

// Invite secrets on the device (task 7.7; design.md, "Data Models > On device",
// "Invite secrets", and "Invite flow").
//
// Each open invite has two parts on each phone that takes part in it:
// - a Keychain item `invite.<invite id>` (`SecretAccount.invite(_:)`) holding
//   the invite token and the code. The phone derives the invite keys from them
//   with `ShareCrypto.deriveInviteKeys` when it needs them, and keeps the keys
//   in memory only. `redeemKey` and `redeemHash` come from the token.
// - an `invite_local` row with the invite id, the phone's role in the invite,
//   and on the owner's phone the Circle member it is for. No secrets and no
//   expiry: the service sets the expiry, and a phone learns of it only from
//   the generic invite error.
//
// When those go away is decided here and nowhere else. `SyncClient` (task
// 7.3), the Viewer's grant key check (task 7.5) and the recipient's screens
// (task 8.9) report what happened with `InviteSecrets.apply(_:to:)`, and
// `InviteSecretRules.action(for:)` decides:
//
// Owner's phone
// - approve answered 204, including the 204 for an exact repeat → delete
// - decline (`DELETE /invites/{id}`) answered 204 → delete
// - the owner's poll, approve or decline got the generic invite error → delete
// - reject got the generic invite error → keep. It may be the retry of a
//   reject that succeeded, so the next poll of `GET /invites/{id}` decides.
// - the owner removed the person or stopped all sharing → delete. The Circle
//   (task 8.8) sends a decline first when it can, whatever that answers.
//
// Recipient's phone
// - the `grantKeyMac` check has run, pass or fail → delete. After a passing
//   check, report it only once the grant key is stored.
// - redeem got the generic invite error → delete ("This invite can't be used")
// - the recipient tapped "Remove this invite" → delete. This does not contact
//   the service.
// - a poll got the generic invite error → drop the entered code and keep the
//   token, so the recipient can enter the code again ("Couldn't connect yet").
//   The row's `redeem_accepted`, set when a redeem answers `204`
//   (`markRedeemAccepted`), goes back to 0 with it.
//
// The recipient's item also keeps the display name the redeem sent, so that
// a redeem that never reached the service can be sent again at app open.
//
// Deleting removes the Keychain item first and the row second, so a failure
// part way never leaves a secret behind a missing row. Every step is
// idempotent: a repeat, or an event for an invite already gone, deletes
// nothing more and does not throw. Delete everything removes the items with
// every other secret (SecretInventory.swift) and the rows with the database.

/// A phone's part in an invite.
public enum InviteRole: String, CaseIterable, Hashable, Sendable {
    /// The phone that made the invite.
    case owner
    /// The phone that opened the invite link.
    case recipient
}

/// One row of `invite_local`.
public struct OpenInvite: Hashable, Sendable {
    public let id: UUID
    public let role: InviteRole
    /// The Circle member the invite is for: set on the owner's phone only.
    public let memberID: UUID?
    /// Recipient only: the redeem answered `204`, and no poll has dropped the
    /// code since. At app open only such an invite is polled (SyncClient.swift).
    public let redeemAccepted: Bool

    public init(id: UUID, role: InviteRole, memberID: UUID?, redeemAccepted: Bool = false) {
        self.id = id
        self.role = role
        self.memberID = memberID
        self.redeemAccepted = redeemAccepted
    }
}

/// What the Keychain item of an open invite holds.
public struct InviteSecret: Hashable, Sendable {
    /// The invite token from the link. At least 16 bytes.
    public let token: Data
    /// The invite code as entered or made. nil on the recipient's phone before
    /// the code is entered, and after a poll got the generic invite error.
    public let code: String?
    /// Recipient only: the display name the redeem sent sealed, kept so the
    /// redeem can be sent again at app open. nil before the first redeem.
    public let displayName: String?

    public init(token: Data, code: String?, displayName: String? = nil) {
        self.token = token
        self.code = code
        self.displayName = displayName
    }
}

/// An owner's call on an invite that can get the generic invite error.
public enum OwnerInviteCall: String, CaseIterable, Hashable, Sendable {
    /// `GET /invites/{id}`.
    case poll
    /// `POST /invites/{id}/approve`.
    case approve
    /// `POST /invites/{id}/reject`.
    case reject
    /// `DELETE /invites/{id}`.
    case decline
}

/// Something that happened to an open invite that may end its secrets.
public enum InviteSecretEvent: Hashable, Sendable {
    // Owner's phone

    /// Approve answered `204`, including the `204` for an exact repeat.
    case approveSucceeded
    /// Decline (`DELETE /invites/{id}`) answered `204`.
    case declineSucceeded
    /// An owner's call on the invite got the generic invite error.
    case ownerGotGenericError(OwnerInviteCall)
    /// The owner removed the person the invite is for, or stopped all
    /// sharing. The Circle sends a decline first when it can, but forgets the
    /// invite whatever that got, because no approve can follow.
    case removedByOwner

    // Recipient's phone

    /// The `grantKeyMac` check has run, pass or fail. After a passing check,
    /// report this only once the grant key is stored.
    case grantKeyCheckRan
    /// The redeem itself got the generic invite error.
    case redeemGotGenericError
    /// A poll of `GET /invites/{id}` got the generic invite error.
    case pollGotGenericError
    /// The recipient tapped "Remove this invite" on a waiting screen.
    case removedByRecipient

    /// The phone this event can happen on.
    public var role: InviteRole {
        switch self {
        case .approveSucceeded, .declineSucceeded, .ownerGotGenericError, .removedByOwner: .owner
        case .grantKeyCheckRan, .redeemGotGenericError, .pollGotGenericError, .removedByRecipient: .recipient
        }
    }
}

/// What happens to an invite's secrets after an event.
public enum InviteSecretAction: Hashable, Sendable {
    /// The Keychain item and the row stay as they are.
    case keep
    /// The entered code is dropped from the Keychain item; the token and the
    /// row stay.
    case dropCode
    /// The Keychain item and the row are deleted.
    case delete
}

/// The invite secret rules as a pure function. See the file header.
public enum InviteSecretRules {
    public static func action(for event: InviteSecretEvent) -> InviteSecretAction {
        switch event {
        case .approveSucceeded, .declineSucceeded, .removedByOwner:
            .delete
        case .ownerGotGenericError(let call):
            call == .reject ? .keep : .delete
        case .grantKeyCheckRan, .redeemGotGenericError, .removedByRecipient:
            .delete
        case .pollGotGenericError:
            .dropCode
        }
    }
}

public enum InviteSecretsError: Error, Hashable, Sendable {
    /// An invite with this id is already open on this phone.
    case alreadyOpen(UUID)
    /// No invite with this id is open on this phone.
    case notOpen(UUID)
    /// The invite is open on this phone in the other role.
    case wrongRole(UUID, stored: InviteRole)
    /// The Keychain item does not decode.
    case unreadableItem(UUID)
}

/// Stores, reads and ends the secrets of open invites. See the file header.
///
/// Keychain reads throw while the phone is locked; those errors pass through
/// unchanged, and nothing is deleted.
public struct InviteSecrets: Sendable {
    private let database: AppDatabase
    private let secrets: any SecretStore

    public init(database: AppDatabase, secrets: any SecretStore) {
        self.database = database
        self.secrets = secrets
    }

    // MARK: Making invite secrets

    /// The 32 symbols an invite code uses: digits and capital letters without
    /// 0, 1, I and O, which are easy to confuse when the code is read out.
    public static let codeAlphabet = Array("23456789ABCDEFGHJKLMNPQRSTUVWXYZ")

    /// A fresh invite token: 128 random bits.
    public static func makeToken() -> Data {
        SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
    }

    /// A fresh invite code: 8 symbols from `codeAlphabet`, 5 bits each, so
    /// 40 random bits, shown as `XXXX-XXXX`. `ShareCrypto` ignores the hyphen
    /// and letter case.
    public static func makeCode() -> String {
        // 40 random bits, split into eight 5-bit groups: each symbol is uniform.
        let bits = SymmetricKey(size: SymmetricKeySize(bitCount: 40)).withUnsafeBytes { buffer in
            buffer.reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        }
        let symbols = (0..<8).map { index in codeAlphabet[Int(bits >> UInt64(35 - 5 * index) & 0x1F)] }
        return String(symbols[0..<4]) + "-" + String(symbols[4...])
    }

    // MARK: Opening an invite

    /// The owner's phone made an invite for `memberID`, with its token and code.
    public func addOwnerInvite(_ id: UUID, memberID: UUID, token: Data, code: String) throws {
        try Self.validate(token: token)
        guard !ShareCrypto.normalizedInviteCode(code).isEmpty else { throw ShareCryptoError.invalidInviteCode }
        try add(OpenInvite(id: id, role: .owner, memberID: memberID), secret: InviteSecret(token: token, code: code))
    }

    /// The recipient's phone opened an invite link. The code comes later,
    /// through `setCode(_:for:)`.
    public func addRecipientInvite(_ id: UUID, token: Data) throws {
        try Self.validate(token: token)
        try add(OpenInvite(id: id, role: .recipient, memberID: nil), secret: InviteSecret(token: token, code: nil))
    }

    /// The recipient entered the code, the first time or again after
    /// "Couldn't connect yet". Replaces any code stored before.
    public func setCode(_ code: String, for id: UUID) throws {
        guard !ShareCrypto.normalizedInviteCode(code).isEmpty else { throw ShareCryptoError.invalidInviteCode }
        let invite = try requireInvite(id)
        guard invite.role == .recipient else { throw InviteSecretsError.wrongRole(id, stored: invite.role) }
        guard let stored = try secret(for: id) else { throw InviteSecretsError.notOpen(id) }
        try write(InviteSecret(token: stored.token, code: code, displayName: stored.displayName), for: id)
    }

    /// The recipient chose the display name the redeem sends. Kept with the
    /// code so the redeem can be sent again at app open.
    public func setDisplayName(_ name: String, for id: UUID) throws {
        let invite = try requireInvite(id)
        guard invite.role == .recipient else { throw InviteSecretsError.wrongRole(id, stored: invite.role) }
        guard let stored = try secret(for: id) else { throw InviteSecretsError.notOpen(id) }
        guard stored.displayName != name else { return }
        try write(InviteSecret(token: stored.token, code: stored.code, displayName: name), for: id)
    }

    /// The recipient's redeem answered `204`. A poll that drops the code
    /// clears this again (`apply(.pollGotGenericError, to:)`).
    public func markRedeemAccepted(_ id: UUID) throws {
        let invite = try requireInvite(id)
        guard invite.role == .recipient else { throw InviteSecretsError.wrongRole(id, stored: invite.role) }
        try database.writer.write { db in
            try db.execute(sql: "UPDATE invite_local SET redeem_accepted = 1 WHERE invite_id = ?",
                           arguments: [Self.rowID(id)])
        }
    }

    // MARK: Reading

    /// The token and code of an open invite, or nil when there is no item.
    public func secret(for id: UUID) throws -> InviteSecret? {
        guard let data = try secrets.data(for: SecretAccount.invite(id)) else { return nil }
        guard let item = try? JSONDecoder().decode(StoredItem.self, from: data) else {
            throw InviteSecretsError.unreadableItem(id)
        }
        return InviteSecret(token: item.token, code: item.code, displayName: item.name)
    }

    /// The open invite with this id, or nil.
    public func invite(_ id: UUID) throws -> OpenInvite? {
        try database.writer.read { db in
            try Row.fetchOne(db, sql: """
                SELECT invite_id, role, member_id, redeem_accepted FROM invite_local WHERE invite_id = ?
                """, arguments: [Self.rowID(id)]).map(Self.openInvite)
        }
    }

    /// Every open invite on this phone, for the poll at app open.
    public func openInvites() throws -> [OpenInvite] {
        try database.writer.read { db in
            try Row.fetchAll(db, sql: """
                SELECT invite_id, role, member_id, redeem_accepted FROM invite_local ORDER BY invite_id
                """).map(Self.openInvite)
        }
    }

    // MARK: The rules

    /// Applies `InviteSecretRules.action(for: event)` to the invite and
    /// returns the action.
    ///
    /// An event for an invite that is not open deletes any stray Keychain item
    /// when the action is `.delete`, and otherwise does nothing, so a repeat
    /// never throws. An event for the other role throws `wrongRole` and
    /// changes nothing.
    @discardableResult
    public func apply(_ event: InviteSecretEvent, to id: UUID) throws -> InviteSecretAction {
        let action = InviteSecretRules.action(for: event)
        guard let invite = try invite(id) else {
            if action == .delete { try secrets.removeData(for: SecretAccount.invite(id)) }
            return action
        }
        guard invite.role == event.role else { throw InviteSecretsError.wrongRole(id, stored: invite.role) }
        switch action {
        case .keep:
            break
        case .dropCode:
            if let stored = try secret(for: id), stored.code != nil {
                try write(InviteSecret(token: stored.token, code: nil, displayName: stored.displayName), for: id)
            }
            // The redeem that was accepted was rejected; the next one is new.
            try database.writer.write { db in
                try db.execute(sql: "UPDATE invite_local SET redeem_accepted = 0 WHERE invite_id = ?",
                               arguments: [Self.rowID(id)])
            }
        case .delete:
            // The secret goes first, so a failure part way leaves a row
            // without secrets rather than secrets without a row.
            try secrets.removeData(for: SecretAccount.invite(id))
            try database.writer.write { db in
                try db.execute(sql: "DELETE FROM invite_local WHERE invite_id = ?", arguments: [Self.rowID(id)])
            }
        }
        return action
    }

    // MARK: Internals

    /// The Keychain item's bytes: JSON, with the token in base64.
    private struct StoredItem: Codable {
        var token: Data
        var code: String?
        /// The recipient's display name. Missing from items written before it existed.
        var name: String?
    }

    /// The row goes in first, so its primary key refuses a second invite with
    /// the same id before any secret is overwritten. If the item cannot be
    /// written, the row is taken out again.
    private func add(_ invite: OpenInvite, secret: InviteSecret) throws {
        do {
            try database.writer.write { db in
                try db.execute(sql: "INSERT INTO invite_local (invite_id, role, member_id) VALUES (?, ?, ?)",
                               arguments: [Self.rowID(invite.id), invite.role.rawValue, invite.memberID?.uuidString])
            }
        } catch let error as DatabaseError where error.extendedResultCode == .SQLITE_CONSTRAINT_PRIMARYKEY {
            throw InviteSecretsError.alreadyOpen(invite.id)
        }
        do {
            try write(secret, for: invite.id)
        } catch {
            try? database.writer.write { db in
                try db.execute(sql: "DELETE FROM invite_local WHERE invite_id = ?", arguments: [Self.rowID(invite.id)])
            }
            throw error
        }
    }

    private func write(_ secret: InviteSecret, for id: UUID) throws {
        let data = try JSONEncoder().encode(StoredItem(token: secret.token, code: secret.code, name: secret.displayName))
        try secrets.setData(data, for: SecretAccount.invite(id))
    }

    private func requireInvite(_ id: UUID) throws -> OpenInvite {
        guard let invite = try invite(id) else { throw InviteSecretsError.notOpen(id) }
        return invite
    }

    private static func validate(token: Data) throws {
        guard token.count >= ShareCrypto.minimumInviteTokenByteCount else { throw ShareCryptoError.invalidInviteToken }
    }

    /// Upper-case UUID text, like every id in the database (LogReader.swift).
    private static func rowID(_ id: UUID) -> String {
        id.uuidString
    }

    private static func openInvite(_ row: Row) throws -> OpenInvite {
        let roleText = try row.decode(String.self, forColumn: "role")
        guard let role = InviteRole(rawValue: roleText) else { throw LogStoreError.unreadableValue("invite_local.role") }
        return OpenInvite(
            id: try LogReader.uuid(try row.decode(String.self, forColumn: "invite_id"), "invite_local.invite_id"),
            role: role,
            memberID: try row.decode(String?.self, forColumn: "member_id")
                .map { try LogReader.uuid($0, "invite_local.member_id") },
            redeemAccepted: try row.decode(Int64.self, forColumn: "redeem_accepted") == 1
        )
    }
}

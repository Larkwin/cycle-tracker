import CycleCore
import Foundation
import Security

// Names of the sharing secrets, and a way to list every item in the store.
//
// Delete everything (task 6.10) removes every secret except the identity
// signing key during local cleanup, and keeps that key until the Sharing
// Service confirms `DELETE /account`, because the call is authenticated with
// it (design.md, "Delete everything"). The secrets other features add (grant
// keys, passcode hash, invite secrets) need no registration: anything in the
// store that is not in `keptUntilAccountDeleted` is removed.

extension SecretAccount {
    /// The Ed25519 identity signing private key, as its CryptoKit
    /// `rawRepresentation` (design.md, "Sharing and encryption").
    ///
    /// Its presence means the user has an account: delete everything reads it
    /// at confirmation to decide whether there is a server step. `SyncClient`
    /// (task 7.3) must store it before `POST /accounts`, and only delete
    /// everything removes it. An account whose registration never reached the
    /// service is harmless: `DELETE /account` then finds nothing to delete.
    public static let identitySigningKey = "identity_signing_key"

    /// The X25519 identity agreement private key, as its CryptoKit
    /// `rawRepresentation`. Removed during local cleanup, because
    /// `DELETE /account` does not need it.
    public static let identityAgreementKey = "identity_agreement_key"

    /// Prefix of the grant key items: one per grant on the owner side, and one
    /// per connection (named by its grant) on the Viewer side.
    public static let grantKeyPrefix = "grant_key."

    /// The item name of the grant key for `grantID`: `grant_key.<grant id>`.
    public static func grantKey(_ grantID: GrantID) -> String {
        grantKeyPrefix + grantID.rawValue
    }

    /// Prefix of the invite items: one per open invite, on the owner's phone
    /// and on the recipient's phone.
    public static let invitePrefix = "invite."

    /// The item name of an open invite's secrets: `invite.<invite id>`, with
    /// the id as `UUID.uuidString`, the form ids take in the database. It holds
    /// the invite token and the code; `InviteSecrets` reads, writes and deletes it.
    public static func invite(_ inviteID: UUID) -> String {
        invitePrefix + inviteID.uuidString
    }

    /// The items delete everything keeps after local cleanup when the user has
    /// an account. They are removed once the service confirms
    /// `DELETE /account`. Anything `SyncClient` needs to authenticate that call
    /// must be in this set or be derivable from it.
    public static let keptUntilAccountDeleted: Set<String> = [identitySigningKey]
}

/// A `SecretStore` that can list the items it holds.
///
/// Delete everything needs the list to remove every item except the ones in
/// `SecretAccount.keptUntilAccountDeleted`. `removeAll()` alone would also
/// remove the identity signing key that the server step still needs.
public protocol ListableSecretStore: SecretStore {
    /// The names of every stored item, sorted. Throws when the store cannot be
    /// read, and never returns a partial list.
    func allAccounts() throws -> [String]
}

extension KeychainSecretStore: ListableSecretStore {
    public func allAccounts() throws -> [String] {
        // The same scope as the store's other queries: one service in the data
        // protection keychain. Only attributes are returned, never the data.
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecUseDataProtectionKeychain as String: true,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let items = result as? [[String: Any]] else { throw KeychainError(status: errSecInternalError) }
            return items.compactMap { $0[kSecAttrAccount as String] as? String }.sorted()
        case errSecItemNotFound:
            return []
        default:
            throw KeychainError(status: status)
        }
    }
}

extension InMemorySecretStore: ListableSecretStore {
    public func allAccounts() throws -> [String] {
        accounts
    }
}

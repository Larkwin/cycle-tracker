import Foundation
import Security

// Secrets on the device: the database key, the app lock's items, the identity
// keys, grant keys and invite secrets (design.md, "Data Models", Keychain
// items; docs/security-model.md lists when each is created and deleted).
//
// Every app secret goes through a `SecretStore`, stored as a generic password
// under one service. That is what lets `FirstLaunchCleanup` and delete
// everything (task 6.10) find and remove all of them with one query. Store
// CryptoKit keys by their `rawRepresentation`, not as `SecKey` items.

/// Names of the items the app keeps in its `SecretStore`.
public enum SecretAccount {
    /// The SQLCipher key of the app database: 32 random bytes.
    public static let databaseKey = "db_key"
}

/// A small key-value store for secrets.
///
/// The app uses `KeychainSecretStore`. Tests use `InMemorySecretStore`,
/// because the data protection keychain needs entitlements that `swift test`
/// does not have.
public protocol SecretStore: Sendable {
    /// The stored bytes, or nil when there is no item for `account`.
    ///
    /// Throws for any other failure, such as the keychain being unavailable
    /// while the device is locked. A caller must never treat a thrown error as
    /// "no item": that would discard a key that still exists.
    func data(for account: String) throws -> Data?

    /// Adds the item, or replaces its bytes when it exists.
    func setData(_ data: Data, for account: String) throws

    /// Deletes the item. Deleting an item that does not exist is not an error.
    func removeData(for account: String) throws

    /// Deletes every item this store holds.
    func removeAll() throws
}

// MARK: - Keychain

/// A failed Keychain call, with the `OSStatus` it returned.
public struct KeychainError: Error, Equatable, Sendable, CustomStringConvertible {
    public let status: OSStatus

    public init(status: OSStatus) {
        self.status = status
    }

    public var description: String {
        let message = SecCopyErrorMessageString(status, nil).map { $0 as String } ?? "unknown error"
        return "Keychain error \(status): \(message)"
    }
}

/// Secrets in the iOS data protection keychain, as generic passwords under one
/// service.
///
/// Items use a `ThisDeviceOnly` accessibility class, so they are never synced
/// to iCloud and never restored onto another device from a backup. Keychain
/// items survive deleting the app, which is why `FirstLaunchCleanup` exists.
public struct KeychainSecretStore: SecretStore {
    /// When an item can be read.
    public enum Accessibility: Sendable, Equatable {
        /// Only while the device is unlocked. The default.
        case whenUnlockedThisDeviceOnly
        /// From the first unlock after a restart until the next restart. Needed
        /// only by code that must read a secret in the background while the
        /// device is locked.
        case afterFirstUnlockThisDeviceOnly

        var attributeValue: CFString {
            switch self {
            case .whenUnlockedThisDeviceOnly: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            case .afterFirstUnlockThisDeviceOnly: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            }
        }
    }

    /// The service every app secret is stored under.
    public static let defaultService = "CycleTracker.secrets"

    public let service: String
    public let accessibility: Accessibility

    public init(service: String = KeychainSecretStore.defaultService,
                accessibility: Accessibility = .whenUnlockedThisDeviceOnly) {
        self.service = service
        self.accessibility = accessibility
    }

    public func data(for account: String) throws -> Data? {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data else { throw KeychainError(status: errSecInternalError) }
            return data
        case errSecItemNotFound:
            return nil
        default:
            throw KeychainError(status: status)
        }
    }

    public func setData(_ data: Data, for account: String) throws {
        var item = baseQuery(account: account)
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = accessibility.attributeValue
        let status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecDuplicateItem {
            let changes: [String: Any] = [
                kSecValueData as String: data,
                kSecAttrAccessible as String: accessibility.attributeValue,
            ]
            let updateStatus = SecItemUpdate(baseQuery(account: account) as CFDictionary, changes as CFDictionary)
            guard updateStatus == errSecSuccess else { throw KeychainError(status: updateStatus) }
        } else if status != errSecSuccess {
            throw KeychainError(status: status)
        }
    }

    public func removeData(for account: String) throws {
        try delete(baseQuery(account: account))
    }

    public func removeAll() throws {
        try delete(baseQuery(account: nil))
    }

    private func delete(_ query: [String: Any]) throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError(status: status)
        }
    }

    /// Scoped to this service in the data protection keychain. On macOS this
    /// keeps the store away from the login keychain: without the keychain
    /// entitlement every call fails rather than touching other items.
    private func baseQuery(account: String?) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecUseDataProtectionKeychain as String: true,
        ]
        if let account {
            query[kSecAttrAccount as String] = account
        }
        return query
    }
}

// MARK: - In memory

/// A `SecretStore` that keeps items in memory, for tests and previews.
/// Items last as long as the instance, the way Keychain items outlive an
/// install of the app.
public final class InMemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String: Data]

    public init(items: [String: Data] = [:]) {
        self.items = items
    }

    /// Every stored account, sorted.
    public var accounts: [String] {
        lock.withLock { items.keys.sorted() }
    }

    public func data(for account: String) throws -> Data? {
        lock.withLock { items[account] }
    }

    public func setData(_ data: Data, for account: String) throws {
        lock.withLock { items[account] = data }
    }

    public func removeData(for account: String) throws {
        _ = lock.withLock { items.removeValue(forKey: account) }
    }

    public func removeAll() throws {
        lock.withLock { items.removeAll() }
    }
}

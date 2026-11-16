import CycleCore
import CycleStore
import Security
import XCTest

/// The real Keychain store, which needs the app's keychain access and so runs
/// here in the app-hosted tests rather than in `swift test` (task 6.1).
final class KeychainSecretStoreTests: XCTestCase {
    private var store: KeychainSecretStore!

    override func setUpWithError() throws {
        let store = KeychainSecretStore(service: "CycleTrackerTests.\(UUID().uuidString)")
        addTeardownBlock { try? store.removeAll() }
        self.store = store
    }

    func testStoresReplacesAndDeletesItems() throws {
        XCTAssertNil(try store.data(for: "a"))
        try store.setData(Data([1]), for: "a")
        try store.setData(Data([2]), for: "a")
        try store.setData(Data([3]), for: "b")
        XCTAssertEqual(try store.data(for: "a"), Data([2]))

        try store.removeData(for: "a")
        try store.removeData(for: "a")
        XCTAssertNil(try store.data(for: "a"))
        XCTAssertEqual(try store.data(for: "b"), Data([3]))

        try store.removeAll()
        XCTAssertNil(try store.data(for: "b"))
    }

    /// Items use `WhenUnlockedThisDeviceOnly` and are never synced.
    func testItemsAreThisDeviceOnly() throws {
        try store.setData(Data([1]), for: SecretAccount.databaseKey)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: store.service,
            kSecAttrAccount as String: SecretAccount.databaseKey,
            kSecUseDataProtectionKeychain as String: true,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        XCTAssertEqual(SecItemCopyMatching(query as CFDictionary, &result), errSecSuccess)
        let attributes = try XCTUnwrap(result as? [String: Any])
        XCTAssertEqual(attributes[kSecAttrAccessible as String] as? String,
                       kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
        XCTAssertNotEqual(attributes[kSecAttrSynchronizable as String] as? Bool, true)
    }

    func testRemoveAllLeavesOtherServicesAlone() throws {
        let other = KeychainSecretStore(service: store.service + ".other")
        addTeardownBlock { try? other.removeAll() }
        try other.setData(Data([9]), for: "x")
        try store.setData(Data([1]), for: "x")
        try store.removeAll()
        XCTAssertNil(try store.data(for: "x"))
        XCTAssertEqual(try other.data(for: "x"), Data([9]))
    }

    /// The encrypted database opens on iOS with its key in the Keychain, and a
    /// fresh install first deletes leftover items.
    func testBootstrapKeepsTheDatabaseKeyInTheKeychain() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        try store.setData(Data("left over".utf8), for: "passcode_hash")
        let bootstrap = StoreBootstrap(
            databaseURL: directory.appendingPathComponent("db/log.sqlite"),
            secrets: store,
            marker: FileInstallMarker(url: directory.appendingPathComponent("install-marker")))
        let day: LocalDay = 9_800

        let first = try bootstrap.open()
        XCTAssertEqual(first.cleanup, .removedLeftoverSecrets)
        XCTAssertEqual(first.outcome, .created)
        XCTAssertNil(try store.data(for: "passcode_hash"))
        XCTAssertEqual(try store.data(for: SecretAccount.databaseKey)?.count, DatabaseKey.byteCount)
        try await GRDBLogStore(database: first.database).setBleed(day, flow: .medium)
        try first.database.close()

        let second = try bootstrap.open()
        XCTAssertEqual(second.cleanup, .notFirstLaunch)
        XCTAssertEqual(second.outcome, .opened)
        let log = try await GRDBLogStore(database: second.database).snapshot()
        XCTAssertEqual(log.days[day]?.bleed, Bleed(flow: .medium, origin: .user))
        try second.database.close()
    }
}

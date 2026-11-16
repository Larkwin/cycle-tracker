// Opening the encrypted database: key in the SecretStore, a missing or wrong
// key starts fresh, and leftover secrets are deleted on the first launch after
// install (task 6.1; design.md, error handling).
@testable import CycleStore
import CycleCore
import Foundation
import GRDB
import XCTest

final class StoreBootstrapTests: XCTestCase {
    private var directory: TemporaryDirectory!
    private var secrets: InMemorySecretStore!
    private var marker: InMemoryInstallMarker!

    override func setUpWithError() throws {
        directory = try TemporaryDirectory(for: self)
        secrets = InMemorySecretStore()
        marker = InMemoryInstallMarker()
    }

    private var bootstrap: StoreBootstrap {
        StoreBootstrap(databaseURL: directory.databaseURL, secrets: secrets, marker: marker)
    }

    private var storedKey: Data? {
        try? secrets.data(for: SecretAccount.databaseKey)
    }

    /// Creates a database holding one bleed day and closes it.
    private func createDatabaseWithData() async throws -> Data {
        let result = try bootstrap.open()
        XCTAssertEqual(result.outcome, .created)
        try await GRDBLogStore(database: result.database).setBleed(day0, flow: .heavy)
        try result.database.close()
        return try XCTUnwrap(storedKey)
    }

    private func openAndRead() async throws -> (StoreBootstrap.Outcome, RawLog) {
        let result = try bootstrap.open()
        defer { try? result.database.close() }
        return (result.outcome, try await GRDBLogStore(database: result.database).snapshot())
    }

    func testCreatesARandom32ByteKeyAndReopensWithIt() async throws {
        let key = try await createDatabaseWithData()
        XCTAssertEqual(key.count, DatabaseKey.byteCount)
        XCTAssertEqual(secrets.accounts, [SecretAccount.databaseKey])

        let (outcome, log) = try await openAndRead()
        XCTAssertEqual(outcome, .opened)
        XCTAssertEqual(log.days[day0]?.bleed?.flow, .heavy)
        XCTAssertEqual(storedKey, key)
    }

    func testAMissingKeyStartsFreshAndRemovesTheOldFile() async throws {
        let oldKey = try await createDatabaseWithData()
        try secrets.removeData(for: SecretAccount.databaseKey)

        let (outcome, log) = try await openAndRead()
        XCTAssertEqual(outcome, .startedFresh(.keyMissing))
        XCTAssertEqual(log, .empty)
        let newKey = try XCTUnwrap(storedKey)
        XCTAssertNotEqual(newKey, oldKey)
        try assertOldKeyNoLongerOpensTheFile(oldKey)
    }

    func testAWrongKeyStartsFreshAndRemovesTheOldFile() async throws {
        let oldKey = try await createDatabaseWithData()
        let wrongKey = try DatabaseKey.random()
        try secrets.setData(wrongKey.bytes, for: SecretAccount.databaseKey)

        let (outcome, log) = try await openAndRead()
        XCTAssertEqual(outcome, .startedFresh(.keyRejected))
        XCTAssertEqual(log, .empty)
        let newKey = try XCTUnwrap(storedKey)
        XCTAssertNotEqual(newKey, oldKey)
        XCTAssertNotEqual(newKey, wrongKey.bytes)
        try assertOldKeyNoLongerOpensTheFile(oldKey)

        // The new key opens the new file.
        let (reopened, _) = try await openAndRead()
        XCTAssertEqual(reopened, .opened)
    }

    func testAStoredItemThatIsNotA32ByteKeyCountsAsMissing() async throws {
        _ = try await createDatabaseWithData()
        try secrets.setData(Data([1, 2, 3]), for: SecretAccount.databaseKey)
        let (outcome, log) = try await openAndRead()
        XCTAssertEqual(outcome, .startedFresh(.keyMissing))
        XCTAssertEqual(log, .empty)
        XCTAssertEqual(storedKey?.count, DatabaseKey.byteCount)
    }

    /// A Keychain read that fails, for example while the device is locked,
    /// must not be mistaken for a missing key: the data stays.
    func testAFailedKeyReadThrowsAndKeepsTheData() async throws {
        let key = try await createDatabaseWithData()
        let failing = StoreBootstrap(databaseURL: directory.databaseURL,
                                     secrets: UnreadableSecretStore(base: secrets), marker: marker)
        XCTAssertThrowsError(try failing.open()) { error in
            XCTAssertTrue(error is UnreadableSecretStore.ReadError)
        }
        XCTAssertEqual(storedKey, key)
        let (outcome, log) = try await openAndRead()
        XCTAssertEqual(outcome, .opened)
        XCTAssertEqual(log.days[day0]?.bleed?.flow, .heavy)
    }

    // MARK: First launch after install

    func testFirstLaunchAfterReinstallDeletesLeftoverSecrets() async throws {
        // Keychain items from an earlier install; the container (database and
        // marker) is new.
        let oldKey = try DatabaseKey.random().bytes
        try secrets.setData(oldKey, for: SecretAccount.databaseKey)
        try secrets.setData(Data("hash".utf8), for: "passcode_hash")

        let result = try bootstrap.open()
        defer { try? result.database.close() }
        XCTAssertEqual(result.cleanup, .removedLeftoverSecrets)
        XCTAssertEqual(result.outcome, .created)
        XCTAssertTrue(try marker.exists())
        XCTAssertEqual(secrets.accounts, [SecretAccount.databaseKey])
        XCTAssertNotEqual(storedKey, oldKey)
    }

    func testLaterLaunchesKeepSecrets() async throws {
        _ = try await createDatabaseWithData()
        try secrets.setData(Data("hash".utf8), for: "passcode_hash")
        let result = try bootstrap.open()
        defer { try? result.database.close() }
        XCTAssertEqual(result.cleanup, .notFirstLaunch)
        XCTAssertEqual(secrets.accounts, ["db_key", "passcode_hash"])
    }

    func testCleanupKeepsSecretsWhenTheDatabaseExistsButTheMarkerIsGone() async throws {
        _ = try await createDatabaseWithData()
        let lostMarker = InMemoryInstallMarker()
        let cleanup = FirstLaunchCleanup(secrets: secrets, marker: lostMarker,
                                         dataFiles: AppDatabase.files(at: directory.databaseURL))
        XCTAssertEqual(try cleanup.run(), .keptSecretsForExistingData)
        XCTAssertTrue(try lostMarker.exists())
        XCTAssertEqual(secrets.accounts, [SecretAccount.databaseKey])
    }

    func testCleanupRunsOnlyOnce() throws {
        try secrets.setData(Data([1]), for: "identity")
        let cleanup = FirstLaunchCleanup(secrets: secrets, marker: marker, dataFiles: [directory.databaseURL])
        XCTAssertEqual(try cleanup.run(), .removedLeftoverSecrets)
        try secrets.setData(Data([2]), for: "identity")
        XCTAssertEqual(try cleanup.run(), .notFirstLaunch)
        XCTAssertEqual(secrets.accounts, ["identity"])
    }

    func testFileInstallMarker() throws {
        let fileMarker = FileInstallMarker(url: directory.markerURL)
        XCTAssertFalse(try fileMarker.exists())
        try fileMarker.create()
        XCTAssertTrue(try fileMarker.exists())
        try fileMarker.create()
        XCTAssertTrue(try fileMarker.exists())
    }

    func testDatabaseKeyNeverPrintsItsBytes() throws {
        let key = try DatabaseKey.random()
        XCTAssertEqual(String(describing: key), "DatabaseKey(redacted)")
        XCTAssertEqual(String(reflecting: key), "DatabaseKey(redacted)")
        XCTAssertNil(DatabaseKey(bytes: Data(count: 31)))
    }

    private func assertOldKeyNoLongerOpensTheFile(_ oldKey: Data, file: StaticString = #filePath, line: UInt = #line) throws {
        let key = try XCTUnwrap(DatabaseKey(bytes: oldKey))
        XCTAssertThrowsError(try AppDatabase(url: directory.databaseURL, key: key), file: file, line: line) { error in
            XCTAssertTrue(AppDatabase.isKeyRejected(error), "\(error)", file: file, line: line)
        }
    }
}

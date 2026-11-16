// The one seam where snapshots are sealed and opened, and the grant id rule
// (task 6.8).
@testable import CycleStore
import CryptoKit
import CycleCore
import Foundation
import XCTest

final class SnapshotSealingTests: XCTestCase {
    private let owner = OwnerDisplay(name: "Alex", lexicon: Lexicon(periodWord: "visitor"))

    func testGrantIDsMustBeUUIDStrings() throws {
        let uuid = UUID()
        XCTAssertEqual(try GrantID(rawValue: uuid.uuidString).sealingUUID(), uuid)
        XCTAssertEqual(try GrantID(rawValue: uuid.uuidString.lowercased()).sealingUUID(), uuid)
        for raw in ["g1", "", "\(uuid.uuidString)x"] {
            XCTAssertThrowsError(try GrantID(rawValue: raw).sealingUUID()) { error in
                XCTAssertEqual(error as? SnapshotSealingError, .grantIDNotUUID(GrantID(rawValue: raw)))
            }
        }
    }

    func testSealThenOpenRoundTripsWithTheSameGrantKey() throws {
        let grant = makeGrantID()
        let secrets = InMemorySecretStore()
        try GrantKeys.store(ShareCrypto.makeGrantKey(), for: grant, in: secrets)
        let snapshot = ViewerSnapshot(seq: 9, owner: owner)

        let sealed = try SnapshotSealer(secrets: secrets).seal(snapshot, for: grant)
        XCTAssertEqual(sealed.grantID, grant)
        XCTAssertEqual(sealed.seq, 9)
        XCTAssertEqual(try SnapshotOpener(secrets: secrets).open(sealed.blob, for: grant), snapshot)
        XCTAssertEqual(secrets.accounts, [SecretAccount.grantKey(grant)])
    }

    func testOpeningFailsClosed() throws {
        let grant = makeGrantID()
        let other = makeGrantID()
        let secrets = InMemorySecretStore()
        let key = ShareCrypto.makeGrantKey()
        try GrantKeys.store(key, for: grant, in: secrets)
        try GrantKeys.store(key, for: other, in: secrets)
        let blob = try SnapshotSealer(secrets: secrets).seal(ViewerSnapshot(seq: 1, owner: owner), for: grant).blob
        let opener = SnapshotOpener(secrets: secrets)

        // Bound to its grant id, even under the same key.
        XCTAssertThrowsError(try opener.open(blob, for: other)) {
            XCTAssertEqual($0 as? SnapshotSealingError, .openFailed)
        }
        XCTAssertThrowsError(try opener.open(blob.dropLast(), for: grant)) {
            XCTAssertEqual($0 as? SnapshotSealingError, .openFailed)
        }
        try GrantKeys.remove(for: grant, from: secrets)
        XCTAssertThrowsError(try opener.open(blob, for: grant)) {
            XCTAssertEqual($0 as? SnapshotSealingError, .grantKeyMissing(grant))
        }
    }

    func testKeysMustBe256Bits() throws {
        let grant = makeGrantID()
        let secrets = InMemorySecretStore()
        XCTAssertThrowsError(try GrantKeys.store(SymmetricKey(size: .bits128), for: grant, in: secrets))
        try secrets.setData(Data(count: 16), for: SecretAccount.grantKey(grant))
        XCTAssertThrowsError(try GrantKeys.load(for: grant, from: secrets)) {
            XCTAssertEqual($0 as? SnapshotSealingError, .grantKeyInvalid(grant))
        }
    }

    func testKeychainErrorsPassThrough() throws {
        let grant = makeGrantID()
        let secrets = UnreadableSecretStore(base: InMemorySecretStore())
        XCTAssertThrowsError(try SnapshotSealer(secrets: secrets).seal(ViewerSnapshot(owner: owner), for: grant)) {
            XCTAssertTrue($0 is UnreadableSecretStore.ReadError)
        }
    }
}

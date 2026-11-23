// The Viewer's grant key check (task 7.5; design.md "Invite flow"; Req 8.17,
// 8.18, 9.2). No network: the owner's side is computed here with ShareCrypto.
@testable import CycleStore
import CryptoKit
import CycleCore
import Foundation
import XCTest

final class GrantKeyCheckTests: XCTestCase {
    private let token = Data(0..<16)
    private let code = "ABCD-EFGH"
    private let iterations: UInt32 = 1000
    private let inviteID = UUID()
    private let grantID = UUID()
    private let viewerKey = Curve25519.KeyAgreement.PrivateKey()

    /// The recipient's phone after a redeem: the invite secrets and an empty
    /// "Shared with me".
    private struct Recipient {
        let test: TestStore
        let invites: InviteSecrets
        let viewerStore: ViewerStore
        let check: GrantKeyCheck
    }

    private func recipient(secrets: (any SecretStore)? = nil) throws -> Recipient {
        let test = try TestStore(self)
        let store = secrets ?? test.secrets
        let invites = InviteSecrets(database: test.store.database, secrets: test.secrets)
        try invites.addRecipientInvite(inviteID, token: token)
        try invites.setCode(code, for: inviteID)
        let viewerStore = try ViewerStore(database: test.store.database, secrets: store)
        return Recipient(test: test, invites: invites, viewerStore: viewerStore,
                         check: GrantKeyCheck(invites: invites, viewerStore: viewerStore, iterations: iterations))
    }

    /// What the owner's phone sends at approve, keyed from `ownerCode`.
    private func approved(grantKey: SymmetricKey, ownerCode: String? = nil,
                          wrappedTo: Curve25519.KeyAgreement.PublicKey? = nil) throws -> ActiveInvite {
        let keys = try ShareCrypto.deriveInviteKeys(token: token, code: ownerCode ?? code, iterations: iterations)
        let wrapped = try ShareCrypto.wrapGrantKey(grantKey, to: wrappedTo ?? viewerKey.publicKey)
        let mac = ShareCrypto.grantKeyMac(keys: keys, inviteId: inviteID, grantId: grantID, wrappedKey: wrapped)
        return ActiveInvite(inviteID: inviteID, grantID: grantID, wrappedKey: wrapped, grantKeyMac: mac)
    }

    private func assertSecretsGone(_ r: Recipient, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertNil(try r.invites.secret(for: inviteID), file: file, line: line)
        XCTAssertNil(try r.invites.invite(inviteID), file: file, line: line)
        XCTAssertFalse(r.test.secrets.accounts.contains(SecretAccount.invite(inviteID)), file: file, line: line)
    }

    private func assertNothingStored(_ r: Recipient, file: StaticString = #filePath, line: UInt = #line) async throws {
        let connections = await r.viewerStore.connections
        XCTAssertTrue(connections.isEmpty, file: file, line: line)
        XCTAssertFalse(r.test.secrets.accounts.contains { $0.hasPrefix(SecretAccount.grantKeyPrefix) },
                       file: file, line: line)
    }

    private func bytes(_ key: SymmetricKey) -> Data { key.withUnsafeBytes { Data($0) } }

    // MARK: Pass

    func testAPassingCheckStoresTheKeyAddsTheConnectionAndThenDeletesTheInviteSecrets() async throws {
        let r = try recipient()
        let grantKey = ShareCrypto.makeGrantKey()

        let outcome = try await r.check.run(try approved(grantKey: grantKey), agreementKey: viewerKey)

        let expectedGrant = GrantID(rawValue: grantID.uuidString)
        let connections = await r.viewerStore.connections
        XCTAssertEqual(connections.map(\.grantID), [expectedGrant])
        XCTAssertEqual(outcome, .connected(connectionID: try XCTUnwrap(connections.first?.id), grantID: expectedGrant))
        let stored = try XCTUnwrap(GrantKeys.load(for: expectedGrant, from: r.test.secrets))
        XCTAssertEqual(bytes(stored), bytes(grantKey), "the unwrapped key is the owner's")
        try assertSecretsGone(r)
    }

    func testARunAfterOneThatStoppedBeforeDeletingTheSecretsKeepsTheConnection() async throws {
        let r = try recipient()
        let grantKey = ShareCrypto.makeGrantKey()
        let invite = try approved(grantKey: grantKey)
        let expectedGrant = GrantID(rawValue: grantID.uuidString)
        // The first run stored the key and the connection, then the app stopped.
        let first = try await r.viewerStore.addConnection(grantID: expectedGrant, grantKey: grantKey)

        let outcome = try await r.check.run(invite, agreementKey: viewerKey)
        XCTAssertEqual(outcome, .connected(connectionID: first, grantID: expectedGrant))
        let connections = await r.viewerStore.connections
        XCTAssertEqual(connections.count, 1)
        try assertSecretsGone(r)
    }

    // MARK: Fail

    func testAFailingCheckStoresNothingAndDeletesTheInviteSecrets() async throws {
        let r = try recipient()
        // A grant key the service made up and wrapped to the Viewer itself: it
        // cannot make a valid grantKeyMac without the code and the token.
        var forged = try approved(grantKey: ShareCrypto.makeGrantKey())
        let substitute = try ShareCrypto.wrapGrantKey(ShareCrypto.makeGrantKey(), to: viewerKey.publicKey)
        forged = ActiveInvite(inviteID: inviteID, grantID: grantID, wrappedKey: substitute, grantKeyMac: forged.grantKeyMac)

        let outcome = try await r.check.run(forged, agreementKey: viewerKey)
        XCTAssertEqual(outcome, .failed)
        try await assertNothingStored(r)
        try assertSecretsGone(r)
    }

    func testEveryKindOfMismatchFails() async throws {
        let grantKey = ShareCrypto.makeGrantKey()
        let good = try approved(grantKey: grantKey)
        var cases: [(String, ActiveInvite)] = [
            ("a different code", try approved(grantKey: grantKey, ownerCode: "WXYZ-2345")),
            ("another grant id", ActiveInvite(inviteID: inviteID, grantID: UUID(), wrappedKey: good.wrappedKey,
                                              grantKeyMac: good.grantKeyMac)),
            ("a changed MAC", ActiveInvite(inviteID: inviteID, grantID: grantID, wrappedKey: good.wrappedKey,
                                           grantKeyMac: Data(good.grantKeyMac.reversed()))),
            ("an empty MAC", ActiveInvite(inviteID: inviteID, grantID: grantID, wrappedKey: good.wrappedKey,
                                          grantKeyMac: Data())),
        ]
        var changed = good.wrappedKey
        changed[40] ^= 1
        cases.append(("a changed wrapped key", ActiveInvite(inviteID: inviteID, grantID: grantID, wrappedKey: changed,
                                                             grantKeyMac: good.grantKeyMac)))
        // A valid MAC over a key wrapped to someone else: the check passes but
        // the key does not unwrap, so nothing is stored.
        cases.append(("wrapped to another key",
                      try approved(grantKey: grantKey, wrappedTo: Curve25519.KeyAgreement.PrivateKey().publicKey)))

        for (name, invite) in cases {
            let r = try recipient()
            let outcome = try await r.check.run(invite, agreementKey: viewerKey)
            XCTAssertEqual(outcome, .failed, name)
            try await assertNothingStored(r)
            try assertSecretsGone(r)
        }
    }

    func testWithoutAStoredCodeTheCheckCannotRunAndFails() async throws {
        let r = try recipient()
        try r.invites.apply(.pollGotGenericError, to: inviteID)  // drops the code

        let outcome = try await r.check.run(try approved(grantKey: ShareCrypto.makeGrantKey()), agreementKey: viewerKey)
        XCTAssertEqual(outcome, .failed)
        try await assertNothingStored(r)
        try assertSecretsGone(r)
    }

    // MARK: Nothing changes when the phone cannot store

    func testALockedKeychainThrowsAndKeepsTheInviteSecrets() async throws {
        let r = try recipient()
        let locked = GrantKeyCheck(invites: InviteSecrets(database: r.test.store.database,
                                                         secrets: UnreadableSecretStore(base: r.test.secrets)),
                                   viewerStore: r.viewerStore, iterations: iterations)
        do {
            _ = try await locked.run(try approved(grantKey: ShareCrypto.makeGrantKey()), agreementKey: viewerKey)
            XCTFail("expected a throw")
        } catch is UnreadableSecretStore.ReadError {}
        XCTAssertEqual(try r.invites.secret(for: inviteID), InviteSecret(token: token, code: code))
        try await assertNothingStored(r)
    }

    func testTheInviteSecretsStayWhenTheGrantKeyCannotBeStored() async throws {
        let r = try recipient(secrets: GrantKeyRefusingStore(base: InMemorySecretStore()))
        do {
            _ = try await r.check.run(try approved(grantKey: ShareCrypto.makeGrantKey()), agreementKey: viewerKey)
            XCTFail("expected a throw")
        } catch is GrantKeyRefusingStore.WriteError {}
        XCTAssertEqual(try r.invites.secret(for: inviteID), InviteSecret(token: token, code: code),
                       "the secrets end only once the grant key is stored")
        XCTAssertNotNil(try r.invites.invite(inviteID))
        let connections = await r.viewerStore.connections
        XCTAssertTrue(connections.isEmpty)
    }
}

/// A `SecretStore` that refuses to store grant keys.
private struct GrantKeyRefusingStore: SecretStore {
    struct WriteError: Error {}
    let base: InMemorySecretStore

    func data(for account: String) throws -> Data? { try base.data(for: account) }
    func setData(_ data: Data, for account: String) throws {
        if account.hasPrefix(SecretAccount.grantKeyPrefix) { throw WriteError() }
        try base.setData(data, for: account)
    }
    func removeData(for account: String) throws { try base.removeData(for: account) }
    func removeAll() throws { try base.removeAll() }
}

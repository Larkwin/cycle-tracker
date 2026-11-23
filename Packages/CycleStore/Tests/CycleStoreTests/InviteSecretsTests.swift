// Invite secrets: the Keychain item, the `invite_local` row, and when each
// phone deletes them (task 7.7; design.md "Invite secrets"; Req 8.4, 8.17, 9.7).
@testable import CycleStore
import CycleCore
import Foundation
import GRDB
import XCTest

final class InviteSecretsTests: XCTestCase {
    private let token = Data(0..<16)
    private let code = "ABCD-EFGH"

    private func makeInvites(_ test: TestStore, secrets: (any SecretStore)? = nil) -> InviteSecrets {
        InviteSecrets(database: test.store.database, secrets: secrets ?? test.secrets)
    }

    /// The invite items in the store. It also holds `db_key`.
    private func inviteItems(_ test: TestStore) -> [String] {
        test.secrets.accounts.filter { $0.hasPrefix(SecretAccount.invitePrefix) }
    }

    private func rowCount(_ test: TestStore) throws -> Int {
        try test.writer.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM invite_local") ?? 0 }
    }

    /// Fails unless the invite has neither a Keychain item nor a row.
    private func assertGone(_ id: UUID, _ invites: InviteSecrets, _ test: TestStore, _ message: String,
                            file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertNil(try invites.secret(for: id), "item: \(message)", file: file, line: line)
        XCTAssertNil(try invites.invite(id), "row: \(message)", file: file, line: line)
        XCTAssertFalse(test.secrets.accounts.contains(SecretAccount.invite(id)), message, file: file, line: line)
    }

    // MARK: The rules

    func testTheRulesForEachEvent() {
        let expected: [(InviteSecretEvent, InviteSecretAction)] = [
            (.approveSucceeded, .delete),
            (.declineSucceeded, .delete),
            (.ownerGotGenericError(.poll), .delete),
            (.ownerGotGenericError(.approve), .delete),
            (.ownerGotGenericError(.decline), .delete),
            (.ownerGotGenericError(.reject), .keep),
            (.grantKeyCheckRan, .delete),
            (.redeemGotGenericError, .delete),
            (.removedByRecipient, .delete),
            (.pollGotGenericError, .dropCode),
            (.removedByOwner, .delete),
        ]
        for (event, action) in expected {
            XCTAssertEqual(InviteSecretRules.action(for: event), action, "\(event)")
        }
        XCTAssertEqual(expected.count, 7 + OwnerInviteCall.allCases.count, "every event is listed")
        XCTAssertEqual(InviteSecretEvent.removedByOwner.role, .owner)
    }

    /// Removing a person, or stopping all sharing, forgets their open invite
    /// on the owner's phone: the Keychain item first, then the row.
    func testTheOwnerForgetsTheInviteOfAPersonTheyRemoved() throws {
        let test = try TestStore(self)
        let invites = makeInvites(test)
        let id = UUID()
        try invites.addOwnerInvite(id, memberID: UUID(), token: token, code: code)

        XCTAssertEqual(try invites.apply(.removedByOwner, to: id), .delete)
        XCTAssertNil(try invites.invite(id))
        XCTAssertTrue(inviteItems(test).isEmpty)
        // A repeat, or the event on a recipient's invite, changes nothing more.
        XCTAssertEqual(try invites.apply(.removedByOwner, to: id), .delete)
        let recipient = UUID()
        try invites.addRecipientInvite(recipient, token: token)
        XCTAssertThrowsError(try invites.apply(.removedByOwner, to: recipient)) {
            XCTAssertEqual($0 as? InviteSecretsError, .wrongRole(recipient, stored: .recipient))
        }
        XCTAssertNotNil(try invites.invite(recipient))
    }

    // MARK: Storing

    func testTheOwnersInviteHoldsTheTokenAndCodeInTheKeychainAndNoSecretInTheRow() throws {
        let test = try TestStore(self)
        let invites = makeInvites(test)
        let id = UUID(), member = UUID()
        try invites.addOwnerInvite(id, memberID: member, token: token, code: code)

        XCTAssertEqual(try invites.secret(for: id), InviteSecret(token: token, code: code))
        XCTAssertEqual(inviteItems(test), ["invite.\(id.uuidString)"])
        XCTAssertEqual(try invites.openInvites(), [OpenInvite(id: id, role: .owner, memberID: member)])
        let row = try test.writer.read { db in try Row.fetchOne(db, sql: "SELECT * FROM invite_local") }
        XCTAssertEqual(row, ["invite_id": id.uuidString, "role": "owner", "member_id": member.uuidString,
                             "redeem_accepted": 0])

        // The stored pair derives the same keys as the original.
        let stored = try XCTUnwrap(invites.secret(for: id))
        let keys = try ShareCrypto.deriveInviteKeys(token: stored.token, code: try XCTUnwrap(stored.code), iterations: 1)
        let original = try ShareCrypto.deriveInviteKeys(token: token, code: code, iterations: 1)
        let pub = Data(32..<64)
        XCTAssertTrue(ShareCrypto.verifyInviteMAC(
            ShareCrypto.inviteMAC(keys: keys, viewerPub: pub, inviteId: id), keys: original, viewerPub: pub, inviteId: id
        ))
    }

    func testTheRecipientStoresTheTokenFirstAndTheCodeWhenEntered() throws {
        let test = try TestStore(self)
        let invites = makeInvites(test)
        let id = UUID()
        try invites.addRecipientInvite(id, token: token)
        XCTAssertEqual(try invites.secret(for: id), InviteSecret(token: token, code: nil))
        XCTAssertEqual(try invites.invite(id), OpenInvite(id: id, role: .recipient, memberID: nil))

        try invites.setCode(code, for: id)
        XCTAssertEqual(try invites.secret(for: id), InviteSecret(token: token, code: code))
        try invites.setCode("WXYZ-2345", for: id)
        XCTAssertEqual(try invites.secret(for: id)?.code, "WXYZ-2345", "a new code replaces the old one")
    }

    func testOpeningAnInviteTwiceKeepsTheFirstSecrets() throws {
        let test = try TestStore(self)
        let invites = makeInvites(test)
        let id = UUID()
        try invites.addRecipientInvite(id, token: token)
        try invites.setCode(code, for: id)

        XCTAssertThrowsError(try invites.addRecipientInvite(id, token: Data(16..<32))) {
            XCTAssertEqual($0 as? InviteSecretsError, .alreadyOpen(id))
        }
        XCTAssertThrowsError(try invites.addOwnerInvite(id, memberID: UUID(), token: Data(16..<32), code: "X")) {
            XCTAssertEqual($0 as? InviteSecretsError, .alreadyOpen(id))
        }
        XCTAssertEqual(try invites.secret(for: id), InviteSecret(token: token, code: code))
        XCTAssertEqual(try rowCount(test), 1)
    }

    func testBadInputIsRefusedBeforeAnythingIsStored() throws {
        let test = try TestStore(self)
        let invites = makeInvites(test)
        let id = UUID()
        XCTAssertThrowsError(try invites.addRecipientInvite(id, token: Data(0..<15))) {
            XCTAssertEqual($0 as? ShareCryptoError, .invalidInviteToken)
        }
        XCTAssertThrowsError(try invites.addOwnerInvite(id, memberID: UUID(), token: token, code: " - ")) {
            XCTAssertEqual($0 as? ShareCryptoError, .invalidInviteCode)
        }
        XCTAssertThrowsError(try invites.setCode(code, for: id)) {
            XCTAssertEqual($0 as? InviteSecretsError, .notOpen(id))
        }
        let owner = UUID()
        try invites.addOwnerInvite(owner, memberID: UUID(), token: token, code: code)
        XCTAssertThrowsError(try invites.setCode("WXYZ-2345", for: owner)) {
            XCTAssertEqual($0 as? InviteSecretsError, .wrongRole(owner, stored: .owner))
        }
        XCTAssertEqual(try invites.secret(for: owner)?.code, code)
        XCTAssertEqual(inviteItems(test), [SecretAccount.invite(owner)])
        XCTAssertEqual(try rowCount(test), 1)
    }

    func testAKeychainWriteThatFailsLeavesNoRow() throws {
        let test = try TestStore(self)
        let invites = makeInvites(test, secrets: UnwritableSecretStore(base: test.secrets))
        XCTAssertThrowsError(try invites.addOwnerInvite(UUID(), memberID: UUID(), token: token, code: code))
        XCTAssertEqual(try rowCount(test), 0)
        XCTAssertTrue(inviteItems(test).isEmpty)
    }

    // MARK: The owner's phone

    func testTheOwnerDeletesTheSecretsAfterApproveDeclineOrAGenericError() throws {
        let events: [InviteSecretEvent] = [
            .approveSucceeded, .declineSucceeded,
            .ownerGotGenericError(.poll), .ownerGotGenericError(.approve), .ownerGotGenericError(.decline),
        ]
        for event in events {
            let test = try TestStore(self)
            let invites = makeInvites(test)
            let id = UUID(), other = UUID()
            try invites.addOwnerInvite(id, memberID: UUID(), token: token, code: code)
            try invites.addOwnerInvite(other, memberID: UUID(), token: Data(16..<32), code: code)

            XCTAssertEqual(try invites.apply(event, to: id), .delete, "\(event)")
            try assertGone(id, invites, test, "\(event)")
            XCTAssertNotNil(try invites.secret(for: other), "another invite is untouched: \(event)")
            XCTAssertEqual(try invites.openInvites().map(\.id), [other], "\(event)")
        }
    }

    func testTheExactRepeatOfAnApproveDeletesNothingMoreAndDoesNotThrow() throws {
        let test = try TestStore(self)
        let invites = makeInvites(test)
        let id = UUID()
        try invites.addOwnerInvite(id, memberID: UUID(), token: token, code: code)
        try invites.apply(.approveSucceeded, to: id)
        // The retry after a lost response also answers 204.
        XCTAssertEqual(try invites.apply(.approveSucceeded, to: id), .delete)
        try assertGone(id, invites, test, "after the repeat")
    }

    func testAGenericErrorOnARejectKeepsTheSecretsUntilThePollDecides() throws {
        let test = try TestStore(self)
        let invites = makeInvites(test)
        let id = UUID(), member = UUID()
        try invites.addOwnerInvite(id, memberID: member, token: token, code: code)

        XCTAssertEqual(try invites.apply(.ownerGotGenericError(.reject), to: id), .keep)
        XCTAssertEqual(try invites.secret(for: id), InviteSecret(token: token, code: code))
        XCTAssertEqual(try invites.invite(id), OpenInvite(id: id, role: .owner, memberID: member))

        // The next poll gets the generic invite error too: now they go.
        try invites.apply(.ownerGotGenericError(.poll), to: id)
        try assertGone(id, invites, test, "after the poll")
    }

    // MARK: The recipient's phone

    func testTheRecipientDeletesTheSecretsAfterTheCheckARedeemErrorOrRemoval() throws {
        let events: [InviteSecretEvent] = [.grantKeyCheckRan, .redeemGotGenericError, .removedByRecipient]
        for event in events {
            let test = try TestStore(self)
            let invites = makeInvites(test)
            let id = UUID()
            try invites.addRecipientInvite(id, token: token)
            try invites.setCode(code, for: id)

            XCTAssertEqual(try invites.apply(event, to: id), .delete, "\(event)")
            try assertGone(id, invites, test, "\(event)")
            XCTAssertEqual(try rowCount(test), 0, "\(event)")
        }
    }

    func testAPollWithTheGenericErrorKeepsTheTokenAndDropsOnlyTheCode() throws {
        let test = try TestStore(self)
        let invites = makeInvites(test)
        let id = UUID()
        try invites.addRecipientInvite(id, token: token)
        try invites.setCode(code, for: id)

        XCTAssertEqual(try invites.apply(.pollGotGenericError, to: id), .dropCode)
        XCTAssertEqual(try invites.secret(for: id), InviteSecret(token: token, code: nil))
        XCTAssertEqual(try invites.invite(id), OpenInvite(id: id, role: .recipient, memberID: nil))
        // A second poll with the same answer changes nothing more.
        try invites.apply(.pollGotGenericError, to: id)
        XCTAssertEqual(try invites.secret(for: id), InviteSecret(token: token, code: nil))

        // "Couldn't connect yet": the recipient enters the code again.
        try invites.setCode("WXYZ-2345", for: id)
        XCTAssertEqual(try invites.secret(for: id), InviteSecret(token: token, code: "WXYZ-2345"))
        // "Remove this invite" from that screen ends it.
        try invites.apply(.removedByRecipient, to: id)
        try assertGone(id, invites, test, "after removal")
    }

    // MARK: Misuse

    func testAnEventForTheOtherRoleThrowsAndChangesNothing() throws {
        let test = try TestStore(self)
        let invites = makeInvites(test)
        let owner = UUID(), recipient = UUID()
        try invites.addOwnerInvite(owner, memberID: UUID(), token: token, code: code)
        try invites.addRecipientInvite(recipient, token: token)
        try invites.setCode(code, for: recipient)

        XCTAssertThrowsError(try invites.apply(.removedByRecipient, to: owner)) {
            XCTAssertEqual($0 as? InviteSecretsError, .wrongRole(owner, stored: .owner))
        }
        XCTAssertThrowsError(try invites.apply(.approveSucceeded, to: recipient)) {
            XCTAssertEqual($0 as? InviteSecretsError, .wrongRole(recipient, stored: .recipient))
        }
        XCTAssertEqual(try invites.secret(for: owner)?.code, code)
        XCTAssertEqual(try invites.secret(for: recipient)?.code, code)
        XCTAssertEqual(try rowCount(test), 2)
    }

    func testADeleteForAnInviteWithNoRowStillRemovesAStrayItem() throws {
        let test = try TestStore(self)
        let invites = makeInvites(test)
        let id = UUID()
        try test.secrets.setData(Data("left over".utf8), for: SecretAccount.invite(id))
        XCTAssertEqual(try invites.apply(.removedByRecipient, to: id), .delete)
        XCTAssertTrue(inviteItems(test).isEmpty)
        // Keep and drop-code events for an unknown invite do nothing.
        XCTAssertEqual(try invites.apply(.pollGotGenericError, to: UUID()), .dropCode)
        XCTAssertEqual(try invites.apply(.ownerGotGenericError(.reject), to: UUID()), .keep)
        XCTAssertTrue(inviteItems(test).isEmpty)
    }

    func testALockedKeychainKeepsEverything() throws {
        let test = try TestStore(self)
        let id = UUID()
        try makeInvites(test).addRecipientInvite(id, token: token)
        try makeInvites(test).setCode(code, for: id)

        let locked = makeInvites(test, secrets: UnreadableSecretStore(base: test.secrets))
        XCTAssertThrowsError(try locked.apply(.pollGotGenericError, to: id))
        XCTAssertThrowsError(try locked.secret(for: id))
        XCTAssertEqual(try makeInvites(test).secret(for: id), InviteSecret(token: token, code: code))
    }
}

/// A `SecretStore` whose writes fail.
private struct UnwritableSecretStore: SecretStore {
    struct WriteError: Error {}
    let base: InMemorySecretStore

    func data(for account: String) throws -> Data? { try base.data(for: account) }
    func setData(_ data: Data, for account: String) throws { throw WriteError() }
    func removeData(for account: String) throws { try base.removeData(for: account) }
    func removeAll() throws { try base.removeAll() }
}

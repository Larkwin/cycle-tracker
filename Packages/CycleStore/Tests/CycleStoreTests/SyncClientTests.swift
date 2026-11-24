// SyncClient against a URLProtocol stub (task 7.3; design.md "Sharing Service
// API", "Repeated writes" and "Invite secrets"; Req 8.4, 8.9, 8.11, 8.17, 8.18,
// 9.7, 12.2). No network.
@testable import CycleStore
import CryptoKit
import CycleCore
import Foundation
import GRDB
import XCTest

final class SyncClientTests: XCTestCase {
    private let recipient = OtherPhone()
    private let owner = OwnerDisplay(name: "Sam")

    // MARK: Helpers

    /// An owner's invite made through the client, with `POST /invites` answered `204`.
    private func ownerInvite(_ f: SyncClientFixture) async throws -> CreatedInvite {
        try await f.client.createInvite(for: UUID())
    }

    /// The approval card for `invite`, as `pollOwnerInvite` builds it.
    private func bind(_ invite: CreatedInvite) throws -> BindForApproval {
        let bind = try recipient.bind(invite, name: "Alex")
        return BindForApproval(inviteID: invite.id, displayName: "Alex",
                               checkCode: ShareCrypto.checkCode(viewerPub: recipient.agreementPub, inviteId: invite.id),
                               agreementPub: recipient.agreementPub, bindMac: bind.bindMac)
    }

    /// The recipient's side: the link opened and the code entered.
    private func recipientInvite(_ f: SyncClientFixture, id: UUID = UUID(), token: Data = Data(0..<16),
                                 code: String = "ABCD-EFGH") throws -> UUID {
        try f.invites.addRecipientInvite(id, token: token)
        try f.invites.setCode(code, for: id)
        return id
    }

    private func pendingSince(_ f: SyncClientFixture) async throws -> Date? {
        try await f.relaunched().stopAllPendingSince()
    }

    // MARK: Signing

    func testEveryRequestIsSignedOverMethodPathTimeAndTheBodyHash() async throws {
        let f = try SyncClientFixture(self)
        let secrets = f.test.secrets
        f.service.setHandler { request in
            // The signing key is stored before the account is registered.
            if request.path == "/accounts" {
                return (try? secrets.data(for: SecretAccount.identitySigningKey)) == nil ? .error(500, "internal") : .noContent
            }
            return .noContent
        }
        let identity = try await f.client.ensureAccount()
        _ = try await f.client.fetchSnapshot(grant: GrantID(rawValue: UUID().uuidString), ifNoneMatch: nil)

        let publicKey = identity.signingKey.publicKey
        XCTAssertEqual(f.service.lines.count, 2)
        for request in f.service.requests {
            XCTAssertEqual(request.headers["x-key"], base64url(publicKey.rawRepresentation))
            XCTAssertEqual(request.headers["x-time"], "1800000000")
            let hash = SHA256.hash(data: request.body).map { String(format: "%02x", $0) }.joined()
            let signed = "\(request.method)\n\(request.path)\n1800000000\n\(hash)"
            let signature = try XCTUnwrap(fromBase64url(request.headers["x-sig"]))
            XCTAssertEqual(signature.count, 64)
            XCTAssertTrue(publicKey.isValidSignature(signature, for: Data(signed.utf8)), request.line)
        }
        // A call with no body sends none and signs the hash of the empty string.
        let get = try XCTUnwrap(f.service.requests.last)
        XCTAssertEqual(get.method, "GET")
        XCTAssertTrue(get.body.isEmpty)
        XCTAssertNil(get.headers["content-type"])
        XCTAssertEqual(RequestSigner.signedString(method: "GET", path: get.path, time: 1_800_000_000, body: Data()),
                       "GET\n\(get.path)\n1800000000\ne3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        // The account id is base64url(SHA-256(signingPub)).
        XCTAssertEqual(identity.accountID, base64url(Data(SHA256.hash(data: publicKey.rawRepresentation))))
    }

    func testRegistrationSendsTheAgreementKeyOncePerLaunchAndKeepsTheKeys() async throws {
        let f = try SyncClientFixture(self)
        let first = try await f.client.ensureAccount()
        let second = try await f.client.ensureAccount()
        XCTAssertEqual(f.service.lines, ["POST /accounts"])
        XCTAssertEqual(first.signingKey.rawRepresentation, second.signingKey.rawRepresentation)
        let body = try XCTUnwrap(f.service.requests.first).json
        XCTAssertEqual(Set(body.keys), ["agreementPub"])
        XCTAssertEqual(fromBase64url(body["agreementPub"]), first.agreementKey.publicKey.rawRepresentation)
        XCTAssertEqual(Set(f.test.secrets.accounts).intersection([SecretAccount.identitySigningKey,
                                                                  SecretAccount.identityAgreementKey]).count, 2)
        _ = try await f.relaunched().ensureAccount()
        XCTAssertEqual(f.service.lines, ["POST /accounts", "POST /accounts"], "sent again after a relaunch")
    }

    func testBase64urlIsStrictAndUnpadded() {
        XCTAssertEqual(Base64URL.encode(Data([0xFB, 0xFF])), "-_8")
        XCTAssertEqual(Base64URL.decode("-_8"), Data([0xFB, 0xFF]))
        for bad in ["-_8=", "+/8", "a", "-_9", "ab cd"] {
            XCTAssertNil(Base64URL.decode(bad), bad)
        }
        XCTAssertEqual(Base64URL.decode(""), Data())
    }

    // MARK: Ids

    func testIdsAreLowerCaseInPathsAndBodies() async throws {
        let f = try SyncClientFixture(self)
        f.service.setHandler { $0.method == "GET" ? .json(200, ["state": "pending"]) : .noContent }
        let invite = try await ownerInvite(f)
        let grant = GrantID(rawValue: UUID().uuidString)
        XCTAssertNotEqual(grant.rawValue, grant.rawValue.lowercased(), "the stored form is upper case")
        _ = try await f.client.pollOwnerInvite(invite.id)
        try await f.client.approve(try bind(invite), grantID: grant, owner: owner)
        _ = try await f.client.upload(SealedSnapshot(grantID: grant, seq: 9, blob: Data(repeating: 1, count: 4124)))
        try await f.client.removeGrant(grant)

        let wireInvite = invite.id.uuidString.lowercased()
        let wireGrant = grant.rawValue.lowercased()
        XCTAssertEqual(f.service.lines, [
            "POST /accounts", "POST /invites", "GET /invites/\(wireInvite)", "POST /invites/\(wireInvite)/approve",
            "PUT /grants/\(wireGrant)/snapshot", "DELETE /grants/\(wireGrant)",
        ])
        XCTAssertEqual(f.service.requests("POST", "/invites").first?.json["inviteId"] as? String, wireInvite)
        XCTAssertEqual(f.service.requests("POST", "/invites/\(wireInvite)/approve").first?.json["grantId"] as? String,
                       wireGrant)
        for request in f.service.requests {
            XCTAssertEqual(request.path, request.path.lowercased(), request.line)
        }
    }

    // MARK: Create, redeem and approve retry the same call

    func testCreateIsStoredBeforeItIsSentAndRetriedAfterATimeoutWithNoLookup() async throws {
        let attempts = AttemptCounter()
        let service = StubService()
        let f = try SyncClientFixture(self, service: service)
        let invites = f.invites
        service.setHandler { request in
            guard request.path == "/invites" else { return .noContent }
            // The token and code are on the phone before the first attempt.
            let stored = (try? invites.openInvites().count) ?? 0
            return attempts.next() == 1 || stored != 1 ? .timeout : .noContent
        }
        let invite = try await f.client.createInvite(for: UUID())

        let creates = f.service.requests("POST", "/invites")
        XCTAssertEqual(creates.count, 2)
        XCTAssertEqual(creates[0].body, creates[1].body, "the same call")
        XCTAssertEqual(f.service.lines, ["POST /accounts", "POST /invites", "POST /invites"], "no lookup in between")
        XCTAssertEqual(f.sleeper.waits, [.seconds(2)])
        let body = creates[0].json
        XCTAssertEqual(Set(body.keys), ["inviteId", "redeemHash"])
        XCTAssertEqual(fromBase64url(body["redeemHash"]),
                       ShareCrypto.redeemHash(try ShareCrypto.redeemKey(token: invite.token)))
        XCTAssertFalse(creates[0].body.contains(Data(base64url(invite.token).utf8)), "the token never leaves the phone")

        XCTAssertEqual(invite.token.count, 16)
        XCTAssertTrue(invite.code.wholeMatch(of: /[2-9A-HJ-NP-Z]{4}-[2-9A-HJ-NP-Z]{4}/) != nil, invite.code)
        XCTAssertEqual(try f.invites.secret(for: invite.id), InviteSecret(token: invite.token, code: invite.code))
    }

    func testRedeemIsRetriedAfterA5xxAndATimeoutThenAccepted() async throws {
        let attempts = AttemptCounter()
        let f = try SyncClientFixture(self)
        let id = try recipientInvite(f)
        f.service.setHandler { request in
            guard request.path.hasSuffix("/redeem") else { return .noContent }
            switch attempts.next() {
            case 1: return .error(503, "internal")
            case 2: return .timeout
            default: return .noContent
            }
        }
        let outcome = try await f.client.redeem(id, displayName: "Alex")

        let identity = try XCTUnwrap(SharingIdentity.load(from: f.test.secrets))
        let pub = identity.agreementKey.publicKey.rawRepresentation
        XCTAssertEqual(outcome, .accepted(checkCode: ShareCrypto.checkCode(viewerPub: pub, inviteId: id)))
        let redeems = f.service.requests.filter { $0.path.hasSuffix("/redeem") }
        XCTAssertEqual(redeems.count, 3)
        XCTAssertEqual(Set(redeems.map(\.body)).count, 1, "the same call each time")
        XCTAssertEqual(f.sleeper.waits, [.seconds(2), .seconds(4)])
        let body = redeems[0].json
        XCTAssertEqual(Set(body.keys), ["redeemKey", "agreementPub", "bindMac", "sealedName"])
        XCTAssertEqual(fromBase64url(body["redeemKey"]), try ShareCrypto.redeemKey(token: Data(0..<16)))
        XCTAssertEqual(fromBase64url(body["agreementPub"]), pub)
        let keys = try recipient.keys(token: Data(0..<16), code: "ABCD-EFGH")
        XCTAssertTrue(ShareCrypto.verifyInviteMAC(try XCTUnwrap(fromBase64url(body["bindMac"])), keys: keys,
                                                  viewerPub: pub, inviteId: id))
        XCTAssertEqual(try ShareCrypto.openName(try XCTUnwrap(fromBase64url(body["sealedName"])), keys: keys,
                                                inviteId: id), "Alex")
        XCTAssertNotNil(try f.invites.secret(for: id)?.code, "an accepted redeem keeps the secrets")
    }

    func testARetryableFailureOnEveryAttemptIsThrownAfterTheLast() async throws {
        let f = try SyncClientFixture(self, retryAttempts: 3)
        let id = try recipientInvite(f)
        f.service.setHandler { $0.path.hasSuffix("/redeem") ? .timeout : .noContent }
        do {
            _ = try await f.client.redeem(id, displayName: "Alex")
            XCTFail("expected a throw")
        } catch let error as SyncClientError {
            XCTAssertEqual(error, .retryable(status: nil))
            XCTAssertTrue(error.isRetryable)
        }
        XCTAssertEqual(f.service.requests.filter { $0.path.hasSuffix("/redeem") }.count, 3)
        XCTAssertNotNil(try f.invites.secret(for: id), "nothing is deleted")
    }

    func testApproveCarriesTheWrappedKeyItsMacAndTheFirstEmptyCopy() async throws {
        let f = try SyncClientFixture(self)
        let invite = try await ownerInvite(f)
        let grant = GrantID(rawValue: UUID().uuidString)
        _ = try Outbox.nextSeq(for: grant, in: f.test.store.database)  // the counter is shared

        let outcome = try await f.client.approve(try bind(invite), grantID: grant, owner: owner)
        XCTAssertEqual(outcome, .done)

        let body = try XCTUnwrap(f.service.requests.last).json
        XCTAssertEqual(Set(body.keys), ["bindMac", "grantId", "wrappedKey", "grantKeyMac", "seq", "blob"])
        XCTAssertEqual(fromBase64url(body["bindMac"]), try bind(invite).bindMac)
        let wrapped = try XCTUnwrap(fromBase64url(body["wrappedKey"]))
        XCTAssertEqual(wrapped.count, 80)
        let keys = try recipient.keys(token: invite.token, code: invite.code)
        let grantUUID = try grant.sealingUUID()
        XCTAssertTrue(ShareCrypto.verifyGrantKeyMac(try XCTUnwrap(fromBase64url(body["grantKeyMac"])), keys: keys,
                                                    inviteId: invite.id, grantId: grantUUID, wrappedKey: wrapped))
        let unwrapped = try ShareCrypto.unwrapGrantKey(wrapped, with: recipient.agreementKey)
        let stored = try XCTUnwrap(GrantKeys.load(for: grant, from: f.test.secrets))
        XCTAssertEqual(unwrapped.withUnsafeBytes { Data($0) }, stored.withUnsafeBytes { Data($0) })

        XCTAssertEqual(body["seq"] as? Int, 2, "the next seq of the outbox's counter")
        let copy = try SnapshotOpener(secrets: f.test.secrets).open(try XCTUnwrap(fromBase64url(body["blob"])), for: grant)
        XCTAssertEqual(copy, ViewerSnapshot(seq: 2, owner: owner), "all empty")
        let next = try Outbox.nextSeq(for: grant, in: f.test.store.database)
        XCTAssertEqual(next, 3)

        XCTAssertNil(try f.invites.invite(invite.id), "approve's 204 ends the invite secrets")
        XCTAssertNil(try f.invites.secret(for: invite.id))
    }

    func testApproveIsRetriedWithTheSameGrantAfterATimeout() async throws {
        let attempts = AttemptCounter()
        let f = try SyncClientFixture(self)
        let invite = try await ownerInvite(f)
        f.service.setHandler { request in
            request.path.hasSuffix("/approve") && attempts.next() == 1 ? .timeout : .noContent
        }
        let grant = GrantID(rawValue: UUID().uuidString)
        try await f.client.approve(try bind(invite), grantID: grant, owner: owner)
        let approves = f.service.requests.filter { $0.path.hasSuffix("/approve") }
        XCTAssertEqual(approves.count, 2)
        XCTAssertEqual(approves[0].body, approves[1].body)
    }

    // MARK: The generic invite error

    func testARedeemThatGetsTheGenericErrorDeletesTheInviteSecrets() async throws {
        let f = try SyncClientFixture(self)
        let id = try recipientInvite(f)
        f.service.setHandler { $0.path.hasSuffix("/redeem") ? .inviteUnavailable : .noContent }
        let outcome = try await f.client.redeem(id, displayName: "Alex")
        XCTAssertEqual(outcome, .unusable)
        XCTAssertNil(try f.invites.secret(for: id))
        XCTAssertNil(try f.invites.invite(id))
        XCTAssertEqual(f.service.requests.filter { $0.path.hasSuffix("/redeem") }.count, 1, "not retried")
    }

    func testTheRecipientsPollThatGetsTheGenericErrorKeepsTheTokenAndDropsTheCode() async throws {
        let f = try SyncClientFixture(self)
        let id = try recipientInvite(f)
        _ = try await f.client.ensureAccount()
        f.service.setHandler { $0.method == "GET" ? .inviteUnavailable : .noContent }
        let outcome = try await f.client.pollRecipientInvite(id)
        XCTAssertEqual(outcome, .couldNotConnectYet)
        XCTAssertEqual(try f.invites.secret(for: id), InviteSecret(token: Data(0..<16), code: nil))
        XCTAssertNotNil(try f.invites.invite(id))

        // The recipient enters the code again and redeems again.
        try f.invites.setCode("ABCD-EFGH", for: id)
        f.service.setHandler { _ in .noContent }
        let again = try await f.client.redeem(id, displayName: "Alex")
        guard case .accepted = again else { return XCTFail("\(again)") }
    }

    func testTheOwnersRejectThatGetsTheGenericErrorKeepsTheInviteSecrets() async throws {
        let f = try SyncClientFixture(self)
        let invite = try await ownerInvite(f)
        f.service.setHandler { $0.path.hasSuffix("/reject") ? .inviteUnavailable : .noContent }
        let outcome = try await f.client.reject(invite.id, bindMac: try bind(invite).bindMac)
        XCTAssertEqual(outcome, .unavailable)
        XCTAssertEqual(try f.invites.secret(for: invite.id), InviteSecret(token: invite.token, code: invite.code))
        XCTAssertNotNil(try f.invites.invite(invite.id))
        let body = try XCTUnwrap(f.service.requests.last).json
        XCTAssertEqual(Set(body.keys), ["bindMac"])
    }

    func testTheOwnersOtherCallsThatGetTheGenericErrorDeleteTheInviteSecrets() async throws {
        for call in ["poll", "approve", "decline"] {
            let f = try SyncClientFixture(self)
            let invite = try await ownerInvite(f)
            f.service.setHandler { $0.path.hasPrefix("/invites/") ? .inviteUnavailable : .noContent }
            let grant = GrantID(rawValue: UUID().uuidString)
            switch call {
            case "poll":
                let status = try await f.client.pollOwnerInvite(invite.id)
                XCTAssertEqual(status, .unavailable)
            case "approve":
                let outcome = try await f.client.approve(try bind(invite), grantID: grant, owner: owner)
                XCTAssertEqual(outcome, .unavailable)
                XCTAssertNil(try GrantKeys.load(for: grant, from: f.test.secrets), "the unused grant key goes")
            default:
                let outcome = try await f.client.decline(invite.id)
                XCTAssertEqual(outcome, .unavailable)
            }
            XCTAssertNil(try f.invites.secret(for: invite.id), call)
            XCTAssertNil(try f.invites.invite(invite.id), call)
        }
    }

    func testADeclineDeletesTheInviteSecrets() async throws {
        let f = try SyncClientFixture(self)
        let invite = try await ownerInvite(f)
        let outcome = try await f.client.decline(invite.id)
        XCTAssertEqual(outcome, .done)
        XCTAssertEqual(f.service.requests.last?.line, "DELETE /invites/\(invite.id.uuidString.lowercased())")
        XCTAssertTrue(try XCTUnwrap(f.service.requests.last).body.isEmpty)
        XCTAssertNil(try f.invites.secret(for: invite.id))
    }

    // MARK: Polls

    /// A bind that does not verify is reported, not rejected: the owner is
    /// asked to reject it ("Couldn't confirm this person"), and the reject
    /// sends that bind's `bindMac`.
    func testTheOwnersPollChecksTheBindAndReportsOneThatDoesNotVerify() async throws {
        let f = try SyncClientFixture(self)
        let invite = try await ownerInvite(f)
        let good = try recipient.bind(invite, name: "Alex")
        let wrong = try recipient.bind(invite, name: "Mallory", code: "WXYZ-2345")
        let current = BindBox(good)
        let pub = recipient.agreementPub
        f.service.setHandler { request in
            if request.method == "GET" {
                let bind = current.value
                return .json(200, ["state": "bound", "agreementPub": base64url(pub),
                                   "bindMac": base64url(bind.bindMac), "sealedName": base64url(bind.sealedName)])
            }
            return .noContent
        }

        let status = try await f.client.pollOwnerInvite(invite.id)
        XCTAssertEqual(status, .awaitingApproval(try bind(invite)))

        current.value = wrong
        let failed = try await f.client.pollOwnerInvite(invite.id)
        XCTAssertEqual(failed, .bindFailedCheck(bindMac: wrong.bindMac))
        XCTAssertTrue(InvitePollResult.owner(failed).isFinal, "it waits for the owner's reject")
        XCTAssertEqual(f.service.requests.last?.method, "GET", "nothing is sent until the owner rejects")
        XCTAssertNotNil(try f.invites.secret(for: invite.id))

        let outcome = try await f.client.reject(invite.id, bindMac: wrong.bindMac)
        XCTAssertEqual(outcome, .done)
        let reject = try XCTUnwrap(f.service.requests.last)
        XCTAssertEqual(reject.line, "POST /invites/\(invite.id.uuidString.lowercased())/reject")
        XCTAssertEqual(fromBase64url(reject.json["bindMac"]), wrong.bindMac, "the bind that did not verify")
        XCTAssertNotNil(try f.invites.secret(for: invite.id))

        f.service.setHandler { _ in .json(200, ["state": "pending"]) }
        let pending = try await f.client.pollOwnerInvite(invite.id)
        XCTAssertEqual(pending, .waitingForRedeem)
        f.service.setHandler { _ in .json(200, ["state": "active"]) }
        let active = try await f.client.pollOwnerInvite(invite.id)
        XCTAssertEqual(active, .approved)
    }

    func testTheRecipientsPollHandsAnActiveInviteToTheGrantKeyCheck() async throws {
        let f = try SyncClientFixture(self)
        let token = Data(0..<16), code = "ABCD-EFGH"
        let id = try recipientInvite(f, token: token, code: code)
        let identity = try await f.client.ensureAccount()
        let grantID = UUID(), grantKey = ShareCrypto.makeGrantKey()
        let ownerKeys = try recipient.keys(token: token, code: code)
        let wrapped = try ShareCrypto.wrapGrantKey(grantKey, to: identity.agreementKey.publicKey)
        let mac = ShareCrypto.grantKeyMac(keys: ownerKeys, inviteId: id, grantId: grantID, wrappedKey: wrapped)
        f.service.setHandler { _ in .json(200, ["state": "bound"]) }
        let waiting = try await f.client.pollRecipientInvite(id)
        XCTAssertEqual(waiting, .waitingForApproval)

        f.service.setHandler { _ in
            .json(200, ["state": "active", "grantId": grantID.uuidString.lowercased(),
                        "wrappedKey": base64url(wrapped), "grantKeyMac": base64url(mac)])
        }
        let status = try await f.client.pollRecipientInvite(id)
        let connections = await f.viewerStore.connections
        let expected = GrantID(rawValue: grantID.uuidString)
        XCTAssertEqual(status, .connected(connectionID: try XCTUnwrap(connections.first?.id), grantID: expected))
        XCTAssertNotNil(try GrantKeys.load(for: expected, from: f.test.secrets))
        XCTAssertNil(try f.invites.secret(for: id))
        XCTAssertNil(try f.invites.invite(id))
    }

    func testAWaitingScreenPollsEveryFiveSecondsUntilTheResultIsFinal() async throws {
        let f = try SyncClientFixture(self)
        let invite = try await ownerInvite(f)
        let polls = AttemptCounter()
        let bind = try recipient.bind(invite, name: "Alex")
        let pub = recipient.agreementPub
        f.service.setHandler { request in
            guard request.method == "GET" else { return .noContent }
            switch polls.next() {
            case 1, 2: return .json(200, ["state": "pending"])
            case 3: return .timeout
            default:
                return .json(200, ["state": "bound", "agreementPub": base64url(pub),
                                   "bindMac": base64url(bind.bindMac), "sealedName": base64url(bind.sealedName)])
            }
        }
        var seen: [String] = []
        for await result in f.client.watchInvite(invite.id) {
            switch result {
            case .success(.owner(.waitingForRedeem)): seen.append("pending")
            case .success(.owner(.awaitingApproval)): seen.append("bound")
            case .failure: seen.append("failed")
            case .success(let other): seen.append("\(other)")
            }
        }
        XCTAssertEqual(seen, ["pending", "pending", "failed", "bound"])
        XCTAssertEqual(f.sleeper.waits, Array(repeating: SyncClient.invitePollInterval, count: 3))
        XCTAssertEqual(SyncClient.invitePollInterval, .seconds(5))
    }

    func testOpeningTheAppPollsEachOpenInviteOnce() async throws {
        let f = try SyncClientFixture(self)
        let owned = try await ownerInvite(f)
        let joined = try recipientInvite(f)
        try f.invites.markRedeemAccepted(joined)  // so the recipient's invite is polled
        f.service.setHandler { request in
            request.method == "GET" ? .json(200, ["state": request.path.contains(owned.id.uuidString.lowercased())
                ? "pending" : "bound"]) : .noContent
        }
        let results = try await f.client.pollOpenInvites()
        XCTAssertEqual(results.count, 2)
        let byID = Dictionary(uniqueKeysWithValues: results.map { ($0.id, try? $0.result.get()) })
        XCTAssertEqual(byID[owned.id], .owner(.waitingForRedeem))
        XCTAssertEqual(byID[joined], .recipient(.waitingForApproval))
        XCTAssertEqual(f.service.requests.filter { $0.method == "GET" }.count, 2)
    }

    // MARK: Stop all sharing holds approves

    func testAnApproveWaitsForAnUnconfirmedStopAllAndGoesOutOnceItAnswers204() async throws {
        let f = try SyncClientFixture(self)
        let invite = try await ownerInvite(f)
        let gate = StubGate()
        f.service.setHandler { request in
            if request.line == "DELETE /grants" { await gate.wait() }
            return .noContent
        }
        let client = f.client
        let stopping = Task { try await client.stopAllSharing() }
        try await eventually("DELETE /grants to be sent") { f.service.lines.contains("DELETE /grants") }
        let pending = try await client.stopAllPendingSince()
        XCTAssertNotNil(pending, "stored before it is sent")

        let card = try bind(invite)
        let display = owner
        let approving = Task { try await client.approve(card, grantID: GrantID(rawValue: UUID().uuidString),
                                                         owner: display) }
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertFalse(f.service.lines.contains { $0.hasSuffix("/approve") }, "held while DELETE /grants is unconfirmed")

        gate.open()
        try await stopping.value
        let outcome = try await approving.value
        XCTAssertEqual(outcome, .done)
        let lines = f.service.lines.filter { $0 == "DELETE /grants" || $0.hasSuffix("/approve") }
        XCTAssertEqual(lines, ["DELETE /grants", "POST /invites/\(invite.id.uuidString.lowercased())/approve"])
        let cleared = try await client.stopAllPendingSince()
        XCTAssertNil(cleared)
    }

    func testAfterARelaunchAnUnconfirmedStopAllIsSentAgainBeforeAnyApprove() async throws {
        let f = try SyncClientFixture(self, retryAttempts: 2)
        let invite = try await ownerInvite(f)
        f.service.setHandler { $0.line == "DELETE /grants" ? .timeout : .noContent }
        do {
            try await f.client.stopAllSharing()
            XCTFail("expected a throw")
        } catch SyncClientError.retryable {}
        let pending = try await pendingSince(f)
        XCTAssertEqual(pending, SyncClientFixture.now)

        // Still unreachable: the approve does not go out.
        let card = try bind(invite)
        let grant = GrantID(rawValue: UUID().uuidString)
        let relaunched = f.relaunched()
        do {
            try await relaunched.approve(card, grantID: grant, owner: owner)
            XCTFail("expected a throw")
        } catch SyncClientError.retryable {}
        XCTAssertFalse(f.service.lines.contains { $0.hasSuffix("/approve") })

        // Reachable again: DELETE /grants first, then the approve.
        let before = f.service.requests.count
        f.service.setHandler { _ in .noContent }
        let outcome = try await relaunched.approve(card, grantID: grant, owner: owner)
        XCTAssertEqual(outcome, .done)
        XCTAssertEqual(Array(f.service.lines[before...]),
                       ["DELETE /grants", "POST /invites/\(invite.id.uuidString.lowercased())/approve"])
        let cleared = try await pendingSince(f)
        XCTAssertNil(cleared)
    }

    /// With no identity keys there is no account and no grant, so stop all
    /// sharing stores nothing and sends nothing, and so holds back no approve.
    /// A mark stored with no keys behind it is cleared, also with nothing sent.
    func testStopAllSharingWithoutAnAccountDoesNothing() async throws {
        let f = try SyncClientFixture(self)
        try await f.client.stopAllSharing()
        let pending = try await pendingSince(f)
        XCTAssertNil(pending)
        XCTAssertTrue(f.service.requests.isEmpty)

        try await f.test.writer.write { db in
            try db.execute(sql: "UPDATE settings SET stop_all_pending_since = ? WHERE id = 1",
                           arguments: [SyncClientFixture.now])
        }
        try await f.relaunched().sendPendingStopAll()
        let cleared = try await pendingSince(f)
        XCTAssertNil(cleared)
        XCTAssertTrue(f.service.requests.isEmpty)
    }

    // MARK: Snapshots

    func testUploadStatusesMapOntoTheOutcomes() async throws {
        let f = try SyncClientFixture(self)
        _ = try await f.client.ensureAccount()
        let grant = GrantID(rawValue: UUID().uuidString)
        let cases: [(StubReply, SnapshotUploadOutcome)] = [
            (.noContent, .uploaded),
            (.error(409, "staleSeq", current: 7), .uploaded),  // the seq sent: a lost response
            (.error(409, "staleSeq", current: 12), .staleSeq(current: 12)),
            (.error(403, "notOwner"), .notOwner),
            (.error(410, "grantGone"), .grantGone),
            (.error(413, "tooLarge"), .tooLarge),
        ]
        for (reply, expected) in cases {
            f.service.setHandler { _ in reply }
            let outcome = try await f.client.upload(SealedSnapshot(grantID: grant, seq: 7, blob: Data([1, 2, 3])))
            XCTAssertEqual(outcome, expected, "\(reply)")
        }
        let body = try XCTUnwrap(f.service.requests.last).json
        XCTAssertEqual(body["seq"] as? Int, 7)
        XCTAssertEqual(fromBase64url(body["blob"]), Data([1, 2, 3]))
        XCTAssertEqual(Set(body.keys), ["seq", "blob"])
    }

    func testASecondUploadToTheSameGrantWaitsUntilTheFirstHasAnswered() async throws {
        for firstAnswer in [StubReply.noContent, .timeout] {
            let f = try SyncClientFixture(self)
            _ = try await f.client.ensureAccount()
            let gate = StubGate()
            let puts = AttemptCounter()
            f.service.setHandler { request in
                guard request.method == "PUT" else { return .noContent }
                if puts.next() == 1 {
                    await gate.wait()
                    return firstAnswer
                }
                return .noContent
            }
            let grant = GrantID(rawValue: UUID().uuidString)
            let other = GrantID(rawValue: UUID().uuidString)
            let client = f.client
            let first = Task { try await client.upload(SealedSnapshot(grantID: grant, seq: 1, blob: Data([1]))) }
            try await eventually("the first upload") { f.service.requests.contains { $0.method == "PUT" } }
            let second = Task { try await client.upload(SealedSnapshot(grantID: grant, seq: 2, blob: Data([2]))) }
            // Another grant does not wait.
            _ = try await client.upload(SealedSnapshot(grantID: other, seq: 1, blob: Data([3])))
            try await Task.sleep(for: .milliseconds(150))
            let grantPath = "/grants/\(grant.rawValue.lowercased())/snapshot"
            XCTAssertEqual(f.service.requests("PUT", grantPath).count, 1, "the second waits: \(firstAnswer)")

            gate.open()
            _ = try? await first.value
            let secondOutcome = try await second.value
            XCTAssertEqual(secondOutcome, .uploaded)
            XCTAssertEqual(f.service.requests("PUT", grantPath).compactMap { $0.json["seq"] as? Int }, [1, 2])
        }
    }

    func testFetchMapsASnapshotA304AndTheEmptyResult() async throws {
        let f = try SyncClientFixture(self)
        _ = try await f.client.ensureAccount()
        let grant = GrantID(rawValue: UUID().uuidString)
        f.service.setHandler { _ in .json(200, ["blob": base64url(Data([9, 8, 7]))], headers: ["ETag": "\"42\""]) }
        let fetched = try await f.client.fetchSnapshot(grant: grant, ifNoneMatch: nil)
        XCTAssertEqual(fetched, .snapshot(blob: Data([9, 8, 7]), etag: SnapshotETag(rawValue: "\"42\"")))
        XCTAssertNil(f.service.requests.last?.headers["if-none-match"])

        f.service.setHandler { _ in .response(status: 304, headers: ["ETag": "\"42\""], body: Data()) }
        let same = try await f.client.fetchSnapshot(grant: grant, ifNoneMatch: SnapshotETag(rawValue: "\"42\""))
        XCTAssertEqual(same, .notModified)
        XCTAssertEqual(f.service.requests.last?.headers["if-none-match"], "\"42\"")

        f.service.setHandler { _ in .noContent }
        let empty = try await f.client.fetchSnapshot(grant: grant, ifNoneMatch: SnapshotETag(rawValue: "\"42\""))
        XCTAssertEqual(empty, .empty)
        XCTAssertEqual(f.service.requests.last?.line, "GET /grants/\(grant.rawValue.lowercased())/snapshot")
    }

    // MARK: Failures

    func testThrottlingServerErrorsAndLostResponsesAreRetryable() async throws {
        let f = try SyncClientFixture(self)
        _ = try await f.client.ensureAccount()
        let grant = GrantID(rawValue: UUID().uuidString)
        let cases: [(StubReply, SyncClientError)] = [
            (.error(429, "tooManyRequests"), .retryable(status: 429)),
            (.error(500, "internal"), .retryable(status: 500)),
            (.response(status: 503, headers: [:], body: Data()), .retryable(status: 503)),
            (.timeout, .retryable(status: nil)),
            (.failure(.notConnectedToInternet), .retryable(status: nil)),
            (.error(400, "badRequest"), .badRequest),
            (.error(401, "unauthorized"), .unauthorized),
        ]
        for (reply, expected) in cases {
            f.service.setHandler { _ in reply }
            do {
                _ = try await f.client.upload(SealedSnapshot(grantID: grant, seq: 1, blob: Data([1])))
                XCTFail("expected \(expected)")
            } catch let error as SyncClientError {
                XCTAssertEqual(error, expected)
            }
        }
    }

    func testAClockSkewAnswerIsReportedUntilTheNextOtherAnswer() async throws {
        let f = try SyncClientFixture(self)
        _ = try await f.client.ensureAccount()
        let updates = Recorder(await f.client.clockStatusUpdates())
        f.service.setHandler { _ in .error(401, "clockSkew") }
        do {
            _ = try await f.client.fetchSnapshot(grant: GrantID(rawValue: UUID().uuidString), ifNoneMatch: nil)
            XCTFail("expected a throw")
        } catch let error as SyncClientError {
            XCTAssertEqual(error, .clockSkew)
            XCTAssertTrue(error.isRetryable)
        }
        let skewed = await f.client.clockLooksWrong
        XCTAssertTrue(skewed)

        f.service.setHandler { _ in .noContent }
        _ = try await f.client.fetchSnapshot(grant: GrantID(rawValue: UUID().uuidString), ifNoneMatch: nil)
        let fixed = await f.client.clockLooksWrong
        XCTAssertFalse(fixed)
        let third = try await updates.value(number: 3)
        XCTAssertFalse(third)
        let values = await updates.values
        XCTAssertEqual(values, [false, true, false])
        await updates.stop()
    }

    // MARK: Account delete

    func testDeleteAccountNeedsOnlyTheSigningKey() async throws {
        let f = try SyncClientFixture(self)
        _ = try await f.client.ensureAccount()
        // Delete everything's local cleanup keeps only the signing key.
        try f.test.secrets.removeData(for: SecretAccount.identityAgreementKey)
        let outcome = try await f.client.deleteAccount()
        XCTAssertEqual(outcome, .deleted)
        let request = try XCTUnwrap(f.service.requests.last)
        XCTAssertEqual(request.line, "DELETE /account")
        XCTAssertTrue(request.body.isEmpty)

        try f.test.secrets.removeData(for: SecretAccount.identitySigningKey)
        let count = f.service.requests.count
        let none = try await f.client.deleteAccount()
        XCTAssertEqual(none, .alreadyGone)
        XCTAssertEqual(f.service.requests.count, count, "nothing to sign with, nothing sent")
    }

    func testCallsWithoutAnAccountThrowBeforeSendingAnything() async throws {
        let f = try SyncClientFixture(self)
        do {
            _ = try await f.client.upload(SealedSnapshot(grantID: GrantID(rawValue: UUID().uuidString), seq: 1,
                                                         blob: Data([1])))
            XCTFail("expected a throw")
        } catch SyncClientError.noAccount {}
        XCTAssertTrue(f.service.requests.isEmpty)
    }

    // MARK: The poll at app open (docs/end-of-cycle-checks.md)

    func testAnAcceptedRedeemIsRecordedAndADroppedCodeClearsIt() async throws {
        let f = try SyncClientFixture(self)
        let id = try recipientInvite(f)
        _ = try await f.client.redeem(id, displayName: "Alex")
        XCTAssertEqual(try f.invites.invite(id)?.redeemAccepted, true)
        XCTAssertEqual(try f.invites.secret(for: id)?.displayName, "Alex", "kept to send the redeem again")

        f.service.setHandler { $0.method == "GET" ? .inviteUnavailable : .noContent }
        let status = try await f.client.pollInvite(id)
        XCTAssertEqual(status, .recipient(.couldNotConnectYet))
        XCTAssertEqual(try f.invites.invite(id)?.redeemAccepted, false)
        XCTAssertEqual(try f.invites.secret(for: id), InviteSecret(token: Data(0..<16), code: nil, displayName: "Alex"))
    }

    func testAtAppOpenAnInviteWithAnAcceptedRedeemIsPolled() async throws {
        let f = try SyncClientFixture(self)
        let id = try recipientInvite(f)
        _ = try await f.client.redeem(id, displayName: "Alex")
        let before = f.service.requests.count
        f.service.setHandler { $0.method == "GET" ? .json(200, ["state": "bound"]) : .noContent }

        let results = try await f.client.pollOpenInvites()
        XCTAssertEqual(try results.first?.result.get(), .recipient(.waitingForApproval))
        XCTAssertEqual(Array(f.service.lines[before...]), ["GET /invites/\(id.uuidString.lowercased())"])
    }

    func testAtAppOpenARedeemThatNeverReachedTheServiceIsSentAgainNotPolled() async throws {
        let f = try SyncClientFixture(self)
        let id = try recipientInvite(f)
        // The redeem was sent offline: every attempt failed, so none was accepted.
        f.service.setHandler { $0.path.hasSuffix("/redeem") ? .timeout : .noContent }
        do {
            _ = try await f.client.redeem(id, displayName: "Alex")
            XCTFail("expected a throw")
        } catch SyncClientError.retryable {}
        XCTAssertEqual(try f.invites.invite(id)?.redeemAccepted, false)

        // Back online at the next app open. A poll now would get the generic
        // invite error, because this phone is not bound to the invite.
        let wire = id.uuidString.lowercased()
        let before = f.service.requests.count
        f.service.setHandler { request in
            request.method == "GET" ? .json(200, ["state": "bound"]) : .noContent
        }
        let results = try await f.client.pollOpenInvites()
        XCTAssertEqual(try results.first?.result.get(), .recipient(.waitingForApproval))
        XCTAssertEqual(Array(f.service.lines[before...]), ["POST /invites/\(wire)/redeem", "GET /invites/\(wire)"])
        XCTAssertEqual(try f.invites.secret(for: id)?.code, "ABCD-EFGH", "the code is kept")
        XCTAssertEqual(try f.invites.invite(id)?.redeemAccepted, true)
        let keys = try recipient.keys(token: Data(0..<16), code: "ABCD-EFGH")
        let sealed = try XCTUnwrap(fromBase64url(f.service.requests("POST", "/invites/\(wire)/redeem").last?.json["sealedName"]))
        XCTAssertEqual(try ShareCrypto.openName(sealed, keys: keys, inviteId: id), "Alex", "the stored name is sent")
    }

    func testAtAppOpenAnInviteWithNoCodeWaitsAtCodeEntryAndSendsNothing() async throws {
        let f = try SyncClientFixture(self)
        let fresh = UUID()
        try f.invites.addRecipientInvite(fresh, token: Data(0..<16))
        let dropped = try recipientInvite(f, token: Data(16..<32))
        _ = try await f.client.redeem(dropped, displayName: "Alex")
        f.service.setHandler { $0.method == "GET" ? .inviteUnavailable : .noContent }
        _ = try await f.client.pollInvite(dropped)  // drops the code
        let before = f.service.requests.count

        let results = try await f.client.pollOpenInvites()
        XCTAssertEqual(results.count, 2)
        for (_, result) in results {
            XCTAssertEqual(try result.get(), .recipient(.awaitingCode))
            XCTAssertTrue(InvitePollResult.recipient(.awaitingCode).isFinal)
        }
        XCTAssertEqual(f.service.requests.count, before, "nothing sent")
    }

    func testAResentRedeemThatGetsTheGenericErrorEndsTheInvite() async throws {
        let f = try SyncClientFixture(self)
        let id = try recipientInvite(f)
        try f.invites.setDisplayName("Alex", for: id)
        f.service.setHandler { $0.path.hasSuffix("/redeem") ? .inviteUnavailable : .noContent }
        let status = try await f.client.pollInvite(id)
        XCTAssertEqual(status, .recipient(.unusable))
        XCTAssertNil(try f.invites.invite(id))
    }

    // MARK: Account delete without the database

    func testTheAccountDeleterNeedsNoDatabase() async throws {
        let service = StubService()
        let secrets = InMemorySecretStore()
        let deleter = SharingAccountDeleter(baseURL: service.baseURL, session: service.session(), secrets: secrets,
                                            clock: { SyncClientFixture.now })
        let none = try await deleter.deleteAccount()
        XCTAssertEqual(none, .alreadyGone)
        XCTAssertTrue(service.requests.isEmpty, "no key, nothing sent")

        let key = try SharingIdentity.loadOrCreate(in: secrets).signingKey
        try secrets.removeData(for: SecretAccount.identityAgreementKey)
        let deleted = try await deleter.deleteAccount()
        XCTAssertEqual(deleted, .deleted)
        let request = try XCTUnwrap(service.requests.last)
        XCTAssertEqual(request.line, "DELETE /account")
        XCTAssertTrue(request.body.isEmpty)
        let hash = SHA256.hash(data: Data()).map { String(format: "%02x", $0) }.joined()
        XCTAssertTrue(key.publicKey.isValidSignature(try XCTUnwrap(fromBase64url(request.headers["x-sig"])),
                                                     for: Data("DELETE\n/account\n1800000000\n\(hash)".utf8)))

        let cases: [(StubReply, SyncClientError)] = [
            (.timeout, .retryable(status: nil)), (.error(503, "internal"), .retryable(status: 503)),
            (.error(401, "clockSkew"), .clockSkew), (.error(401, "unauthorized"), .unauthorized),
        ]
        for (reply, expected) in cases {
            service.setHandler { _ in reply }
            do {
                _ = try await deleter.deleteAccount()
                XCTFail("expected \(expected)")
            } catch let error as SyncClientError {
                XCTAssertEqual(error, expected)
            }
        }
    }

    // MARK: App mode without a LogStore

    func testTheAppModeIsReadAndSavedWithoutALogStore() async throws {
        let test = try TestStore(self)
        let database = test.store.database
        XCTAssertEqual(try database.appModeRecord(), AppModeRecord(appMode: .tracker, onboardingFinished: false))
        XCTAssertFalse(try database.appModeRecord().isSaved, "a new install has no saved mode")

        try database.saveAppMode(.viewerOnly)
        XCTAssertEqual(try database.appModeRecord().appMode, .viewerOnly)
        XCTAssertTrue(try database.appModeRecord().isSaved)
        let settings = try await test.store.snapshot().settings
        XCTAssertEqual(settings.appMode, .viewerOnly, "the same column the LogStore reads")

        try database.saveAppMode(.tracker)
        try await test.store.updateSettings { $0.onboardingCompletedDay = day0 }
        XCTAssertEqual(try database.appModeRecord(), AppModeRecord(appMode: .tracker, onboardingFinished: true))
        XCTAssertTrue(try database.appModeRecord().isSaved)
    }

    /// Viewer-only mode's Settings stores the theme in the `settings` row,
    /// with no `LogStore`, and leaves the rest of the row as it was.
    func testTheSettingsRowIsReadAndWrittenWithoutALogStore() async throws {
        let test = try TestStore(self)
        let database = test.store.database
        try database.saveAppMode(.viewerOnly)
        try await test.writer.write { db in
            try db.execute(sql: "UPDATE settings SET stop_all_pending_since = ? WHERE id = 1",
                           arguments: [SyncClientFixture.now])
        }
        let record = SettingsRecordStore(database: database)
        var values = record.observe().makeAsyncIterator()
        let first = await values.next()
        XCTAssertNil(first?.themeId)

        try await record.update { $0.themeId = "moss" }
        let next = await values.next()
        XCTAssertEqual(next?.themeId, "moss")
        let stored = try await record.snapshot()
        XCTAssertEqual(stored.themeId, "moss")
        XCTAssertEqual(stored.appMode, .viewerOnly)
        let pending = try await test.writer.read { db in
            try Date.fetchOne(db, sql: "SELECT stop_all_pending_since FROM settings WHERE id = 1")
        }
        XCTAssertEqual(pending, SyncClientFixture.now)

        struct Refused: Error {}
        do {
            try await record.update { settings in
                settings.themeId = "sky"
                throw Refused()
            }
            XCTFail("expected the closure's error")
        } catch is Refused {}
        let unchanged = try await record.snapshot()
        XCTAssertEqual(unchanged.themeId, "moss")
    }

    func testTheInviteCodeUsesTheUnambiguousAlphabet() {
        XCTAssertEqual(InviteSecrets.codeAlphabet.count, 32)
        XCTAssertTrue(InviteSecrets.codeAlphabet.allSatisfy { !"01IO".contains($0) })
        var seen = Set<Character>()
        for _ in 0..<200 {
            let code = InviteSecrets.makeCode()
            XCTAssertEqual(code.count, 9)
            XCTAssertEqual(Array(code)[4], "-")
            XCTAssertEqual(ShareCrypto.normalizedInviteCode(code).count, 8)
            seen.formUnion(code.filter { $0 != "-" })
        }
        XCTAssertTrue(seen.isSubset(of: Set(InviteSecrets.codeAlphabet)))
        XCTAssertGreaterThan(seen.count, 28, "every symbol turns up")
        XCTAssertNotEqual(InviteSecrets.makeToken(), InviteSecrets.makeToken())
    }
}

/// Counts calls from any thread, from 1.
final class AttemptCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func next() -> Int {
        lock.withLock {
            count += 1
            return count
        }
    }
}

/// A mutable bind a stub handler reads.
final class BindBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: (bindMac: Data, sealedName: Data)

    init(_ value: (bindMac: Data, sealedName: Data)) { stored = value }

    var value: (bindMac: Data, sealedName: Data) {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

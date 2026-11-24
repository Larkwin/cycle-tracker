// RecipientInviteViewModel (task 8.9; design.md "Invite flow", "Viewer-only
// mode" and "Invite secrets"; Req 8.4, 8.17, 8.18). A fake `RecipientSharing`
// in place of the Sharing Service: no network.
import CycleCore
@testable import CycleFeatures
import CycleStore
import Foundation
import XCTest

@MainActor
final class RecipientInviteViewModelTests: XCTestCase {
    private let inviteID = UUID()

    // MARK: Where the screens start

    func testTheFirstScreenFollowsWhatTheInviteHasStored() {
        let sharing = FakeRecipientSharing(inviteID)
        XCTAssertEqual(RecipientInviteViewModel(inviteID: inviteID, sharing: sharing).step,
                       .enterCode(couldNotConnect: false), "a link just opened")

        sharing.secret = InviteSecret(token: Data(count: 16), code: nil, displayName: "Alex")
        let dropped = RecipientInviteViewModel(inviteID: inviteID, sharing: sharing)
        XCTAssertEqual(dropped.step, .enterCode(couldNotConnect: true), "a poll dropped the code: Couldn't connect yet")
        XCTAssertEqual(dropped.name, "Alex", "the name chosen before is offered again")

        sharing.secret = InviteSecret(token: Data(count: 16), code: "K7QM-2XRD", displayName: nil)
        XCTAssertEqual(RecipientInviteViewModel(inviteID: inviteID, sharing: sharing).step, .chooseName)

        sharing.secret = InviteSecret(token: Data(count: 16), code: "K7QM-2XRD", displayName: "Alex")
        let waiting = RecipientInviteViewModel(inviteID: inviteID, sharing: sharing)
        XCTAssertEqual(waiting.step, .waiting(checkCode: "4815"))
        XCTAssertTrue(waiting.isWaiting)

        sharing.invite = nil
        XCTAssertEqual(RecipientInviteViewModel(inviteID: inviteID, sharing: sharing).step, .unusable,
                       "the redeem or the grant key check ended it")
        sharing.inviteStatuses[inviteID] = .recipient(.connected(connectionID: UUID(), grantID: "g"))
        XCTAssertEqual(RecipientInviteViewModel(inviteID: inviteID, sharing: sharing).step, .connected)
    }

    // MARK: The code

    func testTheCodeFieldTakesOnlyTheInviteAlphabetAndShowsTwoGroups() {
        let model = RecipientInviteViewModel(inviteID: inviteID, sharing: FakeRecipientSharing(inviteID))
        model.editCode("k7q")
        XCTAssertEqual(model.code, "K7Q")
        XCTAssertFalse(model.canContinueWithCode)
        model.editCode("k7qm 2x-rd")
        XCTAssertEqual(model.code, "K7QM-2XRD")
        XCTAssertTrue(model.canContinueWithCode)
        model.editCode("K7QM-2XRDZZ")
        XCTAssertEqual(model.code, "K7QM-2XRD", "at most 8 symbols")
        model.editCode("O0I1K7QM")
        XCTAssertEqual(model.code, "K7QM", "0, 1, I and O are never in a code")
        model.continueWithCode()
        XCTAssertEqual(model.step, .enterCode(couldNotConnect: false), "needs all 8")
    }

    // MARK: The display name

    func testTheNameStopsAtFortyCharactersAndAtTheSealedNamesBytes() throws {
        let model = RecipientInviteViewModel(inviteID: inviteID, sharing: FakeRecipientSharing(inviteID))
        model.editName(String(repeating: "a", count: 41))
        XCTAssertEqual(model.name.count, 40)
        model.editName(String(repeating: "🌻", count: 45))
        XCTAssertEqual(model.name, String(repeating: "🌻", count: 40), "characters, not bytes, at first")

        // Characters with many combining marks: 40 of them would be far more
        // than 1,020 bytes.
        let heavy = "e" + String(repeating: "\u{0301}", count: 30)
        model.editName(String(repeating: heavy, count: 40))
        XCTAssertLessThanOrEqual(model.name.utf8.count, ViewerDisplayName.maximumBytes)
        XCTAssertGreaterThan(model.name.utf8.count, ViewerDisplayName.maximumBytes - heavy.utf8.count)
        XCTAssertEqual(ViewerDisplayName.maximumCharacters, 40)
        XCTAssertEqual(ViewerDisplayName.maximumBytes, 1020)
    }

    /// The byte limit is what a sealed name can hold: four 256-byte buckets.
    func testANameAtTheByteLimitSealsIntoFourBuckets() throws {
        let keys = try ShareCrypto.deriveInviteKeys(token: Data(count: 16), code: "K7QM-2XRD", iterations: 1000)
        let atLimit = String(repeating: "a", count: ViewerDisplayName.maximumBytes)
        let overhead = try ShareCrypto.sealName("", keys: keys, inviteId: inviteID).count - ShareCrypto.nameBucketSize
        let sealed = try ShareCrypto.sealName(atLimit, keys: keys, inviteId: inviteID)
        XCTAssertEqual(sealed.count, 4 * ShareCrypto.nameBucketSize + overhead)
        let over = try ShareCrypto.sealName(atLimit + "a", keys: keys, inviteId: inviteID)
        XCTAssertEqual(over.count, 5 * ShareCrypto.nameBucketSize + overhead, "one more byte needs a fifth")
    }

    // MARK: Sending

    func testSendingStoresTheCodeAndTrimmedNameFirstThenWaitsWithTheCheckCode() async {
        let sharing = FakeRecipientSharing(inviteID)
        sharing.redeemAnswer = .success(.accepted(checkCode: "2604"))
        let model = RecipientInviteViewModel(inviteID: inviteID, sharing: sharing)
        model.editCode("K7QM2XRD")
        model.continueWithCode()
        XCTAssertEqual(model.step, .chooseName)
        XCTAssertFalse(model.canSend)
        model.editName("   ")
        XCTAssertFalse(model.canSend, "nothing but spaces")
        model.editName("  Alex  ")

        await model.send()

        XCTAssertEqual(sharing.calls, ["store K7QM-2XRD Alex", "redeem Alex"])
        XCTAssertEqual(model.step, .waiting(checkCode: "2604"))
        XCTAssertFalse(model.notReached)
        XCTAssertEqual(model.name, "Alex")
    }

    func testARedeemThatGetsTheGenericErrorEndsAtThisInviteCantBeUsed() async {
        let sharing = FakeRecipientSharing(inviteID)
        sharing.redeemAnswer = .success(.unusable)
        let model = ready(sharing)
        await model.send()
        XCTAssertEqual(model.step, .unusable)
    }

    func testARedeemThatNeverReachedTheServiceWaitsAndSaysTheAppKeepsTrying() async {
        let sharing = FakeRecipientSharing(inviteID)
        sharing.redeemAnswer = .failure(SyncClientError.retryable(status: nil))
        let model = ready(sharing)
        await model.send()
        XCTAssertEqual(model.step, .waiting(checkCode: "4815"), "the check code comes from this phone's keys")
        XCTAssertTrue(model.notReached)
        XCTAssertEqual(sharing.calls.first, "store K7QM-2XRD Alex", "stored, so it is sent again")
    }

    func testARefusedRedeemOrAStoreThatFailsStaysOnTheName() async {
        let sharing = FakeRecipientSharing(inviteID)
        sharing.redeemAnswer = .failure(SyncClientError.badRequest)
        let refused = ready(sharing)
        await refused.send()
        XCTAssertEqual(refused.step, .chooseName)
        XCTAssertTrue(refused.failed)

        let lockedSharing = FakeRecipientSharing(inviteID)
        lockedSharing.storeFails = true
        let locked = ready(lockedSharing)
        await locked.send()
        XCTAssertEqual(locked.step, .chooseName)
        XCTAssertTrue(locked.failed)
        XCTAssertEqual(lockedSharing.calls, [], "nothing is sent when it couldn't be stored")
    }

    // MARK: Waiting

    func testWaitingFollowsThePollsUntilConnected() async {
        let sharing = FakeRecipientSharing(inviteID)
        sharing.secret = InviteSecret(token: Data(count: 16), code: "K7QM-2XRD", displayName: "Alex")
        sharing.watchResults = [.failure(SyncClientError.retryable(status: nil))]
        let model = RecipientInviteViewModel(inviteID: inviteID, sharing: sharing)
        await model.watch()
        XCTAssertTrue(model.notReached, "a poll that failed: the app keeps trying")
        XCTAssertEqual(model.step, .waiting(checkCode: "4815"))

        sharing.watchResults = [
            .success(.recipient(.waitingForApproval)),
            .success(.recipient(.connected(connectionID: UUID(), grantID: "g"))),
        ]
        await model.watch()
        XCTAssertFalse(model.notReached)
        XCTAssertEqual(model.step, .connected)
        XCTAssertEqual(sharing.watched, [inviteID, inviteID])
    }

    /// After a rejected bind: "Couldn't connect yet", code entry again with
    /// the code gone and the name kept. The screen doesn't say the code was
    /// wrong (that is the copy's job; here, nothing marks it wrong).
    func testCouldNotConnectYetAsksForTheCodeAgainAndKeepsTheName() async {
        let sharing = FakeRecipientSharing(inviteID)
        sharing.secret = InviteSecret(token: Data(count: 16), code: "K7QM-2XRD", displayName: "Alex")
        sharing.watchResults = [.success(.recipient(.couldNotConnectYet))]
        let model = RecipientInviteViewModel(inviteID: inviteID, sharing: sharing)
        await model.watch()
        XCTAssertEqual(model.step, .enterCode(couldNotConnect: true))
        XCTAssertEqual(model.code, "")
        XCTAssertEqual(model.name, "Alex")
        XCTAssertFalse(model.failed)

        model.editCode("WXYZ2345")
        model.continueWithCode()
        model.backToCode()
        XCTAssertEqual(model.step, .enterCode(couldNotConnect: true), "Back keeps the message")
        model.continueWithCode()
        sharing.redeemAnswer = .success(.accepted(checkCode: "4815"))
        await model.send()
        XCTAssertEqual(sharing.calls, ["store WXYZ-2345 Alex", "redeem Alex"])
        XCTAssertEqual(model.step, .waiting(checkCode: "4815"))
    }

    func testAFailedGrantKeyCheckEndsAtThisInviteCantBeUsed() async {
        let sharing = FakeRecipientSharing(inviteID)
        sharing.secret = InviteSecret(token: Data(count: 16), code: "K7QM-2XRD", displayName: "Alex")
        sharing.watchResults = [.success(.recipient(.unusable))]
        let model = RecipientInviteViewModel(inviteID: inviteID, sharing: sharing)
        await model.watch()
        XCTAssertEqual(model.step, .unusable)
    }

    func testWatchingDoesNothingOutsideTheWaitingScreen() async {
        let sharing = FakeRecipientSharing(inviteID)
        let model = RecipientInviteViewModel(inviteID: inviteID, sharing: sharing)
        await model.watch()
        XCTAssertEqual(sharing.watched, [])
    }

    // MARK: Helpers

    /// On the name screen with a full code and the name "Alex".
    private func ready(_ sharing: FakeRecipientSharing) -> RecipientInviteViewModel {
        let model = RecipientInviteViewModel(inviteID: inviteID, sharing: sharing)
        model.editCode("K7QM-2XRD")
        model.continueWithCode()
        model.editName("Alex")
        return model
    }
}

/// Stands in for `SharingSession` on the recipient's phone.
@MainActor
final class FakeRecipientSharing: RecipientSharing {
    struct Locked: Error {}

    var inviteStatuses: [UUID: InvitePollResult] = [:]
    var invite: OpenInvite?
    var secret: InviteSecret?
    var storeFails = false
    var redeemAnswer: Result<RedeemOutcome, any Error> = .success(.accepted(checkCode: "4815"))
    var checkCode: String? = "4815"
    /// What `watch` yields, in order, before it finishes.
    var watchResults: [Result<InvitePollResult, any Error>] = []

    private(set) var calls: [String] = []
    private(set) var watched: [UUID] = []

    init(_ inviteID: UUID) {
        invite = OpenInvite(id: inviteID, role: .recipient, memberID: nil)
        secret = InviteSecret(token: Data(count: 16), code: nil)
    }

    func openInvite(_ inviteID: UUID) throws -> OpenInvite? { invite }
    func inviteSecret(_ inviteID: UUID) throws -> InviteSecret? { secret }

    func storeCode(_ code: String, displayName: String, for inviteID: UUID) throws {
        if storeFails { throw Locked() }
        calls.append("store \(code) \(displayName)")
        secret = InviteSecret(token: secret?.token ?? Data(count: 16), code: code, displayName: displayName)
    }

    func redeem(_ inviteID: UUID, displayName: String) async throws -> RedeemOutcome {
        calls.append("redeem \(displayName)")
        return try redeemAnswer.get()
    }

    func checkCode(for inviteID: UUID) throws -> String? { checkCode }

    func watch(_ inviteID: UUID) -> AsyncStream<Result<InvitePollResult, any Error>> {
        watched.append(inviteID)
        let results = watchResults
        return AsyncStream { continuation in
            for result in results { continuation.yield(result) }
            continuation.finish()
        }
    }
}

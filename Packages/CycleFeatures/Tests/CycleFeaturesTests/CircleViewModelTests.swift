// CircleViewModel (task 8.8; design.md "Circle", "Add a person", "Preview",
// "Invite", "Invite flow", "Repeated writes" and Error Handling; Req 8.1 to
// 8.9, 8.15 to 8.18). A real store on a temporary database, and a fake
// `CircleSharing` in place of the Sharing Service: no network. The last test
// runs the real composition against a fake service behind a URLProtocol.
import CryptoKit
import CycleCore
@testable import CycleFeatures
import CycleStore
import Foundation
import XCTest

@MainActor
final class CircleViewModelTests: XCTestCase {
    private static let today = LocalDayCalendar.day(year: 2026, month: 11, day: 16)

    // MARK: Add a person and the invite

    func testAddingAPersonStartsWithEverySwitchOffAndMakesTheirInvite() async throws {
        let h = try await CircleHarness(self)
        h.model.startDraft()
        XCTAssertEqual(h.model.draft.categories, [], "everything starts off (Req 8.6)")
        XCTAssertFalse(h.model.draft.canCreate)
        h.model.editDraftLabel(" \n")
        let refused = await h.model.createInvite()
        XCTAssertNil(refused, "a blank label makes nothing")
        XCTAssertEqual(h.sharing.calls, [])

        h.model.editDraftLabel("Sam, my sibling ✨")
        let made = await h.model.createInvite()
        let invite = try XCTUnwrap(made)

        XCTAssertEqual(invite.label, "Sam, my sibling ✨")
        XCTAssertEqual(invite.code, FakeCircleSharing.code)
        XCTAssertEqual(invite.codeGroups, ["K7QM", "2XRD"])
        XCTAssertEqual(InviteLink(url: invite.link, host: FakeCircleSharing.host),
                       InviteLink(inviteID: invite.inviteID, token: FakeCircleSharing.token))
        let circle = try await h.store.snapshot().circle
        XCTAssertEqual(circle, [CircleMember(id: invite.memberID, label: "Sam, my sibling ✨", status: .invited)])
        XCTAssertEqual(h.sharing.calls, ["create \(invite.memberID)"])
        try await waitUntil("the person to show") { h.model.content?.people.count == 1 }
        XCTAssertEqual(h.model.content?.person(invite.memberID)?.status, .invited)
        XCTAssertEqual(h.model.invite(for: invite.memberID), invite, "Show the link and code")
    }

    func testTheSwitchesSetOnAddAPersonAreStoredWithThem() async throws {
        let h = try await CircleHarness(self)
        h.model.startDraft()
        h.model.editDraftLabel("Robin")
        h.model.setDraftCategory(.bleedDays, on: true)
        h.model.setDraftCategory(.notes, on: true)
        h.model.setDraftCategory(.notes, on: false)
        h.model.setDraftCategory(.cycleAndPrediction, on: true)
        let made = await h.model.createInvite()
        let invite = try XCTUnwrap(made)
        let circle = try await h.store.snapshot().circle
        XCTAssertEqual(circle.first { $0.id == invite.memberID }?.categories, [.bleedDays, .cycleAndPrediction])
    }

    /// An invite that didn't go out is not polled, because the service would
    /// end it, and "Try again" sends the same one, for the same person.
    func testAnInviteThatWasNotSentOffersTryAgainAndIsNotPolled() async throws {
        let h = try await CircleHarness(self)
        h.sharing.createError = FakeCircleSharing.Offline()
        h.model.startDraft()
        h.model.editDraftLabel("Sam")
        let none = await h.model.createInvite()
        XCTAssertNil(none)
        let memberID = try XCTUnwrap(h.model.draft.memberID)
        XCTAssertEqual(h.model.failure, .couldNotReach(memberID: memberID))
        try await waitUntil("the person to show") { h.model.content?.person(memberID) != nil }
        XCTAssertEqual(h.model.content?.person(memberID)?.status, .inviteNotSent)
        XCTAssertNil(h.model.invite(for: memberID), "no link for an invite that isn't out")

        await h.model.pollOnce()
        XCTAssertEqual(h.sharing.polls, [], "not polled")

        h.sharing.createError = nil
        let made = await h.model.createInvite()
        let invite = try XCTUnwrap(made)
        XCTAssertEqual(invite.memberID, memberID)
        XCTAssertEqual(h.sharing.calls, ["create \(memberID)", "resend \(invite.inviteID)"])
        let circle = try await h.store.snapshot().circle
        XCTAssertEqual(circle.map(\.id), [memberID], "added once")
        XCTAssertEqual(h.model.content?.person(memberID)?.status, .invited)
        XCTAssertNil(h.model.failure)
    }

    func testAnInviteThatFailedBeforeItWasStoredAlsoOffersTryAgain() async throws {
        let h = try await CircleHarness(self)
        h.sharing.createError = FakeCircleSharing.Offline()
        h.sharing.createStoresInvite = false
        h.model.startDraft()
        h.model.editDraftLabel("Sam")
        _ = await h.model.createInvite()
        let memberID = try XCTUnwrap(h.model.draft.memberID)
        try await waitUntil("the person to show") { h.model.content?.person(memberID) != nil }
        XCTAssertEqual(h.model.content?.person(memberID)?.status, .inviteNotSent)

        h.sharing.createError = nil
        let made = await h.model.sendInvite(for: memberID)
        let invite = try XCTUnwrap(made)
        XCTAssertEqual(h.sharing.calls, ["create \(memberID)", "create \(memberID)"])
        XCTAssertEqual(h.model.content?.person(memberID)?.status, .invited)
        XCTAssertEqual(h.model.invite(for: memberID), invite)
    }

    // MARK: Preview (Req 8.8)

    func testThePreviewIsTheUploadsProjection() async throws {
        let h = try await CircleHarness(self)
        try await h.store.setBleed(Self.today - 2, flow: .light)
        _ = try await h.store.addNote(day: Self.today - 1, text: "Just for me")
        try await waitUntil("the store's value") { h.model.preview(categories: [.bleedDays])?[.bleedDays] != .empty }
        let log = try await h.store.snapshot()

        for categories: Set<ShareCategory> in [[], [.bleedDays], [.notes], Set(ShareCategory.allCases)] {
            XCTAssertEqual(h.model.preview(categories: categories),
                           ShareProjection.snapshot(categories: categories, in: log, today: Self.today))
        }
        let nothing = try XCTUnwrap(h.model.preview(categories: []))
        XCTAssertTrue(ShareCategory.allCases.allSatisfy { nothing[$0] == .empty }, "nothing is shared by default")
        XCTAssertEqual(h.model.preview(categories: [.notes])?[.notes], .empty, "a private note stays private")
    }

    // MARK: Switches (Req 8.5)

    func testASwitchSavesOnTapAndShowsAtOnce() async throws {
        let h = try await CircleHarness(self)
        let (memberID, _) = try await h.addInvited("Sam")

        h.gate.hold("setCircleCategories")
        let tap = Task { await h.model.setCategory(.notes, on: true, for: memberID) }
        try await waitUntil("the write to wait") { h.gate.heldCount == 1 }
        XCTAssertEqual(h.model.content?.person(memberID)?.categories, [.notes], "shown before it is stored")
        h.gate.release()
        await tap.value
        let stored = try await h.store.snapshot().circle.first?.categories
        XCTAssertEqual(stored, [.notes])
        try await waitUntil("the store's value") { h.model.content?.person(memberID)?.savedCount == 1 }
        XCTAssertEqual(h.model.content?.person(memberID)?.categories, [.notes])

        h.gate.failNext("setCircleCategories")
        await h.model.setCategory(.bleedDays, on: true, for: memberID)
        XCTAssertEqual(h.model.failure, .couldNotSave(memberID: memberID))
        XCTAssertEqual(h.model.content?.person(memberID)?.categories, [.notes], "back to what is stored")
    }

    // MARK: The approval card (Req 8.17, 8.18)

    func testTheApprovalCardShowsOnceTheBindCheckedAndWaitsForTheOwner() async throws {
        let h = try await CircleHarness(self)
        let (memberID, inviteID) = try await h.addInvited("Sam")
        await h.model.pollOnce()
        XCTAssertEqual(h.sharing.polls, [inviteID])
        XCTAssertEqual(h.model.content?.person(memberID)?.status, .invited)
        XCTAssertEqual(h.model.content?.requests, [])

        let bind = Self.bind(inviteID)
        h.sharing.pollAnswers[inviteID] = .success(.awaitingApproval(bind))
        await h.model.pollOnce()
        XCTAssertEqual(h.model.content?.person(memberID)?.status, .awaitingApproval(bind))
        XCTAssertEqual(h.model.content?.requests.map(\.id), [memberID])

        await h.model.pollOnce()
        XCTAssertEqual(h.sharing.polls, [inviteID, inviteID], "not polled again until the owner acts")
    }

    func testBeforeAnyPollTheCircleShowsWhatThePollAtAppOpenFound() async throws {
        let h = try await CircleHarness(self)
        let (memberID, inviteID) = try await h.addInvited("Sam")
        let bind = Self.bind(inviteID)
        h.sharing.inviteStatuses[inviteID] = .owner(.awaitingApproval(bind))
        XCTAssertEqual(h.model.content?.person(memberID)?.status, .awaitingApproval(bind))
        XCTAssertEqual(h.sharing.polls, [])
    }

    /// docs/end-of-cycle-checks.md, "A retried approve must reuse its grant
    /// id": the id is stored with the person before the first approve is sent,
    /// and every retry, also after a relaunch, sends the same one.
    func testApproveStoresTheGrantIdFirstAndEveryRetrySendsTheSameOne() async throws {
        let h = try await CircleHarness(self)
        let (memberID, inviteID) = try await h.addInvited("Sam")
        try await h.store.updateSettings { $0.name = "Alex"; $0.pronouns = "they/them"; $0.periodWord = "visitor" }
        let bind = Self.bind(inviteID)
        h.sharing.inviteStatuses[inviteID] = .owner(.awaitingApproval(bind))
        let seen = MembersSeen()
        let store = h.store
        h.sharing.onApprove = { _ in seen.values.append(try? await store.snapshot().circle.first) }
        h.sharing.approveAnswers = [.failure(SyncClientError.retryable(status: nil))]
        try await waitUntil("the settings") { h.model.content?.lexicon.word == "visitor" }

        await h.model.approve(memberID)

        let grant = try XCTUnwrap(h.sharing.approvals.first?.grant)
        let atSend = try XCTUnwrap(seen.values.first ?? nil)
        XCTAssertEqual(atSend.grantID, grant, "stored before it was sent")
        XCTAssertEqual(atSend.grantBindMac, bind.bindMac)
        XCTAssertEqual(atSend.status, .bound)
        XCTAssertEqual(h.model.failure, .couldNotReach(memberID: memberID))
        XCTAssertEqual(h.model.content?.person(memberID)?.status, .awaitingApproval(bind), "the card stays")
        XCTAssertEqual(h.sharing.approvals.first?.owner,
                       OwnerDisplay(name: "Alex", pronouns: "they/them", lexicon: Lexicon(periodWord: "visitor")))

        // A relaunch reads the stored id.
        let again = try await h.relaunched()
        await again.approve(memberID)
        XCTAssertEqual(h.sharing.approvals.map(\.grant), [grant, grant])
        XCTAssertEqual(h.sharing.approvals.map(\.bind), [bind, bind])
        let member = try await h.store.snapshot().circle.first
        XCTAssertEqual(member?.status, .active)
        XCTAssertEqual(member?.grantID, grant)
        XCTAssertEqual(h.sharing.flushes, 1, "the first full copy goes out at once")
        try await waitUntil("the store's value") { again.content?.person(memberID)?.status == .active }
        XCTAssertNil(again.failure)
        XCTAssertEqual(h.sharing.discarded, [])
    }

    func testANewBindGetsANewGrantId() async throws {
        let h = try await CircleHarness(self)
        let (memberID, inviteID) = try await h.addInvited("Sam")
        let first = Self.bind(inviteID)
        h.sharing.inviteStatuses[inviteID] = .owner(.awaitingApproval(first))
        h.sharing.approveAnswers = [.failure(SyncClientError.retryable(status: nil))]
        await h.model.approve(memberID)
        let old = try XCTUnwrap(h.sharing.approvals.first?.grant)

        let second = Self.bind(inviteID, mac: 9)
        h.sharing.inviteStatuses[inviteID] = .owner(.awaitingApproval(second))
        try await waitUntil("the stored grant") { h.model.content != nil }
        await h.model.approve(memberID)

        let new = try XCTUnwrap(h.sharing.approvals.last?.grant)
        XCTAssertNotEqual(new, old)
        XCTAssertEqual(h.sharing.approvals.last?.bind, second)
        XCTAssertEqual(h.sharing.discarded, [old], "the first bind's key goes")
        let member = try await h.store.snapshot().circle.first
        XCTAssertEqual(member?.grantID, new)
        XCTAssertEqual(member?.grantBindMac, second.bindMac)
    }

    func testAnApproveThatGetsTheGenericErrorEndsTheInviteAndANewOneCanBeMade() async throws {
        let h = try await CircleHarness(self)
        let (memberID, inviteID) = try await h.addInvited("Sam")
        h.sharing.inviteStatuses[inviteID] = .owner(.awaitingApproval(Self.bind(inviteID)))
        h.sharing.approveAnswers = [.success(.unavailable)]

        await h.model.approve(memberID)

        let member = try await h.store.snapshot().circle.first
        XCTAssertEqual(member?.status, .invited)
        XCTAssertNil(member?.grantID)
        XCTAssertNil(member?.grantBindMac)
        try await waitUntil("the store's value") { h.model.content?.person(memberID)?.status == .inviteEnded }

        let made = await h.model.sendInvite(for: memberID)

        let invite = try XCTUnwrap(made)
        XCTAssertNotEqual(invite.inviteID, inviteID)
        XCTAssertEqual(h.model.content?.person(memberID)?.status, .invited)
    }

    func testDuplicateIdClearsTheGrantSoTheNextTapMakesANewOne() async throws {
        let h = try await CircleHarness(self)
        let (memberID, inviteID) = try await h.addInvited("Sam")
        h.sharing.inviteStatuses[inviteID] = .owner(.awaitingApproval(Self.bind(inviteID)))
        h.sharing.approveAnswers = [.failure(SyncClientError.duplicateId)]

        await h.model.approve(memberID)
        XCTAssertEqual(h.model.failure, .couldNotReach(memberID: memberID))
        let cleared = try await h.store.snapshot().circle.first
        XCTAssertNil(cleared?.grantID)
        XCTAssertEqual(cleared?.status, .invited)

        try await waitUntil("the store's value") { h.model.content != nil }
        await h.model.approve(memberID)
        let grants = h.sharing.approvals.map(\.grant)
        XCTAssertEqual(grants.count, 2)
        XCTAssertNotEqual(grants[0], grants[1])
    }

    /// An approve whose answer never arrived: the poll finds the invite active,
    /// and the person becomes active with the grant they stored.
    func testAPollThatFindsTheInviteApprovedMakesThePersonActive() async throws {
        let h = try await CircleHarness(self)
        let (memberID, inviteID) = try await h.addInvited("Sam")
        h.sharing.inviteStatuses[inviteID] = .owner(.awaitingApproval(Self.bind(inviteID)))
        h.sharing.approveAnswers = [.failure(SyncClientError.retryable(status: nil))]
        await h.model.approve(memberID)
        let grant = try XCTUnwrap(h.sharing.approvals.first?.grant)

        // The app opens again; its poll found the invite active.
        h.sharing.inviteStatuses[inviteID] = .owner(.approved)
        h.sharing.pollAnswers[inviteID] = .success(.approved)
        let again = try await h.relaunched()
        await again.pollOnce()

        let member = try await h.store.snapshot().circle.first
        XCTAssertEqual(member?.status, .active)
        XCTAssertEqual(member?.grantID, grant)
        XCTAssertTrue(h.sharing.calls.contains("approvedElsewhere \(inviteID)"))
        XCTAssertEqual(try h.sharing.ownerInvites(), [], "its secrets are gone")
        XCTAssertEqual(h.sharing.flushes, 1)
        try await waitUntil("the store's value") { again.content?.person(memberID)?.status == .active }
    }

    func testDeclineEndsTheInviteAtOnceAndKeepsThePerson() async throws {
        let h = try await CircleHarness(self)
        let (memberID, inviteID) = try await h.addInvited("Sam")
        h.sharing.inviteStatuses[inviteID] = .owner(.awaitingApproval(Self.bind(inviteID)))

        h.sharing.declineAnswer = .failure(FakeCircleSharing.Offline())
        await h.model.decline(memberID)
        XCTAssertEqual(h.model.failure, .couldNotReach(memberID: memberID))
        XCTAssertEqual(h.model.content?.person(memberID)?.status, .awaitingApproval(Self.bind(inviteID)),
                       "not sent: the card stays")

        h.sharing.declineAnswer = .success(.done)
        await h.model.decline(memberID)
        XCTAssertEqual(h.sharing.calls.filter { $0.hasPrefix("decline") }, ["decline \(inviteID)", "decline \(inviteID)"])
        XCTAssertEqual(h.model.content?.person(memberID)?.status, .inviteEnded)
        let circle = try await h.store.snapshot().circle
        XCTAssertEqual(circle.map(\.id), [memberID], "the person stays, so a new invite can be made")
    }

    // MARK: A bind that fails the check

    func testABindThatFailsTheCheckIsRejectedWithItsBindMac() async throws {
        let h = try await CircleHarness(self)
        let (memberID, inviteID) = try await h.addInvited("Sam")
        let mac = Data(repeating: 5, count: 32)
        h.sharing.pollAnswers[inviteID] = .success(.bindFailedCheck(bindMac: mac))
        await h.model.pollOnce()
        XCTAssertEqual(h.model.content?.person(memberID)?.status, .couldNotConfirm(inviteID: inviteID, bindMac: mac))
        XCTAssertEqual(h.model.content?.requests.map(\.id), [memberID])
        XCTAssertTrue(h.sharing.rejected.isEmpty, "nothing is sent until the owner rejects")

        h.sharing.pollAnswers[inviteID] = .success(.waitingForRedeem)
        await h.model.reject(memberID)
        XCTAssertEqual(h.sharing.rejected.map(\.bindMac), [mac])
        XCTAssertEqual(h.model.content?.person(memberID)?.status, .invited)
        await h.model.pollOnce()
        XCTAssertEqual(h.sharing.polls, [inviteID, inviteID], "polled again after the reject")
    }

    /// A reject that gets the generic invite error keeps the invite, and the
    /// next poll decides. After the third rejected bind, that poll finds the
    /// invite dead and the owner is told to make a new one.
    func testARejectThatGetsTheGenericErrorKeepsTheInviteAndTheNextPollDecides() async throws {
        let h = try await CircleHarness(self)
        let (memberID, inviteID) = try await h.addInvited("Sam")
        h.sharing.inviteStatuses[inviteID] = .owner(.bindFailedCheck(bindMac: Data(repeating: 5, count: 32)))
        h.sharing.rejectAnswer = .success(.unavailable)

        await h.model.reject(memberID)
        XCTAssertEqual(try h.sharing.ownerInvites().map(\.id), [inviteID], "the secrets stay")
        XCTAssertEqual(h.model.content?.person(memberID)?.status, .invited)
        XCTAssertNil(h.model.failure)

        h.sharing.pollAnswers[inviteID] = .success(.unavailable)
        await h.model.pollOnce()
        XCTAssertEqual(h.model.content?.person(memberID)?.status, .inviteEnded)
    }

    // MARK: Removing (Req 8.9, 8.15, 8.16)

    func testRemovingSomeoneWithAGrantEndsItOnTheServiceFirst() async throws {
        let h = try await CircleHarness(self)
        let (memberID, grant) = try await h.addActive("Sam")

        h.sharing.removeGrantError = FakeCircleSharing.Offline()
        let refused = await h.model.remove(memberID)
        XCTAssertFalse(refused)
        XCTAssertEqual(h.model.failure, .couldNotReach(memberID: memberID))
        var circle = try await h.store.snapshot().circle
        XCTAssertEqual(circle.map(\.id), [memberID], "kept until the service answered")
        XCTAssertEqual(h.sharing.discarded, [])

        h.sharing.removeGrantError = nil
        let removed = await h.model.remove(memberID)
        XCTAssertTrue(removed)
        circle = try await h.store.snapshot().circle
        XCTAssertEqual(circle, [])
        XCTAssertEqual(h.sharing.removedGrants, [grant, grant])
        XCTAssertEqual(h.sharing.discarded, [grant])
    }

    func testRemovingSomeoneOnlyInvitedDeclinesWhenItCanAndForgetsTheInvite() async throws {
        let h = try await CircleHarness(self)
        let (memberID, inviteID) = try await h.addInvited("Sam")
        h.sharing.declineAnswer = .failure(FakeCircleSharing.Offline())

        let removed = await h.model.remove(memberID)

        XCTAssertTrue(removed, "offline too")
        XCTAssertEqual(h.sharing.calls.suffix(2), ["decline \(inviteID)", "forget \(inviteID)"])
        XCTAssertEqual(try h.sharing.ownerInvites(), [])
        XCTAssertEqual(h.sharing.removedGrants, [])
        let circle = try await h.store.snapshot().circle
        XCTAssertEqual(circle, [])
    }

    func testStopAllSharingRemovesEveryoneAndResendsUntilItIsConfirmed() async throws {
        let h = try await CircleHarness(self)
        let (active, grant) = try await h.addActive("Sam")
        let (invited, inviteID) = try await h.addInvited("Robin")
        h.sharing.stopAllError = FakeCircleSharing.Offline()

        let stopped = await h.model.stopAllSharing()

        XCTAssertTrue(stopped, "stored as pending, so everyone is removed")
        let circle = try await h.store.snapshot().circle
        XCTAssertEqual(circle, [])
        XCTAssertTrue(h.sharing.calls.contains("stopAll"))
        XCTAssertTrue(h.sharing.calls.contains("forget \(inviteID)"))
        XCTAssertEqual(h.sharing.discarded, [grant])
        XCTAssertEqual(h.model.content?.stopAllPending, true, "Sharing hasn't stopped yet")
        XCTAssertNil(h.model.content?.person(active))
        XCTAssertNil(h.model.content?.person(invited))

        h.sharing.stopAllError = nil
        await h.model.pollOnce()
        XCTAssertTrue(h.sharing.calls.contains("sendPendingStopAll"))
        XCTAssertEqual(h.model.content?.stopAllPending, false)
    }

    func testStopAllSharingWithNoGrantsSendsNoStopAll() async throws {
        let h = try await CircleHarness(self)
        let (_, inviteID) = try await h.addInvited("Robin")
        let stopped = await h.model.stopAllSharing()
        XCTAssertTrue(stopped)
        XCTAssertFalse(h.sharing.calls.contains("stopAll"))
        XCTAssertTrue(h.sharing.calls.contains("decline \(inviteID)"))
        let circle = try await h.store.snapshot().circle
        XCTAssertEqual(circle, [])
    }

    func testAStopAllThatWasNotStoredRemovesNobody() async throws {
        let h = try await CircleHarness(self)
        let (memberID, _) = try await h.addActive("Sam")
        h.sharing.stopAllError = FakeCircleSharing.Offline()
        h.sharing.stopAllStoresPending = false

        let stopped = await h.model.stopAllSharing()

        XCTAssertFalse(stopped)
        XCTAssertEqual(h.model.failure, .couldNotReach(memberID: nil))
        let circle = try await h.store.snapshot().circle
        XCTAssertEqual(circle.map(\.id), [memberID])
        XCTAssertEqual(h.sharing.discarded, [])
    }

    // MARK: Polling

    func testOpenInvitesArePolledEveryFiveSecondsWhileTheCircleIsOnScreen() async throws {
        let h = try await CircleHarness(self)
        let (_, inviteID) = try await h.addInvited("Sam")
        let watching = Task { await h.model.watchInvites() }
        try await waitUntil("the first poll") { h.sharing.polls.count == 1 && h.timer.waitingCount == 1 }
        XCTAssertEqual(h.timer.requested, [.seconds(5)])
        h.timer.fire()
        try await waitUntil("the second poll") { h.sharing.polls.count == 2 && h.timer.waitingCount == 1 }
        XCTAssertEqual(h.sharing.polls, [inviteID, inviteID])
        watching.cancel()
        await watching.value
    }

    /// An open invite screen polls every 2 seconds (Diya, 26 November): the
    /// owner is watching for the redeem then.
    func testAnInviteScreenPollsEveryTwoSeconds() async throws {
        let h = try await CircleHarness(self)
        let (_, inviteID) = try await h.addInvited("Sam")
        let watching = Task { await h.model.watchInvites(every: CircleViewModel.inviteScreenPollInterval) }
        try await waitUntil("the first poll") { h.sharing.polls.count == 1 && h.timer.waitingCount == 1 }
        XCTAssertEqual(h.timer.requested, [.seconds(2)])
        h.timer.fire()
        try await waitUntil("the second poll") { h.sharing.polls.count == 2 && h.timer.waitingCount == 1 }
        XCTAssertEqual(h.sharing.polls, [inviteID, inviteID])
        XCTAssertEqual(CircleViewModel.inviteScreenPollInterval, .seconds(2))
        watching.cancel()
        await watching.value
    }

    /// The Circle tab and the invite screen can both watch (step 25c): a pass
    /// that starts while another runs does nothing, so an invite is never
    /// polled twice at once. Once it is redeemed, its person is waiting for
    /// approval, which the invite screen shows as the Circle's card.
    func testTwoWatchersNeverPollAnInviteTwiceAtOnce() async throws {
        let h = try await CircleHarness(self)
        let (memberID, inviteID) = try await h.addInvited("Sam")
        let bind = Self.bind(inviteID)
        h.sharing.pollAnswers[inviteID] = .success(.awaitingApproval(bind))
        let gate = PollGate()
        h.sharing.onPoll = { _ in await gate.wait() }

        let tab = Task { await h.model.watchInvites() }
        try await waitUntil("the tab's poll to be held") { gate.waiting == 1 }
        let screen = Task { await h.model.watchInvites() }
        try await waitUntil("the screen's pass to end at once") { h.timer.waitingCount == 1 }
        XCTAssertEqual(h.sharing.polls, [inviteID])

        gate.open()
        try await waitUntil("both to wait for the next turn") { h.timer.waitingCount == 2 }
        XCTAssertEqual(h.sharing.polls, [inviteID], "polled once")
        XCTAssertEqual(h.model.content?.person(memberID)?.status, .awaitingApproval(bind))
        XCTAssertEqual(h.model.content?.requests.map(\.id), [memberID])

        tab.cancel()
        screen.cancel()
        await tab.value
        await screen.value
    }

    // MARK: With the real composition

    /// The approval against a fake service: a retry after four lost answers
    /// sends the same grant id, and once it answers `204` the uploads start,
    /// for the approval and then for a switch turned on.
    func testARetriedApproveSendsTheSameGrantIdToTheService() async throws {
        let device = try Device(self)
        try await device.finishedOnboarding()
        let script = ServiceScript()
        let service = SharingStubService { script.answer($0) }
        let composition = device.makeComposition(sharing: device.sharing(service))
        await composition.launch()
        guard case .tracker(let session, let scope) = composition.phase, let models = scope.content else {
            return XCTFail("expected the tabs, got \(composition.phase.kind)")
        }
        let circle = models.circle
        let running = Task { await circle.run() }
        defer { running.cancel() }
        try await waitUntil("the Circle") { circle.content != nil }

        circle.startDraft()
        circle.editDraftLabel("Sam")
        let made = await circle.createInvite()
        let invite = try XCTUnwrap(made)
        let link = try XCTUnwrap(InviteLink(url: invite.link, host: service.host))

        // The recipient redeems with the right code.
        let recipient = Curve25519.KeyAgreement.PrivateKey()
        let keys = try ShareCrypto.deriveInviteKeys(token: link.token, code: invite.code, iterations: 1000)
        let pub = recipient.publicKey.rawRepresentation
        script.bind(agreementPub: pub,
                    bindMac: ShareCrypto.inviteMAC(keys: keys, viewerPub: pub, inviteId: invite.inviteID),
                    sealedName: try ShareCrypto.sealName("Alex", keys: keys, inviteId: invite.inviteID))
        await circle.pollOnce()
        guard case .awaitingApproval(let bind)? = circle.content?.person(invite.memberID)?.status else {
            return XCTFail("expected the approval card, got \(String(describing: circle.content?.person(invite.memberID)))")
        }
        XCTAssertEqual(bind.displayName, "Alex")
        XCTAssertEqual(bind.checkCode, ShareCrypto.checkCode(viewerPub: pub, inviteId: invite.inviteID))

        script.lostApproves = 4
        await circle.approve(invite.memberID)
        XCTAssertEqual(circle.failure, .couldNotReach(memberID: invite.memberID))
        await circle.approve(invite.memberID)

        let approves = service.requests.filter { $0.path.hasSuffix("/approve") }
        XCTAssertEqual(approves.count, 5)
        let grantIDs = Set(approves.compactMap { $0.json["grantId"] as? String })
        XCTAssertEqual(grantIDs.count, 1, "one grant id for every attempt")
        let member = try await session.store.snapshot().circle.first
        XCTAssertEqual(member?.status, .active)
        XCTAssertEqual(member?.grantID?.rawValue.lowercased(), grantIDs.first)
        let snapshotPath = "/grants/\(try XCTUnwrap(grantIDs.first))/snapshot"
        try await waitUntil("the first full copy") { service.lines.filter { $0 == "PUT \(snapshotPath)" }.count == 1 }

        // A category switched on is a change to the log: the coordinator
        // uploads it. A bleed day nobody can see yet uploads nothing.
        try await session.store.setBleed(Self.today - 3, flow: nil)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(service.lines.filter { $0 == "PUT \(snapshotPath)" }.count, 1)
        await circle.setCategory(.bleedDays, on: true, for: invite.memberID)
        try await waitUntil("the changed copy") { service.lines.filter { $0 == "PUT \(snapshotPath)" }.count == 2 }
    }

    // MARK: Shared with me (task 8.15)

    /// The row at the bottom of the Circle shows only while the phone has a
    /// connection as someone's Viewer, names who shares, and follows each
    /// change. It asks the service for nothing.
    func testTheSharedWithMeRowShowsOnlyWithAConnectionAndFollowsWhoShares() async throws {
        let h = try await CircleHarness(self)
        XCTAssertNil(h.model.content?.sharedWithMe, "no connection: no row")

        h.sharing.sharers = [OwnerDisplay(name: "Alex"), OwnerDisplay(name: "Jo")]
        try await waitUntil("the row") { h.model.content?.sharedWithMe != nil }
        XCTAssertEqual(h.model.content?.sharedWithMe?.names, ["Alex", "Jo"])
        XCTAssertEqual(h.model.content?.sharedWithMe?.title(locale: Self.britishEnglish), "Alex and Jo share with you")
        XCTAssertEqual(h.model.content?.people, [], "the row is not a person in the Circle")

        // A tracker who accepts another invite: the new connection has no copy yet.
        h.sharing.sharers.append(nil)
        try await waitUntil("the new connection") { h.model.content?.sharedWithMe?.unnamed == 1 }
        XCTAssertEqual(h.model.content?.sharedWithMe?.title(locale: Self.britishEnglish),
                       "Alex, Jo and someone else share with you")

        h.sharing.sharers = []
        try await waitUntil("the row to go") { h.model.content?.sharedWithMe == nil }
        XCTAssertEqual(h.sharing.calls, [], "nothing was sent for the row")
        XCTAssertEqual(h.sharing.polls, [])
    }

    /// A relaunched Circle reads the connections at once.
    func testARelaunchedCircleShowsTheRowAtOnce() async throws {
        let h = try await CircleHarness(self)
        h.sharing.sharers = [OwnerDisplay(name: "Morgan", pronouns: "they/them")]
        let next = try await h.relaunched()
        try await waitUntil("the row") { next.content?.sharedWithMe != nil }
        XCTAssertEqual(next.content?.sharedWithMe?.title(locale: Self.britishEnglish), "Morgan shares with you")
    }

    func testTheRowSaysWhoSharesInEachCase() throws {
        func title(_ names: [String?], _ locale: Locale = Self.britishEnglish) throws -> String {
            let owners = names.map { name in name.map { OwnerDisplay(name: $0) } }
            return try XCTUnwrap(CircleSharedWithMe(owners: owners)).title(locale: locale)
        }
        XCTAssertNil(CircleSharedWithMe(owners: []), "no connection: no row")
        XCTAssertEqual(try title(["Alex"]), "Alex shares with you")
        XCTAssertEqual(try title(["Alex", "Jo"]), "Alex and Jo share with you")
        XCTAssertEqual(try title(["Alex", "Jo", "Sam"]), "Alex, Jo and Sam share with you")
        XCTAssertEqual(try title(["Alex", "Jo", "Sam"], Locale(identifier: "en_US")),
                       "Alex, Jo, and Sam share with you", "listed in the phone's style")
        XCTAssertEqual(try title(["  Alex ", "Alex"]), "Alex shares with you", "one owner sharing twice, trimmed")
        // No copy yet, or an owner who gave no name.
        XCTAssertEqual(try title([nil]), "Someone shares with you")
        XCTAssertEqual(try title([nil, " "]), "2 people share with you")
        XCTAssertEqual(try title(["Alex", nil]), "Alex and someone else share with you")
        XCTAssertEqual(try title(["Alex", nil, ""]), "Alex and 2 others share with you")
        XCTAssertEqual(CircleSharedWithMe(owners: [OwnerDisplay(name: "Alex"), nil])?.names, ["Alex"])
    }

    // MARK: Helpers

    private static let britishEnglish = Locale(identifier: "en_GB")

    static func bind(_ inviteID: UUID, mac: UInt8 = 2) -> BindForApproval {
        BindForApproval(inviteID: inviteID, displayName: "Alex", checkCode: "4815",
                        agreementPub: Data(repeating: 1, count: 32), bindMac: Data(repeating: mac, count: 32))
    }
}

/// Holds every poll that calls `wait()` until `open()`.
private final class PollGate: @unchecked Sendable {
    private let lock = NSLock()
    private var isOpen = false
    private var held: [CheckedContinuation<Void, Never>] = []

    var waiting: Int { lock.withLock { held.count } }

    func wait() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let now = lock.withLock { () -> Bool in
                if isOpen { return true }
                held.append(continuation)
                return false
            }
            if now { continuation.resume() }
        }
    }

    func open() {
        let continuations = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            isOpen = true
            defer { held.removeAll() }
            return held
        }
        for continuation in continuations { continuation.resume() }
    }
}

/// A view model on a real store, with a fake sharing session and a timer the
/// test fires.
@MainActor
private final class CircleHarness {
    let store: GRDBLogStore
    let gate: GatedLogStore
    let sharing = FakeCircleSharing()
    let timer = ManualTimer()
    let clock = TestClock(day: LocalDayCalendar.day(year: 2026, month: 11, day: 16), hour: 12,
                          timeZone: TimeZone(identifier: "UTC")!)
    private(set) var model: CircleViewModel
    private let testCase: XCTestCase

    init(_ testCase: XCTestCase) async throws {
        self.testCase = testCase
        store = try makeEncryptedStore(testCase)
        gate = GatedLogStore(store)
        let timer = self.timer
        model = CircleViewModel(store: gate, sharing: sharing, clock: clock.dayClock,
                                sleep: { try await timer.sleep(for: $0) })
        let gate = self.gate
        testCase.addTeardownBlock {
            gate.release()
            timer.fire()
        }
        try await start(model)
    }

    /// A new view model on the same store and sharing, as after a relaunch.
    func relaunched() async throws -> CircleViewModel {
        let timer = self.timer
        let next = CircleViewModel(store: gate, sharing: sharing, clock: clock.dayClock,
                                   sleep: { try await timer.sleep(for: $0) })
        try await start(next)
        model = next
        return next
    }

    private func start(_ model: CircleViewModel) async throws {
        let run = Task { await model.run() }
        testCase.addTeardownBlock { run.cancel() }
        try await waitUntil("the store's first value") { model.content != nil }
    }

    /// Someone invited through "Add a person", with their invite out.
    func addInvited(_ label: String) async throws -> (memberID: UUID, inviteID: UUID) {
        model.startDraft()
        model.editDraftLabel(label)
        let made = await model.createInvite()
        let invite = try XCTUnwrap(made)
        try await waitUntil("the person to show") { model.content?.person(invite.memberID) != nil }
        return (invite.memberID, invite.inviteID)
    }

    /// Someone approved, holding a grant.
    func addActive(_ label: String) async throws -> (memberID: UUID, grant: GrantID) {
        let (memberID, inviteID) = try await addInvited(label)
        sharing.inviteStatuses[inviteID] = .owner(.awaitingApproval(CircleViewModelTests.bind(inviteID)))
        await model.approve(memberID)
        let grant = try XCTUnwrap(sharing.approvals.last?.grant)
        try await waitUntil("the person to be active") { model.content?.person(memberID)?.status == .active }
        return (memberID, grant)
    }
}

/// Stands in for `SharingSession`, following the invite secret rules the way
/// `SyncClient` applies them.
@MainActor
final class FakeCircleSharing: CircleSharing {
    struct Offline: Error {}

    static let host = "share.example.com"
    static let token = Data(repeating: 7, count: 16)
    static let code = "K7QM-2XRD"

    var serviceHost: String? = FakeCircleSharing.host
    var inviteStatuses: [UUID: InvitePollResult] = [:]

    var createError: (any Error)?
    /// With `createError`: whether the invite was stored before the failure.
    var createStoresInvite = true
    var resendError: (any Error)?
    /// What polls answer, by invite. Missing: nobody has redeemed it.
    var pollAnswers: [UUID: Result<OwnerInviteStatus, any Error>] = [:]
    /// Used in order; once they run out, approve answers `204`.
    var approveAnswers: [Result<OwnerInviteCallOutcome, any Error>] = []
    var onApprove: (@MainActor (GrantID) async -> Void)?
    /// Runs inside each poll, after it is counted, so a test can hold it.
    var onPoll: (@MainActor (UUID) async -> Void)?
    var rejectAnswer: Result<OwnerInviteCallOutcome, any Error> = .success(.done)
    var declineAnswer: Result<OwnerInviteCallOutcome, any Error> = .success(.done)
    var removeGrantError: (any Error)?
    var stopAllError: (any Error)?
    /// With `stopAllError`: whether the stop was stored as pending first.
    var stopAllStoresPending = true

    private(set) var calls: [String] = []
    private(set) var polls: [UUID] = []
    private(set) var approvals: [(bind: BindForApproval, grant: GrantID, owner: OwnerDisplay)] = []
    private(set) var rejected: [(inviteID: UUID, bindMac: Data)] = []
    private(set) var removedGrants: [GrantID] = []
    private(set) var discarded: [GrantID] = []
    private(set) var flushes = 0
    private var open: [OpenInvite] = []
    private var pendingSince: Date?

    func createInvite(for memberID: UUID) async throws -> CreatedInvite {
        calls.append("create \(memberID)")
        let invite = CreatedInvite(id: UUID(), token: Self.token, code: Self.code)
        if let createError {
            if createStoresInvite { open.append(OpenInvite(id: invite.id, role: .owner, memberID: memberID)) }
            throw createError
        }
        open.append(OpenInvite(id: invite.id, role: .owner, memberID: memberID))
        return invite
    }

    func resendInvite(_ inviteID: UUID) async throws {
        calls.append("resend \(inviteID)")
        if let resendError { throw resendError }
    }

    func ownerInvites() throws -> [OpenInvite] { open }

    func inviteSecret(_ inviteID: UUID) throws -> InviteSecret? {
        open.contains { $0.id == inviteID } ? InviteSecret(token: Self.token, code: Self.code) : nil
    }

    func poll(_ inviteID: UUID) async throws -> InvitePollResult {
        polls.append(inviteID)
        await onPoll?(inviteID)
        let status = try (pollAnswers[inviteID] ?? .success(.waitingForRedeem)).get()
        if status == .unavailable { end(inviteID) }
        inviteStatuses[inviteID] = .owner(status)
        return .owner(status)
    }

    func approve(_ bind: BindForApproval, grantID: GrantID, owner: OwnerDisplay) async throws -> OwnerInviteCallOutcome {
        calls.append("approve \(bind.inviteID)")
        approvals.append((bind, grantID, owner))
        await onApprove?(grantID)
        let answer = approveAnswers.isEmpty ? .success(.done) : approveAnswers.removeFirst()
        let outcome = try answer.get()
        end(bind.inviteID)
        return outcome
    }

    func reject(_ inviteID: UUID, bindMac: Data) async throws -> OwnerInviteCallOutcome {
        calls.append("reject \(inviteID)")
        rejected.append((inviteID, bindMac))
        return try rejectAnswer.get()
    }

    func decline(_ inviteID: UUID) async throws -> OwnerInviteCallOutcome {
        calls.append("decline \(inviteID)")
        let outcome = try declineAnswer.get()
        end(inviteID)
        return outcome
    }

    func removeGrant(_ grant: GrantID) async throws {
        calls.append("removeGrant")
        removedGrants.append(grant)
        if let removeGrantError { throw removeGrantError }
    }

    func stopAllSharing() async throws {
        calls.append("stopAll")
        if let stopAllError {
            if stopAllStoresPending { pendingSince = Date() }
            throw stopAllError
        }
    }

    func sendPendingStopAll() async throws {
        calls.append("sendPendingStopAll")
        if let stopAllError { throw stopAllError }
        pendingSince = nil
    }

    func stopAllPendingSince() async throws -> Date? { pendingSince }

    func forgetInvite(_ inviteID: UUID) throws {
        calls.append("forget \(inviteID)")
        end(inviteID)
    }

    func approvedElsewhere(_ inviteID: UUID) throws {
        calls.append("approvedElsewhere \(inviteID)")
        end(inviteID)
    }

    func discardGrant(_ grant: GrantID) {
        discarded.append(grant)
    }

    func flushUploads() {
        flushes += 1
    }

    /// Who shares with this phone, as the test sets it. Each change goes to
    /// every open stream.
    var sharers: [OwnerDisplay?] = [] {
        didSet { for continuation in ownerStreams.values { continuation.yield(sharers) } }
    }
    private var ownerStreams: [UUID: AsyncStream<[OwnerDisplay?]>.Continuation] = [:]

    func sharedWithMeOwners() async -> AsyncStream<[OwnerDisplay?]> {
        let (stream, continuation) = AsyncStream.makeStream(of: [OwnerDisplay?].self,
                                                            bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        ownerStreams[id] = continuation
        continuation.yield(sharers)
        continuation.onTermination = { [weak self] _ in
            Task { @MainActor in self?.ownerStreams[id] = nil }
        }
        return stream
    }

    private func end(_ inviteID: UUID) {
        open.removeAll { $0.id == inviteID }
    }
}

/// What the store held each time the fake approve was sent.
@MainActor
private final class MembersSeen {
    var values: [CircleMember?] = []
}

/// The fake service's answers for the composition test.
private final class ServiceScript: @unchecked Sendable {
    private let lock = NSLock()
    private var bound: (agreementPub: Data, bindMac: Data, sealedName: Data)?
    private var lost = 0

    /// How many approve requests get no answer, as when the network drops.
    var lostApproves: Int {
        get { lock.withLock { lost } }
        set { lock.withLock { lost = newValue } }
    }

    func bind(agreementPub: Data, bindMac: Data, sealedName: Data) {
        lock.withLock { bound = (agreementPub, bindMac, sealedName) }
    }

    func answer(_ request: SharingStubRequest) -> SharingStubReply {
        lock.withLock {
            if request.method == "GET", request.path.hasPrefix("/invites/") {
                guard let bound else { return .json(200, ["state": "pending"]) }
                return .json(200, ["state": "bound", "agreementPub": base64urlString(bound.agreementPub),
                                   "bindMac": base64urlString(bound.bindMac),
                                   "sealedName": base64urlString(bound.sealedName)])
            }
            if request.path.hasSuffix("/approve"), lost > 0 {
                lost -= 1
                return .failure(.timedOut)
            }
            return .noContent
        }
    }
}

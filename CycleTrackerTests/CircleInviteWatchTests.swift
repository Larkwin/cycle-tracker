import CycleCore
import CycleFeatures
import CycleStore
import CycleTheme
import SwiftUI
import UIKit
import XCTest
@testable import CycleTracker

/// The invite screen's approval card (Req 8.18; guide check B8). Diya, 26
/// November: with "Invite {name}" open, the card seemed not to come until she
/// tapped Done. The phones' logs showed the screen was polling every 5
/// seconds, and both times the redeem had landed just after a poll; Done
/// opened the Circle, which polls at once. The invite screen now polls every
/// 2 seconds while it is open.
///
/// The Circle tab with the invite screen pushed over it, wired as
/// `TrackerRootView` wires them, against a stand-in for the service.
@MainActor
final class CircleInviteWatchTests: XCTestCase {
    private var window: UIWindow?

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        try await super.tearDown()
    }

    func testTheOpenInviteScreenShowsTheCardWithinTwoSecondsOfARedeem() async throws {
        let sharing = StubCircleSharing()
        let sleeps = SleepLog()
        let made = await Self.makeModel(sharing: sharing, sleeps: sleeps)
        let model = try XCTUnwrap(made)
        let router = InviteRouter()
        try show(Harness(model: model, router: router))
        await waitUntil { model.content != nil }

        model.startDraft()
        model.editDraftLabel("Alex")
        model.setDraftCategory(.cycleAndPrediction, on: true)
        let created = await model.createInvite()
        let invite = try XCTUnwrap(created, "the invite is made")
        let memberID = try XCTUnwrap(invite.memberID)
        router.path.append(invite)
        await waitUntil { sharing.polls.count >= 1 && sleeps.durations.contains(.seconds(2)) }
        XCTAssertGreaterThanOrEqual(sharing.polls.count, 1, "the open invite screen polls")
        XCTAssertEqual(sleeps.durations.last, .seconds(2), "every 2 seconds while it is open")

        // Redeemed just after a poll, the case that waited up to 5 seconds.
        let bind = BindForApproval(inviteID: invite.id, displayName: "Alex B", checkCode: "4821",
                                   agreementPub: Data(repeating: 1, count: 32), bindMac: Data(repeating: 2, count: 32))
        sharing.answer = .awaitingApproval(bind)
        let redeemed = ContinuousClock.now
        await waitUntil(timeout: .seconds(5), settle: .zero) {
            if case .awaitingApproval? = model.content?.person(memberID)?.status { return true }
            return false
        }
        let waited = ContinuousClock.now - redeemed
        XCTAssertEqual(model.content?.person(memberID)?.status, .awaitingApproval(bind),
                       "the approval card shows on the invite screen")
        XCTAssertLessThan(waited, .milliseconds(3500), "within one 2-second turn")
        XCTAssertEqual(router.path, [invite], "still on the invite screen")
    }

    // MARK: Helpers

    static func makeModel(sharing: StubCircleSharing, sleeps: SleepLog) async -> CircleViewModel? {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("circle-watch-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let bootstrap = StoreBootstrap(databaseURL: folder.appendingPathComponent("db/log.sqlite"),
                                       secrets: InMemorySecretStore(), marker: InMemoryInstallMarker())
        guard let database = try? bootstrap.open().database else { return nil }
        return CircleViewModel(store: GRDBLogStore(database: database), sharing: sharing,
                               sleep: { duration in
                                   await sleeps.record(duration)
                                   try await Task.sleep(for: duration)
                               })
    }

    private func show(_ view: Harness) throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        self.window = window
    }

    private func waitUntil(timeout: Duration = .seconds(5), settle: Duration = .milliseconds(200),
                           _ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + timeout
        while !condition(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
        try? await Task.sleep(for: settle)
    }
}

@MainActor @Observable final class InviteRouter {
    var path: [CircleInvite] = []
}

/// The durations the model asked to sleep, in order.
@MainActor final class SleepLog {
    private(set) var durations: [Duration] = []
    func record(_ duration: Duration) { durations.append(duration) }
}

private struct Harness: View {
    let model: CircleViewModel
    let router: InviteRouter
    /// A window made in a test reads `.background`; the app's reads `.active`.
    private let scenePhase: ScenePhase = .active

    var body: some View {
        @Bindable var router = router
        NavigationStack(path: $router.path) {
            CircleScreen(model: model, isWatching: scenePhase == .active, onAddPerson: {}, onOpenPerson: { _ in },
                         onInvite: { _ in }, onOpenSharedWithMe: {})
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: CircleInvite.self) { invite in
                    CircleInviteScreen(model: model, invite: invite, isActive: scenePhase == .active, onDone: {})
                        .toolbar(.hidden, for: .navigationBar)
                }
        }
        .cycleTheme(.dusk)
    }
}

/// Just enough of the service: one open invite per create, and polls that
/// answer `answer`.
@MainActor
final class StubCircleSharing: CircleSharing {
    var serviceHost: String? = "share.example.com"
    var inviteStatuses: [UUID: InvitePollResult] = [:]
    var answer: OwnerInviteStatus = .waitingForRedeem
    private(set) var polls: [UUID] = []
    private var open: [OpenInvite] = []

    func createInvite(for memberID: UUID) async throws -> CreatedInvite {
        let invite = CreatedInvite(id: UUID(), token: Data(repeating: 7, count: 16), code: "K7QM-2XRD")
        open.append(OpenInvite(id: invite.id, role: .owner, memberID: memberID))
        return invite
    }
    func resendInvite(_ inviteID: UUID) async throws {}
    func ownerInvites() throws -> [OpenInvite] { open }
    func inviteSecret(_ inviteID: UUID) throws -> InviteSecret? {
        open.contains { $0.id == inviteID } ? InviteSecret(token: Data(repeating: 7, count: 16), code: "K7QM-2XRD") : nil
    }
    func poll(_ inviteID: UUID) async throws -> InvitePollResult {
        polls.append(inviteID)
        inviteStatuses[inviteID] = .owner(answer)
        return .owner(answer)
    }
    func approve(_ bind: BindForApproval, grantID: GrantID, owner: OwnerDisplay) async throws -> OwnerInviteCallOutcome { .done }
    func reject(_ inviteID: UUID, bindMac: Data) async throws -> OwnerInviteCallOutcome { .done }
    func decline(_ inviteID: UUID) async throws -> OwnerInviteCallOutcome { .done }
    func removeGrant(_ grant: GrantID) async throws {}
    func stopAllSharing() async throws {}
    func sendPendingStopAll() async throws {}
    func stopAllPendingSince() async throws -> Date? { nil }
    func forgetInvite(_ inviteID: UUID) throws { open.removeAll { $0.id == inviteID } }
    func approvedElsewhere(_ inviteID: UUID) throws { open.removeAll { $0.id == inviteID } }
    func discardGrant(_ grant: GrantID) {}
    func flushUploads() {}
    func sharedWithMeOwners() async -> AsyncStream<[OwnerDisplay?]> {
        let (stream, continuation) = AsyncStream.makeStream(of: [OwnerDisplay?].self)
        continuation.yield([])
        return stream
    }
}

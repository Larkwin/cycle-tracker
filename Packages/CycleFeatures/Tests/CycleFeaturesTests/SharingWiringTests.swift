// Sharing wired into the app composition (task 10.1, sharing parts; design.md,
// "Viewer-only mode", "Invite flow" and "SyncClient and Outbox"; Req 8.4, 8.12,
// 8.17, 12.2). Each test runs the real composition, store, SyncClient,
// ViewerStore and invite secrets on a simulated device, against a fake Sharing
// Service behind a URLProtocol: no network.
import CryptoKit
import CycleCore
@testable import CycleFeatures
import CycleStore
import Foundation
import XCTest

@MainActor
final class SharingWiringTests: XCTestCase {
    private static let today = LocalDayCalendar.day(year: 2026, month: 11, day: 16)
    private let token = Data(0..<16)
    private let code = "ABCD-EFGH"

    // MARK: Tracker mode

    func testTrackerModeWiresSharingIntoTheSessionAndSendsNothingWithoutAnAccount() async throws {
        let device = try Device(self)
        try await device.finishedOnboarding()
        let service = SharingStubService()
        let background = BackgroundShareSync(availability: AlwaysAvailableProtectedData())
        let composition = device.makeComposition(sharing: device.sharing(service, backgroundSync: background))

        await composition.launch()

        guard case .tracker(let session, let scope) = composition.phase else {
            return XCTFail("expected the tabs, got \(composition.phase.kind)")
        }
        let sharing = try XCTUnwrap(session.sharing)
        XCTAssertNotNil(sharing.outbox)
        XCTAssertTrue(background.uploads === sharing.uploads, "the background task flushes the outbox")
        XCTAssertNotNil(background.viewer, "and checks the connections")
        XCTAssertTrue(scope.content?.sharing === sharing, "the Circle screens reach it")
        try await waitUntil("the work at app open") { sharing.appOpenFinished }
        XCTAssertEqual(service.lines, [], "no account and nothing open: nothing is sent")
        XCTAssertEqual(device.storesMade, 1)
    }

    func testAtAppOpenAPendingStopAllGoesFirstThenEachOpenInviteIsPolledOnce() async throws {
        let device = try Device(self)
        try await device.finishedOnboarding()
        let ownerInvite = UUID()
        try await device.previousRunDatabase { database in
            _ = try SharingIdentity.loadOrCreate(in: device.secrets)
            try InviteSecrets(database: database, secrets: device.secrets)
                .addOwnerInvite(ownerInvite, memberID: UUID(), token: token, code: code)
            // Stop all sharing was stored, then the phone went offline.
            let offline = SharingStubService { _ in .failure(.notConnectedToInternet) }
            let client = SyncClient(baseURL: offline.baseURL, session: offline.session(), database: database,
                                    secrets: device.secrets,
                                    viewerStore: try ViewerStore(database: database, secrets: device.secrets),
                                    sleeper: ImmediateSleeper(), retryAttempts: 1, inviteIterations: 1000)
            try? await client.stopAllSharing()
            let stored = try await client.stopAllPendingSince()
            XCTAssertNotNil(stored)
        }
        let service = SharingStubService { request in
            request.method == "GET" ? .json(200, ["state": "pending"]) : .noContent
        }
        let composition = device.makeComposition(sharing: device.sharing(service))

        await composition.launch()

        let sharing = try XCTUnwrap(composition.phase.sharing)
        try await waitUntil("the work at app open") { sharing.appOpenFinished }
        XCTAssertEqual(service.lines, ["DELETE /grants", "GET /invites/\(ownerInvite.uuidString.lowercased())"])
        XCTAssertEqual(sharing.inviteStatuses[ownerInvite], .owner(.waitingForRedeem))
        let pending = try await sharing.client.stopAllPendingSince()
        XCTAssertNil(pending, "confirmed")
    }

    func testALinkOpenedInTrackerModeIsStoredAndShownOverTheTabs() async throws {
        let device = try Device(self)
        try await device.finishedOnboarding()
        let service = SharingStubService()
        let composition = device.makeComposition(sharing: device.sharing(service))
        await composition.launch()
        let link = try XCTUnwrap(InviteLink(inviteID: UUID(), token: token))

        XCTAssertTrue(composition.openInviteLink(try XCTUnwrap(link.url(host: service.host))))
        await composition.handlingInviteLink?.value

        XCTAssertEqual(composition.phase.kind, .tracker, "the tabs stay")
        XCTAssertEqual(composition.recipientInvite?.inviteID, link.inviteID)
        XCTAssertNil(composition.pendingInviteLink)
        let invites = try XCTUnwrap(composition.phase.sharing).invites
        XCTAssertEqual(try invites.invite(link.inviteID)?.role, .recipient)
        XCTAssertEqual(try invites.secret(for: link.inviteID), InviteSecret(token: token, code: nil))

        // Close keeps it; opening the link again shows the same invite.
        composition.dismissRecipientInvite()
        XCTAssertNil(composition.recipientInvite)
        XCTAssertNotNil(try invites.invite(link.inviteID))
        composition.openInviteLink(try XCTUnwrap(link.url(host: service.host)))
        await composition.handlingInviteLink?.value
        XCTAssertEqual(composition.recipientInvite?.inviteID, link.inviteID)

        // "Remove this invite" deletes it and leaves the tabs.
        await composition.removeRecipientInvite()
        XCTAssertNil(composition.recipientInvite)
        XCTAssertNil(try invites.invite(link.inviteID))
        XCTAssertNil(try invites.secret(for: link.inviteID))
        XCTAssertEqual(composition.phase.kind, .tracker)
        XCTAssertEqual(service.lines, [], "nothing goes to the service")
    }

    func testALinkToThisPhonesOwnInviteIsIgnored() async throws {
        let device = try Device(self)
        try await device.finishedOnboarding()
        let own = UUID()
        try await device.previousRunDatabase { database in
            try InviteSecrets(database: database, secrets: device.secrets)
                .addOwnerInvite(own, memberID: UUID(), token: token, code: code)
        }
        let service = SharingStubService { _ in .json(200, ["state": "pending"]) }
        let composition = device.makeComposition(sharing: device.sharing(service))
        await composition.launch()

        let link = try XCTUnwrap(InviteLink(inviteID: own, token: token))
        composition.openInviteLink(try XCTUnwrap(link.url(host: service.host)))
        await composition.handlingInviteLink?.value
        XCTAssertNil(composition.recipientInvite)
        XCTAssertNil(composition.pendingInviteLink)
        XCTAssertEqual(try composition.phase.sharing?.invites.invite(own)?.role, .owner, "unchanged")
    }

    func testALinkThatCannotBeStoredStaysPendingUntilTheAppIsActiveAgain() async throws {
        let device = try Device(self)
        try await device.finishedOnboarding()
        let service = SharingStubService()
        let composition = device.makeComposition(sharing: device.sharing(service))
        await composition.launch()
        let link = try XCTUnwrap(InviteLink(inviteID: UUID(), token: token))

        device.secrets.isUnavailable = true
        composition.openInviteLink(try XCTUnwrap(link.url(host: service.host)))
        await composition.handlingInviteLink?.value
        XCTAssertNil(composition.recipientInvite)
        XCTAssertEqual(composition.pendingInviteLink, link, "kept for the next try")

        device.secrets.isUnavailable = false
        composition.sceneBecameActive()
        try await waitUntil("the link to be stored") { composition.recipientInvite != nil }
        XCTAssertEqual(composition.recipientInvite?.inviteID, link.inviteID)
        XCTAssertNil(composition.pendingInviteLink)
    }

    // MARK: A phone with nothing else on it

    func testAFreshInstallOpenedFromALinkStartsInViewerOnlyModeWithoutSavingIt() async throws {
        let device = try Device(self)
        let service = SharingStubService()
        let background = BackgroundShareSync(availability: AlwaysAvailableProtectedData())
        let composition = device.makeComposition(sharing: device.sharing(service, backgroundSync: background))
        let link = try XCTUnwrap(InviteLink(inviteID: UUID(), token: token))

        // The link opens the app, so it arrives before the launch ends.
        XCTAssertTrue(composition.openInviteLink(try XCTUnwrap(link.url(host: service.host))))
        await composition.launch()

        guard case .viewerOnly(let session, let scope) = composition.phase else {
            return XCTFail("expected viewer-only mode, got \(composition.phase.kind)")
        }
        XCTAssertEqual(device.storesMade, 0, "viewer-only mode makes no LogStore")
        XCTAssertFalse(session.isModeSaved)
        XCTAssertEqual(try session.database.appModeRecord(), AppModeRecord(appMode: .tracker, onboardingFinished: false),
                       "nothing saved before the first connection")
        XCTAssertEqual(composition.recipientInvite?.inviteID, link.inviteID)
        XCTAssertEqual(try session.sharing.invites.secret(for: link.inviteID), InviteSecret(token: token, code: nil))
        XCTAssertNil(session.sharing.outbox)
        XCTAssertNil(background.uploads)
        XCTAssertNotNil(background.viewer)
        XCTAssertNotNil(scope.content?.sharedWithMe, "built inside the unlocked scope")
        try await waitUntil("the work at app open") { session.sharing.appOpenFinished }
        XCTAssertEqual(session.sharing.inviteStatuses[link.inviteID], .recipient(.awaitingCode))
        XCTAssertEqual(service.lines, [], "no code yet: nothing is sent")

        // A relaunch shows the invite in progress again.
        await session.stopServices()
        try session.database.close()
        let relaunched = device.makeComposition(sharing: device.sharing(service))
        await relaunched.launch()
        XCTAssertEqual(relaunched.phase.kind, .viewerOnly)
        XCTAssertEqual(relaunched.recipientInvite?.inviteID, link.inviteID)
        XCTAssertEqual(device.storesMade, 0)
    }

    func testRemovingTheOnlyInviteReturnsToTheStartScreenANewInstallShows() async throws {
        let device = try Device(self)
        let service = SharingStubService()
        let composition = device.makeComposition(sharing: device.sharing(service))
        let link = try XCTUnwrap(InviteLink(inviteID: UUID(), token: token))
        composition.openInviteLink(try XCTUnwrap(link.url(host: service.host)))
        await composition.launch()
        guard case .viewerOnly(let viewer, _) = composition.phase else { return XCTFail("\(composition.phase.kind)") }

        // Close is not offered: there is nothing else to show.
        composition.dismissRecipientInvite()
        XCTAssertEqual(composition.recipientInvite?.inviteID, link.inviteID)

        await composition.removeRecipientInvite()

        guard case .onboarding(let session, let scope) = composition.phase else {
            return XCTFail("expected the new-install start screen, got \(composition.phase.kind)")
        }
        XCTAssertEqual(scope.content?.step, .welcome)
        XCTAssertNil(composition.recipientInvite)
        XCTAssertTrue(session.database === viewer.database, "the same database, nothing else changed")
        XCTAssertNil(try session.sharing?.invites.invite(link.inviteID))
        XCTAssertNil(try session.sharing?.invites.secret(for: link.inviteID))
        XCTAssertFalse(try session.database.appModeRecord().isSaved)
        XCTAssertEqual(service.lines, [], "removing does not contact the service")
    }

    func testALinkOpenedDuringOnboardingSwitchesToViewerOnlyMode() async throws {
        let device = try Device(self)
        let service = SharingStubService()
        let composition = device.makeComposition(sharing: device.sharing(service))
        await composition.launch()
        XCTAssertEqual(composition.phase.kind, .onboarding)
        let link = try XCTUnwrap(InviteLink(inviteID: UUID(), token: token))

        composition.openInviteLink(try XCTUnwrap(link.url(host: service.host)))
        await composition.handlingInviteLink?.value

        guard case .viewerOnly(let session, _) = composition.phase else {
            return XCTFail("expected viewer-only mode, got \(composition.phase.kind)")
        }
        XCTAssertFalse(session.isModeSaved)
        XCTAssertEqual(composition.recipientInvite?.inviteID, link.inviteID)
    }

    func testTheFirstConnectionSavesViewerOnlyModeAndARelaunchKeepsIt() async throws {
        let device = try Device(self)
        let invite = UUID(), grant = UUID()
        var agreementKey: Curve25519.KeyAgreement.PrivateKey?
        try await device.previousRunDatabase { database in
            // The recipient redeemed on a fresh install, and the owner approved since.
            let invites = InviteSecrets(database: database, secrets: device.secrets)
            try invites.addRecipientInvite(invite, token: token)
            try invites.setCode(code, for: invite)
            try invites.setDisplayName("Alex", for: invite)
            try invites.markRedeemAccepted(invite)
            agreementKey = try SharingIdentity.loadOrCreate(in: device.secrets).agreementKey
        }
        let ownerKeys = try ShareCrypto.deriveInviteKeys(token: token, code: code, iterations: 1000)
        let wrapped = try ShareCrypto.wrapGrantKey(ShareCrypto.makeGrantKey(), to: try XCTUnwrap(agreementKey).publicKey)
        let mac = ShareCrypto.grantKeyMac(keys: ownerKeys, inviteId: invite, grantId: grant, wrappedKey: wrapped)
        let service = SharingStubService { request in
            guard request.method == "GET" else { return .noContent }
            return .json(200, ["state": "active", "grantId": grant.uuidString.lowercased(),
                               "wrappedKey": base64urlString(wrapped), "grantKeyMac": base64urlString(mac)])
        }
        let composition = device.makeComposition(sharing: device.sharing(service))

        await composition.launch()

        guard case .viewerOnly(let session, _) = composition.phase else {
            return XCTFail("expected viewer-only mode, got \(composition.phase.kind)")
        }
        try await waitUntil("the poll at app open to connect") { session.isModeSaved }
        XCTAssertEqual(session.sharing.inviteStatuses[invite]?.isFinal, true)
        guard case .recipient(.connected)? = session.sharing.inviteStatuses[invite] else {
            return XCTFail("\(String(describing: session.sharing.inviteStatuses[invite]))")
        }
        XCTAssertEqual(try session.database.appModeRecord().appMode, .viewerOnly)
        XCTAssertNil(composition.recipientInvite, "the invite is done")
        let connections = await session.sharing.viewerStore.connections
        XCTAssertEqual(connections.map(\.grantID), [GrantID(rawValue: grant.uuidString)])

        await session.stopServices()
        try session.database.close()
        let relaunched = device.makeComposition(sharing: device.sharing(service))
        await relaunched.launch()
        guard case .viewerOnly(let again, _) = relaunched.phase else { return XCTFail("\(relaunched.phase.kind)") }
        XCTAssertTrue(again.isModeSaved)
        XCTAssertNil(relaunched.recipientInvite)
        XCTAssertEqual(device.storesMade, 0)
    }

    func testStartTrackingFromASavedViewerOnlyModeOpensOnboarding() async throws {
        let device = try Device(self)
        try await device.previousRunDatabase { database in try database.saveAppMode(.viewerOnly) }
        let composition = device.makeComposition(sharing: device.sharing(SharingStubService()))
        await composition.launch()
        guard case .viewerOnly(let viewer, _) = composition.phase else { return XCTFail("\(composition.phase.kind)") }
        XCTAssertTrue(viewer.isModeSaved)
        XCTAssertNil(composition.recipientInvite)

        await composition.startTracking()

        XCTAssertEqual(composition.phase.kind, .onboarding)
        XCTAssertEqual(try composition.phase.session?.database.appModeRecord().appMode, .tracker)
        XCTAssertEqual(device.storesMade, 1)
    }

    // MARK: Background and delete everything

    func testTheBackgroundRunIsScheduledAndDeleteEverythingStopsSharing() async throws {
        let device = try Device(self)
        try await device.finishedOnboarding()
        let background = BackgroundShareSync(availability: AlwaysAvailableProtectedData())
        let scheduled = Counter()
        let composition = device.makeComposition(
            sharing: device.sharing(SharingStubService(), backgroundSync: background, onSchedule: { scheduled.count += 1 }))
        composition.sceneEnteredBackground()
        XCTAssertEqual(scheduled.count, 0, "nothing to schedule before a session is open")
        await composition.launch()
        composition.sceneEnteredBackground()
        XCTAssertEqual(scheduled.count, 1)
        XCTAssertNotNil(background.uploads)

        try await composition.deleteEverything()

        XCTAssertEqual(composition.phase.kind, .deleting)
        XCTAssertNil(background.uploads, "stopped before the delete")
        XCTAssertNil(background.viewer)
    }

    func testTheServiceHostComesFromTheSharingEnvironment() throws {
        let device = try Device(self)
        let service = SharingStubService()
        let environment = AppEnvironment(makeDeleteExecutor: { throw Device.Unexpected() },
                                         openDatabase: { throw Device.Unexpected() },
                                         makeAppLock: { device.makeLock() },
                                         makeNotificationCenter: { InMemoryUserNotificationCenter() },
                                         sharing: device.sharing(service))
        XCTAssertEqual(environment.serviceHost, service.host)
    }
}

/// A count a `@MainActor` closure bumps.
@MainActor
private final class Counter {
    var count = 0
}

extension Device {
    /// Sharing against `service`, with the device's Keychain, a network path,
    /// low PBKDF2 iterations and no waiting between retries.
    func sharing(_ service: SharingStubService, backgroundSync: BackgroundShareSync? = nil,
                 onSchedule: @escaping @MainActor () -> Void = {}) -> SharingEnvironment {
        SharingEnvironment(baseURL: service.baseURL, session: service.session(), secrets: secrets,
                           makePathMonitor: { FakePathMonitor(true) }, availability: AlwaysAvailableProtectedData(),
                           backgroundSync: backgroundSync, scheduleBackgroundSync: onSchedule,
                           inviteIterations: 1000, sleeper: ImmediateSleeper())
    }

    /// An earlier run that finished owner onboarding.
    func finishedOnboarding() async throws {
        try await previousRun { store in
            try await store.updateSettings {
                $0.onboardingCompletedDay = LocalDayCalendar.day(year: 2026, month: 11, day: 16) - 30
            }
        }
    }

    /// What an earlier run left in the database and the Keychain.
    func previousRunDatabase(_ write: (AppDatabase) async throws -> Void) async throws {
        let database = try StoreBootstrap(databaseURL: databaseURL, secrets: secrets, marker: marker).open().database
        try await write(database)
        try database.close()
    }
}

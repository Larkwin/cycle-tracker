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

    // MARK: "Shared with me" in tracker mode (task 8.15)

    /// A Viewer who chooses "Start tracking" keeps their connections. Once
    /// onboarding is done, the Circle's row names who shares, without
    /// fetching anything; "Shared with me" syncs once it is opened, and stops
    /// when it closes.
    func testStartTrackingKeepsTheConnectionsAndShowsThemUnderCircle() async throws {
        let device = try Device(self)
        let grant = GrantID(rawValue: UUID().uuidString)
        let key = ShareCrypto.makeGrantKey()
        let copy = ViewerSnapshot(seq: 2, owner: OwnerDisplay(name: "Morgan", pronouns: "they/them"),
                                  slots: [.bleedDays: .bleedDays(days: [SharedBleedDay(day: Self.today - 3,
                                                                                       flow: .light)])])
        let blob = try ShareCrypto.seal(copy, grantKey: key, grantId: try grant.sealingUUID())
        try await device.previousRunDatabase { database in
            // A viewer-only phone that redeemed an invite, made its keys then,
            // and has synced its one connection since.
            _ = try SharingIdentity.loadOrCreate(in: device.secrets)
            let store = try ViewerStore(database: database, secrets: device.secrets)
            let connection = try await store.addConnection(grantID: grant, grantKey: key)
            try await store.apply(.snapshot(blob: blob, etag: nil), to: connection, at: Date())
            try database.saveAppMode(.viewerOnly)
        }
        let snapshot = "GET /grants/\(grant.rawValue.lowercased())/snapshot"
        let service = SharingStubService { request in
            request.line == snapshot ? .json(200, ["blob": base64urlString(blob)]) : .noContent
        }
        let composition = device.makeComposition(sharing: device.sharing(service))
        await composition.launch()
        XCTAssertEqual(composition.phase.kind, .viewerOnly)

        await composition.startTracking()
        guard case .onboarding(_, let scope) = composition.phase, let onboarding = scope.content else {
            return XCTFail("expected onboarding, got \(composition.phase.kind)")
        }
        try await onboarding.skipAndFinish()
        composition.finishOnboarding()

        guard case .tracker(let session, let tabs) = composition.phase, let models = tabs.content else {
            return XCTFail("expected the tabs, got \(composition.phase.kind)")
        }
        let sharing = try XCTUnwrap(session.sharing)
        let connections = await sharing.viewerStore.connections
        XCTAssertEqual(connections.map(\.grantID), [grant], "the connection stays")
        let circle = Task { await models.circle.run() }
        defer { circle.cancel() }
        try await waitUntil("the Circle's row") { models.circle.content?.sharedWithMe != nil }
        XCTAssertEqual(models.circle.content?.sharedWithMe?.title(locale: Locale(identifier: "en_GB")),
                       "Morgan shares with you")
        XCTAssertEqual(models.circle.content?.people, [], "nobody in the Circle yet")
        XCTAssertFalse(service.lines.contains(snapshot), "the Circle fetches nothing")

        // The row opens "Shared with me".
        let shared = try XCTUnwrap(models.makeSharedWithMe())
        let open = Task { await shared.run() }
        try await waitUntil("the first sync") { shared.cards.first?.card.freshness == .current }
        XCTAssertTrue(service.lines.contains(snapshot))
        XCTAssertEqual(shared.cards.map(\.owner?.name), ["Morgan"])
        XCTAssertEqual(shared.cards.first?.card.slots, copy.slots)
        open.cancel()
        await open.value
    }

    /// A tracker who accepts someone's invite finds the connection at the
    /// bottom of the Circle. Until its first copy arrives the row can't name
    /// the owner; once "Shared with me" has synced, it does.
    func testATrackerWhoAcceptsAnInviteFindsTheConnectionUnderCircle() async throws {
        let device = try Device(self)
        try await device.finishedOnboarding()
        let invite = UUID(), grant = UUID()
        var agreementKey: Curve25519.KeyAgreement.PrivateKey?
        try await device.previousRunDatabase { database in
            // This tracker redeemed someone's invite, and the owner approved since.
            let invites = InviteSecrets(database: database, secrets: device.secrets)
            try invites.addRecipientInvite(invite, token: token)
            try invites.setCode(code, for: invite)
            try invites.setDisplayName("Robin", for: invite)
            try invites.markRedeemAccepted(invite)
            agreementKey = try SharingIdentity.loadOrCreate(in: device.secrets).agreementKey
        }
        let grantKey = ShareCrypto.makeGrantKey()
        let ownerKeys = try ShareCrypto.deriveInviteKeys(token: token, code: code, iterations: 1000)
        let wrapped = try ShareCrypto.wrapGrantKey(grantKey, to: try XCTUnwrap(agreementKey).publicKey)
        let mac = ShareCrypto.grantKeyMac(keys: ownerKeys, inviteId: invite, grantId: grant, wrappedKey: wrapped)
        let blob = try ShareCrypto.seal(ViewerSnapshot(seq: 1, owner: OwnerDisplay(name: "Alex")),
                                        grantKey: grantKey, grantId: grant)
        let snapshot = "GET /grants/\(grant.uuidString.lowercased())/snapshot"
        let service = SharingStubService { request in
            if request.line == snapshot { return .json(200, ["blob": base64urlString(blob)]) }
            guard request.method == "GET" else { return .noContent }
            return .json(200, ["state": "active", "grantId": grant.uuidString.lowercased(),
                               "wrappedKey": base64urlString(wrapped), "grantKeyMac": base64urlString(mac)])
        }
        let composition = device.makeComposition(sharing: device.sharing(service))

        await composition.launch()

        guard case .tracker(let session, let tabs) = composition.phase, let models = tabs.content else {
            return XCTFail("expected the tabs, got \(composition.phase.kind)")
        }
        let circle = Task { await models.circle.run() }
        defer { circle.cancel() }
        // The connection reaches the Circle's row a moment before the poll's
        // result is recorded in `inviteStatuses`, so wait for both.
        try await waitUntil("the poll at app open to connect") {
            guard case .recipient(.connected)? = session.sharing?.inviteStatuses[invite] else { return false }
            return models.circle.content?.sharedWithMe != nil
        }
        XCTAssertEqual(try session.database.appModeRecord().appMode, .tracker, "still a tracker")
        XCTAssertEqual(models.circle.content?.sharedWithMe?.title(locale: Locale(identifier: "en_GB")),
                       "Someone shares with you", "no copy yet")
        XCTAssertFalse(service.lines.contains(snapshot), "the Circle fetches nothing")

        let shared = try XCTUnwrap(models.makeSharedWithMe())
        let open = Task { await shared.run() }
        try await waitUntil("the first sync") { shared.cards.first?.card.freshness == .current }
        try await waitUntil("the row to name the owner") { models.circle.content?.sharedWithMe?.names == ["Alex"] }
        XCTAssertEqual(models.circle.content?.sharedWithMe?.title(locale: Locale(identifier: "en_GB")),
                       "Alex shares with you")
        open.cancel()
        await open.value
    }

    func testWithoutASharingServiceTheCircleHasNoSharedWithMeRow() async throws {
        let device = try Device(self)
        let composition = device.makeComposition()
        try await device.launchToTabs(composition)
        guard case .tracker(_, let tabs) = composition.phase, let models = tabs.content else {
            return XCTFail("expected the tabs, got \(composition.phase.kind)")
        }
        let circle = Task { await models.circle.run() }
        defer { circle.cancel() }
        try await waitUntil("the Circle") { models.circle.content != nil }
        XCTAssertNil(models.circle.content?.sharedWithMe)
        XCTAssertNil(models.makeSharedWithMe())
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

    // MARK: Airplane mode (Req 12.1)

    /// Airplane mode: no network path, and every request fails as it does
    /// with no connection. A tracker who shares with someone logs today's
    /// bleed, and Today, the calendar, insights and the prediction all follow.
    /// The share waits in the outbox, and no upload is sent.
    func testInAirplaneModeLoggingTheCalendarInsightsAndPredictionsAllWork() async throws {
        let today = Self.today
        let device = try Device(self)
        try await device.finishedOnboarding()
        let grant = GrantID(rawValue: UUID().uuidString)
        try await device.previousRun { store in
            // Three bleeds 28 days apart: two full cycles, one short of insights.
            for start in [today - 84, today - 56, today - 28] {
                for offset in 0..<5 { try await store.setBleed(start + offset, flow: .medium) }
            }
            // Shared with someone, so each change has an upload to wait for.
            let member = try await store.addCircleMember(label: "Robin", categories: [.cycleAndPrediction, .bleedDays])
            try await store.setCircleMemberState(.active, grantID: grant, grantBindMac: Data(repeating: 7, count: 32),
                                                 for: member.id)
        }
        _ = try SharingIdentity.loadOrCreate(in: device.secrets)
        try GrantKeys.store(SymmetricKey(size: .bits256), for: grant, in: device.secrets)
        let offline = SharingStubService { _ in .failure(.notConnectedToInternet) }
        let composition = device.makeComposition(sharing: device.sharing(offline, online: false))

        await composition.launch()

        guard case .tracker(let session, let scope) = composition.phase, let models = scope.content else {
            return XCTFail("expected the tabs, got \(composition.phase.kind)")
        }
        try await waitUntil("the tabs' first content") {
            models.today.content != nil && models.calendar.content != nil && models.insights.content != nil
        }
        XCTAssertEqual(models.log.state?.cycle.currentCycleDay, 29)
        guard case .notYet? = models.insights.content?.summary else {
            return XCTFail("two full cycles: insights need one more")
        }

        // Logging.
        await models.today.logToday()

        XCTAssertEqual(models.today.content?.todayBleed?.origin, .user)
        XCTAssertEqual(models.today.content?.saveFailed, false)
        try await waitUntil("the change to reach every tab") { models.log.state?.log.days[today]?.bleed != nil }
        let stored = try await session.store.snapshot()
        XCTAssertEqual(stored.days[today]?.bleed?.origin, .user, "saved on the phone")

        // Predictions: a new cycle starts today, and the next bleed moves about four weeks ahead.
        XCTAssertEqual(models.log.state?.cycle.currentCycleDay, 1)
        guard case .estimate(let range, _, _)? = models.log.state?.cycle.prediction else {
            return XCTFail("expected a prediction, got \(String(describing: models.log.state?.cycle.prediction))")
        }
        XCTAssertGreaterThan(range.lowerBound, today + 20)

        // The calendar marks today's bleed, and the predicted days next month.
        let thisMonth = try XCTUnwrap(models.calendar.content)
        XCTAssertEqual(thisMonth.grid.days.first { $0.day == today }?.marks.contains(.loggedBleed), true)
        models.calendar.showNextMonth()
        let nextMonth = try XCTUnwrap(models.calendar.content)
        let predicted = nextMonth.grid.days.filter { $0.marks.contains(.predictedBleed) }.map(\.day)
        XCTAssertFalse(predicted.isEmpty, "predicted days in \(nextMonth.grid.title)")
        XCTAssertTrue(predicted.allSatisfy { range.contains($0) }, "\(predicted) inside \(range)")

        // Insights: the third full cycle makes them appear.
        XCTAssertEqual(models.insights.content?.cycleLengths, [28, 28, 28])
        guard case .ready? = models.insights.content?.summary else {
            return XCTFail("three full cycles: insights appear")
        }

        // The share waits for a network path.
        let outbox = try XCTUnwrap(session.sharing?.outbox)
        let deadline = ContinuousClock.now + .seconds(5)
        var waiting = try await outbox.pendingCount()
        while waiting == 0, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
            waiting = try await outbox.pendingCount()
        }
        XCTAssertEqual(waiting, 1, "one upload for the one grant, waiting")
        XCTAssertEqual(offline.lines.filter { $0.hasPrefix("PUT") }, [], "no upload was sent")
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
    /// Sharing against `service`, with the device's Keychain, a network path
    /// unless `online` is false, low PBKDF2 iterations and no waiting between
    /// retries.
    func sharing(_ service: SharingStubService, online: Bool = true, backgroundSync: BackgroundShareSync? = nil,
                 onSchedule: @escaping @MainActor () -> Void = {}) -> SharingEnvironment {
        SharingEnvironment(baseURL: service.baseURL, session: service.session(), secrets: secrets,
                           makePathMonitor: { FakePathMonitor(online) }, availability: AlwaysAvailableProtectedData(),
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

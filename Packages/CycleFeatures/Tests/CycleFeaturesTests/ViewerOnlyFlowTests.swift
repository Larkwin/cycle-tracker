// The recipient's side of an invite and viewer-only Settings on the real
// composition (task 8.9; design.md "Invite flow", "Viewer-only mode",
// "Invite secrets" and "Delete everything"; Req 8.4, 8.12, 8.17, 8.18, 9.7).
// The store, SyncClient, ViewerStore and invite secrets are real; the Sharing
// Service is a fake behind a URLProtocol: no network.
import CryptoKit
import CycleCore
@testable import CycleFeatures
import CycleStore
import Foundation
import Observation
import UserNotifications
import XCTest

@MainActor
final class ViewerOnlyFlowTests: XCTestCase {
    private let token = Data(0..<16)
    private let code = "K7QM-2XRD"

    /// A fresh install opened from a link: code, name, the check code, then the
    /// owner approves and the first connection saves viewer-only mode.
    func testAFreshInstallRedeemsWaitsAndConnects() async throws {
        let device = try Device(self)
        let service = SharingStubService()
        let composition = device.makeComposition(sharing: device.sharing(service))
        let link = try XCTUnwrap(InviteLink(inviteID: UUID(), token: token))
        composition.openInviteLink(try XCTUnwrap(link.url(host: service.host)))
        await composition.launch()
        guard case .viewerOnly(let session, let scope) = composition.phase, let models = scope.content,
              let route = composition.recipientInvite else {
            return XCTFail("expected viewer-only mode with the invite, got \(composition.phase.kind)")
        }
        try await waitUntil("the work at app open") { session.sharing.appOpenFinished }
        let model = models.makeRecipientInvite(route)
        XCTAssertEqual(model.step, .enterCode(couldNotConnect: false))

        model.editCode("k7qm2xrd")
        model.continueWithCode()
        model.editName(" Alex ")
        await model.send()

        guard case .waiting(let checkCode?) = model.step else { return XCTFail("expected waiting, got \(model.step)") }
        let identity = try XCTUnwrap(try SharingIdentity.load(from: device.secrets))
        XCTAssertEqual(checkCode, ShareCrypto.checkCode(viewerPub: identity.agreementKey.publicKey.rawRepresentation,
                                                        inviteId: link.inviteID))
        let path = "/invites/\(link.inviteID.uuidString.lowercased())"
        XCTAssertEqual(service.lines, ["POST /accounts", "POST \(path)/redeem"])
        XCTAssertEqual(try session.sharing.invites.secret(for: link.inviteID)?.displayName, "Alex", "trimmed")
        XCTAssertFalse(session.isModeSaved, "nothing saved before the first connection")

        // The owner approves.
        let grant = UUID()
        let ownerKeys = try ShareCrypto.deriveInviteKeys(token: token, code: code, iterations: 1000)
        let wrapped = try ShareCrypto.wrapGrantKey(ShareCrypto.makeGrantKey(), to: identity.agreementKey.publicKey)
        let mac = ShareCrypto.grantKeyMac(keys: ownerKeys, inviteId: link.inviteID, grantId: grant, wrappedKey: wrapped)
        service.setHandler { request in
            guard request.method == "GET" else { return .noContent }
            return .json(200, ["state": "active", "grantId": grant.uuidString.lowercased(),
                               "wrappedKey": base64urlString(wrapped), "grantKeyMac": base64urlString(mac)])
        }
        await model.watch()

        XCTAssertEqual(model.step, .connected)
        XCTAssertTrue(session.isModeSaved)
        XCTAssertEqual(try session.database.appModeRecord().appMode, .viewerOnly)
        XCTAssertNil(composition.recipientInvite, "the invite's screens close")
        let connections = await session.sharing.viewerStore.connections
        XCTAssertEqual(connections.map(\.grantID), [GrantID(rawValue: grant.uuidString)])
        XCTAssertEqual(device.storesMade, 0, "no LogStore")
    }

    /// A second invite opened after the first connection, in the same
    /// session, offers Close at once (step 25c). The session's `isModeSaved`
    /// is observable, so the screen that reads it is told when the first
    /// connection saves the mode; Close hides the invite and keeps it stored.
    func testASecondInviteAfterTheFirstConnectionCanBeClosedInTheSameSession() async throws {
        let device = try Device(self)
        let service = SharingStubService()
        let composition = device.makeComposition(sharing: device.sharing(service))
        let link = try XCTUnwrap(InviteLink(inviteID: UUID(), token: token))
        composition.openInviteLink(try XCTUnwrap(link.url(host: service.host)))
        await composition.launch()
        guard case .viewerOnly(let session, let scope) = composition.phase, let models = scope.content,
              let route = composition.recipientInvite else {
            return XCTFail("expected viewer-only mode with the invite, got \(composition.phase.kind)")
        }
        try await waitUntil("the work at app open") { session.sharing.appOpenFinished }
        let model = models.makeRecipientInvite(route)
        model.editCode(code)
        model.continueWithCode()
        model.editName("Alex")
        await model.send()
        XCTAssertTrue(model.isWaiting)

        // Nothing else on the phone yet: Close is not offered.
        composition.dismissRecipientInvite()
        XCTAssertEqual(composition.recipientInvite, route)
        let saved = ObservedFlag()
        withObservationTracking {
            _ = session.isModeSaved
        } onChange: {
            saved.set()
        }

        // The owner approves: the first connection saves the mode.
        let identity = try XCTUnwrap(try SharingIdentity.load(from: device.secrets))
        let grant = UUID()
        let ownerKeys = try ShareCrypto.deriveInviteKeys(token: token, code: code, iterations: 1000)
        let wrapped = try ShareCrypto.wrapGrantKey(ShareCrypto.makeGrantKey(), to: identity.agreementKey.publicKey)
        let mac = ShareCrypto.grantKeyMac(keys: ownerKeys, inviteId: link.inviteID, grantId: grant, wrappedKey: wrapped)
        service.setHandler { request in
            guard request.method == "GET" else { return .noContent }
            return .json(200, ["state": "active", "grantId": grant.uuidString.lowercased(),
                               "wrappedKey": base64urlString(wrapped), "grantKeyMac": base64urlString(mac)])
        }
        await model.watch()
        XCTAssertEqual(model.step, .connected)
        XCTAssertTrue(session.isModeSaved)
        XCTAssertTrue(saved.isSet, "a screen reading isModeSaved follows it without a relaunch")

        // A second invite in the same session can be closed.
        service.setHandler { request in
            request.method == "GET" ? .json(200, ["state": "pending"]) : .noContent
        }
        let second = try XCTUnwrap(InviteLink(inviteID: UUID(), token: Data(16..<32)))
        composition.openInviteLink(try XCTUnwrap(second.url(host: service.host)))
        await composition.handlingInviteLink?.value
        guard case .viewerOnly(let same, _) = composition.phase else {
            return XCTFail("expected viewer-only mode, got \(composition.phase.kind)")
        }
        XCTAssertTrue(same === session, "the same session, not a relaunch")
        XCTAssertEqual(composition.recipientInvite?.inviteID, second.inviteID)

        composition.dismissRecipientInvite()
        XCTAssertNil(composition.recipientInvite, "Close goes back to Shared with me")
        XCTAssertNotNil(try session.sharing.invites.invite(second.inviteID), "the invite stays stored")
    }

    /// A rejected bind: the poll gets the generic invite error, so the screen
    /// asks for the code again. The token stays, the code goes, the name stays.
    func testAPollThatGetsTheGenericErrorAsksForTheCodeAgain() async throws {
        let (device, composition, service, route) = try await openedInvite()
        let model = try viewerModels(composition).makeRecipientInvite(route)
        model.editCode(code)
        model.continueWithCode()
        model.editName("Alex")
        await model.send()
        XCTAssertTrue(model.isWaiting)

        service.setHandler { request in
            request.method == "GET" ? .json(404, ["error": "inviteUnavailable"]) : .noContent
        }
        await model.watch()

        XCTAssertEqual(model.step, .enterCode(couldNotConnect: true))
        let secret = try XCTUnwrap(try composition.phase.sharing?.invites.secret(for: route.inviteID))
        XCTAssertEqual(secret.token, token)
        XCTAssertNil(secret.code)
        XCTAssertEqual(secret.displayName, "Alex")
        // The screens made again for the invite, as after a relaunch or the lock.
        let again = try viewerModels(composition).makeRecipientInvite(route)
        XCTAssertEqual(again.step, .enterCode(couldNotConnect: true))
        XCTAssertEqual(again.name, "Alex")
        _ = device
    }

    /// A redeem that gets the generic invite error: "This invite can't be
    /// used", with the secrets gone. Done returns a phone with nothing else on
    /// it to the start screen a new install shows.
    func testARedeemThatGetsTheGenericErrorIsUnusable() async throws {
        let (device, composition, service, route) = try await openedInvite()
        service.setHandler { request in
            request.path.hasSuffix("/redeem") ? .json(404, ["error": "inviteUnavailable"]) : .noContent
        }
        let model = try viewerModels(composition).makeRecipientInvite(route)
        model.editCode(code)
        model.continueWithCode()
        model.editName("Alex")
        await model.send()

        XCTAssertEqual(model.step, .unusable)
        XCTAssertNil(try composition.phase.sharing?.invites.invite(route.inviteID))
        XCTAssertNil(try composition.phase.sharing?.invites.secret(for: route.inviteID))

        await composition.removeRecipientInvite()
        guard case .onboarding(_, let scope) = composition.phase else {
            return XCTFail("expected the new-install start screen, got \(composition.phase.kind)")
        }
        XCTAssertEqual(scope.content?.step, .welcome)
        XCTAssertFalse(try composition.phase.session?.database.appModeRecord().isSaved ?? true)
        _ = device
    }

    /// Viewer-only Settings has the theme, the app lock and delete everything,
    /// stored without a `LogStore`.
    func testViewerOnlySettingsStoresTheThemeWithoutALogStore() async throws {
        let device = try Device(self)
        try await device.previousRunDatabase { database in try database.saveAppMode(.viewerOnly) }
        let composition = device.makeComposition(sharing: device.sharing(SharingStubService()))
        await composition.launch()
        let models = try viewerModels(composition)
        let following = Task { await models.run() }
        defer { following.cancel() }
        let settings = models.makeSettings()
        let running = Task { await settings.run() }
        defer { running.cancel() }
        try await waitUntil("Settings' first value") { settings.content != nil }

        XCTAssertEqual(settings.content?.mode, .viewerOnly)
        XCTAssertEqual(settings.content?.sections, [.theme, .privacy, .data])
        XCTAssertNil(models.themeID)
        await settings.selectTheme("moss")
        try await waitUntil("the theme to reach the viewer-only screens") { models.themeID == "moss" }
        XCTAssertEqual(settings.failedSection, nil)
        XCTAssertEqual(device.storesMade, 0)
    }

    /// Shuffle resolves at launch in viewer-only mode too, and the screens
    /// follow both the choice and the pick.
    func testViewerOnlyModeShufflesAtLaunchAndFollowsThePick() async throws {
        let device = try Device(self)
        try await device.previousRunDatabase { database in
            try database.saveAppMode(.viewerOnly)
            try await SettingsRecordStore(database: database).update { $0.themeId = "costumeShuffle" }
        }
        let composition = device.makeComposition(sharing: device.sharing(SharingStubService()))
        await composition.launch()
        let models = try viewerModels(composition)
        XCTAssertEqual(models.themeID, "costumeShuffle")
        XCTAssertEqual(models.costumePick, "costumeElevator", "picked before the first themed view")

        let following = Task { await models.run() }
        defer { following.cancel() }
        guard case .viewerOnly(let session, _) = composition.phase else { return XCTFail() }
        try await SettingsRecordStore(database: session.database).update { $0.costumeLastPick = "costumeSlasher" }
        try await waitUntil("the pick to reach the viewer-only screens") { models.costumePick == "costumeSlasher" }
        XCTAssertEqual(device.storesMade, 0)
    }

    /// Delete everything works in viewer-only mode too (Req 9.7): the same
    /// executor, with no `LogStore`, and then "Start again".
    func testDeleteEverythingInViewerOnlyMode() async throws {
        let device = try Device(self)
        try await device.previousRunDatabase { database in try database.saveAppMode(.viewerOnly) }
        let composition = device.makeComposition(sharing: device.sharing(SharingStubService()))
        await composition.launch()
        let settings = try viewerModels(composition).makeSettings()

        let outcome = await settings.deleteEverything()

        XCTAssertEqual(outcome, .started)
        XCTAssertEqual(composition.phase.kind, .deleting)
        try await waitUntil("the delete to finish") { composition.deleteStatus.phase == .erased }
        XCTAssertFalse(FileManager.default.fileExists(atPath: device.databaseURL.path), "the database is gone")
        composition.startAgain()
        await composition.waitForLaunch()
        XCTAssertEqual(composition.phase.kind, .onboarding)
        XCTAssertFalse(try composition.phase.session?.database.appModeRecord().isSaved ?? true)
    }

    /// On a phone where the app has never asked the system anything, iOS can
    /// take a long time to answer the reminders' first question (more than 40
    /// seconds on a new simulator). A link opened during onboarding must
    /// still switch to viewer-only mode at once: stopping onboarding's
    /// reminders cancels the question instead of waiting for it.
    func testALinkOpenedDuringOnboardingSwitchesAtOnceWhenTheSystemIsSlow() async throws {
        let device = try Device(self)
        let silent = SilentNotificationCenter()
        device.otherCenter = silent
        let service = SharingStubService()
        let composition = device.makeComposition(sharing: device.sharing(service))
        await composition.launch()
        XCTAssertEqual(composition.phase.kind, .onboarding)
        try await waitUntil("the reminders to ask the system") { silent.questions > 0 }

        let link = try XCTUnwrap(InviteLink(inviteID: UUID(), token: token))
        composition.openInviteLink(try XCTUnwrap(link.url(host: service.host)))
        await composition.handlingInviteLink?.value

        XCTAssertEqual(composition.phase.kind, .viewerOnly)
        XCTAssertEqual(composition.recipientInvite?.inviteID, link.inviteID)
        XCTAssertEqual(silent.cancelled, silent.questions, "every unanswered question was given up")
    }

    // MARK: Helpers

    /// A fresh install opened from a link, in viewer-only mode on that invite.
    private func openedInvite() async throws
        -> (Device, AppComposition, SharingStubService, RecipientInviteRoute)
    {
        let device = try Device(self)
        let service = SharingStubService()
        let composition = device.makeComposition(sharing: device.sharing(service))
        let link = try XCTUnwrap(InviteLink(inviteID: UUID(), token: token))
        composition.openInviteLink(try XCTUnwrap(link.url(host: service.host)))
        await composition.launch()
        let route = try XCTUnwrap(composition.recipientInvite)
        let sharing = try XCTUnwrap(composition.phase.sharing)
        // So the poll at app open can't send the redeem the test is about to.
        try await waitUntil("the work at app open") { sharing.appOpenFinished }
        return (device, composition, service, route)
    }

    private struct NotViewerOnly: Error {}

    private func viewerModels(_ composition: AppComposition, file: StaticString = #filePath,
                              line: UInt = #line) throws -> ViewerOnlyModels {
        guard case .viewerOnly(_, let scope) = composition.phase, let models = scope.content else {
            XCTFail("expected viewer-only mode, got \(composition.phase.kind)", file: file, line: line)
            throw NotViewerOnly()
        }
        return models
    }
}

/// A notification center that never answers a question until the asking task
/// is cancelled, as `SystemUserNotificationCenter` behaves when iOS doesn't
/// answer.
@MainActor
final class SilentNotificationCenter: UserNotificationCenter {
    private(set) var questions = 0
    private(set) var cancelled = 0

    func authorization() async -> NotificationAuthorization {
        await silence(.notDetermined)
    }

    func requestAuthorization() async throws -> Bool { false }

    func pendingRequestIdentifiers() async -> [String] {
        await silence([])
    }

    func add(_ request: UNNotificationRequest) async throws {}
    func removePendingRequests(withIdentifiers identifiers: [String]) {}

    /// How many times every pending request was removed, which needs no answer.
    private(set) var removedAll = 0
    func removeAllPendingRequests() { removedAll += 1 }

    private func silence<Value: Sendable>(_ fallback: Value) async -> Value {
        questions += 1
        let gate = CancelGate()
        await withTaskCancellationHandler {
            await gate.wait()
        } onCancel: {
            gate.open()
        }
        cancelled += 1
        return fallback
    }
}

/// Set once by an Observation change handler, which may run on any thread.
private final class ObservedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var isSet: Bool { lock.withLock { value } }

    func set() {
        lock.withLock { value = true }
    }
}

/// Suspends until `open()`, which may come before `wait()`.
private final class CancelGate: @unchecked Sendable {
    private let lock = NSLock()
    private var opened = false
    private var waiting: CheckedContinuation<Void, Never>?

    func wait() async {
        await withCheckedContinuation { continuation in
            let now = lock.withLock { () -> Bool in
                if opened { return true }
                waiting = continuation
                return false
            }
            if now { continuation.resume() }
        }
    }

    func open() {
        let continuation = lock.withLock { () -> CheckedContinuation<Void, Never>? in
            opened = true
            defer { waiting = nil }
            return waiting
        }
        continuation?.resume()
    }
}

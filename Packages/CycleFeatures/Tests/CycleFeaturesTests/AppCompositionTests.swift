// AppComposition: the launch state machine, delete everything and the lock
// boundary (task 10.1; design.md, "Delete everything", "LogStore and view
// models" and the error handling table; Req 9.5, 9.7, 9.10).
//
// Each test runs on a simulated device: a temporary folder for the database
// and the delete intent, and an in-memory Keychain, both kept across launches.
// Everything else is real: StoreBootstrap, GRDBLogStore, DeleteExecutor,
// AppLock and UnlockedScope.
import CycleCore
@testable import CycleFeatures
import CycleStore
import Foundation
import XCTest

@MainActor
final class AppCompositionTests: XCTestCase {
    /// 16 November 2026.
    private nonisolated static let today = LocalDayCalendar.day(year: 2026, month: 11, day: 16)

    // MARK: Launch

    func testAFreshInstallShowsOnboarding() async throws {
        let device = try Device(self)
        let composition = device.makeComposition()
        XCTAssertEqual(composition.phase.kind, .launching)

        await composition.launch()

        guard case .onboarding(let session, let scope) = composition.phase else {
            return XCTFail("expected onboarding, got \(composition.phase.kind)")
        }
        XCTAssertNotNil(scope.content, "no passcode, so onboarding is unlocked")
        XCTAssertEqual(device.opens, 1)
        XCTAssertEqual(device.locks.count, 1)
        XCTAssertTrue(session.lock === device.locks[0])
        let log = try await session.store.snapshot()
        XCTAssertTrue(OnboardingViewModel.needsOnboarding(settings: log.settings))
    }

    func testFinishingOnboardingShowsTheTabsOnTheSameStore() async throws {
        let device = try Device(self)
        let composition = device.makeComposition()
        await composition.launch()
        guard case .onboarding(let session, let scope) = composition.phase, let onboarding = scope.content else {
            return XCTFail("expected onboarding")
        }

        try await onboarding.skipAndFinish()
        composition.finishOnboarding()

        guard case .tracker(let trackerSession, let trackerScope) = composition.phase,
              let models = trackerScope.content else {
            return XCTFail("expected the tabs, got \(composition.phase.kind)")
        }
        XCTAssertTrue(trackerSession === session)
        XCTAssertEqual(device.opens, 1)
        try await waitUntil("Today's first content") { models.today.content != nil }
        guard case .noPrediction = models.today.content?.state else {
            return XCTFail("a new user has no prediction yet")
        }
        XCTAssertNotNil(models.calendar.content)
        XCTAssertNotNil(models.insights.content)
    }

    func testARelaunchWithOnboardingDoneOpensTheTabs() async throws {
        let device = try Device(self)
        try await device.previousRun { store in
            try await store.setBleed(Self.today - 3, flow: .medium)
            try await store.updateSettings { $0.onboardingCompletedDay = Self.today - 30 }
        }
        let composition = device.makeComposition()

        await composition.launch()

        guard case .tracker(_, let scope) = composition.phase, let models = scope.content else {
            return XCTFail("expected the tabs, got \(composition.phase.kind)")
        }
        try await waitUntil("the stored bleed") { models.log.state?.log.days[Self.today - 3] != nil }
        XCTAssertEqual(models.today.content?.chips?.cycleDay, 4)
    }

    // MARK: The shared LogViewModel

    func testOneOwnerRunsTheSharedLogForEveryTab() async throws {
        let device = try Device(self)
        try await device.previousRun { store in
            try await store.updateSettings { $0.onboardingCompletedDay = Self.today - 30 }
        }
        let composition = device.makeComposition()
        await composition.launch()
        guard case .tracker(_, let scope) = composition.phase, let models = scope.content else {
            return XCTFail("expected the tabs")
        }

        XCTAssertFalse(models.today.runsLog)
        XCTAssertFalse(models.calendar.runsLog)
        XCTAssertTrue(models.today.log === models.log)
        XCTAssertTrue(models.calendar.log === models.log)
        XCTAssertTrue(models.insights.log === models.log)
        // No screen runs anything, yet all three follow the store.
        try await waitUntil("the first value") { models.log.state != nil }
        guard case .tracker(let session, _) = composition.phase else { return XCTFail() }
        try await session.store.setBleed(Self.today, flow: nil)
        try await waitUntil("the new bleed in Today, the Calendar and Insights") {
            models.today.content?.isTodayLogged == true
                && models.calendar.content != nil
                && models.insights.content != nil
                && models.log.state?.log.days[Self.today] != nil
        }
    }

    func testTheOwnerMovesToANewDayOnTheSystemNotificationAndOnActive() async throws {
        let device = try Device(self)
        try await device.previousRun { store in
            try await store.updateSettings { $0.onboardingCompletedDay = Self.today - 30 }
        }
        let composition = device.makeComposition()
        await composition.launch()
        guard case .tracker(_, let scope) = composition.phase, let models = scope.content else {
            return XCTFail("expected the tabs")
        }
        try await waitUntil("the first value") { models.log.state?.today == Self.today }

        device.clock.advance(by: 24 * 3600)
        device.notifications.post(name: .NSCalendarDayChanged, object: nil)
        try await waitUntil("the next day") { models.log.state?.today == Self.today + 1 }

        device.clock.advance(by: 24 * 3600)
        composition.sceneBecameActive()
        XCTAssertEqual(models.log.state?.today, Self.today + 2)
    }

    // MARK: Delete everything

    func testADeleteIntentAtLaunchShowsDeletionAndNeverOpensTheStore() async throws {
        let device = try Device(self)
        try await device.previousRun { store in
            try await store.setBleed(Self.today - 1, flow: .light)
            try await store.updateSettings { $0.onboardingCompletedDay = Self.today - 30 }
        }
        var confirmed = DeleteSaga(hasAccount: false)
        confirmed.apply(.confirm)
        try DeleteIntentFile(url: device.intentURL).save(confirmed)
        let composition = device.makeComposition()

        await composition.launch()

        guard case .deleting(let progress) = composition.phase else {
            return XCTFail("expected the delete progress screen, got \(composition.phase.kind)")
        }
        XCTAssertEqual(device.opens, 0, "the store must not be opened while a delete is in progress")
        XCTAssertEqual(device.locks.count, 0)
        XCTAssertFalse(composition.deleteStatus.dataVisible)
        try await waitUntil("the delete to finish") { progress.stage == .erased }
        XCTAssertFalse(AppDatabase.exists(at: device.databaseURL))
        XCTAssertNil(try device.secrets.data(for: SecretAccount.databaseKey))

        progress.startAgain()
        await composition.waitForLaunch()

        guard case .onboarding(let session, _) = composition.phase else {
            return XCTFail("expected onboarding after starting again, got \(composition.phase.kind)")
        }
        XCTAssertEqual(device.opens, 1)
        let log = try await session.store.snapshot()
        XCTAssertTrue(log.days.isEmpty)
    }

    func testDeleteEverythingThenStartAgainOpensAFreshStoreWithANewLock() async throws {
        let device = try Device(self)
        let composition = device.makeComposition()
        try await device.launchToTabs(composition)
        guard case .tracker(let oldSession, _) = composition.phase else { return XCTFail() }
        try await oldSession.store.setBleed(Self.today - 2, flow: .heavy)
        // The trackers added at step 25e go with everything else.
        try await oldSession.store.setTrackerEnabled(.pregnancyTest, enabled: true)
        try await oldSession.store.setTrackerEnabled(.digestion, enabled: true)
        try await oldSession.store.setTracker(.pregnancyTest, day: Self.today - 1, value: .pregnancyTest(.negative))
        try await oldSession.store.setTracker(.symptoms, day: Self.today - 1, value: .symptoms([.cramps]))
        try await oldSession.store.setTracker(.digestion, day: Self.today - 1, value: .digestion([.bloating]))
        weak var oldScope: UnlockedScope<TrackerModels>?
        weak var oldModels: TrackerModels?
        if case .tracker(_, let scope) = composition.phase {
            oldScope = scope
            oldModels = scope.content
        }
        XCTAssertNotNil(oldModels)

        try await composition.deleteEverything()

        guard case .deleting(let progress) = composition.phase else {
            return XCTFail("expected the delete progress screen, got \(composition.phase.kind)")
        }
        XCTAssertNil(composition.phase.session)
        XCTAssertNil(oldScope)
        XCTAssertNil(oldModels, "every view model is dropped before the store closes")
        XCTAssertFalse(composition.deleteStatus.dataVisible)
        XCTAssertNil(try device.secrets.data(for: SecretAccount.databaseKey), "the database key is destroyed")
        try await waitUntil("the delete to finish") { progress.stage == .erased }
        XCTAssertFalse(AppDatabase.exists(at: device.databaseURL))
        do {
            _ = try await oldSession.store.snapshot()
            XCTFail("the old database should be closed")
        } catch {}

        composition.startAgain()
        await composition.waitForLaunch()

        guard case .onboarding(let newSession, let onboarding) = composition.phase else {
            return XCTFail("expected onboarding, got \(composition.phase.kind)")
        }
        XCTAssertNotNil(onboarding.content)
        XCTAssertFalse(newSession === oldSession)
        XCTAssertFalse(newSession.lock === oldSession.lock, "a new AppLock after delete everything")
        XCTAssertEqual(device.locks.count, 2)
        XCTAssertEqual(device.opens, 2)
        let log = try await newSession.store.snapshot()
        XCTAssertTrue(log.days.isEmpty)
        XCTAssertNil(log.settings.onboardingCompletedDay)
        XCTAssertEqual(log.trackers, TrackerSettings(), "every switch back to its default")
    }

    func testADeleteThatCannotStartKeepsTheDataAndTheTabs() async throws {
        let device = try Device(self)
        let composition = device.makeComposition()
        try await device.launchToTabs(composition)
        guard case .tracker(let session, _) = composition.phase else { return XCTFail() }
        try await session.store.setBleed(Self.today - 2, flow: .heavy)
        // The intent record can't be written: its folder is now a file.
        let intentFolder = device.intentURL.deletingLastPathComponent()
        try FileManager.default.removeItem(at: intentFolder)
        try Data().write(to: intentFolder)

        do {
            try await composition.deleteEverything()
            XCTFail("confirm should have thrown")
        } catch {}

        guard case .tracker(let rebuilt, let scope) = composition.phase, let models = scope.content else {
            return XCTFail("expected the tabs again, got \(composition.phase.kind)")
        }
        XCTAssertTrue(rebuilt === session)
        XCTAssertTrue(composition.deleteStatus.dataVisible)
        XCTAssertNotNil(try device.secrets.data(for: SecretAccount.databaseKey))
        try await waitUntil("the data, still there") { models.log.state?.log.days[Self.today - 2] != nil }
    }

    /// On a phone where the app has never asked iOS anything about notifications, iOS
    /// can leave the reminders' first question unanswered for a long time (more than 40
    /// seconds on a new simulator). Delete everything from Settings must still start at
    /// once: it removes every pending request without asking for the list, and the
    /// reminders' pass gives up the question it was waiting on.
    func testDeleteEverythingInTrackerModeStartsAtOnceWhenTheSystemNeverAnswers() async throws {
        let device = try Device(self)
        let silent = SilentNotificationCenter()
        device.otherCenter = silent
        try await device.finishedOnboarding()
        let composition = device.makeComposition()
        await composition.launch()
        guard case .tracker(_, let scope) = composition.phase, let models = scope.content else {
            return XCTFail("expected the tabs, got \(composition.phase.kind)")
        }
        try await waitUntil("the reminders to ask the system") { silent.questions > 0 }
        let settings = models.makeSettings()

        let deleting = Task { await settings.deleteEverything() }
        defer { deleting.cancel() }
        try await waitUntil("the delete to start", timeout: .seconds(2)) { composition.phase.kind == .deleting }

        let outcome = await deleting.value
        XCTAssertEqual(outcome, .started)
        XCTAssertGreaterThan(silent.removedAll, 0, "every pending request was removed")
        XCTAssertEqual(silent.cancelled, silent.questions, "every unanswered question was given up")
        try await waitUntil("the delete to finish") { composition.deleteStatus.phase == .erased }
        XCTAssertFalse(AppDatabase.exists(at: device.databaseURL))
    }

    // MARK: Keychain unavailable

    func testAKeychainThatCannotBeReadShowsUnavailableThenRetrySucceeds() async throws {
        let device = try Device(self)
        device.secrets.isUnavailable = true
        let composition = device.makeComposition()

        await composition.launch()

        XCTAssertEqual(composition.phase.kind, .unavailable)
        XCTAssertNil(composition.phase.session)
        XCTAssertEqual(device.locks.count, 0, "the lock is made only after the store opens")
        XCTAssertFalse(AppDatabase.exists(at: device.databaseURL), "an unreadable key is not a missing key")

        composition.sceneBecameActive()
        await composition.waitForLaunch()
        XCTAssertEqual(composition.phase.kind, .unavailable, "still locked")

        device.secrets.isUnavailable = false
        composition.sceneBecameActive()
        await composition.waitForLaunch()
        XCTAssertEqual(composition.phase.kind, .onboarding)
        XCTAssertEqual(device.locks.count, 1)
    }

    // MARK: The lock

    func testLockingTearsDownTheViewModelsAndKeepsTheSession() async throws {
        let device = try Device(self)
        let composition = device.makeComposition()
        try await device.launchToTabs(composition)
        guard case .tracker(let session, let scope) = composition.phase else { return XCTFail() }
        try await session.lock.setPasscode("2468")
        weak let firstModels = scope.content
        XCTAssertNotNil(firstModels)

        session.lock.scenePhaseChanged(to: .background)

        XCTAssertNil(scope.content)
        XCTAssertNil(firstModels, "nothing that read the log survives the lock")
        guard case .tracker(let lockedSession, _) = composition.phase else { return XCTFail() }
        XCTAssertTrue(lockedSession === session, "the store and services stay open while locked")

        session.lock.scenePhaseChanged(to: .active)
        let result = try await session.lock.unlock(passcode: "2468")
        XCTAssertEqual(result, .accepted)
        let models = try XCTUnwrap(scope.content, "unlocking builds new view models")
        try await waitUntil("the new models to follow the store") { models.today.content != nil }
    }

    func testAPasscodeSetEarlierStartsLockedWithNoViewModels() async throws {
        let device = try Device(self)
        try await device.previousRun { store in
            try await store.updateSettings { $0.onboardingCompletedDay = Self.today - 30 }
        }
        try await device.makeLock().setPasscode("1357")
        let composition = device.makeComposition()

        await composition.launch()

        guard case .tracker(let session, let scope) = composition.phase else {
            return XCTFail("expected the tabs, got \(composition.phase.kind)")
        }
        XCTAssertEqual(session.lock.state, .locked)
        XCTAssertNil(scope.content)
        _ = try await session.lock.unlock(passcode: "1357")
        XCTAssertNotNil(scope.content)
    }

    // MARK: Costume Shuffle and the start-up animation (docs/costume-launch/)

    func testAShufflePickIsSavedAtLaunchAndConsecutiveLaunchesDiffer() async throws {
        let device = try Device(self)
        try await device.previousRun { store in
            try await store.updateSettings {
                $0.onboardingCompletedDay = Self.today - 30
                $0.themeId = "costumeShuffle"
            }
        }
        var picks: [String?] = []
        for _ in 0..<3 {
            let composition = device.makeComposition()
            await composition.launch()
            guard case .tracker(let session, _) = composition.phase else {
                return XCTFail("expected the tabs, got \(composition.phase.kind)")
            }
            let settings = try await session.store.snapshot().settings
            XCTAssertEqual(settings.themeId, "costumeShuffle", "Shuffle stays the choice")
            picks.append(settings.costumeLastPick)
            try await device.quit(session)
        }
        XCTAssertEqual(picks, ["costumeElevator", "costumeVampire", "costumeSlasher"])
    }

    func testANonShuffleThemeWritesNoPick() async throws {
        let device = try Device(self)
        try await device.previousRun { store in
            try await store.updateSettings {
                $0.onboardingCompletedDay = Self.today - 30
                $0.themeId = "costumeVampire"
            }
        }
        let composition = device.makeComposition()
        await composition.launch()
        guard case .tracker(let session, _) = composition.phase else { return XCTFail() }
        let settings = try await session.store.snapshot().settings
        XCTAssertEqual(settings.themeId, "costumeVampire")
        XCTAssertNil(settings.costumeLastPick)
    }

    func testTheStartUpIsConsumedOnceAndSurvivesLockAndUnlock() async throws {
        let device = try Device(self)
        let composition = device.makeComposition()
        try await device.launchToTabs(composition)
        guard case .tracker(let session, let scope) = composition.phase else { return XCTFail() }

        XCTAssertTrue(composition.consumeStartUp(), "the first unlocked tracker appearance")
        XCTAssertFalse(composition.consumeStartUp(), "once per cold launch")

        try await session.lock.setPasscode("2468")
        session.lock.scenePhaseChanged(to: .background)
        XCTAssertNil(scope.content)
        session.lock.scenePhaseChanged(to: .active)
        _ = try await session.lock.unlock(passcode: "2468")
        XCTAssertNotNil(scope.content)
        XCTAssertFalse(composition.consumeStartUp(), "unlocking again never replays it")
    }

    func testPlayStartUpIsARequestTakenOnce() async throws {
        let device = try Device(self)
        let composition = device.makeComposition()
        try await device.launchToTabs(composition)
        XCTAssertTrue(composition.consumeStartUp())
        XCTAssertFalse(composition.startUpReplayRequested)

        composition.requestStartUpReplay()

        XCTAssertTrue(composition.startUpReplayRequested)
        XCTAssertTrue(composition.takeStartUpReplay())
        XCTAssertFalse(composition.startUpReplayRequested)
        XCTAssertFalse(composition.takeStartUpReplay())
        XCTAssertFalse(composition.consumeStartUp(), "a replay is not a new cold launch")
    }

    // MARK: Invite links (task 7.9)

    func testAValidInviteLinkIsKeptUntilTakenAndAnythingElseIsIgnored() async throws {
        let device = try Device(self)
        let composition = device.makeComposition()
        let host = Device.serviceHost
        let first = try XCTUnwrap(InviteLink(inviteID: UUID(), token: Data(0..<16)))
        let second = try XCTUnwrap(InviteLink(inviteID: UUID(), token: Data(16..<32)))
        XCTAssertNil(composition.pendingInviteLink)

        // A cold start from a link can call `.onOpenURL` before the launch ends.
        XCTAssertTrue(composition.openInviteLink(try XCTUnwrap(first.url(host: host))))
        XCTAssertEqual(composition.pendingInviteLink, first)

        let firstURL = try XCTUnwrap(first.url(host: host)).absoluteString
        let ignored = [
            firstURL.replacingOccurrences(of: host, with: "other.example"),
            firstURL.replacingOccurrences(of: "/i#", with: "/i/#"),
            firstURL.replacingOccurrences(of: "https:", with: "http:"),
            "https://\(host)/i",
            "https://\(host)/invites/\(first.inviteID.uuidString.lowercased())",
            "cycletracker://open",
        ]
        for text in ignored {
            XCTAssertFalse(composition.openInviteLink(try XCTUnwrap(URL(string: text))), text)
            XCTAssertEqual(composition.pendingInviteLink, first, "an ignored link changes nothing: \(text)")
        }

        await composition.launch()
        XCTAssertEqual(composition.phase.kind, .onboarding, "nothing acts on the link yet")
        XCTAssertEqual(composition.pendingInviteLink, first)

        XCTAssertTrue(composition.openInviteLink(try XCTUnwrap(second.url(host: host))))
        XCTAssertEqual(composition.pendingInviteLink, second, "a newer link replaces the older one")
        XCTAssertEqual(composition.takePendingInviteLink(), second)
        XCTAssertNil(composition.pendingInviteLink)
        XCTAssertNil(composition.takePendingInviteLink())
    }

    func testOpeningALinkStoresNothing() async throws {
        let device = try Device(self)
        let composition = device.makeComposition()
        await composition.launch()
        let session = try XCTUnwrap(composition.phase.session)
        let before = try device.secrets.allAccounts()

        let link = try XCTUnwrap(InviteLink(inviteID: UUID(), token: Data(0..<16)))
        XCTAssertTrue(composition.openInviteLink(try XCTUnwrap(link.url(host: Device.serviceHost))))

        XCTAssertEqual(try device.secrets.allAccounts(), before, "no Keychain item")
        XCTAssertEqual(try InviteSecrets(database: session.database, secrets: device.secrets).openInvites(), [],
                       "no invite_local row")
    }

    func testWithNoServiceHostEveryLinkIsIgnored() throws {
        let device = try Device(self)
        let composition = device.makeComposition(serviceHost: nil)
        let link = try XCTUnwrap(InviteLink(inviteID: UUID(), token: Data(0..<16)))
        XCTAssertFalse(composition.openInviteLink(try XCTUnwrap(link.url(host: Device.serviceHost))))
        XCTAssertNil(composition.pendingInviteLink)
    }
}

// MARK: - Shared LogViewModel ownership

/// The `runsLog` switch on the view models that wrap a shared `LogViewModel`.
@MainActor
final class SharedLogRunTests: XCTestCase {
    func testTodayAndCalendarDoNotRunASharedLogTheyDoNotOwn() async throws {
        let store = try makeEncryptedStore(self)
        let log = LogViewModel(store: store)
        let today = TodayViewModel(store: store, log: log, runsLog: false)
        let calendar = CalendarViewModel(log: log, runsLog: false)
        let todayRun = Task { await today.run() }
        defer { todayRun.cancel() }
        await calendar.run()  // returns at once
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertNil(log.state, "nothing ran the log yet")

        let owner = Task { await log.run() }
        defer { owner.cancel() }
        try await waitUntil("the owner's first value") { today.content != nil && calendar.content != nil }
    }

    func testByDefaultTheyStillRunTheirLog() async throws {
        let store = try makeEncryptedStore(self)
        let today = TodayViewModel(store: store)
        XCTAssertTrue(today.runsLog)
        let calendar = CalendarViewModel(store: store)
        XCTAssertTrue(calendar.runsLog)
        let runs = [Task { await today.run() }, Task { await calendar.run() }]
        defer { runs.forEach { $0.cancel() } }
        try await waitUntil("both to follow the store") { today.content != nil && calendar.content != nil }
    }
}

// MARK: - Device

/// One simulated install, kept across launches: a folder for the database and
/// the delete intent, an in-memory Keychain and install marker.
@MainActor
final class Device {
    let folder: URL
    let secrets = SwitchableSecretStore()
    let marker = InMemoryInstallMarker()
    let center = InMemoryUserNotificationCenter()
    /// Used in place of `center` when set, for a system that behaves differently.
    var otherCenter: (any UserNotificationCenter)?
    let notifications = NotificationCenter()
    let clock: TestClock
    /// How many times a composition opened the store.
    private(set) var opens = 0
    /// How many `LogStore`s a composition made. Viewer-only mode makes none.
    private(set) var storesMade = 0
    /// Every lock a composition made, in order.
    private(set) var locks: [AppLock] = []

    var databaseURL: URL { folder.appendingPathComponent("CycleStore/log.sqlite") }
    var intentURL: URL { folder.appendingPathComponent("Intent/delete-intent.json") }

    init(_ testCase: XCTestCase) throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("composition-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Intent"),
                                                withIntermediateDirectories: true)
        let folder = self.folder
        testCase.addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        clock = TestClock(day: LocalDayCalendar.day(year: 2026, month: 11, day: 16), hour: 9,
                          timeZone: TimeZone(identifier: "Europe/London")!)
    }

    func makeLock() -> AppLock {
        AppLock(secrets: secrets, biometrics: StubBiometricAuthenticator(availability: .unavailable),
                clock: ManualLockClock(), hasher: PasscodeHasher(iterations: 1_000))
    }

    /// The Sharing Service host the test builds use.
    static let serviceHost = "sharing.example"

    func makeComposition(serviceHost: String? = Device.serviceHost,
                         sharing: SharingEnvironment? = nil,
                         costumeShuffler: CostumeShuffler? = .inOrder) -> AppComposition {
        AppComposition(environment: AppEnvironment(
            makeDeleteExecutor: { [unowned self] in
                DeleteExecutor(databaseURL: databaseURL, intent: DeleteIntentFile(url: intentURL),
                               secrets: secrets, server: NoSharingAccount(), jitter: { 0 })
            },
            openDatabase: { [unowned self] in
                opens += 1
                return try StoreBootstrap(databaseURL: databaseURL, secrets: secrets, marker: marker).open().database
            },
            makeAppLock: { [unowned self] in
                let lock = makeLock()
                locks.append(lock)
                return lock
            },
            makeStore: { [unowned self] database in
                storesMade += 1
                return GRDBLogStore(database: database)
            },
            makeNotificationCenter: { [unowned self] in otherCenter ?? center },
            clock: clock.dayClock,
            notificationCenter: notifications,
            exportWriter: TemporaryExportFileWriter(directory: folder.appendingPathComponent("Export")),
            // With sharing, links are read for its host.
            serviceHost: sharing?.host ?? serviceHost,
            sharing: sharing,
            costumeShuffler: costumeShuffler
        ))
    }

    /// What an earlier run of the app left: the database written by `write`,
    /// then closed.
    func previousRun(_ write: (GRDBLogStore) async throws -> Void) async throws {
        let database = try StoreBootstrap(databaseURL: databaseURL, secrets: secrets, marker: marker).open().database
        try await write(GRDBLogStore(database: database))
        try database.close()
    }

    /// Ends a launch's session as quitting the app would: its services stop
    /// and its database closes, so the next composition is a cold launch.
    func quit(_ session: AppSession) async throws {
        await session.stopServices()
        try session.database.close()
    }

    /// Launches a fresh install and finishes onboarding with Skip.
    func launchToTabs(_ composition: AppComposition) async throws {
        await composition.launch()
        guard case .onboarding(_, let scope) = composition.phase, let onboarding = scope.content else {
            throw Unexpected()
        }
        try await onboarding.skipAndFinish()
        composition.finishOnboarding()
        guard case .tracker(_, let tabs) = composition.phase, let models = tabs.content else { throw Unexpected() }
        try await waitUntil("the tabs' first content") { models.today.content != nil }
    }

    struct Unexpected: Error {}
}

/// An in-memory Keychain that can act as if the phone were locked: every call
/// throws, as the data protection keychain does for `WhenUnlocked` items.
final class SwitchableSecretStore: ListableSecretStore, @unchecked Sendable {
    struct Unavailable: Error {}

    private let base = InMemorySecretStore()
    private let lock = NSLock()
    private var unavailable = false

    var isUnavailable: Bool {
        get { lock.withLock { unavailable } }
        set { lock.withLock { unavailable = newValue } }
    }

    private func check() throws {
        if isUnavailable { throw Unavailable() }
    }

    func data(for account: String) throws -> Data? {
        try check()
        return try base.data(for: account)
    }

    func setData(_ data: Data, for account: String) throws {
        try check()
        try base.setData(data, for: account)
    }

    func removeData(for account: String) throws {
        try check()
        try base.removeData(for: account)
    }

    func removeAll() throws {
        try check()
        try base.removeAll()
    }

    func allAccounts() throws -> [String] {
        try check()
        return try base.allAccounts()
    }
}

// A Viewer's "expected soon" reminders (step 25f; Req 10.7 to 10.11).
import CryptoKit
import CycleCore
import CycleFeatures
import CycleStore
import Foundation
import UserNotifications
import XCTest

@MainActor
final class ViewerReminderSchedulerTests: XCTestCase {
    private typealias F = ReminderFixture

    /// A Viewer with one connection, a fake service and a fake notification
    /// center, at 12:00 London time on `F.today`.
    @MainActor
    private final class Harness {
        let database: AppDatabase
        let secrets = InMemorySecretStore()
        let store: ViewerStore
        let fetcher = ScriptedFetcher()
        let clock = TestClock(day: F.today, hour: 12, timeZone: F.london)
        let center: InMemoryUserNotificationCenter
        let engine: ViewerSyncEngine
        let scheduler: ViewerReminderScheduler
        private(set) var id = UUID()
        private(set) var grant = makeGrantID()
        private(set) var key = ShareCrypto.makeGrantKey()

        init(_ testCase: XCTestCase, status: NotificationAuthorization, promptAnswer: Bool = true,
             viewerWord: String? = nil) throws {
            database = try makeDatabase(testCase)
            store = try ViewerStore(database: database, secrets: secrets)
            center = InMemoryUserNotificationCenter(status: status, promptAnswer: promptAnswer)
            let clock = self.clock
            engine = ViewerSyncEngine(store: store, fetcher: fetcher, now: { clock.now })
            scheduler = ViewerReminderScheduler(store: store, sync: engine, center: center, clock: clock.dayClock,
                                                viewerWord: { viewerWord })
        }

        func connect() async throws {
            id = try await store.addConnection(grantID: grant, grantKey: key)
        }

        /// The owner shares `snapshot`; the next sync delivers it.
        func share(_ snapshot: ViewerSnapshot) throws {
            let ownerSecrets = InMemorySecretStore()
            try GrantKeys.store(key, for: grant, in: ownerSecrets)
            let blob = try SnapshotSealer(secrets: ownerSecrets).seal(snapshot, for: grant).blob
            fetcher.answer(grant, with: .outcome(.snapshot(blob: blob, etag: SnapshotETag(rawValue: "e\(snapshot.seq)"))))
        }

        func removedByOwner() {
            fetcher.answer(grant, with: .outcome(.empty))
        }

        var viewerIdentifiers: [String] {
            center.pending.map(\.identifier).filter { $0.hasPrefix(ViewerReminderRequest.identifierPrefix) }
        }
    }

    /// Sam's copy: the range starts on `F.rangeStart`, 4 December 2026.
    private func withPrediction(seq: UInt64, name: String? = "Sam") -> ViewerSnapshot {
        ViewerSnapshot(seq: seq, owner: OwnerDisplay(name: name, lexicon: Lexicon(periodWord: "visitor")),
                       slots: [.cycleAndPrediction: .cycleAndPrediction(cycle: SharedCycle(
                                   currentCycleDay: 9, phase: .after, predictedRange: F.rangeStart...(F.rangeStart + 4))),
                               .bleedDays: .bleedDays(days: [SharedBleedDay(day: F.today - 8, flow: .light)])])
    }

    private func bleedDaysOnly(seq: UInt64) -> ViewerSnapshot {
        ViewerSnapshot(seq: seq, owner: OwnerDisplay(name: "Sam"),
                       slots: [.bleedDays: .bleedDays(days: [SharedBleedDay(day: F.today - 8, flow: .light)])])
    }

    private let on = ViewerReminderConfig(isOn: true, daysBefore: 2, time: TimeOfDay(hour: 9))

    private func ready(_ h: Harness) async throws {
        try await h.connect()
        try h.share(withPrediction(seq: 1))
        _ = await h.engine.syncAll()
    }

    // MARK: Turning it on (Req 10.1)

    func testTurningItOnAsksForPermissionThenSchedulesOneReminder() async throws {
        let h = try Harness(self, status: .notDetermined)
        try await ready(h)

        let change = try await h.scheduler.setReminder(on, for: h.id)
        XCTAssertEqual(change, .saved)
        XCTAssertEqual(h.center.authorizationRequests, 1)
        XCTAssertEqual(h.viewerIdentifiers, [ViewerReminderRequest.identifier(for: h.id)])
        let request = try XCTUnwrap(h.center.pending.first)
        XCTAssertEqual(request.content.body, "Heads up for the next few days")
        let trigger = try XCTUnwrap(request.trigger as? UNCalendarNotificationTrigger)
        let parts = trigger.dateComponents
        XCTAssertEqual([parts.year, parts.month, parts.day, parts.hour, parts.minute], [2026, 12, 2, 9, 0])
        XCTAssertFalse(trigger.repeats)

        // Changing the time asks nothing more.
        var later = on
        later.time = TimeOfDay(hour: 18, minute: 15)
        _ = try await h.scheduler.setReminder(later, for: h.id)
        XCTAssertEqual(h.center.authorizationRequests, 1)
        let moved = try XCTUnwrap(h.center.pending.first?.trigger as? UNCalendarNotificationTrigger)
        XCTAssertEqual(moved.dateComponents.hour, 18)
        XCTAssertEqual(h.viewerIdentifiers.count, 1)
    }

    func testDecliningOrDeniedPermissionSavesNothing() async throws {
        let declined = try Harness(self, status: .notDetermined, promptAnswer: false)
        try await ready(declined)
        let first = try await declined.scheduler.setReminder(on, for: declined.id)
        XCTAssertEqual(first, .declined)
        let notSaved = await declined.store.connections
        XCTAssertNil(notSaved.first?.reminder)
        XCTAssertTrue(declined.center.pending.isEmpty)

        let denied = try Harness(self, status: .denied)
        try await ready(denied)
        let second = try await denied.scheduler.setReminder(on, for: denied.id)
        XCTAssertEqual(second, .previouslyDenied)
        XCTAssertEqual(denied.center.authorizationRequests, 0)
        let stillNotSaved = await denied.store.connections
        XCTAssertNil(stillNotSaved.first?.reminder)
    }

    func testTheDefaultTextAvoidsTheOwnersNameAndWordAndTheViewersOwnWord() async throws {
        let h = try Harness(self, status: .allowed, viewerWord: "heads")
        try await h.connect()
        try h.share(withPrediction(seq: 1, name: "Sam"))
        _ = await h.engine.syncAll()
        _ = try await h.scheduler.setReminder(on, for: h.id)
        let body = try XCTUnwrap(h.center.pending.first?.content.body)
        XCTAssertEqual(body, "Something to plan for soon")
        for word in ["heads", "sam", "visitor", "period", "bleed", "cycle"] {
            XCTAssertFalse(body.lowercased().contains(word), body)
        }
        let placeholder = await h.scheduler.defaultText(for: OwnerDisplay(name: "Sam", lexicon: Lexicon(periodWord: "visitor")))
        XCTAssertEqual(placeholder, body)
    }

    // MARK: Revocation

    func testASyncWithoutTheCategoryRemovesTheReminderAndForgetsIt() async throws {
        let h = try Harness(self, status: .allowed)
        try await ready(h)
        let runner = Task { await h.scheduler.run() }
        defer { runner.cancel() }
        _ = try await h.scheduler.setReminder(on, for: h.id)
        XCTAssertEqual(h.viewerIdentifiers.count, 1)

        try h.share(bleedDaysOnly(seq: 2))
        _ = await h.engine.syncAll()
        try await waitUntil("removed") { h.viewerIdentifiers.isEmpty }
        let forgotten = await h.store.connections
        XCTAssertNil(forgotten.first?.reminder)
    }

    func testTheSyncWhenTheAppBecomesActiveCancelsARevokedReminder() async throws {
        let h = try Harness(self, status: .allowed)
        try await ready(h)
        _ = try await h.scheduler.setReminder(on, for: h.id)
        XCTAssertEqual(h.viewerIdentifiers.count, 1)
        let fetchesBefore = h.fetcher.fetches.count

        // The owner removed this Viewer; "Shared with me" was never opened.
        h.removedByOwner()
        await h.scheduler.refresh()
        XCTAssertEqual(h.fetcher.fetches.count, fetchesBefore + 1)
        XCTAssertTrue(h.viewerIdentifiers.isEmpty)
        let forgotten = await h.store.connections
        XCTAssertNil(forgotten.first?.reminder)
    }

    func testTheSyncWhenTheAppBecomesActiveFetchesOnlyConnectionsWithAReminderOn() async throws {
        let h = try Harness(self, status: .allowed)
        try await ready(h)
        let fetchesBefore = h.fetcher.fetches.count
        await h.scheduler.refresh()
        XCTAssertEqual(h.fetcher.fetches.count, fetchesBefore, "no reminder on: nothing fetched")
    }

    /// A cold launch: `run()` syncs the connections with a reminder on before
    /// anything else, since the app's "became active" came before the session.
    func testStartingSyncsConnectionsWithAReminderOnFirst() async throws {
        let h = try Harness(self, status: .allowed)
        try await ready(h)
        _ = try await h.scheduler.setReminder(on, for: h.id)
        XCTAssertEqual(h.viewerIdentifiers.count, 1)
        let fetchesBefore = h.fetcher.fetches.count

        h.removedByOwner()
        let runner = Task { await h.scheduler.run() }
        defer { runner.cancel() }
        try await waitUntil("removed at start") { h.viewerIdentifiers.isEmpty }
        XCTAssertEqual(h.fetcher.fetches.count, fetchesBefore + 1)
    }

    /// The background refresh task's run removes a revoked reminder before it
    /// returns, so iOS can't suspend the app in between.
    func testTheBackgroundRunRemovesARevokedReminderBeforeItEnds() async throws {
        let h = try Harness(self, status: .allowed)
        try await ready(h)
        _ = try await h.scheduler.setReminder(on, for: h.id)
        XCTAssertEqual(h.viewerIdentifiers.count, 1)

        h.removedByOwner()
        let background = BackgroundShareSync(availability: SwitchableAvailability(true))
        background.viewer = h.engine
        background.viewerReminders = h.scheduler
        _ = await background.perform()
        XCTAssertTrue(h.viewerIdentifiers.isEmpty)
    }

    /// Delete everything: after `removeAll()` nothing is added back, even by a
    /// pass already under way, until `run()` starts again.
    func testRemoveAllSuspendsUntilRunStartsAgain() async throws {
        let h = try Harness(self, status: .allowed)
        try await ready(h)
        _ = try await h.scheduler.setReminder(on, for: h.id)
        await h.scheduler.removeAll()
        await h.scheduler.replan()
        await h.scheduler.refresh()
        XCTAssertTrue(h.center.pending.isEmpty)

        // Delete everything failed: the services start again and plan afresh.
        let runner = Task { await h.scheduler.run() }
        defer { runner.cancel() }
        try await waitUntil("planned again") { h.viewerIdentifiers.count == 1 }
    }

    // MARK: The two kinds of reminder

    func testTheOwnersRemindersAndTheViewersNeverRemoveEachOther() async throws {
        let h = try Harness(self, status: .allowed)
        try await ready(h)
        _ = try await h.scheduler.setReminder(on, for: h.id)
        let viewerID = ViewerReminderRequest.identifier(for: h.id)

        // The owner's own reminders, on the same center: turned on, then off.
        let store = try makeEncryptedStore(self)
        try await store.setBleed(F.bleedDay, flow: nil)
        let owner = ReminderScheduler(store: store, center: h.center, clock: h.clock.dayClock)
        await owner.reschedule(for: F.state(F.allOn()))
        XCTAssertEqual(h.center.reminderIdentifiers, F.allIdentifiers)
        XCTAssertEqual(h.viewerIdentifiers, [viewerID], "the owner's pass keeps the Viewer reminder")
        await owner.reschedule(for: F.state(F.allOn(enabled: false)))
        XCTAssertEqual(h.center.reminderIdentifiers, [])
        XCTAssertEqual(h.viewerIdentifiers, [viewerID], "turning the owner's reminders off keeps it too")

        // And the other way round: the Viewer reminder goes, the owner's stay.
        await owner.reschedule(for: F.state(F.allOn()))
        let listsBefore = h.center.listCount
        var off = on
        off.isOn = false
        _ = try await h.scheduler.setReminder(off, for: h.id)
        XCTAssertEqual(h.viewerIdentifiers, [])
        XCTAssertEqual(h.center.reminderIdentifiers, F.allIdentifiers)
        XCTAssertEqual(h.center.listCount, listsBefore, "the Viewer scheduler never lists pending requests")
    }

    func testRemoveAllClearsEveryPendingNotification() async throws {
        let h = try Harness(self, status: .allowed)
        try await ready(h)
        _ = try await h.scheduler.setReminder(on, for: h.id)
        await h.scheduler.removeAll()
        XCTAssertTrue(h.center.pending.isEmpty)
    }

    // MARK: Timing

    func testAReminderWhoseMomentHasPassedIsNotScheduled() async throws {
        let h = try Harness(self, status: .allowed)
        try await ready(h)
        var tooLate = on
        tooLate.daysBefore = 5
        // 4 December minus 5 days is 29 November, still ahead; move the clock past it.
        h.clock.advance(by: 9 * 86_400)
        _ = try await h.scheduler.setReminder(tooLate, for: h.id)
        XCTAssertTrue(h.viewerIdentifiers.isEmpty)
        let saved = await h.store.connections
        XCTAssertEqual(saved.first?.reminder, tooLate, "the choices are kept")
    }

    func testATestDelayFiresAfterThatManySeconds() throws {
        let request = ViewerReminderRequest(connectionID: UUID(), body: "x", day: F.rangeStart, time: TimeOfDay(hour: 9))
        let notification = ViewerReminderScheduler.notificationRequest(for: request, testDelay: 20)
        let trigger = try XCTUnwrap(notification.trigger as? UNTimeIntervalNotificationTrigger)
        XCTAssertEqual(trigger.timeInterval, 20)
        XCTAssertNil(notification.content.title.isEmpty ? nil : notification.content.title)
    }
}

// ReminderScheduler against an in-memory notification center (task 8.12; Req 10.1,
// 10.2, 10.3, 10.4, 10.5, 10.6). The store is a real encrypted GRDBLogStore where the
// switch is saved; other tests pass a LogState straight to `reschedule(for:)`.
import CycleCore
import CycleFeatures
import CycleStore
import Foundation
import UserNotifications
import XCTest

@MainActor
final class ReminderSchedulerTests: XCTestCase {
    private typealias F = ReminderFixture

    private struct Harness {
        let store: GRDBLogStore
        let recording: RecordingLogStore
        let center: InMemoryUserNotificationCenter
        let scheduler: ReminderScheduler
    }

    /// A scheduler at 12:00 London time on `F.today`, over a new store that holds the
    /// one user bleed and `reminders`.
    private func makeHarness(_ status: NotificationAuthorization, promptAnswer: Bool = true,
                             reminders: ReminderSettings = F.allOn(enabled: false)) async throws -> Harness {
        let store = try makeEncryptedStore(self)
        try await store.setBleed(F.bleedDay, flow: nil)
        try await store.updateSettings { $0.reminders = reminders }
        let recording = RecordingLogStore(store)
        let center = InMemoryUserNotificationCenter(status: status, promptAnswer: promptAnswer)
        let clock = TestClock(day: F.today, hour: 12, timeZone: F.london)
        let scheduler = ReminderScheduler(store: recording, center: center, clock: clock.dayClock)
        return Harness(store: store, recording: recording, center: center, scheduler: scheduler)
    }

    private func storedReminders(_ h: Harness) async throws -> ReminderSettings {
        try await h.store.snapshot().settings.reminders
    }

    // MARK: - Permission (Req 10.1)

    func testTheFixtureGivesAnEstimateSoExpectedSoonCanBePlanned() {
        XCTAssertEqual(F.state(F.allOn()).cycle.prediction,
                       .estimate(range: F.rangeStart...(F.rangeStart + 8), early: true, irregular: false))
    }

    func testTurningOnAsksForPermissionThenSavesTheSwitchAndSchedules() async throws {
        let h = try await makeHarness(.notDetermined, promptAnswer: true)

        let outcome = try await h.scheduler.turnOnReminders()

        XCTAssertEqual(outcome, .granted)
        XCTAssertEqual(h.center.authorizationRequests, 1)
        let stored = try await storedReminders(h)
        XCTAssertTrue(stored.notificationsEnabled)
        XCTAssertEqual(h.center.reminderIdentifiers, F.allIdentifiers)
    }

    func testTurningOnWhenAlreadyAllowedDoesNotAskAgain() async throws {
        let h = try await makeHarness(.allowed)

        let outcome = try await h.scheduler.turnOnReminders()

        XCTAssertEqual(outcome, .granted)
        XCTAssertEqual(h.center.authorizationRequests, 0)
        XCTAssertEqual(h.center.reminderIdentifiers, F.allIdentifiers)
    }

    func testReschedulingNeverAsksForPermissionEvenWithTheSwitchOn() async throws {
        let h = try await makeHarness(.notDetermined)

        // The stored switch is on although the prompt was never answered, as after an
        // import. Nothing may be scheduled and nothing may ask.
        await h.scheduler.reschedule(for: F.state(F.allOn()))
        await h.scheduler.reschedule(for: F.state(F.allOn(), paused: true))
        await h.scheduler.removeAllReminders()

        XCTAssertEqual(h.center.authorizationRequests, 0)
        XCTAssertEqual(h.center.status, .notDetermined)
        XCTAssertEqual(h.center.reminderIdentifiers, [])
    }

    func testDecliningThePromptLeavesTheSwitchOffAndNothingScheduled() async throws {
        let h = try await makeHarness(.notDetermined, promptAnswer: false)

        let outcome = try await h.scheduler.turnOnReminders()

        XCTAssertEqual(outcome, .denied)
        XCTAssertEqual(h.center.authorizationRequests, 1)
        let stored = try await storedReminders(h)
        XCTAssertFalse(stored.notificationsEnabled)
        XCTAssertEqual(h.center.pending.count, 0)
        XCTAssertFalse(h.recording.writes.contains("updateSettings"))

        // iOS remembers the answer: the next try shows no prompt.
        let again = try await h.scheduler.turnOnReminders()
        XCTAssertEqual(again, .previouslyDenied)
        XCTAssertEqual(h.center.authorizationRequests, 1)
        XCTAssertEqual(h.center.pending.count, 0)
    }

    func testAlreadyDeniedInIOSSettingsShowsNoPromptAndWritesNothing() async throws {
        let h = try await makeHarness(.denied)

        let outcome = try await h.scheduler.turnOnReminders()

        XCTAssertEqual(outcome, .previouslyDenied)
        XCTAssertEqual(h.center.authorizationRequests, 0)
        XCTAssertEqual(h.recording.writes, [])
        XCTAssertEqual(h.center.pending.count, 0)
    }

    func testNotificationsTurnedOffInIOSSettingsRemoveEveryReminderUntilTurnedBackOn() async throws {
        let h = try await makeHarness(.allowed)
        let other = F.otherRequest("other.ping")
        try await h.center.add(other)
        let state = F.state(F.allOn())
        await h.scheduler.reschedule(for: state)
        XCTAssertEqual(h.center.reminderIdentifiers, F.allIdentifiers)

        h.center.status = .denied
        await h.scheduler.reschedule(for: state)
        XCTAssertEqual(h.center.reminderIdentifiers, [])
        XCTAssertTrue(h.center.pendingRequest(withIdentifier: "other.ping") === other)

        h.center.status = .allowed
        await h.scheduler.reschedule(for: state)
        XCTAssertEqual(h.center.reminderIdentifiers, F.allIdentifiers)
        XCTAssertEqual(h.center.authorizationRequests, 0)
    }

    // MARK: - Switches (Req 10.2)

    func testEachReminderIsSwitchableOnItsOwn() async throws {
        let h = try await makeHarness(.allowed)
        let kinds = ReminderKind.allCases
        // Every combination, in an order that switches kinds both on and off.
        for mask in [7, 0, 1, 6, 2, 5, 4, 3, 0] {
            var settings = ReminderSettings(notificationsEnabled: true)
            let chosen = kinds.enumerated().filter { mask & (1 << $0.offset) != 0 }.map(\.element)
            for kind in chosen { settings[kind].isOn = true }

            await h.scheduler.reschedule(for: F.state(settings))

            XCTAssertEqual(h.center.reminderIdentifiers, Set(chosen.map(\.notificationIdentifier)), "mask \(mask)")
        }
    }

    func testMasterSwitchOffRemovesEveryReminderRequestAndKeepsTheChoices() async throws {
        let h = try await makeHarness(.allowed)
        let other = F.otherRequest("other.ping")
        try await h.center.add(other)
        _ = try await h.scheduler.turnOnReminders()
        // A reminder identifier this version no longer plans, left by an older one.
        try await h.center.add(F.otherRequest("reminder.legacy"))
        XCTAssertEqual(h.center.reminderIdentifiers, F.allIdentifiers.union(["reminder.legacy"]))

        try await h.scheduler.turnOffReminders()

        XCTAssertEqual(h.center.reminderIdentifiers, [])
        XCTAssertTrue(h.center.pendingRequest(withIdentifier: "other.ping") === other)
        let stored = try await storedReminders(h)
        XCTAssertFalse(stored.notificationsEnabled)
        XCTAssertTrue(ReminderKind.allCases.allSatisfy { stored[$0].isOn })
    }

    // MARK: - Pause (Req 10.6)

    func testPauseRemovesOnlyExpectedSoonAndResumingBringsItBack() async throws {
        let h = try await makeHarness(.allowed)
        await h.scheduler.reschedule(for: F.state(F.allOn()))
        let dailyBefore = try XCTUnwrap(h.center.reminder(.dailyLog))

        await h.scheduler.reschedule(for: F.state(F.allOn(), paused: true))
        XCTAssertEqual(h.center.reminderIdentifiers, F.dailyIdentifiers)
        XCTAssertEqual(h.center.reminder(.dailyLog)?.content.body, dailyBefore.content.body)
        XCTAssertEqual(h.center.trigger(.dailyLog)?.dateComponents.hour, 20)

        var resumed = F.log(F.allOn())
        resumed.pauses = [PauseSpan(from: F.today, to: F.today)]
        await h.scheduler.reschedule(for: LogState(log: resumed, today: F.today))
        XCTAssertEqual(h.center.reminderIdentifiers, F.allIdentifiers)
    }

    // MARK: - Text (Req 10.3, 10.4)

    func testUserTextIsUsedExactlyAsWrittenAndBlankTextFallsBackToTheDefault() async throws {
        let h = try await makeHarness(.allowed)
        var settings = F.allOn()
        settings.dailyLog.customText = "  Water the plants 🌱 "
        settings.expectedSoon.customText = "Pack the bag"
        settings.medication.customText = "   \n"

        await h.scheduler.reschedule(for: F.state(settings))

        XCTAssertEqual(h.center.reminder(.dailyLog)?.content.body, "  Water the plants 🌱 ")
        XCTAssertEqual(h.center.reminder(.expectedSoon)?.content.body, "Pack the bag")
        XCTAssertEqual(h.center.reminder(.medication)?.content.body, "Time for your reminder")
    }

    func testDefaultTextAvoidsTheWordAndFollowsAWordChange() async throws {
        let h = try await makeHarness(.allowed)
        func bodies() -> [ReminderKind: String] {
            Dictionary(uniqueKeysWithValues: ReminderKind.allCases.compactMap { kind in
                h.center.reminder(kind).map { (kind, $0.content.body) }
            })
        }

        await h.scheduler.reschedule(for: F.state(F.allOn()))
        XCTAssertEqual(bodies(), [.expectedSoon: "Heads up for the next few days",
                                  .dailyLog: "Time for a check-in", .medication: "Time for your reminder"])

        await h.scheduler.reschedule(for: F.state(F.allOn(), word: "Heads"))
        XCTAssertEqual(bodies()[.expectedSoon], "Something to plan for soon")

        await h.scheduler.reschedule(for: F.state(F.allOn(), word: "check"))
        XCTAssertEqual(bodies()[.expectedSoon], "Heads up for the next few days")
        XCTAssertEqual(bodies()[.dailyLog], "A quick nudge")

        // "days" is reserved, so screens show "bleed", but it is still what the user
        // typed and stays off the lock screen.
        await h.scheduler.reschedule(for: F.state(F.allOn(), word: "  days "))
        XCTAssertEqual(bodies()[.expectedSoon], "A quick heads-up")

        for word in [nil, "Heads", "check", "days", "time", "a"] as [String?] {
            await h.scheduler.reschedule(for: F.state(F.allOn(), word: word))
            for (kind, body) in bodies() {
                let lowered = body.lowercased()
                for banned in ["period", "bleed", "cycle"] + (word.map { [$0.lowercased()] } ?? []) {
                    XCTAssertFalse(lowered.contains(banned), "\(kind) \"\(body)\" contains \(banned)")
                }
            }
        }
    }

    func testContentShowsTheBodyOnlyWithTheDefaultSound() async throws {
        let h = try await makeHarness(.allowed)
        await h.scheduler.reschedule(for: F.state(F.allOn()))

        XCTAssertEqual(h.center.reminderIdentifiers.count, 3)
        for request in h.center.pending {
            let content = request.content
            XCTAssertEqual(content.title, "", request.identifier)
            XCTAssertEqual(content.subtitle, "", request.identifier)
            XCTAssertNil(content.badge, request.identifier)
            XCTAssertEqual(content.attachments.count, 0, request.identifier)
            XCTAssertTrue(content.userInfo.isEmpty, request.identifier)
            XCTAssertEqual(content.categoryIdentifier, "", request.identifier)
            XCTAssertEqual(content.sound, UNNotificationSound.default, request.identifier)
            XCTAssertFalse(content.body.isEmpty, request.identifier)
        }
    }

    // MARK: - Times (Req 10.5)

    func testTriggersFollowTheChosenTimesAndDaysAhead() async throws {
        let h = try await makeHarness(.allowed)
        await h.scheduler.reschedule(for: F.state(F.allOn()))

        let soon = try XCTUnwrap(h.center.trigger(.expectedSoon))
        let soonDay = LocalDayCalendar.components(of: F.expectedSoonDay)
        XCTAssertFalse(soon.repeats)
        XCTAssertEqual([soon.dateComponents.year, soon.dateComponents.month, soon.dateComponents.day,
                        soon.dateComponents.hour, soon.dateComponents.minute],
                       [soonDay.year, soonDay.month, soonDay.day, 9, 0])
        let daily = try XCTUnwrap(h.center.trigger(.dailyLog))
        XCTAssertTrue(daily.repeats)
        XCTAssertNil(daily.dateComponents.day)
        XCTAssertEqual([daily.dateComponents.hour, daily.dateComponents.minute], [20, 0])

        var settings = F.allOn()
        settings.daysAhead = 5
        settings.expectedSoon.time = TimeOfDay(hour: 7, minute: 45)
        settings.dailyLog.time = TimeOfDay(hour: 21, minute: 15)
        settings.medication.time = TimeOfDay(hour: 6, minute: 5)
        await h.scheduler.reschedule(for: F.state(settings))

        let moved = try XCTUnwrap(h.center.trigger(.expectedSoon))
        let movedDay = LocalDayCalendar.components(of: F.rangeStart - 5)
        XCTAssertEqual([moved.dateComponents.day, moved.dateComponents.hour, moved.dateComponents.minute],
                       [movedDay.day, 7, 45])
        XCTAssertEqual([h.center.trigger(.dailyLog)?.dateComponents.hour, h.center.trigger(.dailyLog)?.dateComponents.minute],
                       [21, 15])
        XCTAssertEqual([h.center.trigger(.medication)?.dateComponents.hour, h.center.trigger(.medication)?.dateComponents.minute],
                       [6, 5])
    }

    // MARK: - Exact matching

    func testRequestsWithOtherIdentifiersAreNeverTouched() async throws {
        let h = try await makeHarness(.allowed)
        let others = ["other.ping", "reminders.notOurs", "Reminder.expectedSoon", "share.sync"].map(F.otherRequest)
        for other in others { try await h.center.add(other) }

        await h.scheduler.reschedule(for: F.state(F.allOn()))
        await h.scheduler.reschedule(for: F.state(F.allOn(), paused: true))
        await h.scheduler.reschedule(for: F.state(F.allOn(enabled: false)))

        for other in others {
            XCTAssertTrue(h.center.pendingRequest(withIdentifier: other.identifier) === other, other.identifier)
        }
        XCTAssertEqual(h.center.reminderIdentifiers, [])
        XCTAssertEqual(h.center.removeAllCount, 0, "a pass removes only reminders")
    }

    // MARK: - Removing all (delete everything)

    func testRemoveAllRemindersRemovesEveryPendingRequestWithoutListingThem() async throws {
        let h = try await makeHarness(.allowed)
        try await h.center.add(F.otherRequest("other.ping"))
        await h.scheduler.reschedule(for: F.state(F.allOn()))
        XCTAssertEqual(h.center.reminderIdentifiers, F.allIdentifiers)
        let lists = h.center.listCount

        await h.scheduler.removeAllReminders()

        XCTAssertEqual(h.center.pending.count, 0, "all of the app's requests are reminders, so all go")
        XCTAssertEqual(h.center.removeAllCount, 1)
        XCTAssertEqual(h.center.listCount, lists, "iOS was not asked for the list")

        // Nothing is pending now, and the scheduler knows it: an empty plan asks nothing,
        // and a plan with reminders adds them again.
        await h.scheduler.reschedule(for: F.state(F.allOn(enabled: false)))
        XCTAssertEqual(h.center.listCount, lists)
        await h.scheduler.reschedule(for: F.state(F.allOn()))
        XCTAssertEqual(h.center.reminderIdentifiers, F.allIdentifiers)
    }

    /// On a phone where the app has never asked iOS anything about notifications, iOS can
    /// leave the list of pending requests unanswered for a long time (more than 40 seconds
    /// on a new simulator). Removing all reminders, as delete everything does, must not
    /// wait for it, even while a pass from the coordinator is waiting for that answer.
    func testRemoveAllRemindersFinishesWhenTheSystemNeverAnswers() async throws {
        let store = try makeEncryptedStore(self)
        let silent = SilentNotificationCenter()
        let scheduler = ReminderScheduler(store: store, center: silent,
                                          clock: TestClock(day: F.today, hour: 12, timeZone: F.london).dayClock)

        // Nothing running: nothing is asked.
        try await finishes("remove all with no pass running") { await scheduler.removeAllReminders() }
        XCTAssertEqual(silent.questions, 0)
        XCTAssertEqual(silent.removedAll, 1)

        // A pass waiting for an answer that never comes.
        let waiting = Task { await scheduler.reschedule(for: F.state(F.allOn())) }
        try await waitUntil("the pass to ask the system") { silent.questions > 0 }

        try await finishes("remove all during a pass") { await scheduler.removeAllReminders() }
        XCTAssertEqual(silent.removedAll, 2)
        XCTAssertEqual(silent.cancelled, silent.questions, "the pass gave up its question")
        try await finishes("the waiting reschedule") { await waiting.value }
    }

    /// Runs `work` and fails, instead of hanging, if it hasn't finished within `timeout`.
    private func finishes(_ what: String, within timeout: Duration = .seconds(2),
                          file: StaticString = #filePath, line: UInt = #line,
                          _ work: @escaping @MainActor () async -> Void) async throws {
        let finished = Finished()
        let task = Task { @MainActor in
            await work()
            finished.value = true
        }
        do {
            try await waitUntil(what, timeout: timeout, file: file, line: line) { finished.value }
        } catch {
            task.cancel()
            throw error
        }
    }

    func testReschedulingTwiceIsIdempotent() async throws {
        let h = try await makeHarness(.allowed)
        try await h.center.add(F.otherRequest("other.ping"))
        let state = F.state(F.allOn())

        await h.scheduler.reschedule(for: state)
        let first = h.center.pending.map(\.identifier)
        let adds = h.center.addCount
        await h.scheduler.reschedule(for: state)

        XCTAssertEqual(h.center.pending.map(\.identifier), first)
        XCTAssertEqual(h.center.addCount, adds, "an unchanged plan writes nothing")

        // A new scheduler, as after a relaunch, knows nothing of what is pending. It
        // replaces the same requests and adds no duplicates.
        let relaunched = ReminderScheduler(store: h.store, center: h.center,
                                           clock: TestClock(day: F.today, hour: 12, timeZone: F.london).dayClock)
        await relaunched.reschedule(for: state)
        XCTAssertEqual(h.center.pending.count, 4)
        XCTAssertEqual(h.center.reminderIdentifiers, F.allIdentifiers)
        XCTAssertEqual(Set(h.center.pending.map(\.content.body)).count, 4)
    }

    func testAPassInANewZoneAddsTheRemindersAgainEvenWithAnUnchangedPlan() async throws {
        // iOS fixes "expected soon" to the zone the phone is in when it is added, so it
        // must be added again after a change of zone.
        let store = try makeEncryptedStore(self)
        let center = InMemoryUserNotificationCenter(status: .allowed)
        let clock = MovableClock(day: F.today, hour: 12, timeZone: F.london)
        let scheduler = ReminderScheduler(store: store, center: center, clock: clock.dayClock)
        let state = F.state(F.allOn())

        await scheduler.reschedule(for: state)
        let adds = center.addCount
        await scheduler.reschedule(for: state)
        XCTAssertEqual(center.addCount, adds, "same plan, same zone: nothing written")

        clock.move(to: TimeZone(identifier: "Asia/Tokyo")!)
        XCTAssertEqual(ReminderScheduler.plan(for: state, now: clock.dayClock.now(), timeZone: clock.dayClock.timeZone()).count, 3)
        await scheduler.reschedule(for: state)
        XCTAssertEqual(center.addCount, adds + 3)
        XCTAssertEqual(center.reminderIdentifiers, F.allIdentifiers)

        await scheduler.reschedule(for: state)
        XCTAssertEqual(center.addCount, adds + 3)
    }

    func testCallsDuringAPassEndAtTheNewestStateWithOneExtraPass() async throws {
        let store = try makeEncryptedStore(self)
        let inner = InMemoryUserNotificationCenter(status: .allowed)
        let center = YieldingNotificationCenter(inner)
        let scheduler = ReminderScheduler(store: store, center: center,
                                          clock: TestClock(day: F.today, hour: 12, timeZone: F.london).dayClock)

        // The first call plans everything. Ten more arrive while its pass is part done,
        // all with the master switch off. Run side by side, the later passes would find
        // nothing pending yet and the first would then add all three.
        var calls = [Task<Void, Never>]()
        calls.append(Task { await scheduler.reschedule(for: F.state(F.allOn())) })
        while center.calls == 0 { await Task.yield() }
        for _ in 0..<10 {
            calls.append(Task { await scheduler.reschedule(for: F.state(F.allOn(enabled: false))) })
        }
        for call in calls { await call.value }

        XCTAssertEqual(inner.reminderIdentifiers, [])
        XCTAssertEqual(inner.addCount, 3, "the first pass ran to the end")
        XCTAssertEqual(center.passes, 2, "the burst cost one extra pass")
    }
}

/// Whether some work has finished.
@MainActor
private final class Finished {
    var value = false
}

/// Passes each call to an in-memory center after yielding the main actor a few times, so
/// other calls can run while a pass is part done.
@MainActor
private final class YieldingNotificationCenter: UserNotificationCenter {
    private let inner: InMemoryUserNotificationCenter
    /// How many async calls have started.
    private(set) var calls = 0
    /// How many times the pending list was read, which each pass that writes does once.
    private(set) var passes = 0

    init(_ inner: InMemoryUserNotificationCenter) {
        self.inner = inner
    }

    private func yield() async {
        calls += 1
        for _ in 0..<5 { await Task.yield() }
    }

    func authorization() async -> NotificationAuthorization {
        await yield()
        return await inner.authorization()
    }

    func requestAuthorization() async throws -> Bool {
        await yield()
        return try await inner.requestAuthorization()
    }

    func pendingRequestIdentifiers() async -> [String] {
        passes += 1
        await yield()
        return await inner.pendingRequestIdentifiers()
    }

    func add(_ request: UNNotificationRequest) async throws {
        await yield()
        try await inner.add(request)
    }

    func removePendingRequests(withIdentifiers identifiers: [String]) {
        inner.removePendingRequests(withIdentifiers: identifiers)
    }

    func removeAllPendingRequests() {
        inner.removeAllPendingRequests()
    }
}

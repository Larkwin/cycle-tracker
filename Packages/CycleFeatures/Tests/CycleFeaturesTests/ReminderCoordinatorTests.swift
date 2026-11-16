// ReminderCoordinator over a real encrypted store and an in-memory notification center
// (task 8.12; Req 10.1, 10.5, 10.6).
import CycleCore
import CycleFeatures
import CycleStore
import Foundation
import XCTest

@MainActor
final class ReminderCoordinatorTests: XCTestCase {
    private typealias F = ReminderFixture

    private struct Harness {
        let store: GRDBLogStore
        let clock: MovableClock
        let center: InMemoryUserNotificationCenter
        let posts: NotificationCenter
        let coordinator: ReminderCoordinator
    }

    private func makeHarness(_ status: NotificationAuthorization = .allowed, day: LocalDay = F.today,
                             hour: Int = 12, minute: Int = 0) throws -> Harness {
        let store = try makeEncryptedStore(self)
        let clock = MovableClock(day: day, hour: hour, minute: minute, timeZone: F.london)
        let center = InMemoryUserNotificationCenter(status: status)
        let scheduler = ReminderScheduler(store: store, center: center, clock: clock.dayClock)
        let posts = NotificationCenter()
        let coordinator = ReminderCoordinator(scheduler: scheduler, store: store, clock: clock.dayClock,
                                              notificationCenter: posts)
        return Harness(store: store, clock: clock, center: center, posts: posts, coordinator: coordinator)
    }

    /// Starts `run()`. The returned task ends when cancelled.
    private func start(_ h: Harness) -> Task<Void, Never> {
        let running = Task { await h.coordinator.run() }
        addTeardownBlock { running.cancel() }
        return running
    }

    func testRunFollowsSettingsPauseAndWordFromTheStore() async throws {
        let h = try makeHarness()
        let running = start(h)

        try await h.store.setBleed(F.bleedDay, flow: nil)
        try await h.store.updateSettings { $0.reminders = F.allOn() }
        try await waitUntil("all three reminders") { h.center.reminderIdentifiers == F.allIdentifiers }

        try await h.store.startPause(on: F.today)
        try await waitUntil("only the daily reminders while paused") {
            h.center.reminderIdentifiers == F.dailyIdentifiers
        }

        try await h.store.endPause(on: F.today)
        try await waitUntil("expected soon back after resuming") { h.center.reminderIdentifiers == F.allIdentifiers }

        try await h.store.updateSettings { $0.periodWord = "heads" }
        try await waitUntil("the default text to avoid the new word") {
            h.center.reminder(.expectedSoon)?.content.body == "Something to plan for soon"
        }

        try await h.store.updateSettings { $0.reminders.dailyLog.time = TimeOfDay(hour: 22, minute: 10) }
        try await waitUntil("the new daily time") { h.center.trigger(.dailyLog)?.dateComponents.hour == 22 }
        XCTAssertEqual(h.center.trigger(.dailyLog)?.dateComponents.minute, 10)

        try await h.store.updateSettings { $0.reminders.notificationsEnabled = false }
        try await waitUntil("no reminders with the switch off") { h.center.reminderIdentifiers.isEmpty }

        XCTAssertEqual(h.center.authorizationRequests, 0)
        running.cancel()
        await running.value
    }

    func testRunReschedulesAfterZoneClockAndDayChanges() async throws {
        // 08:30 in London on the day "expected soon" fires at 09:00.
        let h = try makeHarness(day: F.expectedSoonDay, hour: 8, minute: 30)
        try await h.store.setBleed(F.bleedDay, flow: nil)
        try await h.store.updateSettings { $0.reminders = F.allOn() }
        let running = start(h)
        try await waitUntil("all three reminders") { h.center.reminderIdentifiers == F.allIdentifiers }

        // In Tokyo the same moment is 17:30, after 09:00 on that day.
        h.clock.move(to: TimeZone(identifier: "Asia/Tokyo")!)
        h.posts.post(name: .NSSystemTimeZoneDidChange, object: nil)
        try await waitUntil("expected soon dropped after the zone change") {
            h.center.reminderIdentifiers == F.dailyIdentifiers
        }

        h.clock.move(to: F.london)
        h.posts.post(name: .NSSystemClockDidChange, object: nil)
        try await waitUntil("expected soon back in London") { h.center.reminderIdentifiers == F.allIdentifiers }

        h.clock.advance(by: 3600)
        h.posts.post(name: .NSCalendarDayChanged, object: nil)
        try await waitUntil("expected soon dropped once 09:00 has passed") {
            h.center.reminderIdentifiers == F.dailyIdentifiers
        }

        running.cancel()
        await running.value
    }

    func testRefreshPicksUpNotificationsTurnedOffAndOnInIOSSettings() async throws {
        let h = try makeHarness()
        try await h.store.setBleed(F.bleedDay, flow: nil)
        try await h.store.updateSettings { $0.reminders = F.allOn() }
        let running = start(h)
        try await waitUntil("all three reminders") { h.center.reminderIdentifiers == F.allIdentifiers }

        h.center.status = .denied
        await h.coordinator.refresh()
        XCTAssertEqual(h.center.reminderIdentifiers, [])

        h.center.status = .allowed
        await h.coordinator.refresh()
        XCTAssertEqual(h.center.reminderIdentifiers, F.allIdentifiers)
        XCTAssertEqual(h.center.authorizationRequests, 0)

        running.cancel()
        await running.value
    }

    func testRefreshWithoutRunReadsTheStoreAndNeverAsks() async throws {
        let h = try makeHarness(.notDetermined)
        try await h.store.setBleed(F.bleedDay, flow: nil)
        try await h.store.updateSettings { $0.reminders = F.allOn() }

        await h.coordinator.refresh()
        XCTAssertEqual(h.center.reminderIdentifiers, [], "nothing before the prompt is answered")
        XCTAssertEqual(h.center.authorizationRequests, 0)

        h.center.status = .allowed
        await h.coordinator.refresh()
        XCTAssertEqual(h.center.reminderIdentifiers, F.allIdentifiers)
    }

    func testRunRemovesLeftoverRemindersWhenTheSwitchIsOff() async throws {
        // Reminders left pending from before, for example by a store that was erased.
        let h = try makeHarness()
        try await h.center.add(F.otherRequest("reminder.dailyLog"))
        try await h.center.add(F.otherRequest("other.ping"))
        let running = start(h)

        try await waitUntil("the leftover reminder removed") { h.center.reminderIdentifiers.isEmpty }
        XCTAssertNotNil(h.center.pendingRequest(withIdentifier: "other.ping"))

        running.cancel()
        await running.value
    }
}

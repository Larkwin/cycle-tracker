import CycleCore
import CycleFeatures
import UserNotifications
import XCTest

/// The real notification center, which needs the app bundle and so runs here in the
/// app-hosted tests rather than in `swift test` (task 8.12). It checks that
/// `SystemUserNotificationCenter`'s completion handlers resume off the main thread
/// without tripping Swift's isolation checks, and what iOS keeps of a planned reminder's
/// trigger: the daily one keeps no calendar, so it follows the phone's zone, and
/// "expected soon" gets the zone the phone is in when it is added (see the decisions in
/// ReminderScheduler).
///
/// iOS refuses to add a request until notifications are allowed (UNErrorDomain 2003,
/// "Source is not authorized"). So that no prompt appears, the test asks for provisional
/// permission, which iOS grants without one. The app itself never asks for that. The test
/// host keeps provisional permission on the simulator it ran on.
@MainActor
final class SystemNotificationCenterTests: XCTestCase {
    /// What iOS holds for one pending request, read inside the completion handler.
    private struct Stored: Sendable {
        let body: String
        let title: String
        let repeats: Bool
        let hasCalendar: Bool
        let calendarZone: String?
        let next: Date?
    }

    private nonisolated static func stored(_ identifier: String) async -> Stored? {
        await withCheckedContinuation { continuation in
            UNUserNotificationCenter.current().getPendingNotificationRequests { @Sendable requests in
                let request = requests.first { $0.identifier == identifier }
                let trigger = request?.trigger as? UNCalendarNotificationTrigger
                continuation.resume(returning: request.map { request in
                    Stored(body: request.content.body, title: request.content.title,
                           repeats: trigger?.repeats ?? false,
                           hasCalendar: trigger?.dateComponents.calendar != nil,
                           calendarZone: trigger?.dateComponents.calendar?.timeZone.identifier,
                           next: trigger?.nextTriggerDate())
                })
            }
        }
    }

    /// Provisional permission, which iOS grants without showing a prompt.
    private nonisolated static func allowWithoutAPrompt() async throws -> Bool {
        try await UNUserNotificationCenter.current().requestAuthorization(options: [.provisional])
    }

    func testPlannedRemindersRoundTripThroughTheSystemCenter() async throws {
        let center = SystemUserNotificationCenter()
        let soon = ReminderRequest(kind: .expectedSoon, body: "Heads up for the next few days",
                                   schedule: .once(on: LocalDayCalendar.day(year: 2031, month: 3, day: 14),
                                                   at: TimeOfDay(hour: 9, minute: 5)))
        let daily = ReminderRequest(kind: .dailyLog, body: "Time for a check-in",
                                    schedule: .daily(at: TimeOfDay(hour: 20, minute: 30)))
        let identifiers = [soon.identifier, daily.identifier]
        addTeardownBlock { @MainActor in center.removePendingRequests(withIdentifiers: identifiers) }

        if await center.authorization() != .allowed {
            let allowed = try await Self.allowWithoutAPrompt()
            try XCTSkipUnless(allowed, "notifications are turned off for the test host on this simulator")
        }
        // iOS can take a moment to let a newly allowed app add requests.
        var added = false
        for _ in 0..<10 where !added {
            do {
                try await center.add(ReminderScheduler.notificationRequest(for: soon))
                added = true
            } catch {
                try await Task.sleep(for: .seconds(1))
            }
        }
        // A freshly created simulator can keep refusing requests ("Source is not
        // authorized") even after granting provisional permission. That is the
        // simulator's permission state, not the scheduler, so skip rather than fail.
        try XCTSkipUnless(added, "iOS on this simulator did not accept a request after provisional permission")
        try await center.add(ReminderScheduler.notificationRequest(for: daily))
        let pending = await center.pendingRequestIdentifiers()
        XCTAssertTrue(Set(identifiers).isSubset(of: pending))

        var local = Calendar(identifier: .gregorian)
        local.timeZone = .current

        let foundSoon = await Self.stored(soon.identifier)
        let storedSoon = try XCTUnwrap(foundSoon)
        XCTAssertEqual(storedSoon.body, "Heads up for the next few days")
        XCTAssertEqual(storedSoon.title, "")
        XCTAssertFalse(storedSoon.repeats)
        XCTAssertEqual(storedSoon.calendarZone, TimeZone.current.identifier)
        XCTAssertEqual(storedSoon.next, local.date(from: DateComponents(year: 2031, month: 3, day: 14, hour: 9, minute: 5)))

        let foundDaily = await Self.stored(daily.identifier)
        let storedDaily = try XCTUnwrap(foundDaily)
        XCTAssertTrue(storedDaily.repeats)
        XCTAssertFalse(storedDaily.hasCalendar, "a calendar would fix the zone")
        let next = try XCTUnwrap(storedDaily.next)
        XCTAssertEqual(local.dateComponents([.hour, .minute], from: next), DateComponents(hour: 20, minute: 30))
        XCTAssertLessThanOrEqual(next.timeIntervalSinceNow, 24 * 3600)

        center.removePendingRequests(withIdentifiers: identifiers)
        let afterRemoval = await center.pendingRequestIdentifiers()
        XCTAssertTrue(Set(identifiers).isDisjoint(with: afterRemoval))
    }
}

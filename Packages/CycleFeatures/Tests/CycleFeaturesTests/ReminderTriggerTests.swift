// Real UNCalendarNotificationTrigger values for planned reminders (task 8.12; Req 10.5).
//
// `nextTriggerDate()` works out the next fire date from the trigger's components and
// calendar, in this process, from the real current time. These tests move this process's
// system time zone with the TZ environment variable, which is what `TimeZone.current` and
// `TimeZone.autoupdatingCurrent` follow, to stand for the phone changing zone. They
// restore it afterwards. XCTest runs them one at a time.
//
// The archive round trip stands for handing the request to iOS, which keeps pending
// requests in another process. On the iOS 27 simulator, iOS kept a trigger with no
// calendar as it was, and replaced an auto-updating zone with the zone the phone was in
// when the request was added (see ReminderScheduler's decisions). So only the daily
// reminders, which have no calendar, are checked here for following the phone after
// they were scheduled.
import CycleCore
import CycleFeatures
import CycleStore
import Foundation
import UserNotifications
import XCTest

final class ReminderTriggerTests: XCTestCase {
    private var savedTZ: String?

    override func setUp() {
        super.setUp()
        savedTZ = ProcessInfo.processInfo.environment["TZ"]
    }

    override func tearDown() {
        if let savedTZ {
            setenv("TZ", savedTZ, 1)
        } else {
            unsetenv("TZ")
        }
        tzset()
        NSTimeZone.resetSystemTimeZone()
        super.tearDown()
    }

    /// Makes `identifier` this process's system time zone, as if the phone had moved there.
    private func movePhone(to identifier: String, file: StaticString = #filePath, line: UInt = #line) {
        setenv("TZ", identifier, 1)
        tzset()
        NSTimeZone.resetSystemTimeZone()
        XCTAssertEqual(TimeZone.current.identifier, identifier, "the system zone did not move", file: file, line: line)
    }

    /// The moment it is `hour:minute` on `day` on a wall clock in `zone`.
    private func wallClock(_ day: LocalDay, _ hour: Int, _ minute: Int, in zone: String) -> Date {
        MovableClock.date(day, hour: hour, minute: minute, in: TimeZone(identifier: zone)!)
    }

    private let fireDay = LocalDayCalendar.day(year: 2031, month: 3, day: 14)

    /// The "expected soon" reminder planned for a user whose only bleed was on
    /// 20 February 2031, two days ahead at 09:05: the early range starts on
    /// 16 March 2031, so it fires once on 14 March 2031.
    private func plannedExpectedSoon() throws -> ReminderRequest {
        let today = LocalDayCalendar.day(year: 2031, month: 3, day: 1)
        var reminders = ReminderSettings(notificationsEnabled: true, daysAhead: 2)
        reminders.expectedSoon = ReminderConfig(isOn: true, time: TimeOfDay(hour: 9, minute: 5))
        let log = RawLog(days: [LocalDayCalendar.day(year: 2031, month: 2, day: 20): DayEntry(bleed: Bleed())],
                         settings: StoredSettings(reminders: reminders))
        let state = LogState(log: log, today: today)
        let london = TimeZone(identifier: "Europe/London")!
        let plan = ReminderScheduler.plan(for: state, now: MovableClock.date(today, hour: 12, minute: 0, in: london),
                                          timeZone: london)
        let request = try XCTUnwrap(plan.first)
        XCTAssertEqual(request.schedule, .once(on: fireDay, at: TimeOfDay(hour: 9, minute: 5)))
        return request
    }

    private let dailyLog = ReminderRequest(kind: .dailyLog, body: "Time for a check-in",
                                           schedule: .daily(at: TimeOfDay(hour: 20, minute: 30)))

    private func trigger(of request: UNNotificationRequest) throws -> UNCalendarNotificationTrigger {
        try XCTUnwrap(request.trigger as? UNCalendarNotificationTrigger)
    }

    /// `request` after the archive round trip, and the archive.
    private func archived(_ request: UNNotificationRequest) throws -> (UNNotificationRequest, String) {
        let data = try NSKeyedArchiver.archivedData(withRootObject: request, requiringSecureCoding: true)
        let decoded = try XCTUnwrap(try NSKeyedUnarchiver.unarchivedObject(ofClass: UNNotificationRequest.self, from: data))
        return (decoded, String(decoding: data, as: UTF8.self))
    }

    /// Checks that `next` is the next 20:30 in `zone` after a moment between `before` and
    /// `after`.
    private func assertNext2030(_ next: Date?, in zone: String, between before: Date, and after: Date,
                                file: StaticString = #filePath, line: UInt = #line) throws {
        let next = try XCTUnwrap(next, zone, file: file, line: line)
        var local = Calendar(identifier: .gregorian)
        local.timeZone = TimeZone(identifier: zone)!
        let expected = [before, after].compactMap {
            local.nextDate(after: $0, matching: DateComponents(hour: 20, minute: 30, second: 0), matchingPolicy: .nextTime)
        }
        XCTAssertTrue(expected.contains(next), "\(zone): \(next) is not the next 20:30", file: file, line: line)
    }

    // MARK: - One-off "expected soon"

    func testExpectedSoonFiresOnItsDayAtItsTimeInTheZoneItIsScheduledIn() throws {
        let planned = try plannedExpectedSoon()
        for zone in ["Europe/London", "Asia/Tokyo", "America/New_York", "Asia/Kolkata", "Pacific/Chatham"] {
            movePhone(to: zone)
            let (request, archive) = try archived(ReminderScheduler.notificationRequest(for: planned))
            let trigger = try trigger(of: request)

            XCTAssertEqual(request.identifier, "reminder.expectedSoon")
            XCTAssertFalse(trigger.repeats, zone)
            XCTAssertEqual(trigger.nextTriggerDate(), wallClock(fireDay, 9, 5, in: zone), zone)
            // The app names no zone; iOS takes the phone's when the request is added.
            XCTAssertFalse(archive.contains(zone), zone)
        }
    }

    func testTheExpectedSoonCalendarIsGregorianInTheAutoupdatingZone() throws {
        let planned = try plannedExpectedSoon()
        let components = ReminderScheduler.triggerComponents(for: planned)

        XCTAssertEqual(components.calendar?.identifier, .gregorian)
        XCTAssertEqual(components.calendar?.timeZone, TimeZone.autoupdatingCurrent)
        XCTAssertNil(components.timeZone)
        let day = LocalDayCalendar.components(of: fireDay)
        XCTAssertEqual([components.year, components.month, components.day, components.hour, components.minute],
                       [day.year, day.month, day.day, 9, 5])
    }

    // MARK: - Daily

    func testADailyReminderHasOnlyItsTimeOfDayAndNoCalendar() {
        let components = ReminderScheduler.triggerComponents(for: dailyLog)

        XCTAssertNil(components.calendar)
        XCTAssertNil(components.timeZone)
        XCTAssertNil(components.era)
        XCTAssertNil(components.year)
        XCTAssertNil(components.month)
        XCTAssertNil(components.day)
        XCTAssertNil(components.weekday)
        XCTAssertEqual(components.hour, 20)
        XCTAssertEqual(components.minute, 30)
    }

    func testADailyReminderRepeatsEveryDayAtItsTimeInEachZone() throws {
        for zone in ["Europe/London", "Asia/Tokyo", "America/Los_Angeles", "Asia/Kolkata"] {
            movePhone(to: zone)
            let before = Date()
            let (pending, _) = try archived(ReminderScheduler.notificationRequest(for: dailyLog))
            let trigger = try trigger(of: pending)
            let next = trigger.nextTriggerDate()
            let after = Date()

            XCTAssertTrue(trigger.repeats, zone)
            try assertNext2030(next, in: zone, between: before, and: after)

            // The match after that one is the next day at the same wall-clock time, as the
            // phone's own calendar finds it from the trigger's components.
            var local = Calendar(identifier: .gregorian)
            local.timeZone = TimeZone(identifier: zone)!
            let first = try XCTUnwrap(next)
            let following = try XCTUnwrap(local.nextDate(after: first, matching: trigger.dateComponents,
                                                         matchingPolicy: .nextTime))
            XCTAssertEqual(local.dateComponents([.hour, .minute], from: following), DateComponents(hour: 20, minute: 30), zone)
            XCTAssertEqual(local.dateComponents([.day], from: first, to: following).day, 1, zone)
        }
    }

    func testADailyReminderFollowsThePhoneToANewZoneAfterScheduling() throws {
        movePhone(to: "Europe/London")
        let (pending, archive) = try archived(ReminderScheduler.notificationRequest(for: dailyLog))
        XCTAssertFalse(archive.contains("Europe/London"))
        XCTAssertFalse(archive.contains("NSCalendar"), "a calendar would carry a zone")

        for zone in ["Asia/Tokyo", "America/New_York", "Australia/Adelaide"] {
            movePhone(to: zone)
            let before = Date()
            let next = try trigger(of: pending).nextTriggerDate()
            try assertNext2030(next, in: zone, between: before, and: Date())
        }
    }
}

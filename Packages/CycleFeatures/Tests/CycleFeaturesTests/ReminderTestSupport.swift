import CycleCore
import CycleFeatures
import CycleStore
import Foundation
import UserNotifications
import XCTest

/// Fixed data for the reminder tests (task 8.12).
enum ReminderFixture {
    static let london = TimeZone(identifier: "Europe/London")!
    /// 20 November 2026.
    static let today = LocalDayCalendar.day(year: 2026, month: 11, day: 20)
    /// The only bleed the user logged, 10 November 2026. With no full cycle the
    /// prediction uses 28 days and is early (h = 4): 4 to 12 December 2026.
    static let bleedDay = today - 10
    static let rangeStart = LocalDayCalendar.day(year: 2026, month: 12, day: 4)
    /// With the default two days ahead, "expected soon" fires on 2 December at 09:00.
    static let expectedSoonDay = rangeStart - 2

    static let allIdentifiers: Set<String> = ["reminder.expectedSoon", "reminder.dailyLog", "reminder.medication"]
    static let dailyIdentifiers: Set<String> = ["reminder.dailyLog", "reminder.medication"]

    /// The master switch and every reminder on, with default times and text.
    static func allOn(enabled: Bool = true) -> ReminderSettings {
        var settings = ReminderSettings(notificationsEnabled: enabled)
        for kind in ReminderKind.allCases { settings[kind].isOn = true }
        return settings
    }

    /// A log with the one user bleed, these reminder settings and word, and a pause
    /// open since today when `paused`.
    static func log(_ reminders: ReminderSettings, word: String? = nil, paused: Bool = false) -> RawLog {
        RawLog(days: [bleedDay: DayEntry(bleed: Bleed(origin: .user))],
               pauses: paused ? [PauseSpan(from: today)] : [],
               settings: StoredSettings(periodWord: word, reminders: reminders))
    }

    static func state(_ reminders: ReminderSettings, word: String? = nil, paused: Bool = false) -> LogState {
        LogState(log: log(reminders, word: word, paused: paused), today: today)
    }

    /// A pending request that is not a reminder, scheduled by some other part of the app.
    static func otherRequest(_ identifier: String) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = "Other"
        content.body = "Not a reminder"
        return UNNotificationRequest(identifier: identifier, content: content,
                                     trigger: UNTimeIntervalNotificationTrigger(timeInterval: 3600, repeats: false))
    }
}

extension InMemoryUserNotificationCenter {
    /// The pending identifiers that start with "reminder.".
    var reminderIdentifiers: Set<String> {
        Set(pending.map(\.identifier).filter { $0.hasPrefix("reminder.") })
    }

    /// The pending request for `kind`, if any.
    func reminder(_ kind: ReminderKind) -> UNNotificationRequest? {
        pendingRequest(withIdentifier: kind.notificationIdentifier)
    }

    /// The calendar trigger of the pending request for `kind`, if any.
    func trigger(_ kind: ReminderKind) -> UNCalendarNotificationTrigger? {
        reminder(kind)?.trigger as? UNCalendarNotificationTrigger
    }
}

/// A clock whose time and time zone a test can both move.
final class MovableClock: @unchecked Sendable {
    private let lock = NSLock()
    private var date: Date
    private var zone: TimeZone

    /// Starts at `hour:minute` local time on `day` in `timeZone`.
    init(day: LocalDay, hour: Int, minute: Int = 0, timeZone: TimeZone) {
        zone = timeZone
        date = MovableClock.date(day, hour: hour, minute: minute, in: timeZone)
    }

    var dayClock: DayClock {
        DayClock(now: { self.lock.withLock { self.date } }, timeZone: { self.lock.withLock { self.zone } })
    }

    func advance(by seconds: TimeInterval) {
        lock.withLock { date += seconds }
    }

    /// The phone moves to `timeZone`; the moment stays the same.
    func move(to timeZone: TimeZone) {
        lock.withLock { zone = timeZone }
    }

    static func date(_ day: LocalDay, hour: Int, minute: Int, in timeZone: TimeZone) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = LocalDayCalendar.components(of: day)
        return calendar.date(from: DateComponents(year: parts.year, month: parts.month, day: parts.day,
                                                  hour: hour, minute: minute))!
    }
}

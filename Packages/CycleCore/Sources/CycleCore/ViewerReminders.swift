// A Viewer's "expected soon" reminder for one owner (step 25f; Req 10.7 to
// 10.11; design.md, "Viewer reminders").
//
// `planViewerReminder` turns one connection's reminder settings and the
// owner's shared cycle into at most one `ViewerReminderRequest`. Like
// `planReminders`, it never reads the clock: `now` and the time zone are
// parameters.
//
// Decisions:
// - It needs the owner's shared "Cycle phase and prediction" with a predicted
//   range. Nothing else the owner shares, such as bleed days, can plan one.
// - It fires once, at the chosen time on the range's first day minus the days
//   chosen (1 to 5). A moment that is not after `now` is left out rather than
//   sent late. So a range that has passed (the owner's later-than-usual
//   state), a paused prediction (no range) and a category switched off all
//   plan nothing.
// - At most one request per connection, so a copy that has gone stale can
//   never cause more than the next reminder.
// - The default text is the owner's own discreet "expected soon" text, and
//   also avoids the owner's word and name and the Viewer's own word (Req
//   10.3). Text the Viewer wrote is used exactly as written (Req 10.4).

import Foundation

/// A Viewer's choices for the reminder about one owner. The defaults match the
/// owner's own "expected soon" reminder: off, 2 days before, at 09:00.
public struct ViewerReminderConfig: Hashable, Codable, Sendable {
    /// The reminder's switch.
    public var isOn: Bool
    /// How many days before the predicted range it fires. Stored as chosen;
    /// `clampedDaysBefore` keeps it to `ReminderSettings.daysAheadRange`.
    public var daysBefore: Int
    /// The time of day it fires.
    public var time: TimeOfDay
    /// Text the Viewer wrote. nil, empty or whitespace-only means the discreet
    /// default.
    public var customText: String?

    public init(isOn: Bool = false, daysBefore: Int = 2, time: TimeOfDay = TimeOfDay(hour: 9),
                customText: String? = nil) {
        self.isOn = isOn
        self.daysBefore = daysBefore
        self.time = time
        self.customText = customText
    }

    /// `daysBefore` clamped to 1...5 (Req 10.5).
    public var clampedDaysBefore: Int {
        min(max(daysBefore, ReminderSettings.daysAheadRange.lowerBound), ReminderSettings.daysAheadRange.upperBound)
    }

    /// `customText` exactly as written, or nil when it has no visible characters.
    public var writtenText: String? {
        guard let customText, customText.contains(where: { !$0.isWhitespace }) else { return nil }
        return customText
    }
}

/// One Viewer reminder to schedule: a one-off local notification.
public struct ViewerReminderRequest: Hashable, Sendable {
    /// Every Viewer reminder's identifier starts with this. It does not start
    /// with `ReminderKind`'s "reminder.", so a pass over the owner's own
    /// reminders never removes a Viewer reminder, and the other way round.
    public static let identifierPrefix = "viewer-reminder."

    /// The connection in "Shared with me" the reminder is about.
    public var connectionID: UUID
    /// The notification body: the Viewer's text verbatim, or the discreet default.
    public var body: String
    /// The day it fires.
    public var day: LocalDay
    public var time: TimeOfDay

    public init(connectionID: UUID, body: String, day: LocalDay, time: TimeOfDay) {
        self.connectionID = connectionID
        self.body = body
        self.day = day
        self.time = time
    }

    /// One identifier per connection, so planning again replaces the pending one.
    public var identifier: String { Self.identifier(for: connectionID) }

    public static func identifier(for connectionID: UUID) -> String {
        identifierPrefix + connectionID.uuidString.lowercased()
    }

    /// Gregorian year, month, day, hour and minute, as for the owner's own
    /// "expected soon" (`ReminderRequest.dateComponents`).
    public var dateComponents: DateComponents {
        ReminderRequest(kind: .expectedSoon, body: body, schedule: .once(on: day, at: time)).dateComponents
    }
}

/// The reminder to schedule now for one connection, or nil.
///
/// - Parameters:
///   - cycle: the owner's shared cycle from the newest copy the Viewer holds,
///     nil when that slot is empty (withheld or nothing to share; Req 8.10).
///   - now: the current moment. CycleCore never reads the clock.
///   - timeZone: the phone's current time zone.
///   - avoiding: words the default text must not contain: the Viewer's own
///     word, the owner's word and the owner's name (Req 10.3).
public func planViewerReminder(connectionID: UUID, config: ViewerReminderConfig, cycle: SharedCycle?,
                               now: Date, timeZone: TimeZone, avoiding words: [String?]) -> ViewerReminderRequest? {
    guard config.isOn, let range = cycle?.predictedRange else { return nil }
    let fireDay = range.lowerBound - config.clampedDaysBefore
    let clock = viewerWallClock(at: now, in: timeZone)
    guard (fireDay, config.time.minuteOfDay) > (clock.day, clock.minuteOfDay) else { return nil }
    let body = config.writtenText ?? discreetReminderText(for: .expectedSoon, avoiding: words)
    return ViewerReminderRequest(connectionID: connectionID, body: body, day: fireDay, time: config.time)
}

/// The local day and minute of the day that `date` shows on a wall clock in `timeZone`.
private func viewerWallClock(at date: Date, in timeZone: TimeZone) -> (day: LocalDay, minuteOfDay: Int) {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
    guard let year = parts.year, let month = parts.month, let day = parts.day,
          let hour = parts.hour, let minute = parts.minute else {
        preconditionFailure("A Gregorian calendar always yields year, month, day, hour and minute")
    }
    return (LocalDayCalendar.day(year: year, month: month, day: day), hour * 60 + minute)
}

extension CategoryPayload {
    /// The shared cycle when this is a non-empty cycle slot.
    public var sharedCycle: SharedCycle? {
        guard case .cycleAndPrediction(let cycle) = self, !isEmpty else { return nil }
        return cycle
    }
}

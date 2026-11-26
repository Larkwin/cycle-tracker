// Reminders: settings, discreet default text and the reminder plan
// (design.md, "CycleCore (pure)"; Req 10.1 to 10.6).
//
// `planReminders` turns the user's reminder settings and the current CycleState into a
// list of `ReminderRequest` values. The app (task 8.12) schedules one local notification
// per request. Nothing here imports UserNotifications or reads the clock: `now` and the
// time zone are parameters.
//
// Decisions:
// - Nothing is planned until `notificationsEnabled` is on, and every reminder kind also
//   starts switched off (Req 10.1, 10.2).
// - "Expected soon" uses only `.estimate`. A `.later` prediction means the range has
//   already passed, and `.none` has no range, so neither plans a reminder.
// - "Expected soon" fires once, at the chosen time on `range.lowerBound - k`, with `k`
//   clamped to 1...5 (Req 10.5). If that moment is not after `now`, it is left out rather
//   than sent late, so the reminder always fires exactly `k` days ahead.
// - Daily log and medication repeat every day at their own time, paused or not (Req 10.6).
// - Text the user wrote is used exactly as written. Text that is empty or only
//   whitespace counts as not written, and the discreet default is used (Req 10.3, 10.4).
// - Default text lives here, not in the copy catalogue, because it must never contain
//   the user's word, so it cannot be a `{bleed}` template.

import Foundation

// MARK: - Settings

/// The three reminders the app offers, each switchable on its own (Req 10.2).
public enum ReminderKind: String, CaseIterable, Codable, Sendable {
    /// Fires a chosen number of days before the predicted range starts.
    case expectedSoon
    /// Repeats every day.
    case dailyLog
    /// Repeats every day.
    case medication

    /// A stable notification identifier, one per kind. Scheduling a request with the
    /// same identifier replaces the pending one, so a re-plan never duplicates.
    public var notificationIdentifier: String { "reminder.\(rawValue)" }
}

/// A wall-clock time of day, in whatever time zone the phone is in when it fires.
public struct TimeOfDay: Hashable, Comparable, Codable, Sendable {
    /// 0 to 23.
    public let hour: Int
    /// 0 to 59.
    public let minute: Int

    /// Out-of-range values are clamped, so a bad stored value cannot produce a time
    /// that never fires.
    public init(hour: Int, minute: Int = 0) {
        self.hour = min(max(hour, 0), 23)
        self.minute = min(max(minute, 0), 59)
    }

    /// Minutes since midnight, 0 to 1439.
    public var minuteOfDay: Int { hour * 60 + minute }

    public static func < (lhs: TimeOfDay, rhs: TimeOfDay) -> Bool {
        lhs.minuteOfDay < rhs.minuteOfDay
    }

    private enum CodingKeys: String, CodingKey { case hour, minute }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(hour: try container.decode(Int.self, forKey: .hour),
                  minute: try container.decode(Int.self, forKey: .minute))
    }
}

/// The user's choices for one reminder kind (Req 10.2, 10.4, 10.5).
public struct ReminderConfig: Hashable, Codable, Sendable {
    /// The reminder's own switch. Off by default.
    public var isOn: Bool
    /// The time of day it fires.
    public var time: TimeOfDay
    /// Text the user wrote. nil, empty or whitespace-only means the discreet default.
    public var customText: String?

    public init(isOn: Bool = false, time: TimeOfDay, customText: String? = nil) {
        self.isOn = isOn
        self.time = time
        self.customText = customText
    }

    /// `customText` exactly as written, or nil when it has no visible characters.
    public var writtenText: String? {
        guard let customText, customText.contains(where: { !$0.isWhitespace }) else { return nil }
        return customText
    }
}

/// All reminder settings. The defaults send nothing (Req 10.1).
public struct ReminderSettings: Hashable, Codable, Sendable {
    /// The values the "Days ahead" choice can take (Req 10.5).
    public static let daysAheadRange: ClosedRange<Int> = 1...5

    /// The "Turn on reminders" switch. While off, nothing is planned (Req 10.1).
    public var notificationsEnabled: Bool
    public var expectedSoon: ReminderConfig
    public var dailyLog: ReminderConfig
    public var medication: ReminderConfig
    /// How many days before the predicted range "expected soon" fires. Stored as chosen;
    /// `planReminders` clamps it to `daysAheadRange`.
    public var daysAhead: Int

    public init(
        notificationsEnabled: Bool = false,
        expectedSoon: ReminderConfig = ReminderConfig(time: TimeOfDay(hour: 9)),
        dailyLog: ReminderConfig = ReminderConfig(time: TimeOfDay(hour: 20)),
        medication: ReminderConfig = ReminderConfig(time: TimeOfDay(hour: 9)),
        daysAhead: Int = 2
    ) {
        self.notificationsEnabled = notificationsEnabled
        self.expectedSoon = expectedSoon
        self.dailyLog = dailyLog
        self.medication = medication
        self.daysAhead = daysAhead
    }

    public subscript(kind: ReminderKind) -> ReminderConfig {
        get {
            switch kind {
            case .expectedSoon: expectedSoon
            case .dailyLog: dailyLog
            case .medication: medication
            }
        }
        set {
            switch kind {
            case .expectedSoon: expectedSoon = newValue
            case .dailyLog: dailyLog = newValue
            case .medication: medication = newValue
            }
        }
    }

    /// `daysAhead` clamped to 1...5.
    public var clampedDaysAhead: Int {
        min(max(daysAhead, Self.daysAheadRange.lowerBound), Self.daysAheadRange.upperBound)
    }
}

// MARK: - Plan

/// When a planned reminder fires.
public enum ReminderSchedule: Hashable, Sendable {
    /// Every day at this time.
    case daily(at: TimeOfDay)
    /// Once, on this day at this time.
    case once(on: LocalDay, at: TimeOfDay)

    public var time: TimeOfDay {
        switch self {
        case let .daily(time), let .once(_, time): time
        }
    }

    public var repeats: Bool {
        if case .daily = self { return true }
        return false
    }
}

/// One local notification to schedule. Carries everything a `UNNotificationRequest`
/// needs: an identifier, the body text, and calendar trigger components with a
/// repeats flag.
public struct ReminderRequest: Hashable, Sendable {
    public var kind: ReminderKind
    /// The notification body: the user's text verbatim, or the discreet default.
    public var body: String
    public var schedule: ReminderSchedule

    public init(kind: ReminderKind, body: String, schedule: ReminderSchedule) {
        self.kind = kind
        self.body = body
        self.schedule = schedule
    }

    public var identifier: String { kind.notificationIdentifier }

    public var repeats: Bool { schedule.repeats }

    /// The reminder's time as calendar components: hour and minute, plus a year, month and
    /// day for a one-off reminder, with a Gregorian calendar so those mean the intended
    /// date. `timeZone` is not set, but the calendar carries the zone the phone was in
    /// when it was made, and iOS keeps a calendar trigger's zone, so these are not used
    /// as the trigger as they stand. `ReminderScheduler.triggerComponents(for:)` in
    /// CycleFeatures builds the trigger from them: a daily reminder gets no calendar, so
    /// it fires at that wall-clock time in whatever zone the phone is in; a one-off
    /// reminder keeps a Gregorian calendar in `TimeZone.autoupdatingCurrent`, which iOS
    /// fixes to the zone the phone is in when the request is added, and the scheduler
    /// adds it again after a change of zone.
    public var dateComponents: DateComponents {
        var components = DateComponents()
        components.calendar = Calendar(identifier: .gregorian)
        if case let .once(day, _) = schedule {
            let date = LocalDayCalendar.components(of: day)
            components.year = date.year
            components.month = date.month
            components.day = date.day
        }
        components.hour = schedule.time.hour
        components.minute = schedule.time.minute
        return components
    }
}

/// The reminders to schedule now, in `ReminderKind.allCases` order (Req 10.1, 10.2,
/// 10.4, 10.5, 10.6).
///
/// - Nothing is planned while `settings.notificationsEnabled` is off, and only kinds
///   whose own switch is on are planned.
/// - While `paused`, "expected soon" is left out; daily log and medication still fire.
/// - "Expected soon" needs an `.estimate` prediction and fires once, at its time on
///   `range.lowerBound - k` with `k` clamped to 1...5. It is left out when that moment
///   is not after `now`.
/// - A reminder with user-written text uses it verbatim; otherwise the body is
///   `discreetReminderText(for:userWord:)`.
///
/// - Parameters:
///   - now: the current moment. CycleCore never reads the clock.
///   - timeZone: the phone's current time zone, used to find today's date and the
///     wall-clock time from `now`.
///   - userWord: the user's chosen word as stored (nil when skipped), so the default
///     text can avoid it (Req 10.3).
public func planReminders(settings: ReminderSettings, state: CycleState, paused: Bool,
                          now: Date, timeZone: TimeZone, userWord: String?) -> [ReminderRequest] {
    guard settings.notificationsEnabled else { return [] }
    let clock = wallClock(at: now, in: timeZone)

    return ReminderKind.allCases.compactMap { kind -> ReminderRequest? in
        let config = settings[kind]
        guard config.isOn else { return nil }

        let schedule: ReminderSchedule
        switch kind {
        case .dailyLog, .medication:
            schedule = .daily(at: config.time)
        case .expectedSoon:
            guard !paused, case let .estimate(range, _, _) = state.prediction else { return nil }
            let fireDay = range.lowerBound - settings.clampedDaysAhead
            guard (fireDay, config.time.minuteOfDay) > (clock.day, clock.minuteOfDay) else { return nil }
            schedule = .once(on: fireDay, at: config.time)
        }

        let body = config.writtenText ?? discreetReminderText(for: kind, userWord: userWord)
        return ReminderRequest(kind: kind, body: body, schedule: schedule)
    }
}

/// The local day and minute of the day that `date` shows on a wall clock in `timeZone`.
private func wallClock(at date: Date, in timeZone: TimeZone) -> (day: LocalDay, minuteOfDay: Int) {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
    guard let year = parts.year, let month = parts.month, let day = parts.day,
          let hour = parts.hour, let minute = parts.minute else {
        preconditionFailure("A Gregorian calendar always yields year, month, day, hour and minute")
    }
    return (LocalDayCalendar.day(year: year, month: month, day: day), hour * 60 + minute)
}

// MARK: - Discreet text

/// Words the default reminder text never contains, in any letter case (Req 10.3).
let reminderBannedWords = ["period", "bleed", "cycle"]

/// Neutral default text for each kind, in order of preference. None of it says what
/// the app is for, and none of it uses guilt, streak or gendered wording (Req 11.9).
let reminderTextCandidates: [ReminderKind: [String]] = [
    .expectedSoon: ["Heads up for the next few days", "A quick heads-up", "Something to plan for soon"],
    .dailyLog: ["Time for a check-in", "A moment to check in", "Quick check-in"],
    .medication: ["Time for your reminder", "Your scheduled reminder", "A reminder you set"],
]

/// Tried after the kind's own candidates.
let reminderSharedCandidates = ["A quick nudge", "Just a nudge"]

/// Symbol-only text, tried last. There are several so that a word equal to one symbol
/// still leaves another.
let reminderSymbolCandidates = ["🔔", "✦", "◆"]

/// The discreet default text for a reminder (Req 10.3).
///
/// Returns the first candidate that contains none of "period", "bleed" or "cycle", does
/// not contain the user's word, and is not contained by it, ignoring letter case. The
/// kind's own candidates come first, then shared ones, then symbol-only text.
/// `userWord` is trimmed of surrounding whitespace; nil or blank means no word.
///
/// Only a word that contains every candidate rules them all out. Such a word is longer
/// than one symbol, so the final fallback, a single symbol, still never contains it.
public func discreetReminderText(for kind: ReminderKind, userWord: String?) -> String {
    discreetReminderText(for: kind, avoiding: [userWord])
}

/// The discreet default text that avoids every word in `words` the same way
/// `discreetReminderText(for:userWord:)` avoids the user's word. A Viewer's
/// reminder (step 25f) avoids the Viewer's own word, the owner's word and the
/// owner's name. nil and blank entries are ignored.
public func discreetReminderText(for kind: ReminderKind, avoiding words: [String?]) -> String {
    let avoided = words.compactMap { word in
        word.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
    }

    let candidates = (reminderTextCandidates[kind] ?? []) + reminderSharedCandidates + reminderSymbolCandidates
    for candidate in candidates where isDiscreet(candidate, avoiding: avoided) {
        return candidate
    }
    let fallback = reminderSymbolCandidates.first { candidate in
        !avoided.contains { containsIgnoringCase(candidate, $0) }
    }
    return fallback ?? reminderSymbolCandidates[0]
}

/// True when `text` has no banned word and neither contains nor is contained by
/// any of `words`.
private func isDiscreet(_ text: String, avoiding words: [String]) -> Bool {
    if reminderBannedWords.contains(where: { containsIgnoringCase(text, $0) }) { return false }
    return !words.contains { containsIgnoringCase(text, $0) || containsIgnoringCase($0, text) }
}

/// Case-insensitive containment. Counts a match if either lowercasing both strings or
/// Foundation's case-insensitive search finds one, so the check is at least as strict
/// as each of them ("STRASSE" matches "straße" through the second).
func containsIgnoringCase(_ text: String, _ part: String) -> Bool {
    guard !part.isEmpty else { return false }
    return text.lowercased().contains(part.lowercased())
        || text.range(of: part, options: [.caseInsensitive]) != nil
}

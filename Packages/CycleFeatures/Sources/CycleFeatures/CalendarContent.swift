import CycleCore
import Foundation

// The Calendar screen's content (design.md, "UI > Screens > Calendar";
// Req 2.4, 2.5, 5.1 to 5.5): the month grid and the history list, built from
// one `LogState`. Marks and history are read from the same `CycleState`, so
// they always change together, and together with Today (Req 2.6, 2.8).
//
// Choices where the design leaves room:
//
// - Months are Gregorian, like `LocalDay`. The week starts on the injected
//   calendar's `firstWeekday` (the device's, by default), and month names,
//   weekday initials, dates and numbers follow that calendar's locale. Tests
//   pass a fixed calendar, so they do not depend on the machine.
// - Today and earlier days are tappable; later days are not (Req 2.5, 5.3).
// - Going back has no limit (Req 5.5). Going forward stops at the month that
//   holds the end of the predicted range, or at today's month when that is
//   later. Months after that could only show empty days that cannot be tapped.
// - History lists every cycle, newest first, including full cycles outside
//   10 to 90 days or overlapping a pause. They are real history (Req 5.4), so
//   they stay, with a note that predictions and insights leave them out.
// - Bars share one scale, so bars in different rows compare honestly: 10.7 pt
//   a day as in the mockup, shrunk only as far as needed for the longest
//   counted cycle (10 to 90 days, no pause) to fit the row, or 28 days when
//   none is counted yet. A longer bar, such as a cycle that predictions leave
//   out or a current cycle running long, is cut at the row's end, and the
//   screen fades the cut end. One 95-day cycle therefore does not shrink
//   every other bar. The row's text always gives the exact length.
// - History rows are built on demand. `CalendarHistory` is a collection that
//   makes a row when it is read, and the screen reads rows from a lazy stack,
//   so a history of any length only costs the rows on screen. Only the cycle
//   starts and the shared bar scale are worked out up front, from integers.

// MARK: - Months

/// A Gregorian month: what the calendar shows at once.
public struct CalendarMonth: Hashable, Comparable, Sendable, CustomStringConvertible {
    public let year: Int
    /// 1 to 12.
    public let month: Int

    /// A month outside 1 to 12 rolls into the years around: month 0 of 2027
    /// is December 2026.
    public init(year: Int, month: Int) {
        let index = year * 12 + (month - 1)
        let year = index >= 0 ? index / 12 : (index - 11) / 12
        self.year = year
        self.month = index - year * 12 + 1
    }

    /// The month that holds `day`.
    public init(containing day: LocalDay) {
        let parts = LocalDayCalendar.components(of: day)
        year = parts.year
        month = parts.month
    }

    public var firstDay: LocalDay { LocalDayCalendar.day(year: year, month: month, day: 1) }
    public var lastDay: LocalDay { next.firstDay - 1 }
    public var dayCount: Int { next.firstDay - firstDay }

    public func contains(_ day: LocalDay) -> Bool {
        day >= firstDay && day <= lastDay
    }

    public func adding(months: Int) -> CalendarMonth {
        CalendarMonth(year: year, month: month + months)
    }

    public var previous: CalendarMonth { adding(months: -1) }
    public var next: CalendarMonth { adding(months: 1) }

    public static func < (lhs: CalendarMonth, rhs: CalendarMonth) -> Bool {
        (lhs.year, lhs.month) < (rhs.year, rhs.month)
    }

    public var description: String { "\(year)-\(month < 10 ? "0" : "")\(month)" }
}

// MARK: - The month grid

/// One day in the month grid.
public struct CalendarDay: Hashable, Sendable, Identifiable {
    public let day: LocalDay
    /// The day of the month in the locale's digits: "11".
    public let number: String
    /// The weekday and day, for the list the month becomes at accessibility
    /// text sizes: "Wed 11".
    public let listTitle: String
    /// The day's marks, exactly as `CycleState.marks` holds them (Req 5.1).
    public let marks: Set<CalendarMark>
    public let isToday: Bool
    /// Today and earlier days open the daily entry (Req 2.4, 5.3). Later days
    /// do not, so nothing can be logged for them (Req 2.5).
    public let isTappable: Bool
    /// "Today, 11 November, bleed logged, other entries" (design.md, "Calendar").
    public let accessibilityLabel: String

    public var id: LocalDay { day }
}

/// One row of the grid: seven slots in the order of the weekday initials. A
/// nil slot is outside the month and stays blank.
public struct CalendarWeek: Hashable, Sendable, Identifiable {
    /// The row's position in the month, from 0.
    public let id: Int
    public let days: [CalendarDay?]
}

/// The month on show.
public struct CalendarMonthGrid: Hashable, Sendable {
    public let month: CalendarMonth
    /// "November 2026".
    public let title: String
    /// Seven very short weekday names ("S", "M", …), starting with the first
    /// weekday.
    public let weekdaySymbols: [String]
    /// Four to six rows of seven slots.
    public let weeks: [CalendarWeek]

    /// Every day of the month, in order.
    public var days: [CalendarDay] { weeks.flatMap { $0.days.compactMap { $0 } } }
}

/// A month the switcher can move to.
public struct CalendarMonthLink: Hashable, Sendable {
    public let month: CalendarMonth
    /// "October 2026".
    public let title: String
    /// "Previous month, October 2026" or "Next month, December 2026".
    public let accessibilityLabel: String
}

// MARK: - History bars

/// A run of days in a history bar.
public struct CalendarBarSegment: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// The cycle's bleed days, in the bleed colour.
        case bleed
        /// The rest of the cycle so far, in `edge`.
        case rest
        /// The current cycle only: from tomorrow up to the day before the
        /// predicted start, drawn dashed.
        case predicted
    }

    public let kind: Kind
    public let days: Int

    public init(kind: Kind, days: Int) {
        self.kind = kind
        self.days = days
    }
}

/// How wide each part of a history bar is.
public enum CalendarBarLayout {
    /// The mockup's scale: about 10.7 pt a day.
    public static let pointsPerDay: Double = 10.7
    /// The longest bar the shared scale makes room for: the longest counted
    /// cycle. Longer bars are cut.
    public static let longestScaledBar = Cycle.validLengths.upperBound
    /// The scale's days before any cycle is counted.
    public static let defaultScaleDays = 28

    /// The number of days the shared scale fits into a row, given the
    /// longest counted cycle, if any.
    public static func scaleDays(longestCountedCycle: Int?) -> Int {
        min(max(longestCountedCycle ?? defaultScaleDays, 1), longestScaledBar)
    }

    /// Points per day for a row `availableWidth` wide: 10.7, or less when
    /// `scaleDays` days would not fit.
    public static func pointsPerDay(availableWidth: Double, scaleDays: Int) -> Double {
        guard availableWidth > 0 else { return 0 }
        return min(pointsPerDay, availableWidth / Double(max(scaleDays, 1)))
    }

    public struct Layout: Hashable, Sendable {
        /// One width per segment, in order. They add up to at most the
        /// available width.
        public let widths: [Double]
        /// The bar was longer than the row and lost its end.
        public let isCut: Bool
    }

    /// The width of each segment on the shared scale. A bar that does not fit
    /// keeps its first segments whole and loses its end.
    public static func layout(_ segments: [CalendarBarSegment], availableWidth: Double, scaleDays: Int) -> Layout {
        let perDay = pointsPerDay(availableWidth: availableWidth, scaleDays: scaleDays)
        let natural = segments.map { Double($0.days) * perDay }
        guard natural.reduce(0, +) > availableWidth + 0.001 else {
            return Layout(widths: natural, isCut: false)
        }
        var remaining = max(availableWidth, 0)
        var widths: [Double] = []
        for width in natural {
            let kept = min(width, remaining)
            widths.append(kept)
            remaining -= kept
        }
        return Layout(widths: widths, isCut: true)
    }
}

// MARK: - History

/// One cycle in the "Past cycles" list (Req 5.4).
public struct CalendarHistoryRow: Hashable, Sendable, Identifiable {
    public let start: LocalDay
    /// The cycle in progress, shown as "1 Nov · this cycle".
    public let isCurrent: Bool
    /// Days from this start to the next. nil for the current cycle.
    public let length: Int?
    /// Today's day in the current cycle. nil for a full cycle.
    public let cycleDay: Int?
    public let bleedLength: Int
    /// A full cycle that predictions and insights leave out: shorter than 10
    /// days, longer than 90, or overlapping a pause.
    public let isLeftOut: Bool
    /// The bar: bleed days, then the rest, then for the current cycle the
    /// days up to the predicted start, when there is a prediction.
    public let segments: [CalendarBarSegment]
    /// "4 Oct", "4 Oct 2025" for another year, or "1 Nov · this cycle".
    public let title: String
    /// "26 days · bleed 5 days" or "day 11 · bleed 5 days".
    public let detail: String
    /// "Not counted in predictions or insights" when `isLeftOut`.
    public let note: String?
    /// The whole row as one VoiceOver label.
    public let accessibilityLabel: String

    public var id: LocalDay { start }
    public var barDays: Int { segments.reduce(0) { $0 + $1.days } }
}

/// Every cycle, newest first, with each row built when it is read.
public struct CalendarHistory: RandomAccessCollection, Hashable, Sendable {
    private let cycles: [Cycle]
    private let today: LocalDay
    /// The predicted start, when it is after today.
    private let predictedStart: LocalDay?
    private let lexicon: Lexicon
    private let format: CalendarFormat
    /// The days the shared bar scale fits into a row (`CalendarBarLayout`).
    public let scaleDays: Int

    init(cycles: [Cycle], today: LocalDay, prediction: PredictionState, lexicon: Lexicon, format: CalendarFormat) {
        self.cycles = cycles
        self.today = today
        self.lexicon = lexicon
        self.format = format
        if case .estimate(let range, _, _) = prediction, range.lowerBound > today {
            predictedStart = range.lowerBound
        } else {
            predictedStart = nil
        }
        let longestCounted = cycles.lazy.filter(\.isValid).compactMap(\.length).max()
        scaleDays = CalendarBarLayout.scaleDays(longestCountedCycle: longestCounted)
    }

    public var startIndex: Int { 0 }
    public var endIndex: Int { cycles.count }

    public subscript(position: Int) -> CalendarHistoryRow {
        row(for: cycles[position])
    }

    /// Each row's start, in order: cheap identifiers for a lazy list.
    public var starts: [LocalDay] { cycles.map(\.start) }

    // MARK: Building a row

    private func row(for cycle: Cycle) -> CalendarHistoryRow {
        let showsYear = LocalDayCalendar.components(of: cycle.start).year != LocalDayCalendar.components(of: today).year
        let shortStart = format.shortDate(cycle.start, withYear: showsYear)
        let longStart = format.dayAndMonth(cycle.start, withYear: showsYear)
        let bleedLength = days(cycle.bleedLength)
        let segments = Self.segments(of: cycle, today: today, predictedStart: predictedStart)

        if let length = cycle.length {
            let note = cycle.isValid ? nil : text(.calendarHistoryNotCounted)
            var label = text(.calendarA11yHistoryRow, [.date: longStart, .cycleLength: days(length),
                                                       .bleedLength: bleedLength])
            if let note { label += ". " + note }
            return CalendarHistoryRow(
                start: cycle.start, isCurrent: false, length: length, cycleDay: nil,
                bleedLength: cycle.bleedLength, isLeftOut: !cycle.isValid, segments: segments,
                title: shortStart,
                detail: text(.calendarHistoryRow, [.cycleLength: days(length), .bleedLength: bleedLength]),
                note: note, accessibilityLabel: label)
        }

        let day = Self.cycleDay(of: cycle, today: today)
        var label = text(.calendarA11yCurrentCycleRow, [.date: longStart, .day: format.number(day),
                                                        .bleedLength: bleedLength])
        if let predictedStart {
            label += ", " + text(.calendarA11yNextPredicted, [.date: format.dayAndMonth(predictedStart, withYear: false)])
        }
        return CalendarHistoryRow(
            start: cycle.start, isCurrent: true, length: nil, cycleDay: day,
            bleedLength: cycle.bleedLength, isLeftOut: false, segments: segments,
            title: text(.calendarCurrentCycleStart, [.date: shortStart]),
            detail: text(.calendarCurrentCycleRow, [.day: format.number(day), .bleedLength: bleedLength]),
            note: nil, accessibilityLabel: label)
    }

    private func text(_ copy: Copy, _ values: [CopyArgument: String] = [:]) -> String {
        render(copy, lexicon: lexicon, values: values)
    }

    /// "1 day" or "26 days".
    private func days(_ count: Int) -> String {
        count == 1 ? text(.commonOneDay) : text(.commonDays, [.count: format.number(count)])
    }

    /// Today's day in the cycle in progress, 1 on its start. At least 1, even
    /// if the clock was moved back before the start.
    private static func cycleDay(of cycle: Cycle, today: LocalDay) -> Int {
        Swift.max(1, today - cycle.start + 1)
    }

    private static func segments(of cycle: Cycle, today: LocalDay, predictedStart: LocalDay?) -> [CalendarBarSegment] {
        let total = cycle.length ?? cycleDay(of: cycle, today: today)
        let bleed = Swift.min(cycle.bleedLength, total)
        var segments = [CalendarBarSegment(kind: .bleed, days: bleed),
                        CalendarBarSegment(kind: .rest, days: total - bleed)]
        if cycle.length == nil, let predictedStart {
            segments.append(CalendarBarSegment(kind: .predicted, days: predictedStart - today - 1))
        }
        return segments.filter { $0.days > 0 }
    }
}

// MARK: - Content

/// Everything the Calendar screen shows, from one `LogState`.
public struct CalendarContent: Hashable, Sendable {
    public let today: LocalDay
    /// The user's word, for the key and the hint.
    public let lexicon: Lexicon
    /// The month on show.
    public let grid: CalendarMonthGrid
    /// The month that holds today.
    public let currentMonth: CalendarMonth
    /// The furthest month forward the switcher goes.
    public let latestMonth: CalendarMonth
    public let previousMonth: CalendarMonthLink
    /// Labelled even at the limit, where its button is disabled.
    public let nextMonth: CalendarMonthLink
    public let history: CalendarHistory

    public var canShowNextMonth: Bool { grid.month < latestMonth }

    /// - Parameters:
    ///   - month: the month to show; nil shows the month that holds today. A
    ///     month after `latestMonth` shows `latestMonth`.
    ///   - calendar: gives the first weekday and the locale. Only its
    ///     `firstWeekday` and `locale` are read; months are always Gregorian.
    public init(state: LogState, month: CalendarMonth? = nil, calendar: Calendar = .autoupdatingCurrent) {
        let format = CalendarFormat(calendar: calendar)
        let lexicon = Lexicon(periodWord: state.log.settings.periodWord)
        let shown = Self.visibleMonth(chosen: month, state: state)

        today = state.today
        self.lexicon = lexicon
        currentMonth = CalendarMonth(containing: state.today)
        latestMonth = Self.latestMonth(for: state)
        grid = Self.grid(for: shown, state: state, lexicon: lexicon, format: format)
        previousMonth = Self.link(to: shown.previous, label: .calendarPreviousMonth, lexicon: lexicon, format: format)
        nextMonth = Self.link(to: shown.next, label: .calendarNextMonth, lexicon: lexicon, format: format)
        history = CalendarHistory(cycles: state.cycle.cycles, today: state.today, prediction: state.cycle.prediction,
                                  lexicon: lexicon, format: format)
    }

    /// The furthest month forward: the month that holds the end of the
    /// predicted range, or today's month when that is later.
    public static func latestMonth(for state: LogState) -> CalendarMonth {
        let current = CalendarMonth(containing: state.today)
        switch state.cycle.prediction {
        case .none:
            return current
        case .estimate(let range, _, _), .later(let range, _):
            return max(current, CalendarMonth(containing: range.upperBound))
        }
    }

    /// The month shown for a chosen month: today's month when none is chosen,
    /// and never after `latestMonth(for:)`.
    public static func visibleMonth(chosen: CalendarMonth?, state: LogState) -> CalendarMonth {
        min(chosen ?? CalendarMonth(containing: state.today), latestMonth(for: state))
    }

    private static func link(to month: CalendarMonth, label: Copy, lexicon: Lexicon,
                             format: CalendarFormat) -> CalendarMonthLink {
        let title = format.monthTitle(month)
        return CalendarMonthLink(month: month, title: title,
                                 accessibilityLabel: render(label, lexicon: lexicon, values: [.date: title]))
    }

    private static func grid(for month: CalendarMonth, state: LogState, lexicon: Lexicon,
                             format: CalendarFormat) -> CalendarMonthGrid {
        let first = month.firstDay
        let leading = (gregorianWeekday(of: first) - format.firstWeekday + 7) % 7
        var slots: [CalendarDay?] = Array(repeating: nil, count: leading)
        slots.reserveCapacity(42)
        for day in first...month.lastDay {
            slots.append(self.day(day, state: state, lexicon: lexicon, format: format))
        }
        while slots.count % 7 != 0 { slots.append(nil) }
        let weeks = stride(from: 0, to: slots.count, by: 7).map { start in
            CalendarWeek(id: start / 7, days: Array(slots[start..<(start + 7)]))
        }
        let symbols = format.veryShortWeekdaySymbols
        let shift = format.firstWeekday - 1
        return CalendarMonthGrid(month: month, title: format.monthTitle(month),
                                 weekdaySymbols: Array(symbols[shift...] + symbols[..<shift]), weeks: weeks)
    }

    private static func day(_ day: LocalDay, state: LogState, lexicon: Lexicon, format: CalendarFormat) -> CalendarDay {
        let marks = state.cycle.marks[day] ?? []
        let isToday = day == state.today
        var parts: [String] = []
        if isToday { parts.append(render(.calendarA11yToday, lexicon: lexicon)) }
        parts.append(format.dayAndMonth(day, withYear: false))
        if marks.contains(.loggedBleed) { parts.append(render(.calendarA11yBleedLogged, lexicon: lexicon)) }
        if marks.contains(.predictedBleed) { parts.append(render(.calendarA11yPredicted, lexicon: lexicon)) }
        if marks.contains(.otherEntry) { parts.append(render(.calendarA11yOtherEntries, lexicon: lexicon)) }
        return CalendarDay(
            day: day,
            number: format.number(LocalDayCalendar.components(of: day).day),
            listTitle: format.weekdayAndDay(day),
            marks: marks,
            isToday: isToday,
            isTappable: day <= state.today,
            accessibilityLabel: parts.joined(separator: ", ")
        )
    }
}

/// The weekday of `day` as `Calendar` numbers weekdays: 1 for Sunday to 7 for
/// Saturday.
func gregorianWeekday(of day: LocalDay) -> Int {
    // Day 0, 1 January 2000, was a Saturday.
    let remainder = (day + 6) % 7
    return (remainder < 0 ? remainder + 7 : remainder) + 1
}

// MARK: - Formatting

/// Dates, month names and numbers for the calendar, in one locale. Dates are
/// formatted at noon UTC on a Gregorian calendar, so a `LocalDay` always shows
/// as itself, whatever the device's time zone or calendar system.
struct CalendarFormat: Hashable, Sendable {
    let locale: Locale
    /// 1 for Sunday to 7 for Saturday.
    let firstWeekday: Int
    private let gregorian: Calendar

    init(calendar: Calendar) {
        locale = calendar.locale ?? .autoupdatingCurrent
        firstWeekday = min(max(calendar.firstWeekday, 1), 7)
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.locale = locale
        gregorian.timeZone = .gmt
        self.gregorian = gregorian
    }

    /// "11 November", or "11 November 2025".
    func dayAndMonth(_ day: LocalDay, withYear: Bool) -> String {
        let style = self.style().day().month(.wide)
        return date(day).formatted(withYear ? style.year() : style)
    }

    /// "4 Oct", or "4 Oct 2025", kept on one line.
    func shortDate(_ day: LocalDay, withYear: Bool) -> String {
        let style = self.style().day().month(.abbreviated)
        return unbreakable(date(day).formatted(withYear ? style.year() : style))
    }

    /// "Wed 11".
    func weekdayAndDay(_ day: LocalDay) -> String {
        date(day).formatted(style().weekday(.abbreviated).day())
    }

    /// "November 2026".
    func monthTitle(_ month: CalendarMonth) -> String {
        date(month.firstDay).formatted(style().month(.wide).year())
    }

    func number(_ value: Int) -> String {
        value.formatted(.number.locale(locale))
    }

    /// "S", "M", "T", … from Sunday.
    var veryShortWeekdaySymbols: [String] { gregorian.veryShortStandaloneWeekdaySymbols }

    private func style() -> Date.FormatStyle {
        Date.FormatStyle(locale: locale, calendar: gregorian, timeZone: .gmt)
    }

    /// Noon UTC on `day`. Day 366 is 1 January 2001, the reference date.
    private func date(_ day: LocalDay) -> Date {
        Date(timeIntervalSinceReferenceDate: Double(day - 366) * 86_400 + 43_200)
    }

    private func unbreakable(_ string: String) -> String {
        string.replacingOccurrences(of: " ", with: "\u{00A0}")
    }
}

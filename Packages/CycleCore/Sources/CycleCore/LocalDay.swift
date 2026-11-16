import Foundation

/// A calendar day as a count of days since 2000-01-01 (day 0), in the user's
/// local calendar (design.md, "CycleCore (pure)").
///
/// A `LocalDay` is a civil date, not an instant, so a stored day never moves
/// when the time zone changes. Day 1 is 2000-01-02 and day -1 is 1999-12-31.
public typealias LocalDay = Int

/// Conversions between `LocalDay` and civil dates.
///
/// Arithmetic uses the proleptic Gregorian calendar, so the count is the same
/// whatever calendar system the user displays. Nothing here reads the clock:
/// the caller passes the `Date` and the time zone in.
public enum LocalDayCalendar {
    /// Days from 1970-01-01 to 2000-01-01.
    private static let daysFrom1970To2000 = 10_957

    /// The `LocalDay` for a Gregorian date. `month` is 1 to 12 and `day` is 1 to 31.
    public static func day(year: Int, month: Int, day: Int) -> LocalDay {
        precondition((1...12).contains(month), "month must be 1 to 12")
        precondition((1...31).contains(day), "day must be 1 to 31")
        // Howard Hinnant's days_from_civil, counted from 1970-01-01, then shifted to 2000-01-01.
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yearOfEra = y - era * 400
        let shiftedMonth = (month + 9) % 12                     // March = 0
        let dayOfYear = (153 * shiftedMonth + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146_097 + dayOfEra - 719_468 - daysFrom1970To2000
    }

    /// The Gregorian year, month (1 to 12) and day of month for a `LocalDay`.
    public static func components(of localDay: LocalDay) -> (year: Int, month: Int, day: Int) {
        // Howard Hinnant's civil_from_days.
        let z = localDay + daysFrom1970To2000 + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let dayOfEra = z - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let shiftedMonth = (5 * dayOfYear + 2) / 153            // March = 0
        let day = dayOfYear - (153 * shiftedMonth + 2) / 5 + 1
        let month = shiftedMonth < 10 ? shiftedMonth + 3 : shiftedMonth - 9
        let year = yearOfEra + era * 400 + (month <= 2 ? 1 : 0)
        return (year, month, day)
    }

    /// The `LocalDay` that `date` falls on as a wall-clock date in `timeZone`.
    public static func day(containing date: Date, in timeZone: TimeZone) -> LocalDay {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        guard let year = parts.year, let month = parts.month, let dayOfMonth = parts.day else {
            preconditionFailure("A Gregorian calendar always yields year, month and day")
        }
        return day(year: year, month: month, day: dayOfMonth)
    }
}

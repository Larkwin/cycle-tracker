import CycleCore
import Foundation

/// Onboarding's strings: catalogue copy filled with the word chosen so far
/// (Req 7.2), and dates formatted for the user's locale. Every sentence comes
/// from `Copy`; nothing user-facing is written here.
struct OnboardingText {
    let lexicon: Lexicon
    let locale: Locale
    let timeZone: TimeZone

    func callAsFunction(_ copy: Copy, _ values: [CopyArgument: String] = [:]) -> String {
        render(copy, lexicon: lexicon, values: values)
    }

    func number(_ value: Int) -> String {
        value.formatted(.number.locale(locale))
    }

    /// "Step 1 of 3".
    func step(_ number: Int, of total: Int) -> String {
        self(.onboardingStep, [.step: self.number(number), .total: self.number(total)])
    }

    /// "28 days". The stepper never goes below 10, so it is always plural.
    func days(_ count: Int) -> String {
        self(.commonDays, [.count: number(count)])
    }

    /// "20 October 2026". It may wrap between words at large text sizes.
    func longDate(_ day: LocalDay) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.setLocalizedDateFormatFromTemplate("dMMMMy")
        return formatter.string(from: date(day))
    }

    // MARK: Days and dates

    /// Noon on `day` in the user's time zone, so a picker never slips a day.
    func date(_ day: LocalDay) -> Date {
        let parts = LocalDayCalendar.components(of: day)
        return calendar.date(from: DateComponents(year: parts.year, month: parts.month, day: parts.day, hour: 12))
            ?? Date(timeIntervalSince1970: 0)
    }

    /// The last moment of `day`, the date picker's upper limit.
    func endOfDay(_ day: LocalDay) -> Date {
        let parts = LocalDayCalendar.components(of: day + 1)
        let nextMidnight = calendar.date(from: DateComponents(year: parts.year, month: parts.month, day: parts.day))
        return (nextMidnight ?? date(day)).addingTimeInterval(-1)
    }

    /// The local day a picked date falls on.
    func localDay(_ date: Date) -> LocalDay {
        LocalDayCalendar.day(containing: date, in: timeZone)
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }
}

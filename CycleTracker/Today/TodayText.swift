import CycleCore
import CycleFeatures
import Foundation

/// Today's strings: catalogue copy filled with the user's word (Req 7.2), and
/// days and ranges formatted for the user's locale. Nothing user-facing is
/// written here; every sentence comes from `Copy`.
struct TodayText {
    let lexicon: Lexicon
    let locale: Locale
    let timeZone: TimeZone

    /// How much of the month name a date range shows.
    enum MonthStyle {
        /// "1–5 Nov", for chips and the "Next {bleed} around" pill.
        case short
        /// "27–29 November", for the hero pill.
        case long
    }

    func callAsFunction(_ copy: Copy, _ values: [CopyArgument: String] = [:]) -> String {
        render(copy, lexicon: lexicon, values: values)
    }

    // MARK: Numbers and dates

    func number(_ value: Int) -> String {
        value.formatted(.number.locale(locale))
    }

    /// "16–18", or one number when both ends are the same.
    func numberRange(_ range: ClosedRange<Int>) -> String {
        range.lowerBound == range.upperBound
            ? number(range.lowerBound)
            : number(range.lowerBound) + "–" + number(range.upperBound)
    }

    /// The date line above the title: "Wednesday 11 November".
    func dateLine(_ day: LocalDay) -> String {
        formatter("EEEEdMMMM").string(from: date(day))
    }

    /// "20 October", kept on one line.
    func dayAndMonth(_ day: LocalDay) -> String {
        unbreakable(formatter("dMMMM").string(from: date(day)))
    }

    /// "1–5 Nov", "27–29 November", "30 Sep–4 Oct", or one day. A date never
    /// breaks across lines.
    func range(_ range: ClosedRange<LocalDay>, _ style: MonthStyle) -> String {
        let template = style == .short ? "dMMM" : "dMMMM"
        guard range.lowerBound != range.upperBound else {
            return unbreakable(formatter(template).string(from: date(range.lowerBound)))
        }
        let interval = DateIntervalFormatter()
        interval.locale = locale
        interval.timeZone = timeZone
        interval.dateTemplate = template
        return unbreakable(interval.string(from: date(range.lowerBound), to: date(range.upperBound)))
    }

    /// Spaces become no-break spaces, and the thin spaces some locales put
    /// around a range dash become word joiners (as the design writes
    /// "1–5 Nov"), so a date or range never breaks across lines.
    private func unbreakable(_ string: String) -> String {
        string.replacingOccurrences(of: " ", with: "\u{00A0}")
            .replacingOccurrences(of: "\u{2009}", with: "\u{2060}")
    }

    /// Noon on `day` in the user's time zone, so formatting never slips a day.
    private func date(_ day: LocalDay) -> Date {
        let parts = LocalDayCalendar.components(of: day)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.date(from: DateComponents(year: parts.year, month: parts.month, day: parts.day, hour: 12))
            ?? Date(timeIntervalSince1970: 0)
    }

    private func formatter(_ template: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter
    }

    // MARK: State text

    /// The line under an early or irregular estimate (Req 4.3, 4.4), or nil
    /// for a plain estimate.
    func estimateBasis(_ estimate: TodayEstimate) -> String? {
        let lengths = estimate.recentLengths
        switch (estimate.early, estimate.irregular) {
        case (false, false):
            return nil
        case (true, true) where lengths.count == 2:
            return self(.todayEarlyIrregularBody, [.first: number(lengths[0]), .second: number(lengths[1])])
        case (false, true), (true, true):
            guard let shortest = lengths.min(), let longest = lengths.max() else { return nil }
            return self(.todayIrregularBody, [.min: number(shortest), .max: number(longest)])
        case (true, false):
            switch lengths.count {
            case 0: return self(.todayEarlyNoCycles)
            case 1: return self(.todayEarlyOneCycle)
            default: return self(.todayEarlyTwoCycles)
            }
        }
    }

    /// What onboarding answered, under the no-prediction hero (Req 1.5, 1.10).
    func seed(_ seed: OnboardingSeed) -> String? {
        switch (seed.lastStart, seed.typicalLength) {
        case let (start?, length?):
            return self(.todaySeedBoth, [.date: dayAndMonth(start), .length: number(length)])
        case let (start?, nil):
            return self(.todaySeedDateOnly, [.date: dayAndMonth(start)])
        case let (nil, length?):
            return self(.todaySeedLengthOnly, [.length: number(length)])
        case (nil, nil):
            return nil
        }
    }

    /// The later-than-usual line (Req 4.5). Never mentions pregnancy. "Your
    /// recent cycles ran 28 days; …" when they were all the same length, not
    /// "28 to 28".
    func laterBody(_ later: TodayLater) -> String {
        guard let lengths = later.recentLengths else {
            return self(.todayLaterBodyNoLengths, [.day: number(later.cycleDay)])
        }
        guard lengths.lowerBound != lengths.upperBound else {
            return self(.todayLaterBodySame, [.length: number(lengths.lowerBound), .day: number(later.cycleDay)])
        }
        return self(.todayLaterBody, [.min: number(lengths.lowerBound), .max: number(lengths.upperBound),
                                      .day: number(later.cycleDay)])
    }

    func flowOption(_ level: FlowLevel) -> String {
        switch level {
        case .spotting: self(.flowSpotting)
        case .light: self(.flowLight)
        case .medium: self(.flowMedium)
        case .heavy: self(.flowHeavy)
        }
    }
}

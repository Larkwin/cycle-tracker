import CycleCore
import CycleFeatures
import Foundation
import XCTest
@testable import CycleTracker

/// Today's "Later than usual" message with equal and different recent cycle
/// lengths (docs/end-of-cycle-checks.md, "Insights says 'Your cycles ran 28 to
/// 28 days'").
@MainActor
final class TodayTextTests: XCTestCase {
    private let today = LocalDayCalendar.day(year: 2026, month: 11, day: 24)
    private let text = TodayText(lexicon: Lexicon(), locale: Locale(identifier: "en_GB"),
                                 timeZone: TimeZone(identifier: "Europe/London")!)

    private func later(_ lengths: ClosedRange<Int>?) -> String {
        text.laterBody(TodayLater(range: (today - 9)...(today - 5), recentLengths: lengths, cycleDay: 35))
    }

    func testEqualLengthsNameTheLengthOnce() {
        XCTAssertEqual(later(28...28), "Your recent cycles ran 28 days; today is day 35.")
    }

    func testDifferentLengthsAreARange() {
        XCTAssertEqual(later(26...30), "Your recent cycles ran 26 to 30 days; today is day 35.")
        XCTAssertEqual(later(28...29), "Your recent cycles ran 28 to 29 days; today is day 35.")
    }

    func testNoLengthsLeaveTheClauseOut() {
        XCTAssertEqual(later(nil), "Today is day 35 of this cycle.")
    }

    /// The irregular message's lengths always differ, so it keeps its range.
    func testTheIrregularMessageKeepsItsRange() {
        let estimate = TodayEstimate(range: (today + 3)...(today + 12), daysAway: 3...12, early: false,
                                     irregular: true, recentLengths: [24, 33, 28])
        XCTAssertEqual(text.estimateBasis(estimate), "Your recent cycles ran 24 to 33 days, so the range is wide.")
    }
}

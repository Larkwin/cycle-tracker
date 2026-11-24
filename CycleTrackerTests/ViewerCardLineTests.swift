import CycleCore
import Foundation
import XCTest
@testable import CycleTracker

/// The cycle panel of a Viewer card, word for word, near the next bleed
/// (docs/end-of-cycle-checks.md, "The Viewer card counts days wrongly near the
/// next period"). The owner's word here is "visitor".
@MainActor
final class ViewerCardLineTests: XCTestCase {
    private let today = LocalDayCalendar.day(year: 2026, month: 11, day: 24)
    private let text = TodayText(lexicon: Lexicon(periodWord: "visitor"), locale: Locale(identifier: "en_GB"),
                                 timeZone: TimeZone(identifier: "Europe/London")!)

    private func lines(_ range: ClosedRange<LocalDay>?) -> [String] {
        ViewerSnapshotCard.cycleLines(SharedCycle(currentCycleDay: 25, phase: .beforeNext, predictedRange: range),
                                      today: today, text: text)
    }

    func testARangeAheadCountsTheDaysToIt() {
        XCTAssertEqual(lines((today + 5)...(today + 8)), ["Cycle day 25", "Next visitor in 5–8 days"])
        XCTAssertEqual(lines((today + 1)...(today + 3)), ["Cycle day 25", "Next visitor in 1–3 days"])
    }

    func testASingleDayAheadIsOneDayNotOneDays() {
        XCTAssertEqual(lines((today + 1)...(today + 1)), ["Cycle day 25", "Next visitor in 1 day"])
        XCTAssertEqual(lines((today + 4)...(today + 4)), ["Cycle day 25", "Next visitor in 4 days"])
    }

    func testARangeThatHasStartedIsExpectedAnyDayNow() {
        XCTAssertEqual(lines(today...(today + 2)), ["Cycle day 25", "Next visitor expected any day now"])
        XCTAssertEqual(lines((today - 1)...(today + 2)), ["Cycle day 25", "Next visitor expected any day now"])
    }

    func testARangeThatEndsTodayIsStillExpectedAnyDayNow() {
        XCTAssertEqual(lines((today - 2)...today), ["Cycle day 25", "Next visitor expected any day now"],
                       "never \"in 0 days\"")
    }

    func testARangeThatHasPassedLeavesTheLineOut() {
        XCTAssertEqual(lines((today - 4)...(today - 1)), ["Cycle day 25"])
        XCTAssertEqual(lines(nil), ["Cycle day 25"])
    }

    func testNoLineSaysZeroDaysOrOneDays() {
        for start in -6...6 {
            for length in 0...4 {
                let range = (today + start)...(today + start + length)
                for line in lines(range) {
                    XCTAssertFalse(line.contains("in 0"), "\(range): \(line)")
                    XCTAssertFalse(line.contains(" 1 days"), "\(range): \(line)")
                }
            }
        }
    }
}

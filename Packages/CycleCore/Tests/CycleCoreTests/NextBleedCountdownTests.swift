// What a Viewer card says about the next bleed (docs/end-of-cycle-checks.md,
// "The Viewer card counts days wrongly near the next period").
import XCTest
@testable import CycleCore

final class NextBleedCountdownTests: XCTestCase {
    private let today: LocalDay = 9_000

    private func countdown(_ range: ClosedRange<LocalDay>?) -> NextBleedCountdown? {
        SharedCycle(currentCycleDay: 20, phase: .beforeNext, predictedRange: range).nextBleed(on: today)
    }

    func testAWholeRangeAheadCountsTheDaysToBothEnds() {
        XCTAssertEqual(countdown((today + 5)...(today + 8)), .inDays(5...8))
        XCTAssertEqual(countdown((today + 1)...(today + 3)), .inDays(1...3), "starts tomorrow")
    }

    func testASingleDayAheadIsOneCount() {
        XCTAssertEqual(countdown((today + 1)...(today + 1)), .inDays(1...1))
        XCTAssertEqual(countdown((today + 4)...(today + 4)), .inDays(4...4))
    }

    func testARangeThatHasStartedIsAnyDayNowUntilItsLastDay() {
        XCTAssertEqual(countdown(today...(today + 2)), .anyDayNow, "starts today")
        XCTAssertEqual(countdown((today - 2)...(today + 1)), .anyDayNow, "started two days ago")
        XCTAssertEqual(countdown(today...today), .anyDayNow, "a one-day range that is today")
    }

    func testARangeThatEndsTodayIsStillAnyDayNow() {
        XCTAssertEqual(countdown((today - 3)...today), .anyDayNow)
    }

    func testARangeThatHasPassedOrNoPredictionSaysNothing() {
        XCTAssertNil(countdown((today - 5)...(today - 1)), "ended yesterday: no next to count down to")
        XCTAssertNil(countdown(nil))
    }
}

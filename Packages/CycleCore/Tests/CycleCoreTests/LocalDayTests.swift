// Example tests for LocalDay conversions (task 2.1).

import CycleCore
import Foundation
import XCTest

final class LocalDayTests: XCTestCase {
    func testKnownDates() {
        XCTAssertEqual(LocalDayCalendar.day(year: 2000, month: 1, day: 1), 0)
        XCTAssertEqual(LocalDayCalendar.day(year: 2000, month: 1, day: 2), 1)
        XCTAssertEqual(LocalDayCalendar.day(year: 1999, month: 12, day: 31), -1)
        XCTAssertEqual(LocalDayCalendar.day(year: 2000, month: 2, day: 29), 59)
        XCTAssertEqual(LocalDayCalendar.day(year: 2000, month: 3, day: 1), 60)
        XCTAssertEqual(LocalDayCalendar.day(year: 2001, month: 1, day: 1), 366)
        XCTAssertEqual(LocalDayCalendar.day(year: 1970, month: 1, day: 1), -10_957)
    }

    func testMonthLengthsIncludingLeapYears() {
        func length(_ year: Int, _ month: Int) -> Int {
            let next = month == 12 ? (year + 1, 1) : (year, month + 1)
            return LocalDayCalendar.day(year: next.0, month: next.1, day: 1)
                - LocalDayCalendar.day(year: year, month: month, day: 1)
        }
        XCTAssertEqual(length(2026, 10), 31)
        XCTAssertEqual(length(2026, 11), 30)
        XCTAssertEqual(length(2026, 2), 28)
        XCTAssertEqual(length(2028, 2), 29)
        XCTAssertEqual(length(2100, 2), 28)
        XCTAssertEqual(length(2000, 2), 29)
    }

    func testComponentsRoundTripAndAdvanceOneDayAtATime() {
        var previous = LocalDayCalendar.components(of: -1_000)
        for day in -999...20_000 {
            let parts = LocalDayCalendar.components(of: day)
            XCTAssertEqual(LocalDayCalendar.day(year: parts.year, month: parts.month, day: parts.day), day)
            let sameMonth = parts.year == previous.year && parts.month == previous.month && parts.day == previous.day + 1
            let nextMonth = parts.day == 1 && (parts.month == previous.month % 12 + 1)
            XCTAssertTrue(sameMonth || nextMonth, "day \(day) does not follow day \(day - 1)")
            previous = parts
        }
    }

    func testDateConversionUsesTheGivenTimeZone() throws {
        // 02:00 UTC on 11 November 2026 is still 10 November in Los Angeles.
        let instant = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-11T02:00:00Z"))
        let utc = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let losAngeles = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))

        XCTAssertEqual(LocalDayCalendar.day(containing: instant, in: utc),
                       LocalDayCalendar.day(year: 2026, month: 11, day: 11))
        XCTAssertEqual(LocalDayCalendar.day(containing: instant, in: losAngeles),
                       LocalDayCalendar.day(year: 2026, month: 11, day: 10))
    }
}

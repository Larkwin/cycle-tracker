import XCTest
@testable import CycleTracker

/// The day number and the "other entries" square take their colour from the
/// surface under them: the bleed circle's `onStrong` on a logged day, today's
/// `onAccentPrimary` on today's accent square, and the theme's text colours
/// elsewhere. The standard set's `onStrong` and every theme's
/// `onAccentPrimary` are both white, but a costume's need not be.
final class CalendarDayMarkTests: XCTestCase {
    func testTheNumberFollowsTheSurfaceUnderIt() {
        XCTAssertEqual(CalendarDayMark.numberInk(isToday: false, logged: true, isLater: false), .onBleed)
        XCTAssertEqual(CalendarDayMark.numberInk(isToday: true, logged: true, isLater: false), .onBleed,
                       "a logged today sits on the bleed circle inside the square")
        XCTAssertEqual(CalendarDayMark.numberInk(isToday: true, logged: false, isLater: false), .onToday)
        XCTAssertEqual(CalendarDayMark.numberInk(isToday: false, logged: false, isLater: false), .ink)
        XCTAssertEqual(CalendarDayMark.numberInk(isToday: false, logged: false, isLater: true), .muted)
    }

    func testTheOtherEntriesSquareFollowsTheSurfaceUnderIt() {
        XCTAssertEqual(CalendarDayMark.otherEntryInk(isToday: false, logged: true), .onBleed)
        XCTAssertEqual(CalendarDayMark.otherEntryInk(isToday: true, logged: true), .onBleed)
        XCTAssertEqual(CalendarDayMark.otherEntryInk(isToday: true, logged: false), .onToday)
        XCTAssertEqual(CalendarDayMark.otherEntryInk(isToday: false, logged: false), .muted)
    }
}

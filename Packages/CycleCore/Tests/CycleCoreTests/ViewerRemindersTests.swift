// A Viewer's "expected soon" reminder about one owner (step 25f; Req 10.7 to 10.11).
@testable import CycleCore
import Foundation
import XCTest

final class ViewerRemindersTests: XCTestCase {
    private let london = TimeZone(identifier: "Europe/London")!
    private let id = UUID(uuidString: "00000000-0000-0000-0000-0000000000AB")!
    private let today = LocalDayCalendar.day(year: 2026, month: 11, day: 25)

    /// 25 November 2026 at `hour`:`minute` in London.
    private func now(hour: Int, minute: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = london
        return calendar.date(from: DateComponents(year: 2026, month: 11, day: 25, hour: hour, minute: minute))!
    }

    private func cycle(startingIn days: Int) -> SharedCycle {
        SharedCycle(currentCycleDay: 9, phase: .after, predictedRange: (today + days)...(today + days + 4))
    }

    private func plan(_ config: ViewerReminderConfig, _ cycle: SharedCycle?, at date: Date? = nil,
                      avoiding words: [String?] = []) -> ViewerReminderRequest? {
        planViewerReminder(connectionID: id, config: config, cycle: cycle, now: date ?? now(hour: 12),
                           timeZone: london, avoiding: words)
    }

    func testItFiresOnceTheChosenDaysBeforeTheRange() throws {
        let config = ViewerReminderConfig(isOn: true, daysBefore: 3, time: TimeOfDay(hour: 8, minute: 30))
        let request = try XCTUnwrap(plan(config, cycle(startingIn: 18)))
        XCTAssertEqual(request.day, today + 15)
        XCTAssertEqual(request.time, TimeOfDay(hour: 8, minute: 30))
        XCTAssertEqual(request.connectionID, id)
        let parts = request.dateComponents
        XCTAssertEqual([parts.year, parts.month, parts.day, parts.hour, parts.minute], [2026, 12, 10, 8, 30])
    }

    func testNothingIsPlannedWhenOffOrWithoutAnUpcomingRange() {
        let on = ViewerReminderConfig(isOn: true, daysBefore: 2)
        XCTAssertNil(plan(ViewerReminderConfig(isOn: false), cycle(startingIn: 18)), "off")
        XCTAssertNil(plan(on, nil), "the category withheld or nothing shared")
        XCTAssertNil(plan(on, SharedCycle(currentCycleDay: 30, phase: .after, predictedRange: nil)), "paused")
        XCTAssertNil(plan(on, cycle(startingIn: -3)), "the range has passed: later than usual")
    }

    func testAMomentThatHasPassedIsLeftOutNotSentLate() {
        let config = ViewerReminderConfig(isOn: true, daysBefore: 2, time: TimeOfDay(hour: 9))
        // Today is two days before the range: 09:00 today is the moment.
        XCTAssertNotNil(plan(config, cycle(startingIn: 2), at: now(hour: 8, minute: 59)))
        XCTAssertNil(plan(config, cycle(startingIn: 2), at: now(hour: 9)))
        XCTAssertNil(plan(config, cycle(startingIn: 1), at: now(hour: 8)))
    }

    func testDaysBeforeIsClampedToOneToFive() throws {
        let tooMany = ViewerReminderConfig(isOn: true, daysBefore: 12)
        XCTAssertEqual(try XCTUnwrap(plan(tooMany, cycle(startingIn: 18))).day, today + 13)
        let tooFew = ViewerReminderConfig(isOn: true, daysBefore: 0)
        XCTAssertEqual(try XCTUnwrap(plan(tooFew, cycle(startingIn: 18))).day, today + 17)
    }

    func testTheViewersTextIsUsedAsWritten() throws {
        let written = ViewerReminderConfig(isOn: true, customText: "  Sam's week, get snacks ")
        XCTAssertEqual(try XCTUnwrap(plan(written, cycle(startingIn: 18))).body, "  Sam's week, get snacks ")
        let blank = ViewerReminderConfig(isOn: true, customText: "   ")
        XCTAssertEqual(try XCTUnwrap(plan(blank, cycle(startingIn: 18))).body, "Heads up for the next few days")
    }

    func testTheDefaultTextAvoidsTheOwnersNameAndWordAndTheViewersWord() throws {
        let config = ViewerReminderConfig(isOn: true)
        for words in [["heads"], ["Sam", "quick"], ["few days", "heads-up", "plan"]] as [[String?]] {
            let body = try XCTUnwrap(plan(config, cycle(startingIn: 18), avoiding: words)).body
            for word in words.compactMap({ $0 }) {
                XCTAssertFalse(body.lowercased().contains(word.lowercased()), "\(body) contains \(word)")
            }
            for banned in ["period", "bleed", "cycle"] {
                XCTAssertFalse(body.lowercased().contains(banned), body)
            }
        }
    }

    func testViewerAndOwnerIdentifiersNeverOverlap() {
        let request = ViewerReminderRequest(connectionID: id, body: "x", day: today, time: TimeOfDay(hour: 9))
        XCTAssertEqual(request.identifier, "viewer-reminder.00000000-0000-0000-0000-0000000000ab")
        for kind in ReminderKind.allCases {
            XCTAssertFalse(request.identifier.hasPrefix("reminder."))
            XCTAssertFalse(kind.notificationIdentifier.hasPrefix(ViewerReminderRequest.identifierPrefix))
        }
    }

    func testOnlyANonEmptyCycleSlotCounts() {
        XCTAssertNil(CategoryPayload.empty.sharedCycle)
        XCTAssertNil(CategoryPayload.cycleAndPrediction(cycle: SharedCycle()).sharedCycle)
        XCTAssertNil(CategoryPayload.bleedDays(days: [SharedBleedDay(day: today, flow: .light)]).sharedCycle)
        XCTAssertEqual(CategoryPayload.cycleAndPrediction(cycle: cycle(startingIn: 3)).sharedCycle, cycle(startingIn: 3))
    }
}

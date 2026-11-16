// Example tests for calendar marks (task 2.12; Req 5.1). The property test is
// task 2.15.

@testable import CycleCore
import Foundation
import XCTest

final class CalendarMarksTests: XCTestCase {
    // MARK: Helpers

    private let bleed = DayEntry(bleed: Bleed(flow: .medium))
    private let pain = DayEntry(pain: .mild)
    private let noPrediction = PredictionState.none(reason: .noUserBleedYet)

    // MARK: Logged bleed and other entries

    func testBleedDaysGetTheLoggedMarkAndEmptyDaysGetNoKey() {
        let days: [LocalDay: DayEntry] = [
            0: bleed, 1: DayEntry(bleed: Bleed(flow: .spotting)), 2: DayEntry(bleed: Bleed()), 5: DayEntry(),
        ]
        XCTAssertEqual(calendarMarks(days: days, prediction: noPrediction),
                       [0: [.loggedBleed], 1: [.loggedBleed], 2: [.loggedBleed]])
    }

    func testAnyNonBleedValueGetsTheOtherEntryMark() {
        let note = Note(id: UUID(), text: "hello")
        let item = MedicationItem(id: UUID(), name: "Iron")
        let days: [LocalDay: DayEntry] = [
            10: pain,
            11: DayEntry(mood: [.calm]),
            12: DayEntry(notes: [note]),
            13: DayEntry(medicationsTaken: [item]),
            // Sexual activity is off by default; its values still count.
            14: DayEntry(sexualActivity: SexualActivity()),
            15: DayEntry(bleed: Bleed(flow: .heavy), pain: .strong),
        ]
        XCTAssertEqual(calendarMarks(days: days, prediction: noPrediction), [
            10: [.otherEntry], 11: [.otherEntry], 12: [.otherEntry], 13: [.otherEntry], 14: [.otherEntry],
            15: [.loggedBleed, .otherEntry],
        ])
    }

    // MARK: Predicted range

    func testEveryDayOfAnEstimateRangeGetsThePredictedMark() {
        let marks = calendarMarks(days: [:], prediction: .estimate(range: 30...34, early: true, irregular: false))
        XCTAssertEqual(marks, Dictionary(uniqueKeysWithValues: (30...34).map { ($0, Set([CalendarMark.predictedBleed])) }))
    }

    func testALaterRangeIsStillMarked() {
        let marks = calendarMarks(days: [:], prediction: .later(range: 30...32, recentLengths: 27...29))
        XCTAssertEqual(marks, [30: [.predictedBleed], 31: [.predictedBleed], 32: [.predictedBleed]])
    }

    func testNoPredictedMarksWhilePausedOrWithNoPrediction() {
        let days: [LocalDay: DayEntry] = [0: bleed, 3: pain]
        for reason in [NoPredictionReason.paused, .noUserBleedYet] {
            XCTAssertEqual(calendarMarks(days: days, prediction: .none(reason: reason)),
                           [0: [.loggedBleed], 3: [.otherEntry]], "\(reason)")
        }
    }

    // MARK: Overlaps (Property 19)

    func testABleedDayInsideThePredictedRangeIsMarkedLoggedOnly() {
        let days: [LocalDay: DayEntry] = [
            30: bleed,
            31: pain,
            32: DayEntry(bleed: Bleed(), notes: [Note(id: UUID(), text: "x")]),
        ]
        let marks = calendarMarks(days: days, prediction: .estimate(range: 29...33, early: false, irregular: false))
        XCTAssertEqual(marks, [
            29: [.predictedBleed],
            30: [.loggedBleed],
            31: [.predictedBleed, .otherEntry],
            32: [.loggedBleed, .otherEntry],
            33: [.predictedBleed],
        ])
    }

    func testDeriveMarksALongBleedThatReachesThePredictedRange() {
        // Three 10-day cycles, then a 9-day bleed from day 30. L = [10, 10, 10],
        // so the range is 38...42 and day 38 is both logged and in the range.
        var days: [LocalDay: DayEntry] = [:]
        for start in [0, 10, 20] {
            for day in start..<(start + 5) { days[day] = bleed }
        }
        for day in 30...38 { days[day] = bleed }

        let state = derive(days: days, pauses: [], settings: CycleSettings(), today: 38)
        XCTAssertEqual(state.prediction, .estimate(range: 38...42, early: false, irregular: false))
        XCTAssertEqual(state.marks[37], [.loggedBleed])
        XCTAssertEqual(state.marks[38], [.loggedBleed])
        for day in 39...42 { XCTAssertEqual(state.marks[day], [.predictedBleed], "day \(day)") }
        XCTAssertNil(state.marks[43])

        // Pausing removes every predicted mark and keeps the logged ones (Req 4.7).
        let paused = derive(days: days, pauses: [PauseSpan(from: 35)], settings: CycleSettings(), today: 38)
        XCTAssertFalse(paused.marks.values.contains { $0.contains(.predictedBleed) })
        XCTAssertEqual(paused.marks.count, days.count)
    }
}

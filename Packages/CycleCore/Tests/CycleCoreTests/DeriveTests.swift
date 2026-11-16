// Example tests for cycle derivation (task 2.1). The property test for the
// same rules is task 2.2.

import CycleCore
import XCTest

final class DeriveTests: XCTestCase {
    // MARK: Helpers

    /// A log with a bleed on each of `days`.
    private func bleeds(_ days: [LocalDay], origin: BleedOrigin = .user) -> [LocalDay: DayEntry] {
        Dictionary(uniqueKeysWithValues: days.map { ($0, DayEntry(bleed: Bleed(origin: origin))) })
    }

    /// Bleed runs given as (start, bleed length) pairs.
    private func runs(_ runs: [(start: LocalDay, bleedDays: Int)]) -> [LocalDay: DayEntry] {
        bleeds(runs.flatMap { run in (run.start..<(run.start + run.bleedDays)).map { $0 } })
    }

    private func derived(_ days: [LocalDay: DayEntry], pauses: [PauseSpan] = [],
                         today: LocalDay = 1_000) -> CycleState {
        derive(days: days, pauses: pauses, settings: CycleSettings(), today: today)
    }

    // MARK: Empty and non-bleed logs

    func testEmptyLogHasNoHistoryAndPlaceholderFields() {
        let state = derived([:])
        XCTAssertEqual(state.cycles, [])
        XCTAssertNil(state.currentCycleDay)
        XCTAssertEqual(state.prediction, .none(reason: .noUserBleedYet))
        XCTAssertEqual(state.marks, [:])
        XCTAssertNil(state.stats)
    }

    func testDaysWithoutABleedStartNoCycle() {
        let state = derived([3: DayEntry(), 4: DayEntry(bleed: nil)])
        XCTAssertEqual(state.cycles, [])
        XCTAssertNil(state.currentCycleDay)
    }

    // MARK: Starts, lengths and bleed lengths (Req 2.2, 5.4)

    func testEachRunOfBleedDaysStartsOneCycleNewestFirst() {
        let state = derived(runs([(0, 5), (28, 5), (56, 3)]), today: 60)
        XCTAssertEqual(state.cycles.map(\.start), [56, 28, 0])
        XCTAssertEqual(state.cycles.map(\.length), [nil, 28, 28])
        XCTAssertEqual(state.cycles.map(\.bleedLength), [3, 5, 5])
        XCTAssertEqual(state.cycles.map(\.lastDay), [nil, 55, 27])
        XCTAssertEqual(state.cycles.map(\.isFull), [false, true, true])
    }

    func testABleedAfterADayWithoutBleedStartsANewCycle() {
        let state = derived(bleeds([0, 1, 3]), today: 3)
        XCTAssertEqual(state.cycles.map(\.start), [3, 0])
        XCTAssertEqual(state.cycles.map(\.length), [nil, 3])
        XCTAssertEqual(state.cycles.map(\.bleedLength), [1, 2])
    }

    func testSpottingAndBleedsWithNoFlowLevelAreBleedDays() {
        let days: [LocalDay: DayEntry] = [
            0: DayEntry(bleed: Bleed(flow: .spotting)),
            1: DayEntry(bleed: Bleed(flow: nil)),
            2: DayEntry(bleed: Bleed(flow: .heavy)),
            3: DayEntry(),
        ]
        let state = derived(days, today: 3)
        XCTAssertEqual(state.cycles, [Cycle(start: 0, length: nil, bleedLength: 3, isValid: false)])
    }

    func testOnboardingSeedBleedIsACycleStart() {
        var days = bleeds([0], origin: .onboarding)
        days.merge(bleeds([30, 31])) { seed, _ in seed }
        let state = derived(days, today: 31)
        XCTAssertEqual(state.cycles, [
            Cycle(start: 30, length: nil, bleedLength: 2, isValid: false),
            Cycle(start: 0, length: 30, bleedLength: 1, isValid: true),
        ])
    }

    func testHistoryMatchesTheMockupSample() {
        // Calendar mockup: past cycles of 26 and 28 days, this cycle started
        // 1 November with a 5-day bleed, and today is day 11.
        let sep8 = LocalDayCalendar.day(year: 2026, month: 9, day: 8)
        let oct4 = LocalDayCalendar.day(year: 2026, month: 10, day: 4)
        let nov1 = LocalDayCalendar.day(year: 2026, month: 11, day: 1)
        let nov11 = LocalDayCalendar.day(year: 2026, month: 11, day: 11)

        let state = derived(runs([(sep8, 5), (oct4, 5), (nov1, 5)]), today: nov11)
        XCTAssertEqual(state.cycles.map(\.start), [nov1, oct4, sep8])
        XCTAssertEqual(state.cycles.map(\.length), [nil, 28, 26])
        XCTAssertEqual(state.cycles.map(\.bleedLength), [5, 5, 5])
        XCTAssertEqual(state.currentCycleDay, 11)
    }

    // MARK: Valid-cycle filter: 10 to 90 days

    func testOnlyFullCyclesOf10To90DaysAreValid() {
        // Starts 0, 9, 19, 109, 200 give lengths 9, 10, 90, 91 and one in progress.
        let state = derived(bleeds([0, 9, 19, 109, 200]), today: 200)
        XCTAssertEqual(state.cycles.map(\.length), [nil, 91, 90, 10, 9])
        XCTAssertEqual(state.cycles.map(\.isValid), [false, false, true, true, false])
    }

    func testCyclesOutsideTheValidRangeStayInHistory() {
        let state = derived(bleeds([0, 5, 200]), today: 200)
        XCTAssertEqual(state.cycles.map(\.start), [200, 5, 0])
        XCTAssertEqual(state.cycles.map(\.isValid), [false, false, false])
    }

    // MARK: Valid-cycle filter: pause spans (Req 4.8)

    /// Full cycles 0...27, 28...55 and 56...83, then one in progress from 84.
    private var fourCycles: [LocalDay: DayEntry] { runs([(0, 4), (28, 4), (56, 4), (84, 4)]) }

    private func validity(pauses: [PauseSpan]) -> [LocalDay: Bool] {
        let cycles = derived(fourCycles, pauses: pauses, today: 90).cycles
        return Dictionary(uniqueKeysWithValues: cycles.map { ($0.start, $0.isValid) })
    }

    func testWithNoPauseEveryFullCycleIsValid() {
        XCTAssertEqual(validity(pauses: []), [0: true, 28: true, 56: true, 84: false])
    }

    func testAPauseInsideACycleInvalidatesOnlyThatCycle() {
        XCTAssertEqual(validity(pauses: [PauseSpan(from: 30, to: 40)]),
                       [0: true, 28: false, 56: true, 84: false])
    }

    func testAPauseTouchingOneDayOfACycleInvalidatesIt() {
        // Day 27 is the last day of the first cycle; day 56 is the first day of the third.
        XCTAssertEqual(validity(pauses: [PauseSpan(from: 27, to: 27)]),
                       [0: false, 28: true, 56: true, 84: false])
        XCTAssertEqual(validity(pauses: [PauseSpan(from: 56, to: 56)]),
                       [0: true, 28: true, 56: false, 84: false])
    }

    func testAPauseAcrossTwoCyclesInvalidatesBoth() {
        XCTAssertEqual(validity(pauses: [PauseSpan(from: 50, to: 60)]),
                       [0: true, 28: false, 56: false, 84: false])
    }

    func testAnOpenPauseCoversEveryDayFromItsStart() {
        XCTAssertEqual(validity(pauses: [PauseSpan(from: 60)]),
                       [0: true, 28: true, 56: false, 84: false])
    }

    func testAPauseBeforeTheFirstStartChangesNothing() {
        XCTAssertEqual(validity(pauses: [PauseSpan(from: -20, to: -1)]),
                       [0: true, 28: true, 56: true, 84: false])
    }

    // MARK: Current cycle day (Req 11.1)

    func testCurrentCycleDayIsOneOnTheStartDay() {
        XCTAssertEqual(derived(runs([(0, 5), (28, 5)]), today: 28).currentCycleDay, 1)
    }

    func testCurrentCycleDayCountsFromTheLatestStart() {
        XCTAssertEqual(derived(runs([(0, 5), (28, 5)]), today: 40).currentCycleDay, 13)
    }

    func testCurrentCycleDayKeepsCountingInALongCycle() {
        XCTAssertEqual(derived(bleeds([0]), today: 199).currentCycleDay, 200)
    }

    func testCurrentCycleDayIsNilBeforeTheFirstStart() {
        XCTAssertNil(derived(bleeds([10]), today: 9).currentCycleDay)
    }

    func testDaysAfterTodayAreStillDerived() {
        // A clock moved backwards: the cycle that contains today is the older one.
        let state = derived(runs([(0, 5), (28, 5)]), today: 10)
        XCTAssertEqual(state.cycles.map(\.start), [28, 0])
        XCTAssertEqual(state.currentCycleDay, 11)
    }
}

final class PauseSpanTests: XCTestCase {
    func testClosedSpanIncludesBothEnds() {
        let span = PauseSpan(from: 10, to: 12)
        XCTAssertFalse(span.isOpen)
        XCTAssertEqual((8...14).filter(span.contains), [10, 11, 12])
    }

    func testOpenSpanCoversEveryLaterDay() {
        let span = PauseSpan(from: 10)
        XCTAssertTrue(span.isOpen)
        XCTAssertFalse(span.contains(9))
        XCTAssertTrue(span.contains(10))
        XCTAssertTrue(span.contains(100_000))
    }

    func testIntersects() {
        let span = PauseSpan(from: 10, to: 12)
        XCTAssertFalse(span.intersects(0...9))
        XCTAssertTrue(span.intersects(0...10))
        XCTAssertTrue(span.intersects(11...11))
        XCTAssertTrue(span.intersects(12...20))
        XCTAssertFalse(span.intersects(13...20))
        XCTAssertTrue(PauseSpan(from: 10).intersects(500...600))
    }

    func testSpanEndingBeforeItStartsCoversNothing() {
        XCTAssertFalse(PauseSpan(from: 10, to: 5).intersects(0...20))
    }
}

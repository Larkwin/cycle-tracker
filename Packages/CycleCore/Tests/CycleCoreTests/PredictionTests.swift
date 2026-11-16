// Example tests for the prediction algorithm (task 2.4, design.md "CycleCore
// (pure)" steps 1 to 8). The property tests for the same rules are tasks 2.5
// to 2.11.

import XCTest
@testable import CycleCore

final class PredictionTests: XCTestCase {
    // MARK: Helpers

    /// A user-logged run of `bleedDays` bleed days from each start.
    private func userBleeds(starts: [LocalDay], bleedDays: Int = 3) -> [LocalDay: DayEntry] {
        var days: [LocalDay: DayEntry] = [:]
        for start in starts {
            for day in start..<(start + bleedDays) {
                days[day] = DayEntry(bleed: Bleed(flow: .medium))
            }
        }
        return days
    }

    private func seed(_ day: LocalDay) -> [LocalDay: DayEntry] {
        [day: DayEntry(bleed: Bleed(origin: .onboarding))]
    }

    private func prediction(_ days: [LocalDay: DayEntry], pauses: [PauseSpan] = [],
                            typical: Int? = nil, today: LocalDay) -> PredictionState {
        derive(days: days, pauses: pauses, settings: CycleSettings(typicalCycleLength: typical), today: today)
            .prediction
    }

    // MARK: No user bleed yet (Req 1.5, 1.10)

    func testEmptyLogHasNoPrediction() {
        XCTAssertEqual(prediction([:], typical: 28, today: 0), .none(reason: .noUserBleedYet))
    }

    func testOnboardingSeedAloneNeverPredicts() {
        for typical in [nil, 28] {
            for today in [0, 20, 40, 400] {
                XCTAssertEqual(prediction(seed(0), typical: typical, today: today), .none(reason: .noUserBleedYet),
                               "typical \(String(describing: typical)), today \(today)")
            }
        }
    }

    func testSeedDaysThatFormFullCyclesStillDoNotPredict() {
        var days = seed(0).merging(seed(28)) { a, _ in a }.merging(seed(56)) { a, _ in a }
        days[10] = DayEntry()
        XCTAssertEqual(prediction(days, today: 60), .none(reason: .noUserBleedYet))
    }

    func testFirstUserBleedAfterTheSeedPredictsFromIt() {
        // The seed-to-user cycle (30 days) is a real observed length.
        let days = seed(0).merging(userBleeds(starts: [30])) { a, _ in a }
        XCTAssertEqual(prediction(days, today: 32), .estimate(range: 56...64, early: true, irregular: false))
    }

    // MARK: Choice of S

    func testLatestStartIsTheAnchorEvenWhenItIsTheSeed() {
        // A back-filled user bleed at day 0, then the onboarding seed at day 30.
        let days = userBleeds(starts: [0]).merging(seed(30)) { a, _ in a }
        XCTAssertEqual(prediction(days, today: 35), .estimate(range: 56...64, early: true, irregular: false))
    }

    func testUserBleedsExtendingTheSeedRunCountFromTheSeedDay() {
        let days = seed(0).merging(userBleeds(starts: [1], bleedDays: 2)) { a, _ in a }
        XCTAssertEqual(prediction(days, typical: 30, today: 3), .estimate(range: 26...34, early: true, irregular: false))
    }

    // MARK: Paused (Req 4.7)

    func testOpenPauseHidesThePrediction() {
        XCTAssertEqual(prediction(userBleeds(starts: [0, 28]), pauses: [PauseSpan(from: 40)], today: 45),
                       .none(reason: .paused))
    }

    func testOpenPauseThatStartsAfterTodayStillHidesThePrediction() {
        XCTAssertEqual(prediction(userBleeds(starts: [0, 28]), pauses: [PauseSpan(from: 50)], today: 45),
                       .none(reason: .paused))
    }

    func testResumingTodayShowsThePredictionAgain() {
        XCTAssertEqual(prediction(userBleeds(starts: [0, 28]), pauses: [PauseSpan(from: 40, to: 45)], today: 45),
                       .estimate(range: 52...60, early: true, irregular: false))
    }

    func testNoUserBleedTakesPriorityOverPaused() {
        XCTAssertEqual(prediction(seed(0), pauses: [PauseSpan(from: 5)], today: 10), .none(reason: .noUserBleedYet))
    }

    // MARK: Early estimate and the centre (Req 4.1, 4.3)

    func testOneUserBleedWithNoTypicalLengthUses28Days() {
        XCTAssertEqual(prediction(userBleeds(starts: [0]), today: 2), .estimate(range: 24...32, early: true, irregular: false))
    }

    func testOneUserBleedUsesTheTypicalLengthFromOnboarding() {
        XCTAssertEqual(prediction(userBleeds(starts: [0]), typical: 30, today: 2),
                       .estimate(range: 26...34, early: true, irregular: false))
        XCTAssertEqual(prediction(userBleeds(starts: [0]), typical: 10, today: 2),
                       .estimate(range: 6...14, early: true, irregular: false))
        XCTAssertEqual(prediction(userBleeds(starts: [0]), typical: 90, today: 2),
                       .estimate(range: 86...94, early: true, irregular: false))
    }

    func testTypicalLengthOutside10To90DaysIsIgnored() {
        for typical in [-3, 0, 5, 9, 91, 400] {
            XCTAssertEqual(prediction(userBleeds(starts: [0]), typical: typical, today: 2),
                           .estimate(range: 24...32, early: true, irregular: false), "typical \(typical)")
        }
    }

    func testTypicalLengthIsIgnoredOnceAValidCycleExists() {
        XCTAssertEqual(prediction(userBleeds(starts: [0, 30]), typical: 40, today: 32),
                       .estimate(range: 56...64, early: true, irregular: false))
    }

    func testTwoValidCyclesAreStillEarly() {
        XCTAssertEqual(prediction(userBleeds(starts: [0, 28, 56]), today: 60),
                       .estimate(range: 80...88, early: true, irregular: false))
    }

    func testThreeValidCyclesGiveTheNarrowRange() {
        XCTAssertEqual(prediction(userBleeds(starts: [0, 28, 56, 84]), today: 90),
                       .estimate(range: 110...114, early: false, irregular: false))
    }

    func testCyclesOutside10To90DaysDoNotCountTowardsThree() {
        // Full cycles of 28, 92 and 28 days: only two are valid.
        XCTAssertEqual(prediction(userBleeds(starts: [0, 28, 120, 148]), today: 150),
                       .estimate(range: 172...180, early: true, irregular: false))
    }

    func testMeanRoundsHalfUp() {
        // L = [29, 28], mean 28.5 -> 29. Banker's rounding would give 28 and 81...89.
        XCTAssertEqual(prediction(userBleeds(starts: [0, 28, 57]), today: 60),
                       .estimate(range: 82...90, early: true, irregular: false))
    }

    func testMeanBelowHalfRoundsDown() {
        // L = [29, 28, 28], mean 28.33 -> 28.
        XCTAssertEqual(prediction(userBleeds(starts: [0, 28, 56, 85]), today: 90),
                       .estimate(range: 111...115, early: false, irregular: false))
    }

    // MARK: Irregular (Req 4.4)

    func testSpreadOverSevenDaysWidensTheRange() {
        // L = [28, 32, 24]: the range runs one day beyond the shortest and longest.
        XCTAssertEqual(prediction(userBleeds(starts: [0, 24, 56, 84]), today: 90),
                       .estimate(range: 107...117, early: false, irregular: true))
    }

    func testSpreadOfExactlySevenDaysIsNotIrregular() {
        // L = [28, 31, 24], mean 27.67 -> 28.
        XCTAssertEqual(prediction(userBleeds(starts: [0, 24, 55, 83]), today: 90),
                       .estimate(range: 109...113, early: false, irregular: false))
    }

    func testTwoUnevenCyclesAreBothEarlyAndIrregular() {
        // The design's sample: two cycles, 22 and 35 days long.
        XCTAssertEqual(prediction(userBleeds(starts: [0, 22, 57]), today: 60),
                       .estimate(range: 78...93, early: true, irregular: true))
    }

    func testOnlyTheSixNewestValidCyclesCount() {
        // A 50-day cycle followed by six of 28 days: the 50 is the seventh newest.
        XCTAssertEqual(prediction(userBleeds(starts: [0, 50, 78, 106, 134, 162, 190, 218]), today: 220),
                       .estimate(range: 244...248, early: false, irregular: false))
    }

    // MARK: Clamp (step 7)

    func testClampKeepsTheLowEndAfterTheLatestStart() {
        // Unreachable from `derive`, where the centre is always 10 to 90 days.
        XCTAssertEqual(predictedRange(after: 100, centre: 2, lengths: []).range, 101...106)
        XCTAssertEqual(predictedRange(after: 100, centre: 1, lengths: []).range, 101...105)
    }

    func testClampLeavesAnOrdinaryRangeAlone() {
        XCTAssertEqual(predictedRange(after: 100, centre: 28, lengths: []).range, 124...132)
        XCTAssertEqual(predictedRange(after: 100, centre: 10, lengths: []).range, 106...114)
    }

    // MARK: Later than usual (Req 4.5)

    func testLaterOnceTheRangeHasPassedCarriesRecentLengths() {
        // L = [31, 28, 26], mean 28.33 -> 28.
        let days = userBleeds(starts: [0, 26, 54, 85])
        XCTAssertEqual(prediction(days, today: 115), .estimate(range: 111...115, early: false, irregular: false))
        XCTAssertEqual(prediction(days, today: 116), .later(range: 111...115, recentLengths: 26...31))
    }

    func testLaterWithNoValidCycleHasNoLengths() {
        XCTAssertEqual(prediction(userBleeds(starts: [0]), today: 32), .estimate(range: 24...32, early: true, irregular: false))
        XCTAssertEqual(prediction(userBleeds(starts: [0]), today: 33), .later(range: 24...32, recentLengths: nil))
    }

    func testLaterUsesTheIrregularRange() {
        XCTAssertEqual(prediction(userBleeds(starts: [0, 24, 56, 84]), today: 118),
                       .later(range: 107...117, recentLengths: 24...32))
    }

    func testANewBleedStartEndsTheLaterState() {
        // L = [35, 31, 28, 26] once the bleed on day 120 is logged.
        XCTAssertEqual(prediction(userBleeds(starts: [0, 26, 54, 85, 120]), today: 120),
                       .estimate(range: 145...156, early: false, irregular: true))
    }

    // MARK: Pause exclusion (Req 4.8)

    func testCycleThatTouchesAPauseIsLeftOut() {
        // Full cycles of 28, 28, 45 and 28 days. The 45-day one spans 56...100.
        let days = userBleeds(starts: [0, 28, 56, 101, 129])
        XCTAssertEqual(prediction(days, today: 130), .estimate(range: 156...175, early: false, irregular: true))
        XCTAssertEqual(prediction(days, pauses: [PauseSpan(from: 60, to: 90)], today: 130),
                       .estimate(range: 155...159, early: false, irregular: false))
    }

    func testLeavingOutAPausedCycleBringsInTheNextOlderValidOne() {
        // A 20-day cycle, then six of 28 days. Pausing inside the newest full
        // cycle (160...187) brings the 20-day cycle into the six.
        let days = userBleeds(starts: [0, 20, 48, 76, 104, 132, 160, 188])
        XCTAssertEqual(prediction(days, today: 190), .estimate(range: 214...218, early: false, irregular: false))
        XCTAssertEqual(prediction(days, pauses: [PauseSpan(from: 165, to: 170)], today: 190),
                       .estimate(range: 207...217, early: false, irregular: true))
    }

    func testClosedPauseInTheCurrentCycleKeepsTheAnchor() {
        let days = userBleeds(starts: [0, 28, 56, 84])
        XCTAssertEqual(prediction(days, pauses: [PauseSpan(from: 90, to: 95)], today: 100),
                       prediction(days, today: 100))
        XCTAssertEqual(prediction(days, today: 100), .estimate(range: 110...114, early: false, irregular: false))
    }
}

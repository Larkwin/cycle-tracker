// Example tests for insights and their text (task 2.12; Req 6.1, 6.3, 6.4, 6.5).
// The property test against a reference model is task 2.13.

import CycleCore
import XCTest

final class InsightsTests: XCTestCase {
    // MARK: Helpers

    /// A full cycle. Starts only need to differ for readability.
    private func full(_ length: Int, bleed: Int = 5, valid: Bool = true, start: LocalDay = 0) -> Cycle {
        Cycle(start: start, length: length, bleedLength: bleed, isValid: valid)
    }

    private let inProgress = Cycle(start: 500, length: nil, bleedLength: 7, isValid: false)

    // MARK: Fewer than three valid full cycles (Req 6.5)

    func testFewerThanThreeValidCyclesGiveNoStatsAndHowManyMoreAreNeeded() {
        let histories: [(cycles: [Cycle], remaining: Int)] = [
            ([], 3),
            ([inProgress], 3),
            ([inProgress, full(28)], 2),
            ([inProgress, full(28), full(30)], 1),
        ]
        for (cycles, remaining) in histories {
            XCTAssertNil(insights(from: cycles), "\(cycles.count) cycles")
            XCTAssertEqual(remainingCyclesNeeded(for: cycles), remaining, "\(cycles.count) cycles")
        }
    }

    // MARK: Three or more valid full cycles (Req 6.1)

    func testThreeValidCyclesGiveTheStatisticsAndNothingRemaining() {
        let cycles = [inProgress, full(31, bleed: 6), full(26, bleed: 4), full(28, bleed: 5)]
        XCTAssertEqual(insights(from: cycles), InsightStats(
            validCycleCount: 3,
            averageCycleLength: 85.0 / 3.0,
            shortestCycleLength: 26,
            longestCycleLength: 31,
            averageBleedLength: 5
        ))
        XCTAssertEqual(remainingCyclesNeeded(for: cycles), 0)
    }

    func testInvalidCyclesAndTheCycleInProgressAreLeftOut() {
        let invalid = [
            full(9, bleed: 2, valid: false),     // too short
            full(120, bleed: 3, valid: false),   // too long
            full(28, bleed: 10, valid: false),   // touches a pause
            Cycle(start: 600, length: nil, bleedLength: 9, isValid: true), // hand-built, no length
        ]
        let valid = [full(28, bleed: 4), full(30, bleed: 6), full(32, bleed: 5)]

        XCTAssertEqual(insights(from: [inProgress] + invalid + valid), InsightStats(
            validCycleCount: 3, averageCycleLength: 30, shortestCycleLength: 28,
            longestCycleLength: 32, averageBleedLength: 5
        ))
        XCTAssertNil(insights(from: invalid + valid.dropLast()))
        XCTAssertEqual(remainingCyclesNeeded(for: invalid + valid.dropLast()), 1)
    }

    func testDeriveFillsStatsAndRemainingCyclesFromTheSameHistory() {
        // Full cycles 0...27, 28...55 and 56...83, then one in progress from 84.
        var days: [LocalDay: DayEntry] = [:]
        for start in [0, 28, 56, 84] {
            for day in start..<(start + 4) { days[day] = DayEntry(bleed: Bleed()) }
        }
        let settings = CycleSettings()

        let state = derive(days: days, pauses: [], settings: settings, today: 90)
        XCTAssertEqual(state.stats?.validCycleCount, 3)
        XCTAssertEqual(state.stats?.averageBleedLength, 4)
        XCTAssertEqual(state.remainingCyclesNeeded, 0)

        // A pause inside the second cycle takes it out of insights (Req 4.8).
        let paused = derive(days: days, pauses: [PauseSpan(from: 30, to: 40)], settings: settings, today: 90)
        XCTAssertNil(paused.stats)
        XCTAssertEqual(paused.remainingCyclesNeeded, 1)
    }

    // MARK: Text (Req 6.3, 6.4, 6.5)

    func testNotYetTextSaysHowManyMoreCyclesAreNeeded() {
        XCTAssertEqual(renderedSummary(for: []), ["3 more cycles needed"])
        XCTAssertEqual(renderedSummary(for: [full(28)]), ["2 more cycles needed"])
        XCTAssertEqual(renderedSummary(for: [full(28), full(29)]), ["1 more cycle needed"])
    }

    func testReadyTextDescribesTheUsersOwnNumbersInWholeDays() {
        let cycles = [full(26, bleed: 4), full(28, bleed: 5), full(31, bleed: 6)]
        XCTAssertEqual(renderedSummary(for: cycles, word: "period"), [
            "Your cycles have averaged 28 days.",       // 85 / 3 = 28.3
            "Your cycles ran 26 to 31 days.",
            "Your period has lasted 5 days on average.",
            "Based on 3 full cycles.",
        ])
    }

    func testAveragesRoundHalfUpAndOneDayIsSingular() {
        let cycles = [full(28, bleed: 1), full(29, bleed: 1), full(28, bleed: 1), full(29, bleed: 1)]
        XCTAssertEqual(renderedSummary(for: cycles), [
            "Your cycles have averaged 29 days.",       // 28.5
            "Your cycles ran 28 to 29 days.",
            "Your bleed has lasted 1 day on average.",
            "Based on 4 full cycles.",
        ])
    }

    /// When every counted cycle has the same length, the range line names it
    /// once: never "28 to 28 days" (docs/end-of-cycle-checks.md, "Insights
    /// says 'Your cycles ran 28 to 28 days'").
    func testEqualShortestAndLongestNameTheLengthOnce() {
        XCTAssertEqual(renderedSummary(for: [full(28), full(28), full(28)]), [
            "Your cycles have averaged 28 days.",
            "Your cycles ran 28 days.",
            "Your bleed has lasted 5 days on average.",
            "Based on 3 full cycles.",
        ])
        // One day apart is a range again.
        XCTAssertEqual(renderedSummary(for: [full(28), full(28), full(29)])[1], "Your cycles ran 28 to 29 days.")
    }

    func testEveryLineIsAFilledInsightsTemplate() {
        let histories: [[Cycle]] = [[], [full(28)], [full(28), full(30)], [full(26), full(28), full(31)],
                                    [full(28), full(28), full(28)]]
        for cycles in histories {
            for line in lines(of: insightSummary(for: state(cycles))) {
                XCTAssertEqual(line.copy.section, .insights, line.copy.rawValue)
                XCTAssertEqual(line.copy.placeholders.subtracting(["bleed", "Bleed"]),
                               Set(line.values.keys.map(\.rawValue)), line.copy.rawValue)
                XCTAssertFalse(render(line.copy, lexicon: Lexicon(), values: line.values).contains("{"))
            }
        }
    }

    // MARK: Text helpers

    /// A state as `derive` would build it from `cycles`.
    private func state(_ cycles: [Cycle]) -> CycleState {
        CycleState(cycles: cycles, currentCycleDay: nil, prediction: .none(reason: .noUserBleedYet),
                   marks: [:], stats: insights(from: cycles))
    }

    private func lines(of summary: InsightSummary) -> [InsightLine] {
        switch summary {
        case .notYet(let remaining): [remaining]
        case .ready(let averageCycle, let cycleRange, let averageBleed, let basis):
            [averageCycle, cycleRange, averageBleed, basis]
        }
    }

    private func renderedSummary(for cycles: [Cycle], word: String? = nil) -> [String] {
        lines(of: insightSummary(for: state(cycles))).map {
            render($0.copy, lexicon: Lexicon(periodWord: word), values: $0.values)
        }
    }
}

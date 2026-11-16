// Example tests for the one-time pause offer (task 2.12; Req 7.7, 7.8).
// The property test over sequences of days and responses is task 2.14.

import CycleCore
import XCTest

final class PauseOfferTests: XCTestCase {
    // MARK: next(state:daysSinceBleed:paused:)

    func testNotShownBefore90Days() {
        for days in [0, 1, 89] {
            let result = PauseOfferPolicy.next(state: .neverShown, daysSinceBleed: days, paused: false)
            XCTAssertFalse(result.show, "day \(days)")
            XCTAssertEqual(result.state, .neverShown, "day \(days)")
        }
    }

    func testShownAt90DaysAndConsumedByBeingShown() {
        let result = PauseOfferPolicy.next(state: .neverShown, daysSinceBleed: 90, paused: false)
        XCTAssertTrue(result.show)
        XCTAssertEqual(result.state, .consumed)
    }

    func testNeverShownOnceConsumed() {
        for days in [0, 90, 91, 365, 10_000] {
            for paused in [false, true] {
                let result = PauseOfferPolicy.next(state: .consumed, daysSinceBleed: days, paused: paused)
                XCTAssertFalse(result.show, "day \(days), paused \(paused)")
                XCTAssertEqual(result.state, .consumed)
            }
        }
    }

    func testNeverShownWhilePausedAndStillAvailableAfterResuming() {
        for days in [90, 200] {
            let result = PauseOfferPolicy.next(state: .neverShown, daysSinceBleed: days, paused: true)
            XCTAssertFalse(result.show, "day \(days)")
            XCTAssertEqual(result.state, .neverShown, "day \(days)")
        }
        XCTAssertTrue(PauseOfferPolicy.next(state: .neverShown, daysSinceBleed: 200, paused: false).show)
    }

    func testShownExactlyOnceOverAYearWithTheOfferIgnored() {
        // The app checks every day and stores the returned state. Ignoring the
        // offer changes nothing, so the stored state is all that stops a repeat.
        var state = OfferState.neverShown
        var shownOn: [Int] = []
        for day in 0...400 {
            let result = PauseOfferPolicy.next(state: state, daysSinceBleed: day, paused: false)
            if result.show { shownOn.append(day) }
            state = result.state
        }
        XCTAssertEqual(shownOn, [90])
        XCTAssertEqual(state, .consumed)
    }

    // MARK: daysSinceBleed(cycles:onboardingCompleted:today:)

    func testCountsFromTheLastBleedDayWhenItIsAfterOnboarding() {
        // Newest bleed 100...104, so the last bleed day is 104.
        let cycles = [Cycle(start: 100, length: nil, bleedLength: 5, isValid: false),
                      Cycle(start: 70, length: 30, bleedLength: 4, isValid: true)]
        XCTAssertEqual(PauseOfferPolicy.daysSinceBleed(cycles: cycles, onboardingCompleted: 50, today: 193), 89)
        XCTAssertEqual(PauseOfferPolicy.daysSinceBleed(cycles: cycles, onboardingCompleted: 50, today: 194), 90)
    }

    func testCountsFromOnboardingWhenItIsLaterThanTheLastBleed() {
        // An onboarding answer of day 10, with onboarding finished on day 40.
        let seeded = [Cycle(start: 10, length: nil, bleedLength: 1, isValid: false)]
        XCTAssertEqual(PauseOfferPolicy.daysSinceBleed(cycles: seeded, onboardingCompleted: 40, today: 130), 90)
        XCTAssertEqual(PauseOfferPolicy.daysSinceBleed(cycles: [], onboardingCompleted: 40, today: 130), 90)
    }

    func testABleedAfterTodayCountsAsNoDays() {
        let cycles = [Cycle(start: 300, length: nil, bleedLength: 3, isValid: false)]
        XCTAssertEqual(PauseOfferPolicy.daysSinceBleed(cycles: cycles, onboardingCompleted: 0, today: 200), 0)
    }
}

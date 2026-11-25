#if DEBUG
// The DEBUG-only sample history (task 10.1): each scenario gives the Today
// state it is for, written through the real encrypted store, and seeding never
// touches a store that already has data.
import CycleCore
@testable import CycleFeatures
import CycleStore
import Foundation
import XCTest

@MainActor
final class SampleHistoryTests: XCTestCase {
    /// 16 November 2026.
    private nonisolated static let today = LocalDayCalendar.day(year: 2026, month: 11, day: 16)
    private let london = TimeZone(identifier: "Europe/London")!

    private struct Seeded {
        let store: GRDBLogStore
        let model: TodayViewModel
        let state: LogState
    }

    /// Seeds `scenario` into a new store and opens Today on it, as the app does.
    private func seed(_ scenario: SampleHistory.Scenario, today: LocalDay = today,
                      file: StaticString = #filePath, line: UInt = #line) async throws -> Seeded {
        let store = try makeEncryptedStore(self)
        let outcome = try await SampleHistory.seed(scenario, into: store, today: today)
        guard case .seeded(let days) = outcome else {
            XCTFail("expected the sample to be written", file: file, line: line)
            throw Refused()
        }
        XCTAssertGreaterThan(days, 0, file: file, line: line)
        let clock = TestClock(day: today, hour: 9, timeZone: london)
        let model = TodayViewModel(store: store, clock: clock.dayClock)
        let run = Task { await model.run() }
        addTeardownBlock { run.cancel() }
        try await waitUntil("Today's content", file: file, line: line) { model.content != nil }
        let state = try XCTUnwrap(model.log.state, file: file, line: line)
        XCTAssertFalse(OnboardingViewModel.needsOnboarding(settings: state.log.settings), file: file, line: line)
        return Seeded(store: store, model: model, state: state)
    }

    private struct Refused: Error {}

    // MARK: Scenarios

    func testRegularShowsAPlainEstimateAndInsights() async throws {
        let s = try await seed(.regular)
        guard case .estimate(let estimate) = s.model.content?.state else {
            return XCTFail("expected an estimate, got \(String(describing: s.model.content?.state))")
        }
        XCTAssertFalse(estimate.early)
        XCTAssertFalse(estimate.irregular)
        let cycleDay = try XCTUnwrap(s.state.cycle.currentCycleDay)
        XCTAssertTrue((9...16).contains(cycleDay), "today is mid-cycle")

        let full = s.state.cycle.cycles.filter { $0.isFull && $0.isValid }
        XCTAssertGreaterThanOrEqual(full.count, 8)
        XCTAssertTrue(full.allSatisfy { (26...30).contains($0.length!) })
        XCTAssertTrue(InsightsContent(state: s.state).isReady)

        let log = s.state.log
        XCTAssertNil(log.settings.periodWord, "the default word")
        XCTAssertEqual(log.settings.name, "Sam")
        XCTAssertEqual(log.medications.count, 2)
        let takenDays = log.days.values.filter { !$0.medicationsTaken.isEmpty }
        XCTAssertGreaterThan(takenDays.count, 10)
        XCTAssertEqual(Set(takenDays.flatMap(\.medicationsTaken).map(\.id)).count, 2)
        let notes = log.days.values.flatMap(\.notes)
        XCTAssertGreaterThanOrEqual(notes.count, 3)
        XCTAssertEqual(notes.filter(\.shareable).count, 1)
        XCTAssertGreaterThan(log.days.values.filter { $0.pain != nil }.count, 30)
        XCTAssertGreaterThan(log.days.values.filter { $0.energy != nil }.count, 30)
        XCTAssertGreaterThan(log.days.values.filter { $0.sleep != nil }.count, 30)
        XCTAssertGreaterThan(log.days.values.filter { !$0.mood.isEmpty }.count, 30)
        XCTAssertTrue(log.days.values.contains { $0.bleed?.flow == .heavy })
        XCTAssertTrue(log.days.values.allSatisfy { $0.bleed == nil || $0.bleed?.origin == .user })
    }

    /// Sam's trackers added at step 25e: digestion and physical activity on,
    /// symptoms, digestion, physical activity and discharge with several
    /// choices on a realistic share of days, stand-alone answers alone, and no
    /// pregnancy test value in any scenario.
    func testRegularHasTheNewTrackersAndNoPregnancyTest() async throws {
        let s = try await seed(.regular)
        let log = s.state.log
        XCTAssertTrue(log.trackers.isEnabled(.digestion))
        XCTAssertTrue(log.trackers.isEnabled(.physicalActivity))
        XCTAssertFalse(log.trackers.isEnabled(.pregnancyTest))
        let days = Array(log.days.values)
        let count = Double(days.count)
        func share(_ predicate: (DayEntry) -> Bool) -> Double { Double(days.filter(predicate).count) / count }

        XCTAssertTrue((0.25...0.75).contains(share { !$0.symptoms.isEmpty }), "symptoms on some days")
        XCTAssertTrue((0.35...0.85).contains(share { !$0.physicalActivity.isEmpty }), "activity on about half the days")
        XCTAssertTrue((0.1...0.5).contains(share { !$0.discharge.isEmpty }), "discharge on some days")
        XCTAssertTrue((0.15...0.6).contains(share { !$0.digestion.isEmpty }), "digestion on some days")
        XCTAssertGreaterThan(days.filter { $0.discharge.count >= 2 }.count, 2, "discharge with several choices")
        XCTAssertGreaterThan(days.filter { $0.physicalActivity.count >= 2 }.count, 2)
        XCTAssertGreaterThan(days.filter { $0.symptoms.count >= 2 }.count, 2)
        XCTAssertTrue(days.contains { $0.symptoms == [.noSymptoms] })
        XCTAssertTrue(days.contains { $0.physicalActivity == [.restDay] })
        XCTAssertTrue(days.contains { $0.digestion == [.allNormal] })
        // Cramps come with the first bleed days.
        XCTAssertTrue(days.contains { $0.isBleedDay && $0.symptoms.contains(.cramps) })
        // A stand-alone choice is always alone.
        func keepsStandAloneAlone<Option: SeveralChoiceOption>(_ choices: Set<Option>) -> Bool {
            !choices.contains(where: \.standsAlone) || choices.count == 1
        }
        for day in days {
            XCTAssertTrue(keepsStandAloneAlone(day.symptoms) && keepsStandAloneAlone(day.physicalActivity)
                          && keepsStandAloneAlone(day.discharge) && keepsStandAloneAlone(day.digestion), "\(day)")
        }

        for scenario in SampleHistory.Scenario.allCases {
            let other = try await seed(scenario)
            XCTAssertFalse(other.state.log.days.values.contains { $0.pregnancyTest != nil }, "\(scenario)")
            XCTAssertFalse(other.state.log.trackers.isEnabled(.pregnancyTest), "\(scenario)")
        }
    }

    func testRegularPutsEveryKindOfMarkInTheCurrentMonth() async throws {
        let s = try await seed(.regular)
        let kinds = marks(in: s.state)
        XCTAssertEqual(kinds, [.loggedBleed, .predictedBleed, .otherEntry])
    }

    func testEarlyIsAnEarlyEstimate() async throws {
        let s = try await seed(.early)
        guard case .estimate(let estimate) = s.model.content?.state else {
            return XCTFail("expected an estimate")
        }
        XCTAssertTrue(estimate.early)
        XCTAssertFalse(estimate.irregular)
        XCTAssertEqual(s.state.cycle.cycles.filter(\.isFull).count, 2)
        XCTAssertFalse(InsightsContent(state: s.state).isReady)
    }

    func testIrregularWidensTheRangeAndUsesItsOwnWord() async throws {
        let s = try await seed(.irregular)
        guard case .estimate(let estimate) = s.model.content?.state else {
            return XCTFail("expected an estimate")
        }
        XCTAssertTrue(estimate.irregular)
        XCTAssertFalse(estimate.early)
        XCTAssertGreaterThan(estimate.recentLengths.max()! - estimate.recentLengths.min()!, 7)
        XCTAssertEqual(s.state.log.settings.periodWord, "visitor")
        XCTAssertFalse(isReserved("visitor"))
        XCTAssertEqual(s.model.content?.lexicon, Lexicon(periodWord: "visitor"))
    }

    func testLaterIsPastThePredictedRange() async throws {
        let s = try await seed(.later)
        guard case .later(let later) = s.model.content?.state else {
            return XCTFail("expected later than usual, got \(String(describing: s.model.content?.state))")
        }
        XCTAssertEqual(later.cycleDay, 40)
        XCTAssertNotNil(later.recentLengths)
        XCTAssertLessThan(later.range.upperBound, Self.today)
        XCTAssertEqual(s.state.log.settings.periodWord, "period")
    }

    func testPausedHasAnOpenPause() async throws {
        let s = try await seed(.paused)
        XCTAssertEqual(s.model.content?.state, .paused)
        XCTAssertEqual(s.state.log.pauses.filter(\.isOpen).count, 1)
        XCTAssertEqual(s.state.log.settings.themeId, "lagoon")
    }

    func testOfferPresentsThePauseOfferOnce() async throws {
        let s = try await seed(.offer)
        XCTAssertGreaterThanOrEqual(TodayContent.daysSinceBleed(s.state), PauseOfferPolicy.offerAfterDays)
        try await waitUntil("the pause offer") {
            if case .pauseOffer = s.model.content?.state { return true }
            return false
        }
        let stored = try await s.store.snapshot()
        XCTAssertEqual(stored.settings.offerState, .consumed, "presenting it used it up")
    }

    func testOfferIsNotYetUsedWhenSeeded() async throws {
        let store = try makeEncryptedStore(self)
        _ = try await SampleHistory.seed(.offer, into: store, today: Self.today)
        let log = try await store.snapshot()
        XCTAssertEqual(log.settings.offerState, .neverShown)
        XCTAssertTrue(log.pauses.isEmpty)
    }

    func testEstimateScenariosHoldOnOtherDates() async throws {
        let dates = [
            LocalDayCalendar.day(year: 2027, month: 1, day: 1),
            LocalDayCalendar.day(year: 2027, month: 2, day: 28),
            LocalDayCalendar.day(year: 2027, month: 7, day: 9),
            LocalDayCalendar.day(year: 2027, month: 12, day: 31),
        ]
        for date in dates {
            for scenario in [SampleHistory.Scenario.regular, .early, .irregular] {
                let s = try await seed(scenario, today: date)
                guard case .estimate = s.model.content?.state else {
                    XCTFail("\(scenario) on \(LocalDayCalendar.components(of: date)): \(String(describing: s.model.content?.state))")
                    continue
                }
                let kinds = marks(in: s.state)
                XCTAssertTrue(kinds.contains(.otherEntry))
                XCTAssertFalse(kinds.isDisjoint(with: [.loggedBleed, .predictedBleed]),
                               "\(scenario) on \(LocalDayCalendar.components(of: date)) shows no bleed mark this month")
            }
        }
    }

    // MARK: Refusing

    func testRefusesAStoreWithAnyDay() async throws {
        let store = try makeEncryptedStore(self)
        try await store.setTracker(.mood, day: Self.today, value: .mood([.calm]))
        let before = try await store.snapshot()

        let outcome = try await SampleHistory.seed(.regular, into: store, today: Self.today)

        XCTAssertEqual(outcome, .refusedNotEmpty)
        let after = try await store.snapshot()
        XCTAssertEqual(after, before)
    }

    func testRefusesAStoreWhoseOnboardingIsDone() async throws {
        let store = try makeEncryptedStore(self)
        try await store.updateSettings { $0.onboardingCompletedDay = Self.today }
        let before = try await store.snapshot()

        let outcome = try await SampleHistory.seed(.irregular, into: store, today: Self.today)

        XCTAssertEqual(outcome, .refusedNotEmpty)
        let after = try await store.snapshot()
        XCTAssertEqual(after, before)
    }

    func testSeedingAgainLeavesTheFirstSample() async throws {
        let store = try makeEncryptedStore(self)
        _ = try await SampleHistory.seed(.regular, into: store, today: Self.today)
        let first = try await store.snapshot()

        let outcome = try await SampleHistory.seed(.later, into: store, today: Self.today + 3)

        XCTAssertEqual(outcome, .refusedNotEmpty)
        let after = try await store.snapshot()
        XCTAssertEqual(after, first)
    }

    func testTheSameDayGivesTheSameSample() async throws {
        let a = try makeEncryptedStore(self)
        let b = try makeEncryptedStore(self)
        _ = try await SampleHistory.seed(.regular, into: a, today: Self.today)
        _ = try await SampleHistory.seed(.regular, into: b, today: Self.today)
        let logA = try await a.snapshot()
        let logB = try await b.snapshot()
        XCTAssertEqual(logA.days.keys.sorted(), logB.days.keys.sorted())
        XCTAssertEqual(logA.days.mapValues(\.bleed), logB.days.mapValues(\.bleed))
        XCTAssertEqual(logA.days.mapValues(\.mood), logB.days.mapValues(\.mood))
    }

    // MARK: Helpers

    /// The kinds of calendar mark on days in the month that holds `state.today`.
    private func marks(in state: LogState) -> Set<CalendarMark> {
        let parts = LocalDayCalendar.components(of: state.today)
        let start = LocalDayCalendar.day(year: parts.year, month: parts.month, day: 1)
        let next = parts.month == 12 ? (parts.year + 1, 1) : (parts.year, parts.month + 1)
        let end = LocalDayCalendar.day(year: next.0, month: next.1, day: 1) - 1
        return state.cycle.marks.filter { (start...end).contains($0.key) }.values.reduce(into: []) { $0.formUnion($1) }
    }
}
#endif

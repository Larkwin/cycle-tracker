// InsightsViewModel against a real encrypted GRDBLogStore (task 8.7;
// design.md, `insights(from:)` and Property 12; Req 6.1, 6.3, 6.4, 6.5, 7.2).
import CycleCore
import CycleFeatures
import CycleStore
import Foundation
import Observation
import XCTest

@MainActor
final class InsightsViewModelTests: XCTestCase {
    /// 11 November 2026.
    private let today = LocalDayCalendar.day(year: 2026, month: 11, day: 11)
    private let london = TimeZone(identifier: "Europe/London")!

    @MainActor
    private struct Harness {
        let store: GRDBLogStore
        let log: LogViewModel
        let model: InsightsViewModel
    }

    private var clock: DayClock {
        TestClock(day: today, hour: 9, timeZone: london).dayClock
    }

    /// An Insights view model over a shared `LogViewModel` that is already
    /// running, as when Today owns the log view model.
    private func open(_ store: GRDBLogStore) -> Harness {
        let timer = ManualTimer()
        let log = LogViewModel(store: store, clock: clock, sleep: { try await timer.sleep(for: $0) })
        let run = Task { await log.run() }
        addTeardownBlock {
            run.cancel()
            timer.fire()
        }
        return Harness(store: store, log: log, model: InsightsViewModel(log: log))
    }

    /// Waits until the content shows what the store holds now.
    private func settled(_ h: Harness, file: StaticString = #filePath, line: UInt = #line) async throws -> InsightsContent {
        let log = try await h.store.snapshot()
        try await waitUntil("the insights to show the store's data", file: file, line: line) {
            h.log.state?.log == log && h.model.content != nil
        }
        return try XCTUnwrap(h.model.content, file: file, line: line)
    }

    /// Logs a bleed of `bleeds[i]` days (5 when not given) at the start of each
    /// cycle, for cycles of `lengths` days, oldest first, followed by a cycle in
    /// progress that starts on `newestStart`.
    private func logCycles(_ store: any LogStore, lengths: [Int], bleeds: [Int]? = nil,
                           newestStart: LocalDay) async throws {
        var starts = [newestStart]
        for length in lengths.reversed() { starts.insert(starts[0] - length, at: 0) }
        for (index, start) in starts.enumerated() {
            let bleed = bleeds.map { index < $0.count ? $0[index] : 5 } ?? 5
            for day in start..<(start + bleed) {
                try await store.setBleed(day, flow: .medium)
            }
        }
    }

    /// The summary as the screen shows it.
    private func lines(_ content: InsightsContent) -> [String] {
        switch content.summary {
        case .notYet(let remaining):
            [content.text(remaining)]
        case .ready(let averageCycle, let cycleRange, let averageBleed, let basis):
            [averageCycle, cycleRange, averageBleed, basis].map(content.text)
        }
    }

    // MARK: Fewer than three full cycles (Req 6.5)

    func testNothingLoggedNeedsThreeMoreCycles() async throws {
        let h = open(try makeEncryptedStore(self))
        let content = try await settled(h)
        XCTAssertEqual(content.summary, .notYet(remaining: InsightLine(.insightsMoreCycles, values: [.count: "3"])))
        XCTAssertEqual(lines(content), ["3 more cycles needed"])
        XCTAssertFalse(content.isReady)
        XCTAssertEqual(content.cycleLengths, [])
    }

    /// The cycle in progress is not a full cycle, so the count goes 3, 2, 1
    /// as each new bleed ends the cycle before it, with "1 more cycle" singular.
    func testEachFullCycleBringsTheCountDownToOneMoreCycle() async throws {
        let store = try makeEncryptedStore(self)
        let h = open(store)

        try await logCycles(store, lengths: [], newestStart: today - 70)
        var content = try await settled(h)
        XCTAssertEqual(lines(content), ["3 more cycles needed"])

        try await logCycles(store, lengths: [], newestStart: today - 42)
        content = try await settled(h)
        XCTAssertEqual(lines(content), ["2 more cycles needed"])

        try await logCycles(store, lengths: [], newestStart: today - 14)
        content = try await settled(h)
        XCTAssertEqual(content.summary, .notYet(remaining: InsightLine(.insightsOneMoreCycle)))
        XCTAssertEqual(lines(content), ["1 more cycle needed"])
        XCTAssertEqual(content.cycleLengths, [])
    }

    // MARK: Three or more full cycles (Req 6.1, 6.3)

    func testThreeFullCyclesShowTheStatisticsAsObservations() async throws {
        let store = try makeEncryptedStore(self)
        try await logCycles(store, lengths: [26, 28, 31], bleeds: [4, 5, 6, 3], newestStart: today - 10)
        let h = open(store)

        let content = try await settled(h)
        XCTAssertTrue(content.isReady)
        XCTAssertEqual(lines(content), [
            "Your cycles have averaged 28 days.",   // 85 / 3 = 28.3
            "Your cycles ran 26 to 31 days.",
            "Your bleed has lasted 5 days on average.",  // 15 / 3; the cycle in progress is left out
            "Based on 3 full cycles.",
        ])
        XCTAssertEqual(content.cycleLengths, [26, 28, 31])
        XCTAssertEqual(h.log.state?.cycle.stats?.validCycleCount, 3)
    }

    /// All valid full cycles count, not only the six newest that prediction uses.
    func testEveryValidFullCycleCounts() async throws {
        let store = try makeEncryptedStore(self)
        let lengths = [30, 30, 30, 28, 28, 28, 28, 28]
        try await logCycles(store, lengths: lengths, newestStart: today - 10)
        let h = open(store)

        let content = try await settled(h)
        XCTAssertEqual(lines(content), [
            "Your cycles have averaged 29 days.",   // 230 / 8 = 28.75
            "Your cycles ran 28 to 30 days.",
            "Your bleed has lasted 5 days on average.",
            "Based on 8 full cycles.",
        ])
        XCTAssertEqual(content.cycleLengths, lengths)
    }

    // MARK: Cycles that do not count

    func testCyclesOutsideTenToNinetyDaysOrTouchingAPauseAreLeftOut() async throws {
        let store = try makeEncryptedStore(self)
        // Four full cycles of 28 days: starts at today - 122, -94, -66, -38,
        // and a cycle in progress from today - 10.
        try await logCycles(store, lengths: [28, 28, 28, 28], newestStart: today - 10)
        let h = open(store)
        var content = try await settled(h)
        XCTAssertEqual(lines(content).last, "Based on 4 full cycles.")

        // A pause inside the second cycle takes it out (Req 4.8).
        try await store.startPause(on: today - 90)
        try await store.endPause(on: today - 85)
        content = try await settled(h)
        XCTAssertEqual(lines(content), [
            "Your cycles have averaged 28 days.",
            "Your cycles ran 28 to 28 days.",
            "Your bleed has lasted 5 days on average.",
            "Based on 3 full cycles.",
        ])
        XCTAssertEqual(content.cycleLengths, [28, 28, 28])

        // Older cycles of 95 and 9 days stay in history but do not count.
        let oldest = today - 122
        for day in (oldest - 95)..<(oldest - 90) { try await store.setBleed(day, flow: nil) }
        for day in (oldest - 104)..<(oldest - 99) { try await store.setBleed(day, flow: nil) }
        content = try await settled(h)
        let lengths = h.log.state?.cycle.cycles.compactMap(\.length)
        XCTAssertEqual(lengths?.sorted(), [9, 28, 28, 28, 28, 95])
        XCTAssertEqual(lines(content).last, "Based on 3 full cycles.")
        XCTAssertEqual(content.cycleLengths, [28, 28, 28])

        // A one-day pause in the third cycle leaves two that count.
        try await store.startPause(on: today - 60)
        try await store.endPause(on: today - 60)
        content = try await settled(h)
        XCTAssertEqual(lines(content), ["1 more cycle needed"])
        XCTAssertEqual(content.cycleLengths, [])
    }

    /// An open pause covers the cycle in progress only, which never counts,
    /// so insights stay while predictions are paused (Req 4.7).
    func testAnOpenPauseKeepsTheInsights() async throws {
        let store = try makeEncryptedStore(self)
        try await logCycles(store, lengths: [27, 28, 29], newestStart: today - 10)
        try await store.startPause(on: today - 2)
        let h = open(store)

        let content = try await settled(h)
        XCTAssertEqual(h.log.state?.cycle.prediction, .none(reason: .paused))
        XCTAssertEqual(lines(content).last, "Based on 3 full cycles.")
    }

    // MARK: The same update as Today (Req 2.6, 2.8)

    func testLoggingTheBleedThatCompletesTheThirdCycleSwitchesInTheSameUpdate() async throws {
        let store = try makeEncryptedStore(self)
        // Two full cycles, and a third in progress since 28 days ago.
        try await logCycles(store, lengths: [28, 28], newestStart: today - 28)
        let h = open(store)
        let before = try await settled(h)
        XCTAssertEqual(lines(before), ["1 more cycle needed"])
        guard case .estimate(_, let earlyBefore, _)? = h.log.state?.cycle.prediction else {
            return XCTFail("expected an estimate, got \(String(describing: h.log.state?.cycle.prediction))")
        }
        XCTAssertTrue(earlyBefore)
        let recorder = ContentRecorder(h.model)

        try await h.log.logToday()
        try await waitUntil("today's bleed to arrive") { h.log.state?.log.days[today]?.bleed != nil }

        // In the first state with today's bleed, Insights and Today both
        // show three full cycles.
        let state = try XCTUnwrap(h.log.state)
        let after = try XCTUnwrap(h.model.content)
        XCTAssertEqual(after, InsightsContent(state: state))
        XCTAssertEqual(lines(after), [
            "Your cycles have averaged 28 days.",
            "Your cycles ran 28 to 28 days.",
            "Your bleed has lasted 5 days on average.",
            "Based on 3 full cycles.",
        ])
        guard case .estimate(_, let earlyAfter, _) = state.cycle.prediction else {
            return XCTFail("expected an estimate, got \(state.cycle.prediction)")
        }
        XCTAssertFalse(earlyAfter, "Today's early label goes in the same state")
        guard case .logged(let logged) = TodayContent(state: state).state else {
            return XCTFail("expected Today's logged state")
        }
        XCTAssertEqual(logged.cycleDay, 1)

        // Insights went straight from "1 more cycle" to the statistics.
        try await waitUntil("the recorder to see the change") { recorder.values.count >= 2 }
        XCTAssertEqual(recorder.values, [before, after])

        // Undo takes the statistics away again in one step.
        let undo = try XCTUnwrap(h.log.pendingUndo)
        try await h.log.undo(undo)
        let undone = try await settled(h)
        XCTAssertEqual(undone, before)
    }

    // MARK: The user's word (Req 7.2)

    func testTheUsersWordAppearsInTheBleedLines() async throws {
        let store = try makeEncryptedStore(self)
        try await store.updateSettings { $0.periodWord = "visitor" }
        try await logCycles(store, lengths: [28, 28, 28], bleeds: [4, 4, 4], newestStart: today - 10)
        let h = open(store)

        var content = try await settled(h)
        XCTAssertEqual(content.lexicon.word, "visitor")
        guard case .ready(_, _, let averageBleed, _) = content.summary else { return XCTFail("expected statistics") }
        XCTAssertEqual(content.text(averageBleed), "Your visitor has lasted 4 days on average.")
        XCTAssertEqual(content.text(.insightsAverageBleedTitle), "Average visitor length")

        // A new word shows in the next update.
        try await store.updateSettings { $0.periodWord = "moon time" }
        content = try await settled(h)
        guard case .ready(_, _, let renamed, _) = content.summary else { return XCTFail("expected statistics") }
        XCTAssertEqual(content.text(renamed), "Your moon time has lasted 4 days on average.")
        XCTAssertEqual(content.text(.insightsAverageBleedTitle), "Average moon time length")

        // No word chosen means "bleed" (Req 1.9).
        try await store.updateSettings { $0.periodWord = nil }
        content = try await settled(h)
        XCTAssertEqual(content.text(.insightsAverageBleedTitle), "Average bleed length")
    }

    func testTheNotYetExplanationUsesTheUsersWord() async throws {
        let store = try makeEncryptedStore(self)
        try await store.updateSettings { $0.periodWord = "visitor" }
        let h = open(store)
        let content = try await settled(h)
        XCTAssertEqual(content.text(.insightsNotYetBody),
                       "A full cycle runs from the first day of one visitor to the day before the next.")
    }

    // MARK: Who runs the log view model

    func testAViewModelWithItsOwnLogViewModelRunsIt() async throws {
        let store = try makeEncryptedStore(self)
        try await logCycles(store, lengths: [28, 28, 28], newestStart: today - 10)
        let model = InsightsViewModel(store: store, clock: clock)
        XCTAssertNil(model.content)
        let run = Task { await model.run() }
        addTeardownBlock { run.cancel() }

        try await waitUntil("the first value") { model.content != nil }
        XCTAssertEqual(model.content?.isReady, true)
    }

    func testASharedLogViewModelIsLeftToItsOwner() async throws {
        let store = try makeEncryptedStore(self)
        let log = LogViewModel(store: store, clock: clock)
        let model = InsightsViewModel(log: log)

        await model.run()  // Returns at once without running `log`.
        XCTAssertNil(log.state)
        XCTAssertNil(model.content)

        let run = Task { await log.run() }
        addTeardownBlock { run.cancel() }
        try await waitUntil("the owner's run to publish") { model.content != nil }
        XCTAssertEqual(model.content.map(lines), ["3 more cycles needed"])
    }
}

/// Records each distinct value of `InsightsViewModel.content`, using
/// Observation, from when it is made.
@MainActor
private final class ContentRecorder {
    private(set) var values: [InsightsContent] = []
    private let model: InsightsViewModel

    init(_ model: InsightsViewModel) {
        self.model = model
        track()
    }

    private func track() {
        let value = withObservationTracking {
            model.content
        } onChange: { [weak self] in
            Task { @MainActor in self?.track() }
        }
        if let value, values.last != value { values.append(value) }
    }
}

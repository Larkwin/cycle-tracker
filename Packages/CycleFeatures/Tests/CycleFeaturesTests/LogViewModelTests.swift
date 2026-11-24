// LogViewModel against a real encrypted GRDBLogStore (task 6.3; design.md,
// "Atomic recalculation" and "LogStore and view models"; Req 2.1, 2.3 to 2.8,
// 3.7).
import CycleCore
import CycleFeatures
import CycleStore
import Foundation
import XCTest

@MainActor
final class LogViewModelTests: XCTestCase {
    /// 11 November 2026. At 09:00 in Auckland it is still 10 November in UTC,
    /// so getting this day also shows that the time zone is used.
    private let today = LocalDayCalendar.day(year: 2026, month: 11, day: 11)
    private let auckland = TimeZone(identifier: "Pacific/Auckland")!

    @MainActor
    private struct Harness {
        let store: GRDBLogStore
        let recording: RecordingLogStore
        let clock: TestClock
        let timer: ManualTimer
        let model: LogViewModel

        func days() async throws -> [LocalDay: DayEntry] {
            try await store.snapshot().days
        }

        /// `logToday()`, failing the test when it offers no undo.
        func logToday(file: StaticString = #filePath, line: UInt = #line) async throws -> UndoToken {
            let token = try await model.logToday()
            return try XCTUnwrap(token, "expected an undo", file: file, line: line)
        }
    }

    /// A view model over a new encrypted store, already observing it. Writes
    /// made through `store` directly are not recorded in `recording.writes`.
    private func makeHarness(hour: Int = 9, minute: Int = 0, second: Int = 0) throws -> Harness {
        let store = try makeEncryptedStore(self)
        let recording = RecordingLogStore(store)
        let clock = TestClock(day: today, hour: hour, minute: minute, second: second, timeZone: auckland)
        let timer = ManualTimer()
        let model = LogViewModel(store: recording, clock: clock.dayClock, sleep: { try await timer.sleep(for: $0) })
        let run = Task { await model.run() }
        addTeardownBlock {
            run.cancel()
            timer.fire()
        }
        return Harness(store: store, recording: recording, clock: clock, timer: timer, model: model)
    }

    /// Waits until the published state shows what the store holds now, then
    /// checks that it is `derive` of that log for today (Req 2.6, 2.8).
    @discardableResult
    private func expectStateMatchesStore(_ h: Harness, file: StaticString = #filePath,
                                         line: UInt = #line) async throws -> LogState {
        let log = try await h.store.snapshot()
        try await waitUntil("the published state to match the store", file: file, line: line) {
            h.model.state?.log == log
        }
        let state = try XCTUnwrap(h.model.state, file: file, line: line)
        let today = h.clock.dayClock.today()
        XCTAssertEqual(state.today, today, file: file, line: line)
        XCTAssertEqual(state.cycle, derive(days: log.days, pauses: log.pauses, settings: log.cycleSettings,
                                           today: today), file: file, line: line)
        return state
    }

    private func expectFutureDayRejected(_ day: LocalDay, file: StaticString = #filePath, line: UInt = #line,
                                         _ write: () async throws -> Void) async {
        do {
            try await write()
            XCTFail("expected futureDay(\(day))", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? LogEditError, .futureDay(day), file: file, line: line)
        }
    }

    // MARK: Logging today (Req 2.1, 2.3)

    func testLogTodayRecordsTodayAsABleedTheUserLoggedWithNoOtherInput() async throws {
        let h = try makeHarness()
        let token = try await h.logToday()

        let days = try await h.days()
        XCTAssertEqual(days, [today: DayEntry(bleed: Bleed(flow: nil, origin: .user))])
        XCTAssertEqual(h.recording.writes, ["setBleed"])
        XCTAssertEqual(token.day, today)
        XCTAssertEqual(h.model.pendingUndo, token)

        let state = try await expectStateMatchesStore(h)
        XCTAssertEqual(state.todayBleed, Bleed(origin: .user))
        XCTAssertEqual(state.cycle.currentCycleDay, 1)
        guard case .estimate = state.cycle.prediction else {
            return XCTFail("expected a prediction after the first logged bleed, got \(state.cycle.prediction)")
        }
    }

    func testAFlowLevelCanBeSetAfterLoggingAndClearedAgain() async throws {
        let h = try makeHarness()
        let token = try await h.logToday()

        try await h.model.setBleed(on: today, flow: .medium)
        var days = try await h.days()
        XCTAssertEqual(days[today]?.bleed, Bleed(flow: .medium, origin: .user))
        let state = try await expectStateMatchesStore(h)
        XCTAssertEqual(state.todayBleed?.flow, .medium)
        // Choosing a level does not take the undo away.
        XCTAssertEqual(h.model.pendingUndo, token)

        // Tapping the level again clears it and keeps the bleed day.
        try await h.model.setBleed(on: today, flow: nil)
        days = try await h.days()
        XCTAssertEqual(days[today]?.bleed, Bleed(flow: nil, origin: .user))
        try await expectStateMatchesStore(h)
    }

    /// A bleed the user already logged today keeps its flow level, and a
    /// second tap returns the first tap's undo rather than replacing it.
    func testLoggingAnAlreadyLoggedTodayWritesNothing() async throws {
        let h = try makeHarness()
        try await h.store.setBleed(today, flow: .heavy)
        let none = try await h.model.logToday()
        XCTAssertNil(none)
        XCTAssertEqual(h.recording.writes, [])
        var days = try await h.days()
        XCTAssertEqual(days[today]?.bleed, Bleed(flow: .heavy, origin: .user))

        try await h.store.clearBleed(today)
        let first = try await h.logToday()
        let second = try await h.logToday()
        XCTAssertEqual(second, first)
        XCTAssertEqual(h.recording.writes, ["setBleed"])

        let undone = try await h.model.undo(second)
        XCTAssertTrue(undone)
        days = try await h.days()
        XCTAssertNil(days[today])
    }

    // MARK: Past days and future days (Req 2.4, 2.5, 3.7)

    func testPastDaysCanBeAddedEditedAndRemoved() async throws {
        let h = try makeHarness()
        let past = today - 30

        // A tracker value saves on tap, with no save step (Req 3.7).
        try await h.model.setTracker(.mood, value: .mood([.calm]), on: past)
        var days = try await h.days()
        XCTAssertEqual(days[past]?.mood, [.calm])

        try await h.model.setBleed(on: past, flow: .light)
        days = try await h.days()
        XCTAssertEqual(days[past]?.bleed, Bleed(flow: .light, origin: .user))
        var state = try await expectStateMatchesStore(h)
        XCTAssertEqual(state.cycle.cycles.map(\.start), [past])
        XCTAssertEqual(state.cycle.currentCycleDay, 31)

        try await h.model.setBleed(on: past, flow: .heavy)
        days = try await h.days()
        XCTAssertEqual(days[past]?.bleed, Bleed(flow: .heavy, origin: .user))
        try await expectStateMatchesStore(h)

        try await h.model.removeBleed(on: past)
        days = try await h.days()
        XCTAssertNil(days[past]?.bleed)
        XCTAssertEqual(days[past]?.mood, [.calm])
        state = try await expectStateMatchesStore(h)
        XCTAssertEqual(state.cycle.cycles, [])
        XCTAssertEqual(state.cycle.prediction, .none(reason: .noUserBleedYet))

        XCTAssertEqual(h.recording.writes, ["setTracker", "setBleed", "setBleed", "clearBleed"])
    }

    /// Every write for a day after today throws before the store is called,
    /// and "today" is the local day in the user's time zone (Req 2.5).
    func testAFutureDayIsRejectedBeforeAnyWrite() async throws {
        // One second before midnight on 11 November in Auckland.
        let h = try makeHarness(hour: 23, minute: 59, second: 59)
        try await h.store.setBleed(today - 3, flow: .light)
        let before = try await h.store.snapshot()

        for day in [today + 1, today + 400] {
            await expectFutureDayRejected(day) { try await h.model.setBleed(on: day, flow: .medium) }
            await expectFutureDayRejected(day) { try await h.model.setBleed(on: day, flow: nil) }
            await expectFutureDayRejected(day) { try await h.model.removeBleed(on: day) }
            await expectFutureDayRejected(day) { try await h.model.setTracker(.pain, value: .pain(.mild), on: day) }
        }
        XCTAssertEqual(h.recording.writes, [])
        let after = try await h.store.snapshot()
        XCTAssertEqual(after, before)

        // A second later it is 12 November, and that day can be logged.
        h.clock.advance(by: 1)
        try await h.model.setBleed(on: today + 1, flow: nil)
        XCTAssertEqual(h.recording.writes, ["setBleed"])
        let days = try await h.days()
        XCTAssertEqual(days[today + 1]?.bleed, Bleed(origin: .user))
    }

    // MARK: Undo (Req 2.7)

    func testUndoWithinTheWindowRemovesTheLogAndTheFlowSetSince() async throws {
        let h = try makeHarness()
        try await h.store.setTracker(.pain, day: today, value: .pain(.mild))
        let before = try await h.store.snapshot()

        let token = try await h.logToday()
        try await h.model.setBleed(on: today, flow: .medium)
        let undone = try await h.model.undo(token)

        XCTAssertTrue(undone)
        let after = try await h.store.snapshot()
        XCTAssertEqual(after, before)
        XCTAssertEqual(after.days[today], DayEntry(pain: .mild))
        XCTAssertNil(h.model.pendingUndo)
        XCTAssertEqual(h.recording.writes, ["setBleed", "setBleed", "restoreBleed"])
        let state = try await expectStateMatchesStore(h)
        XCTAssertEqual(state.cycle.cycles, [])

        // A used undo cannot run again, and its timer was stopped.
        let again = try await h.model.undo(token)
        XCTAssertFalse(again)
        try await waitUntil("the undo timer to stop") { h.timer.waitingCount == 0 }
        XCTAssertEqual(h.recording.writes, ["setBleed", "setBleed", "restoreBleed"])
    }

    /// Today's "Logged today" button (step 25c): removes today's bleed as
    /// `removeBleed(on:)` does, the day's other values staying, and offers an
    /// undo of its own that puts back the bleed with its flow level.
    func testRemoveTodayClearsTheBleedAndItsUndoPutsItBackWithTheFlow() async throws {
        let h = try makeHarness()
        try await h.store.setTracker(.pain, day: today, value: .pain(.mild))
        let logged = try await h.logToday()
        try await h.model.setBleed(on: today, flow: .heavy)
        let before = try await h.store.snapshot()

        let removal = try await h.model.removeToday()
        let token = try XCTUnwrap(removal)
        XCTAssertEqual(token.kind, .removed)
        XCTAssertEqual(token.day, today)
        XCTAssertEqual(h.model.pendingUndo, token)
        var days = try await h.days()
        XCTAssertEqual(days[today], DayEntry(pain: .mild))
        // The log's undo was replaced; it can no longer run.
        let stale = try await h.model.undo(logged)
        XCTAssertFalse(stale)
        XCTAssertEqual(h.recording.writes, ["setBleed", "setBleed", "clearBleed"])

        let undone = try await h.model.undo(token)
        XCTAssertTrue(undone)
        let after = try await h.store.snapshot()
        XCTAssertEqual(after, before)
        days = after.days
        XCTAssertEqual(days[today], DayEntry(bleed: Bleed(flow: .heavy, origin: .user), pain: .mild))
        XCTAssertNil(h.model.pendingUndo)

        // Nothing logged by the user: nothing is written.
        try await h.store.restoreBleed(today, to: nil)
        let none = try await h.model.removeToday()
        XCTAssertNil(none)
        XCTAssertEqual(h.recording.writes, ["setBleed", "setBleed", "clearBleed", "restoreBleed"])
    }

    /// Undo puts back an onboarding seed exactly, so the prediction goes back
    /// to "none yet" (Req 1.10, 2.7).
    func testUndoPutsBackAnOnboardingSeedExactly() async throws {
        let h = try makeHarness()
        try await h.store.updateSettings { $0.typicalCycleLength = 28 }
        try await h.store.setOnboardingBleedStart(today)
        let before = try await h.store.snapshot()
        var state = try await expectStateMatchesStore(h)
        XCTAssertEqual(state.cycle.prediction, .none(reason: .noUserBleedYet))

        let token = try await h.logToday()
        var days = try await h.days()
        XCTAssertEqual(days[today]?.bleed, Bleed(origin: .user))
        state = try await expectStateMatchesStore(h)
        guard case .estimate = state.cycle.prediction else {
            return XCTFail("expected a prediction once the user logs, got \(state.cycle.prediction)")
        }
        try await h.model.setBleed(on: today, flow: .light)

        let undone = try await h.model.undo(token)
        XCTAssertTrue(undone)
        let after = try await h.store.snapshot()
        XCTAssertEqual(after, before)
        days = after.days
        XCTAssertEqual(days[today]?.bleed, Bleed(flow: nil, origin: .onboarding))
        state = try await expectStateMatchesStore(h)
        XCTAssertEqual(state.cycle.prediction, .none(reason: .noUserBleedYet))
    }

    func testUndoAfterTheWindowDoesNothing() async throws {
        XCTAssertEqual(UndoToken.window, .seconds(6))
        XCTAssertGreaterThanOrEqual(UndoToken.window, .seconds(5))

        let h = try makeHarness()
        let token = try await h.logToday()
        try await waitUntil("the undo timer to start") { h.timer.waitingCount == 1 }
        XCTAssertEqual(h.timer.requested, [UndoToken.window])
        XCTAssertEqual(h.model.pendingUndo, token)

        h.timer.fire()
        try await waitUntil("the undo to expire") { h.model.pendingUndo == nil }
        let undone = try await h.model.undo(token)

        XCTAssertFalse(undone)
        XCTAssertEqual(h.recording.writes, ["setBleed"])
        let days = try await h.days()
        XCTAssertEqual(days[today]?.bleed, Bleed(origin: .user))
    }

    /// A log on a new day replaces the earlier undo, whose timer stops. The
    /// earlier token then does nothing.
    func testASecondLogReplacesTheUndo() async throws {
        // Two seconds before midnight on 11 November in Auckland.
        let h = try makeHarness(hour: 23, minute: 59, second: 58)
        let first = try await h.logToday()
        XCTAssertEqual(first.day, today)
        try await expectStateMatchesStore(h)

        h.clock.advance(by: 4)
        h.model.refreshToday()
        let state = try XCTUnwrap(h.model.state)
        XCTAssertEqual(state.today, today + 1)
        XCTAssertEqual(state.cycle.currentCycleDay, 2)

        let second = try await h.logToday()
        XCTAssertEqual(second.day, today + 1)
        XCTAssertNotEqual(second, first)
        XCTAssertEqual(h.model.pendingUndo, second)
        try await waitUntil("the first timer to stop and the second to start") {
            h.timer.requested.count == 2 && h.timer.waitingCount == 1
        }

        let firstUndone = try await h.model.undo(first)
        XCTAssertFalse(firstUndone)
        XCTAssertEqual(h.recording.writes, ["setBleed", "setBleed"])

        let secondUndone = try await h.model.undo(second)
        XCTAssertTrue(secondUndone)
        let days = try await h.days()
        XCTAssertEqual(days[today]?.bleed, Bleed(origin: .user))
        XCTAssertNil(days[today + 1])
        try await expectStateMatchesStore(h)
    }

    // MARK: One published value (Req 2.6, 2.8)

    /// Every value the view model publishes is `derive` of one log the store
    /// actually committed, so history, prediction, marks and statistics never
    /// come from different edits.
    func testEveryPublishedStateIsDeriveOfOneCommittedLog() async throws {
        let h = try makeHarness()
        let recorder = StateRecorder(h.model)
        var committed = [try await h.days()]
        try await expectStateMatchesStore(h)

        func step(_ edit: () async throws -> Void) async throws {
            try await edit()
            committed.append(try await h.days())
            try await expectStateMatchesStore(h)
        }

        var token: UndoToken?
        try await step { try await h.model.setBleed(on: today - 84, flow: .heavy) }
        try await step { try await h.model.setBleed(on: today - 56, flow: nil) }
        try await step { try await h.model.setBleed(on: today - 28, flow: .light) }
        try await step { try await h.model.setBleed(on: today - 27, flow: .light) }
        try await step { token = try await h.logToday() }
        try await step { try await h.model.setBleed(on: today, flow: .medium) }
        try await step { try await h.model.removeBleed(on: today - 27) }
        try await step { try await h.model.setBleed(on: today - 56, flow: .spotting) }
        try await step { try await h.model.setTracker(.pain, value: .pain(.strong), on: today - 1) }
        let undo = try XCTUnwrap(token)
        try await step { _ = try await h.model.undo(undo) }
        recorder.stop()

        XCTAssertGreaterThanOrEqual(recorder.values.count, committed.count)
        for value in recorder.values {
            XCTAssertTrue(committed.contains(value.log.days), "published a log the store never held")
            let expected = derive(days: value.log.days, pauses: value.log.pauses,
                                  settings: value.log.cycleSettings, today: value.today)
            XCTAssertEqual(value.cycle, expected)
            XCTAssertEqual(value.cycle.cycles, expected.cycles)
            XCTAssertEqual(value.cycle.prediction, expected.prediction)
        }
    }
}

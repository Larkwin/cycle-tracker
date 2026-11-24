// TodayViewModel against a real encrypted GRDBLogStore (task 8.4; design.md,
// "UI > Today" and its states table, prediction algorithm, PauseOfferPolicy;
// Req 1.5, 1.10, 2.1, 2.3, 2.7, 4.3 to 4.5, 4.7, 7.7, 7.8, 11.8).
import CycleCore
import CycleFeatures
import CycleStore
import Foundation
import XCTest

@MainActor
final class TodayViewModelTests: XCTestCase {
    /// 11 November 2026.
    private let today = LocalDayCalendar.day(year: 2026, month: 11, day: 11)
    private let london = TimeZone(identifier: "Europe/London")!

    @MainActor
    private struct Harness {
        let store: GRDBLogStore
        let gated: GatedLogStore
        let timer: ManualTimer
        let model: TodayViewModel
        let run: Task<Void, Never>

        var state: TodayState? { model.content?.state }

        /// Ends this view model's run, like the screen going away or the app closing.
        func close() {
            run.cancel()
            timer.fire()
        }
    }

    private func makeStore() throws -> GRDBLogStore {
        try makeEncryptedStore(self)
    }

    /// A Today view model over `store`, already running, like a launch of
    /// the app. The model writes through `gated`, so a test can hold a write
    /// back or make it fail.
    private func open(_ store: GRDBLogStore, through gated: GatedLogStore? = nil) -> Harness {
        let gated = gated ?? GatedLogStore(store)
        let clock = TestClock(day: today, hour: 9, timeZone: london)
        let timer = ManualTimer()
        let model = TodayViewModel(store: gated, clock: clock.dayClock, sleep: { try await timer.sleep(for: $0) })
        let run = Task { await model.run() }
        addTeardownBlock {
            gated.release()
            run.cancel()
            timer.fire()
        }
        return Harness(store: store, gated: gated, timer: timer, model: model, run: run)
    }

    /// Waits until the content shows what the store holds now, then returns
    /// its state.
    @discardableResult
    private func settledState(_ h: Harness, file: StaticString = #filePath, line: UInt = #line) async throws -> TodayState {
        let log = try await h.store.snapshot()
        try await waitUntil("the view model to show the store's data", file: file, line: line) {
            h.model.log.state?.log == log && h.model.content != nil
        }
        return try XCTUnwrap(h.state, file: file, line: line)
    }

    private func expectState(_ h: Harness, _ expected: TodayState, file: StaticString = #filePath,
                             line: UInt = #line) async throws {
        try await waitUntil("state \(expected), got \(String(describing: h.state))", file: file, line: line) {
            h.state == expected
        }
    }

    /// Logs a five-day bleed starting on each day in `starts`.
    private func logBleeds(_ store: any LogStore, starts: [LocalDay], length: Int = 5) async throws {
        for start in starts {
            for day in start..<(start + length) {
                try await store.setBleed(day, flow: .medium)
            }
        }
    }

    /// Cycles of these lengths, oldest first, with the newest start `newestStart`.
    private func starts(lengths: [Int], newestStart: LocalDay) -> [LocalDay] {
        var starts = [newestStart]
        for length in lengths.reversed() { starts.insert(starts[0] - length, at: 0) }
        return starts
    }

    private func estimate(_ range: ClosedRange<LocalDay>, early: Bool, irregular: Bool, lengths: [Int]) -> TodayState {
        .estimate(TodayEstimate(range: range, daysAway: max(0, range.lowerBound - today)...(range.upperBound - today),
                                early: early, irregular: irregular, recentLengths: lengths))
    }

    // MARK: No prediction yet (Req 1.5, 1.10)

    func testWithNothingLoggedThereIsNoPredictionAndNoChips() async throws {
        let store = try makeStore()
        let completed = today
        try await store.updateSettings { $0.onboardingCompletedDay = completed }
        let h = open(store)

        let state = try await settledState(h)
        XCTAssertEqual(state, .noPrediction(seed: nil))
        let content = try XCTUnwrap(h.model.content)
        XCTAssertNil(content.chips)
        XCTAssertFalse(content.isTodayLogged)
        XCTAssertFalse(content.showsUndo)
        XCTAssertEqual(content.lexicon.word, "bleed")
    }

    func testOnboardingAnswersAreShownButDoNotPredict() async throws {
        let store = try makeStore()
        try await store.updateSettings {
            $0.typicalCycleLength = 28
            $0.periodWord = "visitor"
        }
        try await store.setOnboardingBleedStart(today - 22)
        let h = open(store)

        var state = try await settledState(h)
        XCTAssertEqual(state, .noPrediction(seed: OnboardingSeed(lastStart: today - 22, typicalLength: 28)))
        XCTAssertNil(h.model.content?.chips)
        XCTAssertEqual(h.model.content?.lexicon.word, "visitor")

        try await store.updateSettings { $0.typicalCycleLength = nil }
        state = try await settledState(h)
        XCTAssertEqual(state, .noPrediction(seed: OnboardingSeed(lastStart: today - 22, typicalLength: nil)))
    }

    // MARK: Estimates (Req 4.2, 4.3, 4.4)

    func testTheFirstLoggedBleedGivesAnEarlyEstimateWithChips() async throws {
        let store = try makeStore()
        try await logBleeds(store, starts: [today - 5])
        let h = open(store)

        let state = try await settledState(h)
        XCTAssertEqual(state, estimate((today + 19)...(today + 27), early: true, irregular: false, lengths: []))
        XCTAssertEqual(h.model.content?.chips, TodayChips(cycleDay: 6, lastBleed: (today - 5)...(today - 1)))
    }

    func testOneFullCycleIsAnEarlyEstimate() async throws {
        let store = try makeStore()
        try await logBleeds(store, starts: starts(lengths: [28], newestStart: today - 12))
        let h = open(store)

        let state = try await settledState(h)
        XCTAssertEqual(state, estimate((today + 12)...(today + 20), early: true, irregular: false, lengths: [28]))
    }

    func testThreeEvenCyclesGiveAPlainEstimate() async throws {
        let store = try makeStore()
        try await logBleeds(store, starts: starts(lengths: [28, 28, 28], newestStart: today - 12))
        let h = open(store)

        let state = try await settledState(h)
        XCTAssertEqual(state, estimate((today + 14)...(today + 18), early: false, irregular: false,
                                       lengths: [28, 28, 28]))
        XCTAssertEqual(h.model.content?.chips?.cycleDay, 13)
    }

    func testUnevenCyclesGiveAnIrregularEstimate() async throws {
        let store = try makeStore()
        try await logBleeds(store, starts: starts(lengths: [21, 36, 28], newestStart: today - 12))
        let h = open(store)

        let state = try await settledState(h)
        XCTAssertEqual(state, estimate((today + 8)...(today + 25), early: false, irregular: true, lengths: [21, 36, 28]))
    }

    func testTwoUnevenCyclesAreEarlyAndIrregular() async throws {
        let store = try makeStore()
        try await logBleeds(store, starts: starts(lengths: [22, 35], newestStart: today - 12))
        let h = open(store)

        let state = try await settledState(h)
        XCTAssertEqual(state, estimate((today + 9)...(today + 24), early: true, irregular: true, lengths: [22, 35]))
    }

    /// Once the range has started, the low end counts as 0 days away.
    func testARangeThatHasStartedIsZeroDaysAway() async throws {
        let store = try makeStore()
        try await logBleeds(store, starts: starts(lengths: [28, 28], newestStart: today - 28))
        let h = open(store)

        let state = try await settledState(h)
        guard case .estimate(let estimate) = state else { return XCTFail("got \(state)") }
        XCTAssertEqual(estimate.range, (today - 4)...(today + 4))
        XCTAssertEqual(estimate.daysAway, 0...4)
    }

    // MARK: Logging, flow and undo (Req 2.1, 2.3, 2.7, 11.8)

    func testLoggingShowsAtOnceThenFlowSavesAndUndoReturnsToTheEarlierState() async throws {
        let store = try makeStore()
        try await logBleeds(store, starts: starts(lengths: [28, 28], newestStart: today - 28))
        let h = open(store)
        let before = try await settledState(h)
        guard case .estimate = before else { return XCTFail("got \(before)") }

        // Hold the write back: the screen shows the log before it is stored.
        h.gated.hold("setBleed")
        let logging = Task { await h.model.logToday() }
        try await waitUntil("the write to be held") { h.gated.heldCount == 1 }
        XCTAssertEqual(h.model.content?.isTodayLogged, true)
        guard case .logged? = h.state else { return XCTFail("expected the logged state at once, got \(String(describing: h.state))") }
        let unwritten = try await store.snapshot().days[today]
        XCTAssertNil(unwritten)

        h.gated.release()
        await logging.value
        try await expectState(h, .logged(TodayLogged(cycleDay: 1, nextRange: (today + 26)...(today + 30))))
        XCTAssertEqual(h.model.content?.showsUndo, true)
        XCTAssertEqual(h.model.content?.chips?.cycleDay, 1)
        XCTAssertEqual(h.model.content?.chips?.lastBleed, today...today)
        let logged = try await store.snapshot().days[today]?.bleed
        XCTAssertEqual(logged, Bleed(flow: nil, origin: .user))

        // A second tap writes nothing.
        let writes = h.gated.calls.count
        await h.model.logToday()
        XCTAssertEqual(h.gated.calls.count, writes)

        // One tap saves a level, a second tap on it clears it (Req 2.3).
        await h.model.toggleFlow(.medium)
        XCTAssertEqual(h.model.content?.todayFlow, .medium)
        XCTAssertEqual(h.model.savedCount, 1)
        var flow = try await store.snapshot().days[today]?.bleed?.flow
        XCTAssertEqual(flow, .medium)
        await h.model.toggleFlow(.heavy)
        XCTAssertEqual(h.model.content?.todayFlow, .heavy)
        await h.model.toggleFlow(.heavy)
        XCTAssertNil(h.model.content?.todayFlow)
        flow = try await store.snapshot().days[today]?.bleed?.flow
        XCTAssertNil(flow)
        XCTAssertEqual(h.model.savedCount, 3)
        XCTAssertEqual(h.model.content?.isTodayLogged, true)

        // Undo returns to exactly the earlier state (Req 2.7).
        await h.model.undo()
        XCTAssertEqual(h.model.content?.showsUndo, false)
        try await expectState(h, before)
        let undone = try await store.snapshot().days[today]
        XCTAssertNil(undone)
        XCTAssertFalse(h.model.saveFailed)
    }

    func testTheUndoToastGoesWhenTheUndoExpires() async throws {
        let store = try makeStore()
        try await logBleeds(store, starts: [today - 30])
        let h = open(store)
        try await settledState(h)

        await h.model.logToday()
        XCTAssertEqual(h.model.content?.showsUndo, true)
        try await waitUntil("the undo timer to start") { h.timer.waitingCount == 1 }
        XCTAssertEqual(h.timer.requested, [UndoToken.window])
        h.timer.fire()
        try await waitUntil("the toast to go") { h.model.content?.showsUndo == false }
        guard case .logged? = h.state else { return XCTFail("got \(String(describing: h.state))") }
    }

    /// "Logged today" stays tappable (step 25c): a tap removes today's bleed
    /// day as the daily entry's switch does, the day's other values staying,
    /// with the removal's undo message. Undo puts back exactly what was
    /// there, flow level included.
    func testTappingLoggedTodayRemovesTheBleedAndUndoPutsItBackWithItsFlow() async throws {
        let store = try makeStore()
        try await logBleeds(store, starts: starts(lengths: [28, 28], newestStart: today - 28))
        let h = open(store)
        let before = try await settledState(h)
        guard case .estimate = before else { return XCTFail("got \(before)") }

        await h.model.logToday()
        await h.model.toggleFlow(.heavy)
        try await store.setTracker(.pain, day: today, value: .pain(.mild))
        let logged = try await settledState(h)
        guard case .logged = logged else { return XCTFail("got \(logged)") }
        XCTAssertEqual(h.model.content?.undo, .logged)

        // The removal shows at once, before it is stored.
        h.gated.hold("clearBleed")
        let removing = Task { await h.model.removeToday() }
        try await waitUntil("the write to be held") { h.gated.heldCount == 1 }
        XCTAssertEqual(h.model.content?.isTodayLogged, false)
        XCTAssertEqual(h.state, before)
        h.gated.release()
        await removing.value

        try await expectState(h, before)
        XCTAssertEqual(h.model.content?.undo, .removed)
        XCTAssertEqual(h.model.content?.showsUndo, true)
        let removed = try await store.snapshot().days[today]
        XCTAssertNil(removed?.bleed)
        XCTAssertEqual(removed?.pain, .mild, "the day's other values stay")
        try await waitUntil("the removal's undo timer") { h.timer.waitingCount == 1 }
        XCTAssertEqual(h.timer.requested.last, UndoToken.window)

        // Undo: the bleed and its flow level come back, and the pain stays.
        await h.model.undo()
        try await expectState(h, logged)
        XCTAssertNil(h.model.content?.undo)
        XCTAssertEqual(h.model.content?.todayFlow, .heavy)
        let restored = try await store.snapshot().days[today]
        XCTAssertEqual(restored?.bleed, Bleed(flow: .heavy, origin: .user))
        XCTAssertEqual(restored?.pain, .mild)
        XCTAssertFalse(h.model.saveFailed)
    }

    /// Removing, then logging again before the undo goes, offers the log's
    /// undo; a removal with nothing logged writes nothing.
    func testLoggingAgainAfterARemovalOffersTheLogsUndo() async throws {
        let store = try makeStore()
        try await logBleeds(store, starts: [today - 30])
        let h = open(store)
        try await settledState(h)

        let writes = h.gated.calls.count
        await h.model.removeToday()
        XCTAssertEqual(h.gated.calls.count, writes, "nothing logged: nothing written")
        XCTAssertNil(h.model.content?.undo)

        await h.model.logToday()
        await h.model.removeToday()
        XCTAssertEqual(h.model.content?.undo, .removed)
        await h.model.logToday()
        XCTAssertEqual(h.model.content?.undo, .logged)
        XCTAssertEqual(h.model.content?.isTodayLogged, true)
        let bleed = try await store.snapshot().days[today]?.bleed
        XCTAssertEqual(bleed, Bleed(flow: nil, origin: .user))
    }

    func testAFailedWriteDropsTheOptimisticChange() async throws {
        let store = try makeStore()
        try await logBleeds(store, starts: [today - 30])
        let h = open(store)
        let before = try await settledState(h)

        h.gated.failNext("setBleed")
        await h.model.logToday()
        XCTAssertTrue(h.model.saveFailed)
        XCTAssertEqual(h.model.content?.saveFailed, true)
        XCTAssertEqual(h.state, before)
        XCTAssertEqual(h.model.content?.isTodayLogged, false)
    }

    // MARK: Later than usual (Req 4.5, 7.6)

    /// The message and "More reasons" always show (step 25c): a hidden range
    /// stored by an earlier build is kept in the schema but no longer read.
    func testLaterThanUsualAlwaysShowsEvenWithAStoredHiddenRange() async throws {
        let store = try makeStore()
        try await logBleeds(store, starts: starts(lengths: [28, 28, 28], newestStart: today - 40))
        let later = TodayLater(range: (today - 14)...(today - 10), recentLengths: 28...28, cycleDay: 41)
        try await store.updateSettings { $0.hiddenLaterRange = later.range }

        let first = open(store)
        let state = try await settledState(first)
        XCTAssertEqual(state, .later(later))
        XCTAssertNotNil(first.model.content?.chips)

        // The same after a relaunch, and the stored range is left as it was.
        first.close()
        let second = open(store)
        let relaunched = try await settledState(second)
        XCTAssertEqual(relaunched, .later(later))
        let stored = try await store.snapshot().settings.hiddenLaterRange
        XCTAssertEqual(stored, later.range)

        // Filling in an older cycle of 30 days moves the range.
        try await logBleeds(store, starts: [today - 154])
        let moved = try await settledState(second)
        XCTAssertEqual(moved, .later(TodayLater(range: (today - 13)...(today - 9), recentLengths: 28...30, cycleDay: 41)))
    }

    func testLaterThanUsualWithNoFullCycleLeavesOutTheLengths() async throws {
        let store = try makeStore()
        try await logBleeds(store, starts: [today - 40])
        let h = open(store)
        let state = try await settledState(h)
        XCTAssertEqual(state, .later(TodayLater(range: (today - 16)...(today - 8), recentLengths: nil, cycleDay: 41)))
    }

    // MARK: Paused (Req 4.7)

    func testAPauseOverridesThePrediction() async throws {
        let store = try makeStore()
        try await logBleeds(store, starts: starts(lengths: [28, 28, 28], newestStart: today - 12))
        try await store.startPause(on: today - 3)
        let h = open(store)

        let state = try await settledState(h)
        XCTAssertEqual(state, .paused)
        XCTAssertEqual(h.model.content?.chips, TodayChips(cycleDay: 13, lastBleed: (today - 12)...(today - 8)))

        // Logging still works while paused, and the flow card is offered.
        await h.model.logToday()
        XCTAssertEqual(h.state, .paused)
        XCTAssertEqual(h.model.content?.isTodayLogged, true)
        await h.model.toggleFlow(.light)
        XCTAssertEqual(h.model.content?.todayFlow, .light)

        try await store.endPause(on: today)
        let resumed = try await settledState(h)
        guard case .logged = resumed else { return XCTFail("got \(resumed)") }
    }

    /// Before the first user bleed the prediction says "none yet", not
    /// paused, but an open pause still shows the paused state.
    func testAPauseBeforeTheFirstUserBleedShowsPaused() async throws {
        let store = try makeStore()
        try await store.setOnboardingBleedStart(today - 10)
        try await store.startPause(on: today - 1)
        let h = open(store)

        let state = try await settledState(h)
        XCTAssertEqual(h.model.log.state?.cycle.prediction, .none(reason: .noUserBleedYet))
        XCTAssertEqual(state, .paused)
    }

    // MARK: The one-time pause offer (Req 7.7, 7.8, Property 18)

    /// 96 days since the last bleed, with onboarding finished before that.
    private func storeDueForTheOffer() async throws -> GRDBLogStore {
        let store = try makeStore()
        let completed = today - 120
        try await store.updateSettings { $0.onboardingCompletedDay = completed }
        try await logBleeds(store, starts: [today - 100])
        return store
    }

    private func expectNeverOffered(_ h: Harness, file: StaticString = #filePath, line: UInt = #line) async throws {
        let state = try await settledState(h, file: file, line: line)
        // Give the offer check time to run on the settled value.
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(h.model.isOfferPresented, file: file, line: line)
        XCTAssertEqual(h.state, state, file: file, line: line)
        if case .pauseOffer = state { XCTFail("offered again", file: file, line: line) }
    }

    func testTheOfferIsConsumedBeforeItIsPresented() async throws {
        let store = try await storeDueForTheOffer()
        let gated = GatedLogStore(store)
        gated.hold("updateSettings")
        let h = open(store, through: gated)

        try await waitUntil("the consumed state to be written") { gated.heldCount == 1 }
        XCTAssertFalse(h.model.isOfferPresented)
        if case .pauseOffer? = h.state { XCTFail("presented before the consumed state was stored") }
        var stored = try await store.snapshot().settings.offerState
        XCTAssertEqual(stored, .neverShown)

        gated.release()
        try await expectState(h, .pauseOffer(daysSinceBleed: 96))
        XCTAssertTrue(h.model.isOfferPresented)
        stored = try await store.snapshot().settings.offerState
        XCTAssertEqual(stored, .consumed)
        XCTAssertNotNil(h.model.content?.chips)
    }

    func testAcceptingPausesAndTheOfferNeverReturns() async throws {
        let store = try await storeDueForTheOffer()
        let first = open(store)
        try await expectState(first, .pauseOffer(daysSinceBleed: 96))

        await first.model.acceptPauseOffer()
        XCTAssertEqual(first.state, .paused)
        XCTAssertFalse(first.model.isOfferPresented)
        let pauses = try await store.snapshot().pauses
        XCTAssertEqual(pauses, [PauseSpan(from: today)])

        first.close()
        let second = open(store)
        try await expectNeverOffered(second)
        XCTAssertEqual(second.state, .paused)

        // Resuming does not bring it back, though it is still 96 days.
        try await store.endPause(on: today)
        try await expectNeverOffered(second)
        guard case .later = second.state else { return XCTFail("got \(String(describing: second.state))") }
    }

    func testNotNowHidesTheOfferForGood() async throws {
        let store = try await storeDueForTheOffer()
        let first = open(store)
        try await expectState(first, .pauseOffer(daysSinceBleed: 96))

        first.model.declinePauseOffer()
        guard case .later? = first.state else { return XCTFail("got \(String(describing: first.state))") }
        try await expectNeverOffered(first)
        let pauses = try await store.snapshot().pauses
        XCTAssertEqual(pauses, [])

        first.close()
        let second = open(store)
        try await expectNeverOffered(second)
    }

    /// Leaving the screen or closing the app with the offer shown counts as
    /// declined (Req 7.8).
    func testIgnoringTheOfferCountsAsDeclined() async throws {
        let store = try await storeDueForTheOffer()
        let first = open(store)
        try await expectState(first, .pauseOffer(daysSinceBleed: 96))
        first.close()

        let second = open(store)
        try await expectNeverOffered(second)
        let settings = try await store.snapshot().settings
        XCTAssertEqual(settings.offerState, .consumed)
    }

    func testNoOfferBeforeNinetyDaysOrWhilePaused() async throws {
        let store = try makeStore()
        let completed = today - 120
        try await store.updateSettings { $0.onboardingCompletedDay = completed }
        try await logBleeds(store, starts: [today - 93])  // last bleed day today - 89
        let h = open(store)
        try await expectNeverOffered(h)

        try await store.startPause(on: today - 1)
        try await store.clearBleed(today - 89)  // now 90 days, but paused
        try await expectNeverOffered(h)
        XCTAssertEqual(h.state, .paused)
        let settings = try await store.snapshot().settings
        XCTAssertEqual(settings.offerState, .neverShown)
    }

    /// Logging a bleed while the offer shows takes it away; it was consumed,
    /// so undoing the log does not bring it back.
    func testLoggingWhileTheOfferShowsEndsIt() async throws {
        let store = try await storeDueForTheOffer()
        let h = open(store)
        try await expectState(h, .pauseOffer(daysSinceBleed: 96))

        await h.model.logToday()
        guard case .logged? = h.state else { return XCTFail("got \(String(describing: h.state))") }
        try await settledState(h)
        try await waitUntil("the offer to end") { !h.model.isOfferPresented }

        await h.model.undo()
        try await expectNeverOffered(h)
        guard case .later? = h.state else { return XCTFail("got \(String(describing: h.state))") }
    }
}

/// Passes every call to a real store. A test can hold back calls to a named
/// write until `release()`, or make the next call to one fail. The Circle
/// tests use it too.
final class GatedLogStore: LogStore, @unchecked Sendable {
    struct InjectedFailure: Error {}

    let base: any LogStore
    private let lock = NSLock()
    private var held: Set<String> = []
    private var failing: Set<String> = []
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var names: [String] = []

    init(_ base: any LogStore) {
        self.base = base
    }

    /// Writes called so far, in order.
    var calls: [String] { lock.withLock { names } }
    /// Calls waiting for `release()`.
    var heldCount: Int { lock.withLock { waiting.count } }

    func hold(_ name: String) {
        lock.withLock { _ = held.insert(name) }
    }

    func failNext(_ name: String) {
        lock.withLock { _ = failing.insert(name) }
    }

    func release() {
        let resumed = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            held.removeAll()
            defer { waiting.removeAll() }
            return waiting
        }
        for continuation in resumed { continuation.resume() }
    }

    private func pass(_ name: String) async throws {
        let fail = lock.withLock { () -> Bool in
            names.append(name)
            return failing.remove(name) != nil
        }
        if fail { throw InjectedFailure() }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let wait = lock.withLock { () -> Bool in
                guard held.contains(name) else { return false }
                waiting.append(continuation)
                return true
            }
            if !wait { continuation.resume() }
        }
    }

    func setBleed(_ day: LocalDay, flow: FlowLevel?) async throws {
        try await pass("setBleed")
        try await base.setBleed(day, flow: flow)
    }

    func clearBleed(_ day: LocalDay) async throws {
        try await pass("clearBleed")
        try await base.clearBleed(day)
    }

    func setTracker(_ id: TrackerID, day: LocalDay, value: TrackerValue?) async throws {
        try await pass("setTracker")
        try await base.setTracker(id, day: day, value: value)
    }

    func observe() -> AsyncStream<RawLog> { base.observe() }

    func setOnboardingBleedStart(_ day: LocalDay?) async throws {
        try await pass("setOnboardingBleedStart")
        try await base.setOnboardingBleedStart(day)
    }

    func restoreBleed(_ day: LocalDay, to bleed: Bleed?) async throws {
        try await pass("restoreBleed")
        try await base.restoreBleed(day, to: bleed)
    }

    func setTrackerEnabled(_ id: TrackerID, enabled: Bool) async throws {
        try await pass("setTrackerEnabled")
        try await base.setTrackerEnabled(id, enabled: enabled)
    }

    func addMedication(named name: String) async throws -> MedicationItem {
        try await pass("addMedication")
        return try await base.addMedication(named: name)
    }

    func renameMedication(_ id: UUID, to name: String) async throws {
        try await pass("renameMedication")
        try await base.renameMedication(id, to: name)
    }

    func setMedicationTaken(_ id: UUID, day: LocalDay, taken: Bool) async throws {
        try await pass("setMedicationTaken")
        try await base.setMedicationTaken(id, day: day, taken: taken)
    }

    func addNote(day: LocalDay, text: String, shareable: Bool) async throws -> Note {
        try await pass("addNote")
        return try await base.addNote(day: day, text: text, shareable: shareable)
    }

    func setNoteText(_ id: UUID, text: String) async throws {
        try await pass("setNoteText")
        try await base.setNoteText(id, text: text)
    }

    func setNoteShareable(_ id: UUID, shareable: Bool) async throws {
        try await pass("setNoteShareable")
        try await base.setNoteShareable(id, shareable: shareable)
    }

    func deleteNote(_ id: UUID) async throws {
        try await pass("deleteNote")
        try await base.deleteNote(id)
    }

    func startPause(on day: LocalDay) async throws {
        try await pass("startPause")
        try await base.startPause(on: day)
    }

    func endPause(on day: LocalDay) async throws {
        try await pass("endPause")
        try await base.endPause(on: day)
    }

    func updateSettings(_ change: @escaping @Sendable (inout StoredSettings) throws -> Void) async throws {
        try await pass("updateSettings")
        try await base.updateSettings(change)
    }

    func addCircleMember(label: String, categories: Set<ShareCategory>) async throws -> CircleMember {
        try await pass("addCircleMember")
        return try await base.addCircleMember(label: label, categories: categories)
    }

    func setCircleCategories(_ categories: Set<ShareCategory>, for member: UUID) async throws {
        try await pass("setCircleCategories")
        try await base.setCircleCategories(categories, for: member)
    }

    func setCircleMemberState(_ status: CircleMember.Status, grantID: GrantID?, grantBindMac: Data?,
                              for member: UUID) async throws {
        try await pass("setCircleMemberState")
        try await base.setCircleMemberState(status, grantID: grantID, grantBindMac: grantBindMac, for: member)
    }

    func removeCircleMember(_ member: UUID) async throws {
        try await pass("removeCircleMember")
        try await base.removeCircleMember(member)
    }

    func snapshot() async throws -> RawLog { try await base.snapshot() }
}

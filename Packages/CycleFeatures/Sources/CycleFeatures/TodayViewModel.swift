import CycleCore
import CycleStore
import Foundation
import Observation

// TodayViewModel: which Today state to show, and the Today actions
// (design.md, "UI > Screens > Today" and its states table; Req 2.1, 2.3, 2.7,
// 4.2 to 4.5, 4.7, 7.6 to 7.8, 11.1).
//
// - It wraps a `LogViewModel` and publishes one `TodayContent` value. The
//   content is derived from one `LogState`, so the hero, the chips and the
//   flow card always come from the same edit (Req 2.8).
// - Taps update the screen at once (Req 11.8). Each action records a pending
//   edit that is laid over the store's latest value until the store's next
//   value arrives, then the store is the only source again. A failed write
//   drops its edit and sets `saveFailed`.
// - Which state wins, in order:
//   1. Paused: an open pause span. Not the prediction, which says
//      `.noUserBleedYet` rather than `.paused` before the first user bleed.
//   2. The one-time pause offer, while it is presented (Req 7.7).
//   3. Logged: today is a bleed day the user logged (Req 2.1, 2.3).
//   4. The prediction: none yet, an estimate (with the early and irregular
//      labels), or later than usual.
// - The pause offer (Req 7.7, 7.8, Property 18): `run()` asks
//   `PauseOfferPolicy` on every new value. When it says show, the view model
//   stores `.consumed` first, inside one transaction that refuses if the
//   offer was already consumed, and only then presents it. Accepting, "Not
//   now", leaving the screen and closing the app all leave it consumed.
// - Later than usual and "More reasons" always show (Req 4.5). "Hide this
//   message" is gone (step 25c). A range an earlier version stored as hidden
//   (`hiddenLaterRange`) stays in the schema and is not read.
// - Once today is logged, "Logged today" removes today's bleed day, as the
//   daily entry's "Bleed on this day" switch does, with the same undo toast
//   as a log (`removeToday()`, step 25c).

/// What onboarding answered, shown while there is no prediction yet
/// (Req 1.5, 1.10). Nil fields were skipped with "I'm not sure".
public struct OnboardingSeed: Hashable, Sendable {
    /// The seed bleed day (`origin == .onboarding`).
    public var lastStart: LocalDay?
    /// The typical cycle length in days.
    public var typicalLength: Int?

    public init(lastStart: LocalDay?, typicalLength: Int?) {
        self.lastStart = lastStart
        self.typicalLength = typicalLength
    }
}

/// A predicted range (Req 4.1 to 4.4).
public struct TodayEstimate: Hashable, Sendable {
    public var range: ClosedRange<LocalDay>
    /// Days from today to each end of the range. The low end is 0 once the
    /// range has started.
    public var daysAway: ClosedRange<Int>
    /// Fewer than three valid full cycles (Req 4.3).
    public var early: Bool
    /// The recent cycles vary by more than seven days (Req 4.4).
    public var irregular: Bool
    /// The valid full cycle lengths the prediction used, oldest first, at
    /// most six. Empty when the estimate rests on the typical length or the
    /// 28-day fallback.
    public var recentLengths: [Int]

    public init(range: ClosedRange<LocalDay>, daysAway: ClosedRange<Int>, early: Bool, irregular: Bool,
                recentLengths: [Int]) {
        self.range = range
        self.daysAway = daysAway
        self.early = early
        self.irregular = irregular
        self.recentLengths = recentLengths
    }
}

/// Today is a bleed day the user logged (Req 2.1, 2.3).
public struct TodayLogged: Hashable, Sendable {
    /// 1 on the first day of a bleed.
    public var cycleDay: Int
    /// The next predicted range, when there is one.
    public var nextRange: ClosedRange<LocalDay>?

    public init(cycleDay: Int, nextRange: ClosedRange<LocalDay>?) {
        self.cycleDay = cycleDay
        self.nextRange = nextRange
    }
}

/// The predicted range has passed with no new bleed (Req 4.5, 7.6).
public struct TodayLater: Hashable, Sendable {
    /// The range that passed. Hiding the message hides it for this range only.
    public var range: ClosedRange<LocalDay>
    /// The shortest and longest recent valid cycle. nil when there are none,
    /// and the message then leaves that clause out.
    public var recentLengths: ClosedRange<Int>?
    public var cycleDay: Int

    public init(range: ClosedRange<LocalDay>, recentLengths: ClosedRange<Int>?, cycleDay: Int) {
        self.range = range
        self.recentLengths = recentLengths
        self.cycleDay = cycleDay
    }
}

/// Which Today state to show (design.md, "Today states").
public enum TodayState: Hashable, Sendable {
    /// No bleed logged in the app yet (Req 1.5, 1.10). `seed` is what
    /// onboarding answered, or nil when both questions were skipped.
    case noPrediction(seed: OnboardingSeed?)
    /// A predicted range, with or without the early and irregular labels.
    case estimate(TodayEstimate)
    /// Today is logged: the "Day 1" hero, the flow card and the undo toast.
    case logged(TodayLogged)
    /// Later than usual, with "More reasons" (Req 4.5). It always shows: the
    /// message can't be hidden (step 25c).
    case later(TodayLater)
    /// Predictions are paused (Req 4.7). Logging still works.
    case paused
    /// The one-time offer to pause predictions (Req 7.7).
    case pauseOffer(daysSinceBleed: Int)
}

/// The chips under the hero.
public struct TodayChips: Hashable, Sendable {
    /// "Cycle day 11".
    public var cycleDay: Int?
    /// The newest bleed, first to last day: "{Bleed} 1–5 Nov".
    public var lastBleed: ClosedRange<LocalDay>?

    public init(cycleDay: Int?, lastBleed: ClosedRange<LocalDay>?) {
        self.cycleDay = cycleDay
        self.lastBleed = lastBleed
    }
}

/// Everything the Today screen shows, as one value.
public struct TodayContent: Hashable, Sendable {
    public var today: LocalDay
    public var lexicon: Lexicon
    public var state: TodayState
    /// nil hides the chips, as in the no-prediction state.
    public var chips: TodayChips?
    /// Today's bleed as the screen shows it, optimistic edits included.
    public var todayBleed: Bleed?
    /// The toast with Undo (Req 2.7): "{Bleed} logged for today" after a log,
    /// "{Bleed} removed for today" after "Logged today" removed it. nil when
    /// there is none.
    public var undo: UndoKind?
    /// How many flow levels have been saved, so the screen can show "Saved"
    /// after each one.
    public var savedCount: Int
    /// The last write failed ("Couldn't save, try again").
    public var saveFailed: Bool

    public init(today: LocalDay, lexicon: Lexicon, state: TodayState, chips: TodayChips?, todayBleed: Bleed?,
                undo: UndoKind? = nil, savedCount: Int = 0, saveFailed: Bool = false) {
        self.today = today
        self.lexicon = lexicon
        self.state = state
        self.chips = chips
        self.todayBleed = todayBleed
        self.undo = undo
        self.savedCount = savedCount
        self.saveFailed = saveFailed
    }

    /// The undo toast shows.
    public var showsUndo: Bool { undo != nil }

    /// Today is a bleed day the user logged. The log button shows its
    /// confirmed state and the flow card is shown.
    public var isTodayLogged: Bool { todayBleed?.origin == .user }

    /// The flow level selected on the flow card.
    public var todayFlow: FlowLevel? { isTodayLogged ? todayBleed?.flow : nil }
}

extension TodayContent {
    /// How many of the newest valid full cycles the prediction uses. The same
    /// window as CycleCore's prediction (design.md, prediction algorithm).
    static let predictionWindow = 6

    /// Derives the content from one `LogState`.
    ///
    /// - Parameter offerPresented: the pause offer has been presented and not
    ///   answered. It shows only while it still applies: not paused and at
    ///   least 90 days without a bleed.
    public init(state: LogState, offerPresented: Bool = false, undo: UndoKind? = nil, savedCount: Int = 0,
                saveFailed: Bool = false) {
        let log = state.log
        let cycle = state.cycle
        let today = state.today
        let todayBleed = log.days[today]?.bleed

        let todayState: TodayState
        if Self.isPaused(log) {
            todayState = .paused
        } else if offerPresented, Self.daysSinceBleed(state) >= PauseOfferPolicy.offerAfterDays {
            todayState = .pauseOffer(daysSinceBleed: Self.daysSinceBleed(state))
        } else if todayBleed?.origin == .user {
            var next: ClosedRange<LocalDay>?
            if case .estimate(let range, _, _) = cycle.prediction { next = range }
            todayState = .logged(TodayLogged(cycleDay: cycle.currentCycleDay ?? 1, nextRange: next))
        } else {
            switch cycle.prediction {
            case .none:
                // `.none(.paused)` cannot reach here: an open pause is handled above.
                todayState = .noPrediction(seed: Self.seed(log))
            case .estimate(let range, let early, let irregular):
                let lengths = cycle.cycles.lazy.filter(\.isValid).compactMap(\.length).prefix(Self.predictionWindow)
                todayState = .estimate(TodayEstimate(
                    range: range,
                    daysAway: max(0, range.lowerBound - today)...max(0, range.upperBound - today),
                    early: early,
                    irregular: irregular,
                    recentLengths: Array(lengths.reversed())
                ))
            case .later(let range, let recentLengths):
                // Always shown, also for a range an earlier version stored as
                // hidden (`StoredSettings.hiddenLaterRange`, no longer read).
                todayState = .later(TodayLater(range: range, recentLengths: recentLengths,
                                               cycleDay: cycle.currentCycleDay ?? 1))
            }
        }

        var chips: TodayChips?
        if case .noPrediction = todayState {
            chips = nil
        } else {
            let lastBleed = cycle.cycles.first.map { $0.start...($0.start + $0.bleedLength - 1) }
            if cycle.currentCycleDay != nil || lastBleed != nil {
                chips = TodayChips(cycleDay: cycle.currentCycleDay, lastBleed: lastBleed)
            }
        }

        self.init(today: today, lexicon: Lexicon(periodWord: log.settings.periodWord), state: todayState,
                  chips: chips, todayBleed: todayBleed, undo: undo, savedCount: savedCount,
                  saveFailed: saveFailed)
    }

    /// Predictions are paused while a pause span is open (Req 4.7).
    static func isPaused(_ log: RawLog) -> Bool {
        log.pauses.contains(where: \.isOpen)
    }

    /// Days since the later of the last bleed day and onboarding finishing
    /// (`PauseOfferPolicy.daysSinceBleed`). Without an onboarding day it counts
    /// from the last bleed, and with neither it is 0.
    static func daysSinceBleed(_ state: LogState) -> Int {
        let cycles = state.cycle.cycles
        let from = state.log.settings.onboardingCompletedDay ?? cycles.first?.start
        guard let from else { return 0 }
        return PauseOfferPolicy.daysSinceBleed(cycles: cycles, onboardingCompleted: from, today: state.today)
    }

    private static func seed(_ log: RawLog) -> OnboardingSeed? {
        let start = log.days.lazy.filter { $0.value.bleed?.origin == .onboarding }.map(\.key).max()
        let length = log.settings.typicalCycleLength
        guard start != nil || length != nil else { return nil }
        return OnboardingSeed(lastStart: start, typicalLength: length)
    }
}

/// The Today screen's state and actions.
///
/// Call `run()` from SwiftUI's `.task`. By default it runs the wrapped
/// `LogViewModel` as well, so the same `LogViewModel` should not be run
/// elsewhere at the same time. The app root, which shares one `LogViewModel`
/// between Today, the Calendar and Insights and runs it itself, passes
/// `runsLog: false` (task 10.1).
@MainActor
@Observable
public final class TodayViewModel {
    /// The wrapped log view model. Other screens may read its `state`.
    public let log: LogViewModel
    /// Whether `run()` also runs `log`. False when the owner of a shared
    /// `LogViewModel` runs it, and then also moves it to a new day.
    public let runsLog: Bool
    /// True from the moment the pause offer is presented, which is after its
    /// consumed state is stored, until the user answers it or it no longer
    /// applies. Kept in memory only: the stored state is already consumed,
    /// so the offer never comes back after a relaunch (Req 7.8).
    public private(set) var isOfferPresented = false
    /// Flow levels saved since the screen opened. Drives "Saved".
    public private(set) var savedCount = 0
    /// The last write failed. Cleared by the next action.
    public private(set) var saveFailed = false

    private let store: any LogStore
    private var pending: [PendingEdit] = []
    private var undoingToken: UUID?
    @ObservationIgnored private var offerWriteInFlight = false

    /// A view model with its own `LogViewModel`.
    public convenience init(store: any LogStore, clock: DayClock = .system,
                            sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.init(store: store, log: LogViewModel(store: store, clock: clock, sleep: sleep))
    }

    /// A view model over an existing `LogViewModel` on the same store.
    ///
    /// - Parameter runsLog: false when another owner runs `log`; `run()` then
    ///   only watches for the pause offer.
    public init(store: any LogStore, log: LogViewModel, runsLog: Bool = true) {
        self.store = store
        self.log = log
        self.runsLog = runsLog
    }

    // MARK: Content

    /// What to show, or nil until the store's first value arrives.
    public var content: TodayContent? {
        guard let state = log.state else { return nil }
        let undo = log.pendingUndo
        return TodayContent(
            state: effectiveState(state),
            offerPresented: isOfferPresented,
            undo: undo != nil && undo?.id != undoingToken ? undo?.kind : nil,
            savedCount: savedCount,
            saveFailed: saveFailed
        )
    }

    // MARK: Running

    /// Follows the store and presents the pause offer when it is due, until
    /// the calling task is cancelled. With `runsLog` false it only presents
    /// the offer, from the values the owner's run of `log` publishes.
    public func run() async {
        guard runsLog else {
            await watch()
            return
        }
        async let observing: Void = log.run()
        await watch()
        await observing
    }

    /// Derives the content again for a new day, for example after midnight.
    public func refreshToday() {
        log.refreshToday()
    }

    private func watch() async {
        var evaluated: LogState?
        while !Task.isCancelled {
            if let current = log.state, current != evaluated {
                evaluated = current
                await evaluate(current)
                continue
            }
            await waitForStateChange()
        }
    }

    /// Runs on every new store value.
    private func evaluate(_ state: LogState) async {
        pending.removeAll { $0.settledOn != nil && $0.settledOn != state.log }

        let paused = TodayContent.isPaused(state.log)
        let days = TodayContent.daysSinceBleed(state)
        if isOfferPresented, paused || days < PauseOfferPolicy.offerAfterDays {
            isOfferPresented = false
        }
        guard !isOfferPresented, !offerWriteInFlight else { return }
        let decision = PauseOfferPolicy.next(state: state.log.settings.offerState, daysSinceBleed: days, paused: paused)
        guard decision.show else { return }

        // Store the consumed state first; present only once it is stored.
        offerWriteInFlight = true
        defer { offerWriteInFlight = false }
        let stored = decision.state
        do {
            try await store.updateSettings { settings in
                guard settings.offerState == .neverShown else { throw OfferAlreadyConsumed() }
                settings.offerState = stored
            }
            isOfferPresented = true
        } catch {
            // Already consumed elsewhere, or the write failed: not presented.
        }
    }

    /// Waits until `log.state` changes or the task is cancelled.
    private func waitForStateChange() async {
        let signal = OneShotSignal()
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                signal.arm(continuation)
                withObservationTracking {
                    _ = self.log.state
                } onChange: {
                    signal.fire()
                }
            }
        } onCancel: {
            signal.fire()
        }
    }

    // MARK: Actions

    /// Logs today as a bleed day (Req 2.1). The screen shows it at once.
    /// Nothing happens when today is already logged.
    public func logToday() async {
        guard let state = log.state else { return }
        guard effectiveState(state).log.days[state.today]?.bleed?.origin != .user else { return }
        saveFailed = false
        let edit = begin(.bleed(day: state.today, Bleed(flow: nil, origin: .user)))
        do {
            try await log.logToday()
            settle(edit)
        } catch {
            fail(edit)
        }
    }

    /// Selects a flow level for today, or clears it when it is already
    /// selected (Req 2.3). Saves on tap.
    public func toggleFlow(_ level: FlowLevel) async {
        guard let state = log.state,
              let bleed = effectiveState(state).log.days[state.today]?.bleed, bleed.origin == .user else { return }
        saveFailed = false
        let flow: FlowLevel? = bleed.flow == level ? nil : level
        let edit = begin(.bleed(day: state.today, Bleed(flow: flow, origin: .user)))
        do {
            try await log.setBleed(on: state.today, flow: flow)
            settle(edit)
            savedCount += 1
        } catch {
            fail(edit)
        }
    }

    /// Undoes today's log while the toast is shown (Req 2.7).
    public func undo() async {
        guard let token = log.pendingUndo, undoingToken != token.id else { return }
        saveFailed = false
        undoingToken = token.id
        defer { undoingToken = nil }
        let edit = begin(.bleed(day: token.day, token.previous))
        do {
            if try await log.undo(token) {
                settle(edit)
            } else {
                pending.removeAll { $0.id == edit }  // Expired: nothing was written.
            }
        } catch {
            fail(edit)
        }
    }

    /// "Logged today": removes today's bleed day, exactly as turning off
    /// "Bleed on this day" in the daily entry does (the flow level goes with
    /// it, the day's other values stay), and offers the same undo toast as a
    /// log, in case of a mis-tap. Undo puts back exactly what was there, flow
    /// level included. Does nothing unless today is logged.
    public func removeToday() async {
        guard let state = log.state,
              effectiveState(state).log.days[state.today]?.bleed?.origin == .user else { return }
        saveFailed = false
        let edit = begin(.bleed(day: state.today, nil))
        do {
            try await log.removeToday()
            settle(edit)
        } catch {
            fail(edit)
        }
    }

    /// "Pause predictions" on the offer card: opens a pause from today (Req 4.7).
    public func acceptPauseOffer() async {
        guard isOfferPresented, let state = log.state else { return }
        isOfferPresented = false
        saveFailed = false
        let edit = begin(.startPause(state.today))
        do {
            try await store.startPause(on: state.today)
            settle(edit)
        } catch LogStoreError.pauseAlreadyOpen {
            settle(edit)
        } catch {
            fail(edit)
        }
    }

    /// "Not now" on the offer card. The offer was consumed when it was
    /// presented, so it never comes back (Req 7.8).
    public func declinePauseOffer() {
        isOfferPresented = false
    }

    // MARK: Optimistic edits

    private enum Edit: Hashable {
        case bleed(day: LocalDay, Bleed?)
        case startPause(LocalDay)

        func apply(to log: inout RawLog) {
            switch self {
            case .bleed(let day, let bleed):
                var entry = log.days[day] ?? DayEntry()
                entry.bleed = bleed
                log.days[day] = entry == DayEntry() ? nil : entry
            case .startPause(let day):
                if !log.pauses.contains(where: \.isOpen) { log.pauses.append(PauseSpan(from: day)) }
            }
        }
    }

    /// An edit laid over the store's value. While its write runs,
    /// `settledOn` is nil. Once the write returns, it holds the store's value
    /// at that moment, and the edit applies until the store sends another.
    private struct PendingEdit: Hashable {
        let id: UUID
        let edit: Edit
        var settledOn: RawLog?
    }

    private func begin(_ edit: Edit) -> UUID {
        let id = UUID()
        pending.append(PendingEdit(id: id, edit: edit, settledOn: nil))
        return id
    }

    private func settle(_ id: UUID) {
        guard let index = pending.firstIndex(where: { $0.id == id }) else { return }
        pending[index].settledOn = log.state?.log ?? .empty
    }

    private func fail(_ id: UUID) {
        pending.removeAll { $0.id == id }
        saveFailed = true
    }

    private func effectiveState(_ state: LogState) -> LogState {
        let live = pending.filter { $0.settledOn == nil || $0.settledOn == state.log }
        guard !live.isEmpty else { return state }
        var log = state.log
        for edit in live { edit.edit.apply(to: &log) }
        return log == state.log ? state : LogState(log: log, today: state.today)
    }
}

/// Thrown inside the settings transaction when the offer was consumed by
/// another writer, so nothing is written and the offer is not presented.
private struct OfferAlreadyConsumed: Error {}

/// Resumes one continuation once, whether `fire()` comes before or after `arm`.
private final class OneShotSignal: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Never>?
    private var fired = false

    func arm(_ continuation: CheckedContinuation<Void, Never>) {
        let resumeNow = lock.withLock { () -> Bool in
            if fired { return true }
            self.continuation = continuation
            return false
        }
        if resumeNow { continuation.resume() }
    }

    func fire() {
        let waiting = lock.withLock { () -> CheckedContinuation<Void, Never>? in
            fired = true
            defer { continuation = nil }
            return continuation
        }
        waiting?.resume()
    }
}

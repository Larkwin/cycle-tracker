import CycleCore
import CycleStore
import Foundation
import Observation

// LogViewModel: logging bleed days and tracker values (design.md, "LogStore
// and view models" and "Atomic recalculation"; Req 2, 3.7).
//
// - Every write goes straight to the store, which commits it in one
//   transaction. There is no save step (Req 3.7).
// - The view model never edits what it shows. It publishes one `LogState` for
//   each value the store's observation emits, and a `LogState` holds the raw
//   log together with the `CycleState` derived from it. A screen therefore
//   cannot read history from one edit and a prediction from another
//   (Req 2.6, 2.8).
// - Nothing is written for a day after today (Req 2.5). The check runs before
//   the store is called.

/// What the log screens show, as one value (Req 2.6, 2.8).
public struct LogState: Hashable, Sendable {
    /// The day `cycle` was derived for.
    public let today: LocalDay
    /// The raw log as the store emitted it.
    public let log: RawLog
    /// `derive` of `log` for `today`: history, current cycle day, prediction,
    /// calendar marks and insight statistics.
    public let cycle: CycleState

    public init(log: RawLog, today: LocalDay) {
        self.today = today
        self.log = log
        cycle = derive(days: log.days, pauses: log.pauses, settings: log.cycleSettings, today: today)
    }

    /// Today's bleed, if any. The flow card shows its level.
    public var todayBleed: Bleed? { log.days[today]?.bleed }
}

/// The undo offered after `LogViewModel.logToday()` (Req 2.7).
/// What an undo takes back.
public enum UndoKind: Hashable, Sendable {
    /// Today was logged as a bleed day: "{Bleed} logged for today".
    case logged
    /// Today's bleed day was removed from Today's "Logged today" button:
    /// "{Bleed} removed for today".
    case removed
}

public struct UndoToken: Hashable, Sendable, Identifiable {
    /// How long the undo lasts. Req 2.7 asks for at least five seconds, and the
    /// design keeps it for six.
    public static let window: Duration = .seconds(6)

    public let id: UUID
    /// The day that was logged, or whose bleed was removed.
    public let day: LocalDay
    /// The day's bleed before the change, which undo puts back.
    let previous: Bleed?
    public let kind: UndoKind
}

public enum LogEditError: Error, Equatable, Sendable {
    /// The day is after today (Req 2.5). Nothing was written.
    case futureDay(LocalDay)
}

/// Logs bleed days and tracker values, and publishes what the log screens show.
///
/// Call `run()` from SwiftUI's `.task`, so that `state` follows the store for
/// as long as the screen is shown.
@MainActor
@Observable
public final class LogViewModel {
    /// nil until the store's first value arrives.
    public private(set) var state: LogState?
    /// The undo for the latest `logToday()`, until it is used, expires after
    /// `UndoToken.window` or is replaced by a later log.
    public private(set) var pendingUndo: UndoToken?

    private let store: any LogStore
    private let clock: DayClock
    private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private var undoExpiry: Task<Void, Never>?
    @ObservationIgnored private var undoInFlight: UUID?

    /// - Parameters:
    ///   - clock: where "today" comes from.
    ///   - sleep: waits out the undo window, and throws when its task is
    ///     cancelled. Tests pass one that they end by hand.
    public init(store: any LogStore, clock: DayClock = .system,
                sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.store = store
        self.clock = clock
        self.sleep = sleep
    }

    // MARK: Observing

    /// Publishes a new `state` for each value the store emits, until the
    /// calling task is cancelled.
    public func run() async {
        for await log in store.observe() {
            publish(log, today: clock.today())
        }
    }

    /// Derives `state` again when the day has changed with no new store value,
    /// for example after midnight or a time zone change.
    public func refreshToday() {
        guard let state else { return }
        publish(state.log, today: clock.today())
    }

    private func publish(_ log: RawLog, today: LocalDay) {
        let next = LogState(log: log, today: today)
        if next != state { state = next }
    }

    // MARK: Bleed days

    /// Records today as a bleed day with no other input (Req 2.1), and offers
    /// undo for `UndoToken.window` (Req 2.7). An onboarding seed on today
    /// becomes a bleed the user logged. The flow level is offered afterwards
    /// through `setBleed(on:flow:)` (Req 2.3).
    ///
    /// When today already has a bleed the user logged, nothing is written and
    /// its flow level stays. The undo already offered for today, if any, is
    /// returned, so a second tap does not take away the undo of the first.
    ///
    /// - Returns: the undo for today's log, also published as `pendingUndo`.
    @discardableResult
    public func logToday() async throws -> UndoToken? {
        let day = clock.today()
        let previous = try await store.snapshot().days[day]?.bleed
        if previous?.origin == .user {
            return pendingUndo?.day == day && pendingUndo?.kind == .logged ? pendingUndo : nil
        }
        try await store.setBleed(day, flow: nil)
        let token = UndoToken(id: UUID(), day: day, previous: previous, kind: .logged)
        offerUndo(token)
        return token
    }

    /// Removes today's bleed day from Today's "Logged today" button, exactly
    /// as `removeBleed(on:)` does for the daily entry's "Bleed on this day":
    /// the flow level goes with it, and the day's other values stay. Offers
    /// undo for `UndoToken.window`, in case of a mis-tap, which puts back
    /// exactly what was there, flow level included.
    ///
    /// Nothing is written when today has no bleed the user logged.
    ///
    /// - Returns: the undo for the removal, also published as `pendingUndo`.
    @discardableResult
    public func removeToday() async throws -> UndoToken? {
        let day = clock.today()
        guard let previous = try await store.snapshot().days[day]?.bleed, previous.origin == .user else { return nil }
        try await store.clearBleed(day)
        let token = UndoToken(id: UUID(), day: day, previous: previous, kind: .removed)
        offerUndo(token)
        return token
    }

    /// Adds or edits a bleed day on today or any past day (Req 2.4), with an
    /// optional flow level (Req 2.3). nil keeps the day as a bleed day with no
    /// level. Throws `LogEditError.futureDay` for a later day, before any
    /// write (Req 2.5).
    public func setBleed(on day: LocalDay, flow: FlowLevel?) async throws {
        try rejectFuture(day)
        try await store.setBleed(day, flow: flow)
    }

    /// Removes the bleed from today or a past day (Req 2.4). The day's other
    /// values stay. Throws `LogEditError.futureDay` for a later day, before
    /// any write.
    public func removeBleed(on day: LocalDay) async throws {
        try rejectFuture(day)
        try await store.clearBleed(day)
    }

    // MARK: Undo

    /// Undoes the log or the removal that `token` was issued for, while it is
    /// `pendingUndo`. The day's bleed goes back to exactly what it was: after a
    /// log, an onboarding seed included, and a flow level set since the log
    /// goes with it (Req 2.7); after a removal, the bleed with its flow level.
    ///
    /// - Returns: false, with nothing written, for a token that has expired,
    ///   been used or been replaced. If the write fails, the error is thrown
    ///   and the undo stays offered until it expires.
    @discardableResult
    public func undo(_ token: UndoToken) async throws -> Bool {
        guard pendingUndo == token, undoInFlight != token.id else { return false }
        undoInFlight = token.id
        defer { if undoInFlight == token.id { undoInFlight = nil } }
        try await store.restoreBleed(token.day, to: token.previous)
        if pendingUndo == token { withdrawUndo() }
        return true
    }

    private func offerUndo(_ token: UndoToken) {
        undoExpiry?.cancel()
        pendingUndo = token
        let sleep = self.sleep
        undoExpiry = Task { [weak self] in
            do {
                try await sleep(UndoToken.window)
            } catch {
                return  // Cancelled: the undo was used or replaced.
            }
            guard let self, self.pendingUndo == token else { return }
            self.withdrawUndo()
        }
    }

    private func withdrawUndo() {
        undoExpiry?.cancel()
        undoExpiry = nil
        pendingUndo = nil
    }

    // MARK: Trackers

    /// Saves one tracker's value for today or a past day on tap, with no save
    /// step (Req 3.7). nil clears it. Throws `LogEditError.futureDay` for a
    /// later day, before any write.
    public func setTracker(_ id: TrackerID, value: TrackerValue?, on day: LocalDay) async throws {
        try rejectFuture(day)
        try await store.setTracker(id, day: day, value: value)
    }

    // MARK: Helpers

    private func rejectFuture(_ day: LocalDay) throws {
        if day > clock.today() { throw LogEditError.futureDay(day) }
    }
}

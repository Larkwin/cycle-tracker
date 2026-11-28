import CycleCore
import CycleStore
import Foundation

// ReminderCoordinator: keeps the pending reminders in step with the log and the clock
// (task 8.12; Req 10.5, 10.6).
//
// How the app wires it (AppComposition.swift). In tracker mode and onboarding,
// `openTrackerSession` makes the app's one `ReminderScheduler` and this coordinator on the
// session's store. `AppSession.startServices()` runs `run()` for as long as the store is
// open, also while the app lock is shut, and `AppComposition.sceneBecameActive()` calls
// `refresh()` after time spent suspended. Viewer-only mode has no LogStore and no owner
// reminders, so it makes none of this (its Viewer reminders are `ViewerReminderScheduler`).
//
// `TrackerModels.makeSettings()` hands the same `scheduler` to Settings (task 8.10) for the
// "Turn on reminders" switch. Settings
// writes the other reminder choices (each switch, time, text, days ahead) with
// `LogStore.updateSettings`; `run()` sees the change and reschedules. Delete everything
// calls `scheduler.removeAllReminders()` before and after the delete
// (`SettingsViewModel.deleteEverything(passcode:)`): text the user wrote for a reminder is
// held by iOS in the pending request, outside the database.
//
// - `run()` reschedules for each value the store emits: settings, the word, a pause, and any
//   edit that can move the prediction. It also reschedules when the system posts a time
//   zone, clock or day change.
// - `refresh()` covers what can change while the app is suspended: a new day, a new zone, or
//   notifications turned on or off in iOS Settings.
// - Each pass derives `LogState` from the newest log with a fresh "today", because a new day
//   can move the prediction. The scheduler serialises passes and skips one whose result is
//   already pending, so bursts cost little.

/// Reschedules reminders when the log, the day or the time zone changes.
@MainActor
public final class ReminderCoordinator {
    /// The system notifications after which "today" or "now" may have moved.
    public nonisolated static let clockChangeNotifications: [Notification.Name] = [
        .NSSystemTimeZoneDidChange, .NSSystemClockDidChange, .NSCalendarDayChanged,
    ]

    private let scheduler: ReminderScheduler
    private let store: any LogStore
    private let clock: DayClock
    private let notificationCenter: NotificationCenter
    /// The newest value the store emitted to `run()`.
    private var log: RawLog?

    /// - Parameters:
    ///   - clock: the same clock as the scheduler's.
    ///   - notificationCenter: where the clock change notifications are posted. Tests
    ///     pass their own.
    public init(scheduler: ReminderScheduler, store: any LogStore, clock: DayClock = .system,
                notificationCenter: NotificationCenter = .default) {
        self.scheduler = scheduler
        self.store = store
        self.clock = clock
        self.notificationCenter = notificationCenter
    }

    /// Reschedules for each value the store emits and after each clock change
    /// notification, until the calling task is cancelled or the store's stream finishes.
    public func run() async {
        let clockChanges = Self.posts(of: Self.clockChangeNotifications, on: notificationCenter)
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                for await _ in clockChanges { await self.refresh() }
            }
            for await log in store.observe() {
                self.log = log
                await reschedule(log)
            }
            group.cancelAll()
        }
    }

    /// Reschedules from the newest log with a fresh "today" and "now". Reads the store
    /// when `run()` has not received a value yet, and does nothing if that read fails.
    public func refresh() async {
        let log: RawLog
        if let latest = self.log {
            log = latest
        } else {
            guard let snapshot = try? await store.snapshot() else { return }
            log = snapshot
        }
        await reschedule(log)
    }

    private func reschedule(_ log: RawLog) async {
        await scheduler.reschedule(for: LogState(log: log, today: clock.today()))
    }

    /// Yields once for each post of any of `names` on `center`, keeping only the newest
    /// when posts arrive faster than they are handled. Observers are removed when the
    /// iterating task is cancelled.
    nonisolated static func posts(of names: [Notification.Name], on center: NotificationCenter) -> AsyncStream<Void> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let observers = Observers(center: center, tokens: names.map { name in
                center.addObserver(forName: name, object: nil, queue: nil) { _ in continuation.yield() }
            })
            continuation.onTermination = { _ in observers.remove() }
        }
    }
}

/// The tokens `NotificationCenter.addObserver(forName:object:queue:using:)` returned.
/// They are only handed back to `removeObserver`, which may be called from any thread.
private final class Observers: @unchecked Sendable {
    private let center: NotificationCenter
    private let tokens: [any NSObjectProtocol]

    init(center: NotificationCenter, tokens: [any NSObjectProtocol]) {
        self.center = center
        self.tokens = tokens
    }

    func remove() {
        for token in tokens { center.removeObserver(token) }
    }
}

import CycleCore
import CycleStore
import Foundation
import UserNotifications

// ViewerReminderScheduler: a Viewer's "expected soon" reminders, one per
// owner in "Shared with me" (step 25f; design.md, "Viewer reminders"; Req
// 10.7 to 10.11).
//
// - Planned on the phone from the prediction in each owner's newest copy
//   (`planViewerReminder`). Nothing on the server changes.
// - `run()` follows `ViewerStore.updates()`, so every sync path re-plans: the
//   15-second poll on "Shared with me", the background refresh task, and the
//   sync `refresh()` runs when the app becomes active. A sync that shows the
//   category gone or the Viewer removed makes the store forget the reminder,
//   and the next pass removes its pending request.
// - `refresh()` also syncs every connection whose reminder is on, without
//   showing anything, so a Viewer who never opens "Shared with me" still
//   learns about a revocation when they next open the app. `run()` does it
//   first too, because a cold launch reaches the app's "became active" before
//   the session exists. The background refresh task awaits `replan()` after
//   its sync, so iOS can't suspend the app between learning of a revocation
//   and removing the request.
// - Every pass reads the store's current list, so an older list can never
//   bring back a reminder the store has forgotten.
// - `removeAll()` (delete everything) suspends the scheduler until `run()`
//   starts again, so a pass still in flight adds nothing back. A run that
//   starts again (delete everything failed) plans everything afresh.
// - The two kinds of reminder never touch each other's requests. Viewer
//   reminders use the identifier prefix "viewer-reminder.", which
//   `ReminderScheduler`'s "reminder." does not match. This scheduler removes
//   requests only by the identifiers of connections it has seen, so it never
//   lists the pending requests either. On a phone where the app has never
//   asked iOS anything, the list can go unanswered for a long time.
// - Permission is asked only when the Viewer turns a reminder on (Req 10.1).
//   Viewer-only mode has no other reminders, so this is its only prompt.
// - Accepted gap: if the owner stops sharing while this phone is offline, or
//   before it next syncs, the reminder already scheduled can still fire once,
//   from a prediction the Viewer had already seen. Only push could close it,
//   and the first version has none (requirements.md, "Out of scope").

/// What happened when the Viewer changed a reminder.
public enum ViewerReminderChange: Hashable, Sendable {
    /// Saved. A reminder turned on is planned at the next pass.
    case saved
    /// The Viewer said no to iOS's prompt. Nothing was saved.
    case declined
    /// Notifications are off for the app in iOS Settings. Nothing was saved.
    case previouslyDenied
}

@MainActor
public final class ViewerReminderScheduler {
    private let store: ViewerStore
    private let sync: ViewerSyncEngine?
    private let center: any UserNotificationCenter
    private let clock: DayClock
    private let viewerWord: @Sendable () async -> String?
    private let wordChanges: (@Sendable () async -> AsyncStream<String?>)?
    private let testDelay: TimeInterval?

    /// Every connection seen since launch, so a pass can remove the request of
    /// one that has since gone.
    private var seen: Set<UUID> = []
    /// Set by `removeAll()`; a pass then adds nothing until `run()` starts again.
    private var suspended = false
    private var applied: Applied?
    private var pass: Task<Void, Never>?
    private var passAgain = false

    private struct Applied: Equatable {
        let requests: [ViewerReminderRequest]
        let timeZone: String
    }

    /// - Parameters:
    ///   - sync: syncs the connections with a reminder on in `refresh()`. nil
    ///     in tests that drive the store directly.
    ///   - viewerWord: the Viewer's own word as typed, in tracker mode, so the
    ///     default text avoids it. nil in viewer-only mode.
    ///   - wordChanges: in tracker mode, a stream that yields when the
    ///     Viewer's own word changes, so pending text is planned again.
    ///   - testDelay: DEBUG builds only (`-ViewerReminderInSeconds`). When set,
    ///     every planned reminder fires this many seconds after it is added.
    public init(store: ViewerStore, sync: ViewerSyncEngine?, center: any UserNotificationCenter,
                clock: DayClock = .system, viewerWord: @escaping @Sendable () async -> String? = { nil },
                wordChanges: (@Sendable () async -> AsyncStream<String?>)? = nil,
                testDelay: TimeInterval? = nil) {
        self.store = store
        self.sync = sync
        self.center = center
        self.clock = clock
        self.viewerWord = viewerWord
        self.wordChanges = wordChanges
        self.testDelay = testDelay
    }

    // MARK: Running

    /// Syncs the connections with a reminder on and plans, then re-plans
    /// after every change to the connections and to the Viewer's own word,
    /// until cancelled.
    public func run() async {
        suspended = false
        applied = nil
        await refresh()
        guard !Task.isCancelled else { return }
        let updates = await store.updates()
        let words = await wordChanges?()
        await withTaskGroup(of: Void.self) { group in
            if let words {
                group.addTask {
                    for await _ in words { await self.reschedule() }
                }
            }
            for await _ in updates { await reschedule() }
            group.cancelAll()
        }
    }

    /// When the app becomes active: syncs every connection whose reminder is
    /// on, then re-plans for a new day or time zone.
    public func refresh() async {
        let connections = await store.connections
        let withReminders = Set(connections.filter { $0.reminder?.isOn == true }.map(\.id))
        if let sync, !withReminders.isEmpty {
            _ = await sync.sync(only: withReminders)
        }
        await reschedule()
    }

    /// Plans again from the store as it is now. The background refresh task
    /// awaits it after its sync (BackgroundShareSync.swift).
    public func replan() async {
        await reschedule()
    }

    /// Removes every pending notification, for delete everything in
    /// viewer-only mode, where all of the app's notifications are Viewer
    /// reminders. A pass still running is cancelled first.
    public func removeAll() async {
        suspended = true
        while let running = pass {
            running.cancel()
            await running.value
        }
        center.removeAllPendingRequests()
        applied = nil
    }

    // MARK: Changing a reminder

    /// Saves `config` for `connection`. Turning a reminder on asks iOS for
    /// permission first if it hasn't been asked, and saves nothing if
    /// notifications aren't allowed.
    ///
    /// - Throws: when the store refuses or can't write it, for example
    ///   because the newest copy no longer has a prediction.
    @discardableResult
    public func setReminder(_ config: ViewerReminderConfig, for connection: UUID) async throws -> ViewerReminderChange {
        let current = await store.connections
        let wasOn = current.first { $0.id == connection }?.reminder?.isOn == true
        if config.isOn && !wasOn {
            switch await center.authorization() {
            case .denied:
                return .previouslyDenied
            case .notDetermined:
                let granted = (try? await center.requestAuthorization()) ?? false
                if !granted { return .declined }
            case .allowed:
                break
            }
        }
        try await store.setReminder(config, for: connection)
        // `run()` sees the change and re-plans; re-plan here too, so the
        // reminder is pending when this returns.
        await reschedule()
        return .saved
    }

    /// The current notification permission, without asking. The reminder page
    /// uses it to say when notifications are off in iOS Settings.
    public func authorization() async -> NotificationAuthorization {
        await center.authorization()
    }

    /// The discreet default text a reminder about `owner` would use, for the
    /// page's placeholder.
    public func defaultText(for owner: OwnerDisplay?) async -> String {
        discreetReminderText(for: .expectedSoon, avoiding: [await viewerWord(), owner?.periodWord, owner?.name])
    }

    // MARK: Planning

    /// The reminders to schedule for `connections`, in their order.
    public nonisolated static func plan(connections: [ViewerConnection], now: Date, timeZone: TimeZone,
                                        viewerWord: String?) -> [ViewerReminderRequest] {
        connections.compactMap { connection in
            guard let config = connection.reminder else { return nil }
            let owner = connection.card.owner
            return planViewerReminder(connectionID: connection.id, config: config, cycle: connection.sharedCycle,
                                      now: now, timeZone: timeZone,
                                      avoiding: [viewerWord, owner?.periodWord, owner?.name])
        }
    }

    /// The notification: the body and the default sound, with no title,
    /// subtitle, badge, attachments, category or user info, as for the
    /// owner's own reminders. A one-off calendar trigger in the Gregorian
    /// calendar and the phone's current zone, or, with a test delay, a time
    /// interval trigger.
    public nonisolated static func notificationRequest(for request: ViewerReminderRequest,
                                                       testDelay: TimeInterval? = nil) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.body = request.body
        content.sound = .default
        let trigger: UNNotificationTrigger
        if let testDelay {
            trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, testDelay), repeats: false)
        } else {
            var components = request.dateComponents
            components.timeZone = nil
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .autoupdatingCurrent
            components.calendar = calendar
            trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        }
        return UNNotificationRequest(identifier: request.identifier, content: content, trigger: trigger)
    }

    // MARK: Passes

    /// Runs passes until one has used the newest connections. A call that
    /// arrives during a pass waits for the pass after it.
    private func reschedule() async {
        if let pass {
            passAgain = true
            await withTaskCancellationHandler { await pass.value } onCancel: { pass.cancel() }
            return
        }
        let task = Task {
            repeat {
                passAgain = false
                await applyPlan()
            } while passAgain && !Task.isCancelled
            pass = nil
        }
        pass = task
        await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    private func applyPlan() async {
        guard !suspended else { return }
        let connections = await store.connections
        let timeZone = clock.timeZone()
        let now = clock.now()
        // The word is read only when a default text may be needed.
        let needsWord = connections.contains {
            $0.reminder?.isOn == true && $0.reminder?.writtenText == nil && $0.sharedCycle?.predictedRange != nil
        }
        let word = needsWord ? await viewerWord() : nil
        let plan = Self.plan(connections: connections, now: now, timeZone: timeZone, viewerWord: word)
        let wanted = plan.isEmpty ? [] : (await center.authorization() == .allowed ? plan : [])
        guard !Task.isCancelled, !suspended else { return }

        seen.formUnion(connections.map(\.id))
        let target = Applied(requests: wanted, timeZone: timeZone.identifier)
        if applied == target { return }

        let keep = Set(wanted.map(\.connectionID))
        let stale = seen.subtracting(keep).map(ViewerReminderRequest.identifier(for:))
        if !stale.isEmpty {
            center.removePendingRequests(withIdentifiers: stale.sorted())
        }
        var complete = true
        for request in wanted {
            do {
                try await center.add(Self.notificationRequest(for: request, testDelay: testDelay))
            } catch {
                complete = false
            }
        }
        applied = complete ? target : nil
    }
}

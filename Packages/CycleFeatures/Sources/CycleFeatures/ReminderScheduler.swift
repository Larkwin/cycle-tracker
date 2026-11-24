import CycleCore
import CycleStore
import Foundation
import UserNotifications

// ReminderScheduler: local notifications from `planReminders` (task 8.12; design.md,
// "CycleCore (pure)"; Req 10.1, 10.2, 10.3, 10.5, 10.6).
//
// Decisions:
// - Permission is asked only in `turnOnReminders()`, which Settings calls when the user
//   turns the "Turn on reminders" switch on. Nothing asks at launch or in onboarding, and
//   rescheduling never asks, whatever the stored switch says (Req 10.1).
// - When the user declines the prompt, or had already turned notifications off for the
//   app in iOS Settings, the stored switch is not turned on, and `turnOnReminders()` says
//   which of the two happened so Settings can explain. The switch never shows on while
//   nothing can be sent.
// - If the user later turns notifications off in iOS Settings, the stored switch stays on
//   and every pending reminder is removed. Turning them back on in iOS Settings brings the
//   reminders back at the next pass (`ReminderCoordinator.refresh()` when the app becomes
//   active).
// - Reminders are pending only while the stored switch is on and iOS reports `.allowed`.
//   `.notDetermined` schedules nothing, so a switch that is on without the prompt having
//   been answered (for example from imported settings) sends nothing.
// - Each pass makes the pending `reminder.*` requests match the plan exactly. Those not in
//   the plan are removed, and the planned ones are added, which replaces a pending request
//   with the same identifier. Requests with any other identifier are never touched by a
//   pass.
// - `removeAllReminders()` removes every pending request at once
//   (`removeAllPendingNotificationRequests`) without listing them first, since all of the
//   app's notification requests are reminders. On a phone where the app has never asked
//   iOS anything about notifications, the list can go unanswered for a long time (more
//   than 40 seconds on a new simulator), and delete everything must not wait for it. A
//   pass that is still running is cancelled first, so it neither holds the removal up nor
//   adds a reminder after it.
// - The user word passed to `planReminders` is `StoredSettings.periodWord` as typed, not
//   `Lexicon.word`. They differ only when the stored word is blank or reserved, and then
//   `Lexicon.word` is "bleed", which the default text never contains anyway. So the typed
//   word is the stricter choice, and the default text avoids both (Req 10.3). For example,
//   a stored "days" (reserved, so screens show "bleed") still keeps "Heads up for the next
//   few days" off the lock screen.
// - Content is the body only: no title, subtitle, badge, attachments, category or user
//   info, and the default sound. iOS still shows the app's name and icon above the body.
// - Trigger time zone. `ReminderRequest.dateComponents` sets `Calendar(identifier:
//   .gregorian)`, and a calendar carries a time zone: the one the phone was in when it was
//   made. iOS keeps a calendar trigger's zone, so with those components a reminder
//   scheduled in London still fires at London's 09:00 after a flight to Tokyo. What iOS
//   does was checked on the iOS 27 simulator by restarting its notification daemon in
//   another zone (SystemNotificationCenterTests has the part that can run unattended):
//   - A trigger with no calendar keeps no calendar, and so no zone. Daily reminders are
//     scheduled that way: hour and minute only. They fire at that wall-clock time in
//     whatever zone the phone is in, and hours and minutes mean the same in every
//     calendar the user may have chosen.
//   - "Expected soon" needs a year, month and day, which only mean the intended date in
//     the Gregorian calendar, so its calendar stays Gregorian. Its zone is
//     `TimeZone.autoupdatingCurrent`, but iOS replaces that with the zone the phone is in
//     when the request is added. So each pass also remembers the zone, and a pass in a
//     new zone adds the requests again even when the plan is unchanged. The coordinator
//     runs one on the system's zone change notification and when the app becomes active.
//     If the app is not opened after a change of zone, "expected soon" fires at the
//     chosen time in the old zone. Known edge: after it has fired, a flight west on the
//     same day can make that time lie ahead again, and the next pass schedules it again.
// - Passes run one at a time. A call made during a pass waits for one more pass, which
//   uses the newest state, so a burst of calls costs at most one extra pass. A pass that
//   wants exactly what the last complete pass left pending, in the same zone, changes
//   nothing.

/// What happened when the user turned reminders on, so Settings can explain.
public enum ReminderPermissionOutcome: Hashable, Sendable {
    /// Notifications are allowed. The switch is saved on and the reminders that are
    /// switched on are scheduled.
    case granted
    /// The user declined the iOS prompt just now. The switch stays off.
    case denied
    /// Notifications were already off for the app in iOS Settings, so iOS showed no
    /// prompt. The switch stays off; only iOS Settings can turn notifications back on.
    case previouslyDenied
}

/// Schedules the local notifications that `planReminders` asks for, and owns the
/// "Turn on reminders" switch.
@MainActor
public final class ReminderScheduler {
    /// Every reminder's identifier starts with this. Pending requests that have it
    /// belong to the scheduler, and nothing else may use it.
    public static let identifierPrefix = "reminder."

    private enum Target {
        /// The plan for this state.
        case plan(LogState)
        /// No reminders at all.
        case nothing
    }

    private let store: any LogStore
    private let center: any UserNotificationCenter
    private let clock: DayClock

    /// What a complete pass left pending, and the zone the phone was in, which iOS
    /// fixed in the "expected soon" trigger.
    private struct Applied: Equatable {
        var requests: [ReminderRequest]
        var timeZone: String
    }

    /// What the next pass works towards. Each call replaces it.
    private var target: Target?
    private var pass: Task<Void, Never>?
    private var passAgain = false
    /// What the last complete pass left pending. nil when unknown: at launch, and after
    /// a pass in which an add failed, so the next pass tries again.
    private var applied: Applied?

    /// - Parameters:
    ///   - center: `SystemUserNotificationCenter()` in the app.
    ///   - clock: where "now" and the phone's time zone come from.
    public init(store: any LogStore, center: any UserNotificationCenter, clock: DayClock = .system) {
        self.store = store
        self.center = center
        self.clock = clock
    }

    // MARK: The "Turn on reminders" switch (Settings)

    /// Call when the user turns the "Turn on reminders" switch on. This is the only call
    /// that asks for notification permission (Req 10.1).
    ///
    /// Shows the iOS prompt if the user has not answered it yet. When notifications are
    /// allowed, saves the switch on and schedules the reminders that are switched on.
    /// Otherwise writes nothing, so the switch stays off.
    ///
    /// - Returns: `.granted`, `.denied` (declined just now) or `.previouslyDenied`
    ///   (already off in iOS Settings; no prompt was shown). A prompt that fails counts
    ///   as `.denied`.
    /// - Throws: when saving the switch fails. Nothing is scheduled then.
    public func turnOnReminders() async throws -> ReminderPermissionOutcome {
        switch await center.authorization() {
        case .denied:
            return .previouslyDenied
        case .notDetermined:
            let granted = (try? await center.requestAuthorization()) ?? false
            if !granted { return .denied }
        case .allowed:
            break
        }
        try await store.updateSettings { $0.reminders.notificationsEnabled = true }
        let state = try await currentState()
        await reschedule(for: state)
        return .granted
    }

    /// Call when the user turns the "Turn on reminders" switch off. Saves the switch off
    /// and removes every pending reminder. The per-reminder choices stay as they were.
    ///
    /// - Throws: when saving the switch fails. The pending reminders stay then.
    public func turnOffReminders() async throws {
        try await store.updateSettings { $0.reminders.notificationsEnabled = false }
        let state = try await currentState()
        await reschedule(for: state)
    }

    /// The current notification permission, without asking. Settings uses it to say when
    /// notifications are off in iOS Settings although the stored switch is on.
    public func authorization() async -> NotificationAuthorization {
        await center.authorization()
    }

    // MARK: Rescheduling

    /// Makes the pending `reminder.*` notifications match the plan for `state`, now.
    ///
    /// Plans with `ReminderScheduler.plan(for:now:timeZone:)` using the clock's current
    /// time and zone. Schedules nothing unless the switch is on and iOS reports
    /// `.allowed`. Never asks for permission, and never touches requests with other
    /// identifiers. A failure to add a request is not thrown; the next call retries.
    public func reschedule(for state: LogState) async {
        await runPass(toward: .plan(state))
    }

    /// Removes every pending notification, whatever the settings say, for example while
    /// deleting everything. All of the app's notification requests are reminders, so
    /// they all go at once, without asking iOS for the list (see the decisions above).
    /// A pass that is still running is cancelled and awaited first; it gives up any
    /// question iOS hasn't answered. A later `reschedule(for:)` plans again.
    public func removeAllReminders() async {
        while let running = pass {
            running.cancel()
            await running.value
        }
        await runPass(toward: .nothing)
    }

    // MARK: Building requests

    /// The reminders to schedule for `state`.
    ///
    /// - `paused` is whether a pause span is open in the raw log. The prediction is not
    ///   used for this, because it says `.noUserBleedYet` rather than `.paused` before
    ///   the first logged bleed.
    /// - `userWord` is `StoredSettings.periodWord` as typed (see the decisions above).
    public nonisolated static func plan(for state: LogState, now: Date, timeZone: TimeZone) -> [ReminderRequest] {
        let settings = state.log.settings
        return planReminders(settings: settings.reminders, state: state.cycle,
                             paused: state.log.pauses.contains(where: \.isOpen),
                             now: now, timeZone: timeZone, userWord: settings.periodWord)
    }

    /// The notification for one planned reminder: `request.body` and the default sound,
    /// with no title, subtitle, badge, attachments, category or user info.
    public nonisolated static func notificationRequest(for request: ReminderRequest) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.body = request.body
        content.sound = .default
        let trigger = UNCalendarNotificationTrigger(dateMatching: triggerComponents(for: request),
                                                    repeats: request.repeats)
        return UNNotificationRequest(identifier: request.identifier, content: content, trigger: trigger)
    }

    /// The trigger's date components, from `request.dateComponents` (see the decisions
    /// above). Neither kind sets a time zone of its own.
    ///
    /// - Daily: hour and minute with no calendar, so they match that wall-clock time
    ///   every day in whatever zone and calendar the phone has when it fires.
    /// - Once: Gregorian year, month, day, hour and minute, with a Gregorian calendar in
    ///   `TimeZone.autoupdatingCurrent`. iOS fixes the zone the phone is in when the
    ///   request is added.
    public nonisolated static func triggerComponents(for request: ReminderRequest) -> DateComponents {
        var components = request.dateComponents
        components.timeZone = nil
        switch request.schedule {
        case .daily:
            components.calendar = nil
        case .once:
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .autoupdatingCurrent
            components.calendar = calendar
        }
        return components
    }

    // MARK: Passes

    private func currentState() async throws -> LogState {
        LogState(log: try await store.snapshot(), today: clock.today())
    }

    /// Runs passes until one has used the newest target. A call that arrives during a
    /// pass waits for the pass after it.
    ///
    /// Cancelling a caller cancels the pass it waits for, so a coordinator that is
    /// stopping never waits for the system (see `SystemUserNotificationCenter`). A
    /// cancelled pass records nothing as applied, so the next call does the work.
    private func runPass(toward target: Target) async {
        self.target = target
        if let pass {
            passAgain = true
            await withTaskCancellationHandler { await pass.value } onCancel: { pass.cancel() }
            return
        }
        let task = Task {
            repeat {
                passAgain = false
                await applyTarget()
            } while passAgain && !Task.isCancelled
            pass = nil
        }
        pass = task
        await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    private func applyTarget() async {
        guard let target else { return }
        let timeZone = clock.timeZone()
        let wanted: [ReminderRequest]
        switch target {
        case .nothing:
            center.removeAllPendingRequests()
            applied = Applied(requests: [], timeZone: timeZone.identifier)
            return
        case let .plan(state):
            let plan = Self.plan(for: state, now: clock.now(), timeZone: timeZone)
            if plan.isEmpty {
                wanted = []
            } else {
                wanted = await center.authorization() == .allowed ? plan : []
            }
            if applied == Applied(requests: wanted, timeZone: timeZone.identifier) { return }
        }

        let keep = Set(wanted.map(\.identifier))
        let stale = await center.pendingRequestIdentifiers().filter {
            $0.hasPrefix(Self.identifierPrefix) && !keep.contains($0)
        }
        // Cancelled: the list may be empty because the system never answered.
        guard !Task.isCancelled else {
            applied = nil
            return
        }
        if !stale.isEmpty {
            center.removePendingRequests(withIdentifiers: stale)
        }
        var complete = true
        for request in wanted {
            do {
                try await center.add(Self.notificationRequest(for: request))
            } catch {
                complete = false
            }
        }
        applied = complete ? Applied(requests: wanted, timeZone: timeZone.identifier) : nil
    }
}

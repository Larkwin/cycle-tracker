import CycleCore
import CycleStore
import Foundation
import Observation

// CalendarViewModel: the Calendar screen's content and month navigation
// (design.md, "UI > Screens > Calendar"; Req 2.4, 2.5, 5.1 to 5.5).
//
// - It wraps the `LogViewModel` that Today and the daily entry share, and
//   builds one `CalendarContent` from that model's `state`. The marks, the
//   history and Today therefore change in the same step (Req 2.6, 2.8). See
//   CalendarContent.swift for the grid, history and bar choices.
// - Its only state of its own is the month on show. nil means "the month that
//   holds today", so at midnight on the last day of a month the calendar
//   moves on by itself, and showing today's month again resets it to nil.
// - It writes nothing. A tapped day goes to the screen's `onOpenDay`, which
//   opens the daily entry; that edits through the shared `LogViewModel`,
//   which also refuses days after today (Req 2.5).

/// The Calendar screen's state and month navigation.
///
/// Call `run()` from SwiftUI's `.task`. By default it runs the wrapped
/// `LogViewModel`, like `TodayViewModel.run()`, so a shared `LogViewModel`
/// should be run by one screen at a time: the one on show. The app root,
/// which runs the shared `LogViewModel` itself, passes `runsLog: false`
/// (task 10.1).
@MainActor
@Observable
public final class CalendarViewModel {
    /// The wrapped log view model, usually shared with Today.
    public let log: LogViewModel
    /// Gives the first weekday and the locale. Months are always Gregorian.
    public let calendar: Calendar
    /// Whether `run()` runs `log`. False when the owner of a shared
    /// `LogViewModel` runs it, and then also moves it to a new day.
    public let runsLog: Bool

    /// The month the user moved to. nil follows the month that holds today.
    private var chosenMonth: CalendarMonth?

    /// A view model over an existing `LogViewModel`, usually the one Today
    /// uses.
    ///
    /// - Parameters:
    ///   - calendar: the device's by default, so the week starts on the
    ///     user's first weekday. Tests pass a fixed one.
    ///   - runsLog: false when another owner runs `log`; `run()` then
    ///     returns at once.
    public init(log: LogViewModel, calendar: Calendar = .autoupdatingCurrent, runsLog: Bool = true) {
        self.log = log
        self.calendar = calendar
        self.runsLog = runsLog
    }

    /// A view model with its own `LogViewModel`, for previews and tests.
    public convenience init(store: any LogStore, clock: DayClock = .system,
                            calendar: Calendar = .autoupdatingCurrent) {
        self.init(log: LogViewModel(store: store, clock: clock), calendar: calendar)
    }

    // MARK: Content

    /// What to show, or nil until the store's first value arrives.
    public var content: CalendarContent? {
        guard let state = log.state else { return nil }
        return CalendarContent(state: state, month: chosenMonth, calendar: calendar)
    }

    /// The month on show, or nil until the store's first value arrives.
    public var visibleMonth: CalendarMonth? {
        guard let state = log.state else { return nil }
        return CalendarContent.visibleMonth(chosen: chosenMonth, state: state)
    }

    /// False on the month that holds the end of the predicted range, or on
    /// today's month when that is later.
    public var canShowNextMonth: Bool {
        guard let state = log.state, let month = visibleMonth else { return false }
        return month < CalendarContent.latestMonth(for: state)
    }

    // MARK: Navigation

    /// Shows the month before. There is no limit going back (Req 5.5).
    public func showPreviousMonth() {
        guard let month = visibleMonth else { return }
        showMonth(month.previous)
    }

    /// Shows the month after, up to the month that holds the end of the
    /// predicted range, or today's month when that is later.
    public func showNextMonth() {
        guard canShowNextMonth, let month = visibleMonth else { return }
        showMonth(month.next)
    }

    /// Shows `month`, or the latest month the calendar goes to if `month` is
    /// after it.
    public func showMonth(_ month: CalendarMonth) {
        guard let state = log.state else {
            chosenMonth = month
            return
        }
        let target = min(month, CalendarContent.latestMonth(for: state))
        chosenMonth = target == CalendarMonth(containing: state.today) ? nil : target
    }

    /// Shows the month that holds today, and follows it from then on.
    public func showCurrentMonth() {
        chosenMonth = nil
    }

    // MARK: Running

    /// Follows the store until the calling task is cancelled, by running the
    /// wrapped `LogViewModel`. With `runsLog` false it returns at once, like
    /// `InsightsViewModel.run()` over a shared one.
    public func run() async {
        guard runsLog else { return }
        await log.run()
    }

    /// Derives the content again for a new day, for example after midnight.
    public func refreshToday() {
        log.refreshToday()
    }
}

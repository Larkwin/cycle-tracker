import Combine
import CycleCore
import CycleFeatures
import SwiftUI

/// The Calendar tab connected to its view model (design.md, "Calendar";
/// Req 2.4, 2.5, 5.1 to 5.5).
///
/// Navigation goes through `onOpenDay`: the app root (task 10.1) opens the
/// daily entry for that day there. Only today and earlier days call it; later
/// days are not buttons (Req 2.5).
///
/// The app root builds the `CalendarViewModel` inside the unlocked scope,
/// over the `LogViewModel` that Today uses, and passes it in. This view runs
/// it while it is shown, as `TodayScreen` runs Today's.
/// As there, it moves to a new day only when the model runs its own
/// `LogViewModel` (`runsLog`); the app root's shared one is moved by its owner.
struct CalendarScreen: View {
    let model: CalendarViewModel
    let onOpenDay: (LocalDay) -> Void

    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        CalendarView(content: model.content, actions: actions)
            .task { await model.run() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active, model.runsLog { model.refreshToday() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
                if model.runsLog { model.refreshToday() }
            }
    }

    private var actions: CalendarActions {
        let model = self.model
        return CalendarActions(
            showPreviousMonth: { model.showPreviousMonth() },
            showNextMonth: { model.showNextMonth() },
            openDay: onOpenDay
        )
    }
}

import Combine
import CycleFeatures
import SwiftUI

/// Today connected to its view model. Navigation goes through the closures
/// it receives: the app root decides what Settings and "Fill in today" open.
///
/// The app root (task 10.1) builds the `TodayViewModel` inside the unlocked
/// scope and passes it in. This view runs it while it is shown.
///
/// When the model runs its own `LogViewModel` (`runsLog`), this view also
/// moves it to a new day. The app root shares one `LogViewModel` and runs it
/// itself (`runsLog == false`); its owner then handles day changes, so they
/// are not handled twice.
struct TodayScreen: View {
    let model: TodayViewModel
    let onOpenSettings: () -> Void
    let onFillInToday: () -> Void

    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TodayView(content: model.content, actions: actions)
            .task { await model.run() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active, model.runsLog { model.refreshToday() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
                if model.runsLog { model.refreshToday() }
            }
    }

    private var actions: TodayActions {
        let model = self.model
        return TodayActions(
            logToday: { Task { await model.logToday() } },
            toggleFlow: { level in Task { await model.toggleFlow(level) } },
            undo: { Task { await model.undo() } },
            hideLater: { Task { await model.hideLaterMessage() } },
            acceptOffer: { Task { await model.acceptPauseOffer() } },
            declineOffer: { model.declinePauseOffer() },
            openSettings: onOpenSettings,
            fillInToday: onFillInToday
        )
    }
}

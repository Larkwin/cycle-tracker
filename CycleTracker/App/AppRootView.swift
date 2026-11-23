import CycleCore
import CycleFeatures
import CycleStore
import CycleTheme
import SwiftUI

/// The app root (task 10.1): one screen for each `AppComposition` phase.
///
/// - Launching: the default theme's ground, nothing else. It lasts as long as
///   resuming a delete, opening the store and one read.
/// - Unavailable: the neutral "Can't open right now" screen. The composition
///   also retries by itself when the scene becomes active.
/// - Deleting: `SettingsDeleteProgressScreen`, in place of everything, until
///   "Start again" (Req 9.7, 9.10). It retries the executor on `.active`.
/// - Onboarding and tracker: behind `AppLockGate`, so the lock screen and the
///   task-switcher shield cover them and the view models exist only while
///   unlocked (Req 9.4, 9.5).
///
/// Theme: everything outside the tabs uses `Theme.default`, which
/// `CycleTrackerApp` applies; the tabs apply the stored theme
/// (`TrackerRootView`). Light and dark follow the device (Req 11.6).
struct AppRootView: View {
    let composition: AppComposition
    /// The tab the tracker phase opens on.
    var startTab: AppTab = .today

    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        content
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .active: composition.sceneBecameActive()
                case .background: composition.sceneEnteredBackground()
                default: break
                }
            }
            // Invite links (task 7.9), universal links included: SwiftUI routes
            // them here. The composition keeps a valid one as
            // `pendingInviteLink` for task 10.1 and ignores anything else.
            .onOpenURL { url in
                composition.openInviteLink(url)
            }
    }

    @ViewBuilder
    private var content: some View {
        switch composition.phase {
        case .launching:
            LaunchingView()
        case .unavailable:
            StartupUnavailableView(onTryAgain: composition.retry)
        case .deleting(let progress):
            SettingsDeleteProgressScreen(model: progress)
        case .onboarding(_, let scope):
            AppLockGate(scope: scope) { model in
                OnboardingFlow(model: model, onFinished: composition.finishOnboarding)
            }
        case .tracker(let session, let scope):
            AppLockGate(scope: scope) { models in
                TrackerRootView(models: models, lock: session.lock, startTab: startTab)
            }
        }
    }
}

/// While the composition launches: the ground and nothing else.
private struct LaunchingView: View {
    @Environment(\.theme) private var theme

    var body: some View {
        theme.colors.ground
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}

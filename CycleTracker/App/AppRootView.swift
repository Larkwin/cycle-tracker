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
/// - Onboarding, tracker and viewer-only: behind `AppLockGate`, so the lock
///   screen and the task-switcher shield cover them and the view models exist
///   only while unlocked (Req 9.4, 9.5).
/// - An opened invite link (`AppComposition.recipientInvite`): the
///   recipient's screens (task 8.9), in a sheet over the tabs in tracker
///   mode, and in place of "Shared with me" in viewer-only mode
///   (`ViewerOnlyRootView`).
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
            // them here. The composition stores a valid one and shows it
            // (`recipientInvite`), and ignores anything else.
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
                TrackerRootView(models: models, lock: session.lock, startTab: startTab,
                                startUp: StartUpLaunch(consume: { composition.consumeStartUp() },
                                                       nothingOverToday: composition.recipientInvite == nil,
                                                       requestReplay: { composition.requestStartUpReplay() },
                                                       takeReplay: { composition.takeStartUpReplay() }))
                    .sheet(item: recipientInvite) { route in
                        // An invite opened in tracker mode shows over the tabs.
                        // `SceneShield` covers it from a window above; this
                        // overlay, as on Settings, also hides it from VoiceOver.
                        if let model = models.makeRecipientInvite(route) {
                            RecipientInviteHost(model: model, actions: RecipientInviteActions(
                                remove: { Task { await composition.removeRecipientInvite() } },
                                close: { composition.dismissRecipientInvite() }
                            ))
                            .id(route)
                            .accessibilityHidden(session.lock.isShielded)
                            .overlay {
                                if session.lock.isShielded {
                                    LockShieldView()
                                }
                            }
                        }
                    }
            }
        case .viewerOnly(let session, let scope):
            AppLockGate(scope: scope) { models in
                ViewerOnlyRootView(models: models, composition: composition, session: session, lock: session.lock)
            }
        }
    }

    /// The invite over the tabs. Swiping the sheet away is Close.
    private var recipientInvite: Binding<RecipientInviteRoute?> {
        Binding(get: { composition.recipientInvite },
                set: { if $0 == nil { composition.dismissRecipientInvite() } })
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

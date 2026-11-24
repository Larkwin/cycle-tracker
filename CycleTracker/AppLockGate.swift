import CycleStore
import SwiftUI

/// The lock boundary at the app root (Req 9.4, 9.5).
///
/// - `content` is built from the scope's models only while the app is
///   unlocked. When the lock shuts, `UnlockedScope` drops the models and this
///   view drops the content subtree, so view-held state such as `@State` view
///   models goes with it.
/// - `lockScreen` takes its place while locked. Task 8.11 supplies it.
/// - `shield` covers the whole screen, safe areas included, whenever the scene
///   is not active. That is what the task switcher shows, live and in its
///   snapshot. The content under it is hidden from VoiceOver.
/// - `SceneShield` puts the same shield in a window above this one while the
///   scene is not active, so sheets and full-screen covers are covered too,
///   and dismisses whatever is presented when the app locks.
/// - The scene phase is forwarded to the lock, which locks on background.
///
/// The app root (task 10.1) creates the `AppLock` and the scope once, builds
/// its view models inside the scope's `make` closure, and puts this view at
/// the top of the `WindowGroup`.
struct AppLockGate<Models, Content: View, LockScreen: View, Shield: View>: View {
    let scope: UnlockedScope<Models>
    @ViewBuilder let content: (Models) -> Content
    @ViewBuilder let lockScreen: () -> LockScreen
    @ViewBuilder let shield: () -> Shield

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            Group {
                if let models = scope.content {
                    content(models)
                } else {
                    lockScreen()
                }
            }
            .accessibilityHidden(scope.lock.isShielded)

            if scope.lock.isShielded {
                shield()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .ignoresSafeArea()
            }
        }
        .background {
            SceneShield(lock: scope.lock, isShielding: scope.lock.isShielded, theme: theme, colorScheme: colorScheme)
                .accessibilityHidden(true)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            scope.lock.scenePhaseChanged(to: LockScenePhase(phase))
        }
    }
}

extension LockScenePhase {
    /// An unknown future phase counts as inactive, so it shields.
    init(_ phase: ScenePhase) {
        switch phase {
        case .active: self = .active
        case .inactive: self = .inactive
        case .background: self = .background
        @unknown default: self = .inactive
        }
    }
}

import CycleStore
import CycleTheme
import SwiftUI

/// What covers the screen while the scene is not active: the task switcher's
/// live card and its snapshot, and the screen behind system prompts such as
/// Face ID (task 8.11; Req 9.5).
///
/// It is the theme's `ground` and nothing else. No app mark either: the task
/// switcher already shows the app's name and icon above the card, and a blank
/// card cannot leak anything. VoiceOver skips it; `AppLockGate` hides the
/// content underneath.
struct LockShieldView: View {
    @Environment(\.theme) private var theme

    var body: some View {
        theme.colors.ground
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}

extension AppLockGate where LockScreen == LockScreenView, Shield == LockShieldView {
    /// The gate with the app's lock screen and shield. The app root (task
    /// 10.1) uses this:
    ///
    /// ```swift
    /// AppLockGate(scope: scope) { models in RootView(models: models) }
    /// ```
    init(scope: UnlockedScope<Models>, @ViewBuilder content: @escaping (Models) -> Content) {
        self.init(scope: scope, content: content,
                  lockScreen: { LockScreenView(lock: scope.lock) },
                  shield: { LockShieldView() })
    }
}

#Preview("Shield") {
    LockShieldView()
        .cycleTheme(.default)
}

#Preview("Shield, Lagoon dark") {
    LockShieldView()
        .cycleTheme(.lagoon)
        .preferredColorScheme(.dark)
}

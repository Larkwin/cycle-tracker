import CycleTheme
import SwiftUI

/// The "I'm not sure" switch under a cycle question (Req 1.4). The whole row
/// is the tap target, at least 44 pt high, and the state changes at once
/// with a selection haptic. VoiceOver reads it as a system switch with its
/// state; the card around it names the question.
struct OnboardingNotSureToggle: View {
    let title: String
    @Binding var isOn: Bool

    @Environment(\.theme) private var theme

    var body: some View {
        Toggle(isOn: $isOn) {
            Text(title)
                .themeFont(.body)
                .foregroundStyle(theme.colors.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .toggleStyle(ThemeSwitchStyle())
        .sensoryFeedback(.selection, trigger: isOn)
    }
}

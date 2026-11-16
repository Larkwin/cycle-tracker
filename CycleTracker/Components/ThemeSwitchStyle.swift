import CycleTheme
import SwiftUI

/// A switch drawn to the design's contrast rules: on, the track is `link`;
/// off, it is `fieldBorder`, at least 3:1 against the card (SC 1.4.11),
/// where the system switch's light grey track is not. The label and the
/// switch form one button the width of the row, at least 44 pt high, where
/// the system switch is shorter. VoiceOver reads it as a system switch.
///
/// Made for onboarding's "I'm not sure" (task 8.3) as `OnboardingSwitchStyle`
/// and moved here for Settings (task 8.10).
///
///     Toggle(isOn: $isOn) { Text("Turn on reminders") }
///         .toggleStyle(ThemeSwitchStyle())
struct ThemeSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        ThemeSwitchBody(configuration: configuration)
    }
}

private struct ThemeSwitchBody: View {
    let configuration: ToggleStyleConfiguration

    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 12) {
                configuration.label
                    .frame(maxWidth: .infinity, alignment: .leading)
                track
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle())
        .opacity(isEnabled ? 1 : 0.4)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.switch)
        }
    }

    private var track: some View {
        Capsule()
            .fill(configuration.isOn ? theme.colors.link : theme.colors.fieldBorder)
            .frame(width: 51, height: 31)
            .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                Circle()
                    .fill(Color(FixedColors.onStrong))
                    .padding(2.5)
                    .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
            }
            .accessibilityHidden(true)
    }
}

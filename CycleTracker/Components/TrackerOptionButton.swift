import CycleTheme
import SwiftUI

/// One option on a tracker card, such as "Medium" on the flow card
/// (design.md, "Daily entry" and "Accessibility").
///
/// - Selected: the family's `strong` fill with white text, and the selected
///   accessibility trait.
/// - Unselected: the white `card` fill with the family's `optionBorder`
///   (at least 3:1 against the card and the family's `soft`) and `ink` text.
///
/// Fully rounded, at least 44 pt high. The state changes at once on tap; the
/// caller saves and gives haptic feedback.
///
///     TrackerOptionButton("Medium", family: .flow, isSelected: flow == .medium) { … }
struct TrackerOptionButton: View {
    let title: String
    let family: ColorFamily
    let isSelected: Bool
    let action: () -> Void

    init(_ title: String, family: ColorFamily, isSelected: Bool, action: @escaping () -> Void) {
        self.title = title
        self.family = family
        self.isSelected = isSelected
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
        }
        .buttonStyle(TrackerOptionStyle(family: family, isSelected: isSelected))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct TrackerOptionStyle: ButtonStyle {
    let family: ColorFamily
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        TrackerOptionBody(configuration: configuration, family: family, isSelected: isSelected)
    }
}

private struct TrackerOptionBody: View {
    let configuration: ButtonStyleConfiguration
    let family: ColorFamily
    let isSelected: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        let colors = theme.fixed[family]
        configuration.label
            .themeFont(.chip)
            .multilineTextAlignment(.center)
            .foregroundStyle(isSelected ? Color(theme.fixed.onStrong) : theme.colors.ink)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(minWidth: 44, minHeight: 44)
            .background(Capsule().fill(isSelected ? Color(colors.strong) : theme.colors.card))
            .overlay {
                if !isSelected {
                    Capsule().strokeBorder(Color(colors.optionBorder), lineWidth: 1.5)
                }
            }
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(Capsule())
    }
}

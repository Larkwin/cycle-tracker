import CycleTheme
import SwiftUI

/// A secondary action: fully rounded, transparent, with a `fieldBorder`
/// outline (at least 3:1, SC 1.4.11) and `ink` text. At least 48 pt high.
///
///     OutlineButton("More reasons") { … }
///     OutlineButton("Not now", fullWidth: false) { … }
struct OutlineButton: View {
    let title: String
    var symbol: AppSymbol?
    var fullWidth: Bool
    let action: () -> Void

    init(_ title: String, symbol: AppSymbol? = nil, fullWidth: Bool = true, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.fullWidth = fullWidth
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let symbol {
                    Image(symbol: symbol).accessibilityHidden(true)
                }
                Text(title)
            }
        }
        .buttonStyle(OutlineButtonStyle(fullWidth: fullWidth))
    }
}

/// The look of `OutlineButton`, for any button label.
struct OutlineButtonStyle: ButtonStyle {
    var fullWidth: Bool = true

    func makeBody(configuration: Configuration) -> some View {
        OutlineButtonBody(configuration: configuration, fullWidth: fullWidth)
    }
}

private struct OutlineButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let fullWidth: Bool
    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .themeFont(.button)
            .multilineTextAlignment(.center)
            .foregroundStyle(isEnabled ? theme.colors.ink : theme.colors.muted)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: 48)
            .background(
                Capsule()
                    .fill(configuration.isPressed ? theme.colors.soft : Color.clear)
            )
            .overlay(Capsule().strokeBorder(theme.colors.fieldBorder, lineWidth: 1.5))
            .contentShape(Capsule())
    }
}

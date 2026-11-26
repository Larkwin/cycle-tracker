import CycleTheme
import SwiftUI

/// The main call to action on a screen (design.md, "Shape and spacing"):
/// fully rounded, full width, at least the theme's primary button height
/// (56 pt), `primaryFill` with `onPrimary` text. It grows with Dynamic Type.
///
/// Disabled, it turns `soft` with `muted` text (a promised contrast pair), so
/// a confirmed or unavailable action stays readable.
///
///     PrimaryButton("Log bleed today", dot: Color(theme.fixed.logButtonDot)) { … }
///     Button("Continue") { … }.buttonStyle(PrimaryButtonStyle())
struct PrimaryButton: View {
    let title: String
    var symbol: AppSymbol?
    /// A small decorative dot before the title, such as the log button's.
    var dot: Color?
    let action: () -> Void

    init(_ title: String, symbol: AppSymbol? = nil, dot: Color? = nil, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.dot = dot
        self.action = action
    }

    @ScaledMetric(relativeTo: .body) private var dotSize: CGFloat = 10

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if let dot {
                    Circle().fill(dot).frame(width: dotSize, height: dotSize).accessibilityHidden(true)
                }
                if let symbol {
                    Image(symbol: symbol).accessibilityHidden(true)
                }
                Text(title)
            }
        }
        .buttonStyle(PrimaryButtonStyle())
    }
}

/// The look of `PrimaryButton`, for any button label.
struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PrimaryButtonBody(configuration: configuration)
    }
}

private struct PrimaryButtonBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .themeFont(.button)
            .multilineTextAlignment(.center)
            .foregroundStyle(isEnabled ? theme.colors.onPrimary : theme.colors.muted)
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: theme.shapes.primaryButtonHeight)
            .background(Capsule().fill(isEnabled ? theme.colors.primaryFill : theme.colors.soft))
            // Pressed feedback is immediate, with no animation (Req 11.8).
            .opacity(configuration.isPressed ? 0.82 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .contentShape(Capsule())
    }
}

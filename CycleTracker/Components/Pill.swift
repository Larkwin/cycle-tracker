import CycleTheme
import SwiftUI

/// A compact fully rounded label, mostly on the hero's `accent` shape:
/// "Early estimate", "27–29 November". Not a control.
///
/// Every style uses a promised contrast pair (Req 11.7):
/// - `.outlineOnAccent`: `onAccentPrimary` text, `onAccent` outline, on `accent`.
/// - `.filledOnAccent`: `accent` text on an `onAccentPrimary` fill, the same pair reversed.
/// - `.soft`: `ink` text on `soft`, for `ground` or `card`.
struct Pill: View {
    enum Style: Hashable, Sendable {
        case outlineOnAccent
        case filledOnAccent
        case soft
    }

    let title: String
    var symbol: AppSymbol?
    var style: Style

    init(_ title: String, symbol: AppSymbol? = nil, style: Style = .outlineOnAccent) {
        self.title = title
        self.symbol = symbol
        self.style = style
    }

    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            if let symbol {
                Image(symbol: symbol).accessibilityHidden(true)
            }
            Text(title)
                .themeFont(.chip)
        }
        .foregroundStyle(foreground)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Capsule().fill(fill))
        .overlay {
            if style == .outlineOnAccent {
                Capsule().strokeBorder(theme.colors.onAccent, lineWidth: 1)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var foreground: Color {
        switch style {
        case .outlineOnAccent: theme.colors.onAccentPrimary
        case .filledOnAccent: theme.colors.accent
        case .soft: theme.colors.ink
        }
    }

    private var fill: Color {
        switch style {
        case .outlineOnAccent: .clear
        case .filledOnAccent: theme.colors.onAccentPrimary
        case .soft: theme.colors.soft
        }
    }
}

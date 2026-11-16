import CycleTheme
import SwiftUI

/// A tappable row that opens another screen: a title, an optional subtitle
/// and a chevron, on a small white card, at least 56 pt high. Today's "Fill
/// in today" is one; Settings rows can be others.
///
///     NavigationRow("Fill in today", subtitle: "Mood, pain, sleep and more") { … }
struct NavigationRow: View {
    let title: String
    var subtitle: String?
    var symbol: AppSymbol?
    let action: () -> Void

    init(_ title: String, subtitle: String? = nil, symbol: AppSymbol? = nil, action: @escaping () -> Void) {
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.action = action
    }

    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                if let symbol {
                    Image(symbol: symbol)
                        .foregroundStyle(theme.colors.ink)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .themeFont(.bodyStrong)
                        .foregroundStyle(theme.colors.ink)
                    if let subtitle {
                        Text(subtitle)
                            .themeFont(.bodySmall)
                            .foregroundStyle(theme.colors.muted)
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(symbol: .forward)
                    .foregroundStyle(theme.colors.muted)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: theme.shapes.smallCardCornerRadius, style: .continuous)
                    .fill(theme.colors.card)
            )
        }
        .buttonStyle(PressableButtonStyle())
    }
}

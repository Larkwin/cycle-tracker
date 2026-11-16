import CycleTheme
import SwiftUI

/// A quiet information panel on the theme's `soft` fill with `ink` text and
/// an optional icon, such as the paused reminder note on Today or the
/// onboarding privacy panel. Information only, never a warning.
///
///     InfoPanel("The “expected soon” reminder is off while paused.", symbol: .info)
struct InfoPanel: View {
    let text: String
    var symbol: AppSymbol?

    init(_ text: String, symbol: AppSymbol? = nil) {
        self.text = text
        self.symbol = symbol
    }

    @Environment(\.theme) private var theme

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if let symbol {
                Image(symbol: symbol).accessibilityHidden(true)
            }
            Text(text)
                .themeFont(.bodySmall)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(theme.colors.ink)
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: theme.shapes.smallCardCornerRadius, style: .continuous)
                .fill(theme.colors.soft)
        )
        .accessibilityElement(children: .combine)
    }
}

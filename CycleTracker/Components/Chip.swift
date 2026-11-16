import CycleTheme
import SwiftUI

/// A small fully rounded label on a white `card` fill with `ink` text, such as
/// "Cycle day 11". Not a control. An optional dot or symbol sits before the
/// text; the dot is decorative, so the text must carry the meaning.
///
///     Chip("Cycle day 11")
///     Chip("Bleed 1–5 Nov", dot: Color(FixedColors.bleed))
///     Chip("Notes", fill: Color(ColorFamily.notes.colors.soft))
struct Chip: View {
    let title: String
    var dot: Color?
    var symbol: AppSymbol?
    /// nil for the theme's `card`. Text stays `ink`, so use a fill that `ink`
    /// passes 4.5:1 on: `card`, `soft` or a family's `soft`.
    var fill: Color?

    init(_ title: String, dot: Color? = nil, symbol: AppSymbol? = nil, fill: Color? = nil) {
        self.title = title
        self.dot = dot
        self.symbol = symbol
        self.fill = fill
    }

    @Environment(\.theme) private var theme
    @ScaledMetric(relativeTo: .subheadline) private var dotSize: CGFloat = 9

    var body: some View {
        HStack(spacing: 8) {
            if let dot {
                Circle().fill(dot).frame(width: dotSize, height: dotSize).accessibilityHidden(true)
            }
            if let symbol {
                Image(symbol: symbol).accessibilityHidden(true)
            }
            Text(title)
                .themeFont(.chip)
        }
        .foregroundStyle(theme.colors.ink)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(minHeight: 36)
        .background(Capsule().fill(fill ?? theme.colors.card))
        .accessibilityElement(children: .combine)
    }
}

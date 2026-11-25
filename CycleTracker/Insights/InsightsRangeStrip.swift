import CycleTheme
import SwiftUI

/// A small, non-interactive strip for the shortest-and-longest card: a line
/// from the user's shortest to their longest counted cycle, a dot at each
/// length their cycles ran, and the two lengths under the ends.
///
/// The scale is the user's own range and nothing else: no axis, no shaded
/// band and no reference values, so it implies no norm (Req 6.3). It is
/// decorative; the card hides it from VoiceOver and its sentence says the
/// range. The screen leaves it out when every counted cycle had the same
/// length, since one dot on a line says nothing more than the figure.
struct InsightsRangeStrip: View {
    /// The counted cycle lengths in days, in any order, repeats included.
    let lengths: [Int]
    let text: InsightsStripText
    let family: ColorFamily

    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    /// Grows with Dynamic Type up to 18 pt, so the dots stay apart.
    @ScaledMetric(relativeTo: .body) private var scaledDot: CGFloat = 12

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            strip
                .frame(height: dotSize + 4)
            HStack {
                endLabel(text.shortest)
                Spacer(minLength: 8)
                endLabel(text.longest)
            }
            Text(text.caption)
                .themeFont(.label)
                .foregroundStyle(theme.colors.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
    }

    private var dotSize: CGFloat { min(scaledDot, 18) }

    private var strip: some View {
        let distinct = Array(Set(lengths)).sorted()
        let shortest = distinct.first ?? 0
        let longest = distinct.last ?? 0
        let colors = theme.fixed[family]
        // The family's `strong` is too dark on the dark `soft` fill, so dark
        // appearance uses its option border, which reaches 3:1 there.
        let dotColor = colorScheme == .dark ? Color(colors.optionBorder.dark) : Color(colors.strong)
        let lineColor = Color(colors.optionBorder).opacity(0.55)
        let ringColor = Color(colors.soft)
        let dot = dotSize
        return Canvas { context, size in
            let radius = dot / 2
            let midY = size.height / 2
            let usable = max(size.width - dot, 0)
            let line = CGRect(x: radius, y: midY - 1.5, width: usable, height: 3)
            context.fill(Path(roundedRect: line, cornerRadius: 1.5), with: .color(lineColor))
            for length in distinct {
                let share = longest > shortest ? CGFloat(length - shortest) / CGFloat(longest - shortest) : 0.5
                let circle = CGRect(x: share * usable, y: midY - radius, width: dot, height: dot)
                // A ring in the card's fill keeps neighbouring dots apart.
                context.fill(Path(ellipseIn: circle.insetBy(dx: -1.5, dy: -1.5)), with: .color(ringColor))
                context.fill(Path(ellipseIn: circle), with: .color(dotColor))
            }
        }
    }

    private func endLabel(_ string: String) -> some View {
        Text(string)
            .themeFont(.label)
            .foregroundStyle(theme.colors.muted)
    }
}

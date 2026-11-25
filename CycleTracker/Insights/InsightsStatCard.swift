import CycleTheme
import SwiftUI

/// One statistic on the Insights screen: a card in a fixed colour family's
/// `soft` fill with its `strong` dot, the title, the figure in the display
/// face, any extra content such as the range strip, and the sentence.
///
/// VoiceOver reads the card as one element, the title then the sentence
/// ("Average cycle length, Your cycles have averaged 28 days."). The figure
/// and the extra content are hidden from it, since the sentence says the
/// same. The figure is text in `ink`, so the number never rests on colour.
struct InsightsStatCard<Extra: View>: View {
    let stat: InsightsStatText
    let family: ColorFamily
    let extra: Extra

    init(_ stat: InsightsStatText, family: ColorFamily, @ViewBuilder extra: () -> Extra) {
        self.stat = stat
        self.family = family
        self.extra = extra()
    }

    @Environment(\.theme) private var theme
    @ScaledMetric(relativeTo: .body) private var dotSize: CGFloat = 10

    var body: some View {
        // Centre the dot on the title's first line, about half a cap height
        // above its baseline.
        let dot = dotSize
        let baselineOffset = dot * 0.55
        Card(fill: Color(theme.fixed[family].soft)) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Circle()
                        .fill(Color(theme.fixed[family].strong))
                        .frame(width: dot, height: dot)
                        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + baselineOffset }
                        .accessibilityHidden(true)
                    Text(stat.title)
                        .themeFont(.bodyStrong)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(stat.figure)
                    .themeFont(.screenTitle)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
                extra
                    .accessibilityHidden(true)
                Text(stat.sentence)
                    .themeFont(.bodySmall)
                    .foregroundStyle(theme.colors.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(theme.colors.ink)
        }
        .accessibilityElement(children: .combine)
    }
}

extension InsightsStatCard where Extra == EmptyView {
    init(_ stat: InsightsStatText, family: ColorFamily) {
        self.init(stat, family: family) { EmptyView() }
    }
}

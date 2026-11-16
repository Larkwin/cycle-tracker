import CycleCore
import CycleFeatures
import CycleTheme
import SwiftUI

/// The Insights screen for one `InsightsContent` value (design.md, `insights(from:)`;
/// Req 6.1, 6.3, 6.4, 6.5). The design has no layout for it yet, so this
/// follows the Dusk visual system and stays plain.
///
/// - Fewer than three full cycles: a white card with the insights icon,
///   "Insights appear after three full cycles", a pill with "N more cycles
///   needed" and what a full cycle is, then a panel saying which cycles count.
/// - Three or more: "Based on N full cycles.", then a card for each
///   statistic. The two cycle cards use the fixed "Cycle phase and
///   prediction" colours and the bleed card the flow colours, so they read
///   like the daily entry's tracker cards. The shortest-and-longest card has
///   a small strip with a dot at each length the counted cycles ran, left
///   out when they all ran the same length. The panel on what counts closes
///   the screen.
///
/// Each card reads as one element with a full sentence. Text scales with
/// Dynamic Type and the screen scrolls. Moving between the two states fades
/// with the `.fade` token, which is instant with Reduce Motion.
///
/// There are no controls and no navigation. The tracker-position insight
/// (Req 6.2) is deferred and not shown.
struct InsightsView: View {
    let content: InsightsContent?
    /// false lays the screen out without its scroll view, for `ImageRenderer`,
    /// which cannot draw scroll views.
    var scrolls = true

    @Environment(\.theme) private var theme

    var body: some View {
        let text = InsightsText(content: content)
        scrollContainer {
            VStack(alignment: .leading, spacing: 16) {
                ScreenHeader(title: text.title)
                sections(text)
            }
            .padding(.horizontal, theme.shapes.screenPadding)
            .padding(.top, 8)
            .padding(.bottom, 24)
            .themedAnimation(.fade, value: text)
        }
        .background(theme.colors.ground.ignoresSafeArea())
    }

    @ViewBuilder
    private func scrollContainer<Inner: View>(@ViewBuilder _ inner: () -> Inner) -> some View {
        if scrolls {
            ScrollView { inner() }
                .scrollBounceBehavior(.basedOnSize)
        } else {
            inner().frame(maxHeight: .infinity, alignment: .top)
        }
    }

    @ViewBuilder
    private func sections(_ text: InsightsText) -> some View {
        switch text.body {
        case .loading:
            EmptyView()

        case .notYet(let title, let remaining, let explanation):
            InsightsNotYetCard(title: title, remaining: remaining, explanation: explanation)
            InfoPanel(text.whatCounts, symbol: .info)

        case .ready(let basis, let averageCycle, let range, let strip, let averageBleed):
            Text(basis)
                .themeFont(.bodySmall)
                .foregroundStyle(theme.colors.muted)
                .fixedSize(horizontal: false, vertical: true)
            InsightsStatCard(averageCycle, family: .cyclePhase)
            InsightsStatCard(range, family: .cyclePhase) {
                if let strip {
                    InsightsRangeStrip(lengths: content?.cycleLengths ?? [], text: strip, family: .cyclePhase)
                }
            }
            InsightsStatCard(averageBleed, family: .flow)
            InfoPanel(text.whatCounts, symbol: .info)
        }
    }
}

/// The card shown until three full cycles are counted (Req 6.5). Information
/// only: no warning colour, no progress pressure. VoiceOver reads it as one
/// element.
struct InsightsNotYetCard: View {
    let title: String
    let remaining: String
    let explanation: String

    @Environment(\.theme) private var theme
    @ScaledMetric(relativeTo: .title3) private var badgeSize: CGFloat = 48

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Image(symbol: .insights)
                    .font(.system(.title3, weight: .semibold))
                    .foregroundStyle(theme.colors.ink)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .frame(width: min(badgeSize, 64), height: min(badgeSize, 64))
                    .background(Circle().fill(theme.colors.soft))
                    .accessibilityHidden(true)
                Text(title)
                    .themeFont(.sectionTitle)
                    .foregroundStyle(theme.colors.ink)
                    .fixedSize(horizontal: false, vertical: true)
                // Looks like `Pill(.soft)` at the default size; the fixed
                // radius keeps wrapped lines clear of the corners at large
                // text sizes, where a capsule would clip into them.
                Text(remaining)
                    .themeFont(.chip)
                    .foregroundStyle(theme.colors.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(theme.colors.soft))
                Text(explanation)
                    .themeFont(.bodySmall)
                    .foregroundStyle(theme.colors.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

import CycleTheme
import SwiftUI

/// One tracker card on the daily entry (design.md, "Daily entry"): the
/// tracker's fixed `soft` fill, a `strong` dot, the title with an optional
/// note such as "Pick any", and "Saved" after each save, which VoiceOver
/// announces. A failed save shows "Couldn't save, try again" under the
/// content. It matches Today's flow card.
struct EntryCard<Content: View>: View {
    let title: String
    var subtitle: String?
    let family: ColorFamily
    /// Changes after each successful save on this card.
    let savedCount: Int
    var failed = false
    let text: DailyEntryText
    let content: Content

    init(title: String, subtitle: String? = nil, family: ColorFamily, savedCount: Int, failed: Bool = false,
         text: DailyEntryText, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.family = family
        self.savedCount = savedCount
        self.failed = failed
        self.text = text
        self.content = content()
    }

    @Environment(\.theme) private var theme
    @ScaledMetric(relativeTo: .body) private var dotSize: CGFloat = 10

    var body: some View {
        let colors = theme.fixed[family]
        Card(fill: Color(colors.soft), padding: 18) {
            VStack(alignment: .leading, spacing: 12) {
                // "Saved" sits after the title when both fit on one line,
                // and under it at large text sizes, so the title never
                // breaks inside a word.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 10) {
                        titleLine(colors)
                        saved
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        titleLine(colors)
                        saved
                    }
                }
                content
                if failed {
                    Label(text(.commonSaveFailed), symbol: .info)
                        .themeFont(.bodySmall)
                        .foregroundStyle(theme.colors.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .foregroundStyle(theme.colors.ink)
        }
        .accessibilityElement(children: .contain)
    }

    private func titleLine(_ colors: FamilyColors) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Circle()
                .fill(Color(colors.strong))
                .frame(width: dotSize, height: dotSize)
                .accessibilityHidden(true)
            heading
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var saved: some View {
        SavedIndicator(text(.commonSaved), trigger: savedCount)
    }

    /// "Mood · Pick any" on one line when it fits, else on two. VoiceOver
    /// reads it as one heading: "Mood, Pick any".
    private var heading: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 8) { headingParts }
            VStack(alignment: .leading, spacing: 2) { headingParts }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private var headingParts: some View {
        Text(title)
            .themeFont(.bodyStrong)
            .fixedSize(horizontal: false, vertical: true)
        if let subtitle {
            Text(subtitle)
                .themeFont(.label)
                .foregroundStyle(theme.colors.muted)
        }
    }
}

import CycleTheme
import SwiftUI

/// The one-time "Pause predictions?" card (Req 7.7, 7.8). By the time it
/// shows, `TodayViewModel` has already stored the offer as consumed, so "Not
/// now", leaving the screen and closing the app all count as declined.
struct TodayPauseOfferCard: View {
    let text: TodayText
    let onAccept: () -> Void
    let onDecline: () -> Void

    @Environment(\.theme) private var theme

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Text(text(.todayOfferTitle))
                    .themeFont(.sectionTitle)
                    .accessibilityAddTraits(.isHeader)
                Text(text(.todayOfferBody))
                    .themeFont(.bodySmall)
                    .foregroundStyle(theme.colors.muted)
                    .fixedSize(horizontal: false, vertical: true)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        PrimaryButton(text(.todayOfferAccept), action: onAccept)
                            .fixedSize(horizontal: true, vertical: false)
                        OutlineButton(text(.todayOfferDecline), action: onDecline)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(spacing: 10) {
                        PrimaryButton(text(.todayOfferAccept), action: onAccept)
                        OutlineButton(text(.todayOfferDecline), action: onDecline)
                    }
                }
                Text(text(.todayOfferFootnote))
                    .themeFont(.label)
                    .foregroundStyle(theme.colors.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

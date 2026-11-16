import CycleCore
import CycleFeatures
import CycleTheme
import SwiftUI

/// The hero blob for each Today state (design.md, "Today states"). Its
/// content cross-fades when the state changes, and the blob pulses when today
/// is logged or unlogged, both with the `.logConfirmation` token.
struct TodayHero: View {
    let content: TodayContent
    let text: TodayText

    @Environment(\.theme) private var theme

    var body: some View {
        HeroBlob(pulse: content.isTodayLogged, minHeight: isOffer ? 0 : 250, verticalPadding: isOffer ? 24 : 40) {
            ZStack {
                stateContent
                    .id(content.state)
                    .transition(.opacity)
            }
            .frame(maxWidth: .infinity)
            .themedAnimation(.logConfirmation, value: content.state)
        }
    }

    /// The offer shares the screen with its card, so its hero is shorter and
    /// the log button still shows without scrolling (Req 11.1).
    private var isOffer: Bool {
        if case .pauseOffer = content.state { return true }
        return false
    }

    @ViewBuilder private var stateContent: some View {
        switch content.state {
        case .noPrediction:
            VStack(spacing: 12) {
                Text(text(.todayNoPredictionTitle))
                    .themeFont(.heroSubline)
                Text(text(.todayNoPredictionBody))
                    .themeFont(.bodySmall)
                    .foregroundStyle(theme.colors.onAccent)
            }
            .fixedSize(horizontal: false, vertical: true)

        case .estimate(let estimate):
            VStack(spacing: 4) {
                if estimate.early || estimate.irregular {
                    // Near the top the blob is narrower, so the pills wrap
                    // onto two lines before they reach its edge.
                    WrapLayout(spacing: 6, lineSpacing: 6, alignment: .center) {
                        if estimate.early { Pill(text(.todayEarlyPill)) }
                        if estimate.irregular { Pill(text(.todayIrregularPill)) }
                    }
                    .frame(maxWidth: 270)
                    .padding(.top, 14)
                    .padding(.bottom, 6)
                }
                lead(text(.todayHeroLead))
                bigNumber(text.numberRange(estimate.daysAway))
                Text(text(.todayHeroDaysAway))
                    .themeFont(.heroSubline)
                Pill(text.range(estimate.range, .long), style: .filledOnAccent)
                    .padding(.top, 10)
            }

        case .logged(let logged):
            VStack(spacing: 4) {
                lead(text(.todayLoggedTitle))
                Text(text(.todayDayNumber, [.day: text.number(logged.cycleDay)]))
                    .themeFont(.heroNumberCompact)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                if let next = logged.nextRange {
                    Pill(text(.todayNextAroundPill, [.dates: text.range(next, .short)]), style: .filledOnAccent)
                        .padding(.top, 10)
                }
            }

        case .later(let later):
            VStack(spacing: 4) {
                lead(text(.todayLaterDayLabel))
                bigNumber(text.number(later.cycleDay))
                Text(text(.todayLaterTitle))
                    .themeFont(.heroSubline)
                Text(text.laterBody(later))
                    .themeFont(.bodySmall)
                    .foregroundStyle(theme.colors.onAccent)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
            }

        case .laterHidden(let cycleDay):
            VStack(spacing: 4) {
                lead(text(.todayLaterDayLabel))
                bigNumber(text.number(cycleDay))
                Text(text(.todayLaterHiddenSubline))
                    .themeFont(.heroSubline)
            }

        case .paused:
            VStack(spacing: 10) {
                Image(symbol: .pause)
                    .font(.system(.largeTitle))
                    .accessibilityHidden(true)
                Text(text(.todayPausedTitle))
                    .themeFont(.heroSubline)
                Text(text(.todayPausedBody))
                    .themeFont(.bodySmall)
                    .foregroundStyle(theme.colors.onAccent)
            }
            .fixedSize(horizontal: false, vertical: true)

        case .pauseOffer(let days):
            VStack(spacing: 2) {
                lead(text(.todayLaterDayLabel))
                bigNumber(text.number(days))
                Text(text(.todayOfferDaysLabel))
                    .themeFont(.bodyStrong)
                    .foregroundStyle(theme.colors.onAccent)
            }
        }
    }

    private func lead(_ string: String) -> some View {
        Text(string)
            .themeFont(.bodyStrong)
            .foregroundStyle(theme.colors.onAccent)
    }

    private func bigNumber(_ string: String) -> some View {
        Text(string)
            .themeFont(.heroNumber)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
    }
}

import CycleCore
import CycleFeatures
import CycleTheme
import SwiftUI

/// Welcome (design.md, artboard "1 · Welcome"; Req 1.1, 1.6, 9.9): the hero
/// blob with the three calendar marks and the app name, the heading, the
/// no-account promise, "Get started", and the link to the privacy summary.
///
/// There is no account step anywhere in the flow (Req 1.6).
struct OnboardingWelcomeView: View {
    let text: OnboardingText
    let onGetStarted: () -> Void
    let onShowPrivacy: () -> Void

    @Environment(\.theme) private var theme

    var body: some View {
        OnboardingScreen {
            VStack(alignment: .leading, spacing: 20) {
                HeroBlob(minHeight: 280, verticalPadding: 44) {
                    VStack(spacing: 18) {
                        OnboardingCalendarMarks()
                        Text(text(.welcomeAppName))
                            .themeFont(.screenTitle)
                    }
                }
                .padding(.top, 20)
                .padding(.bottom, 8)
                OnboardingHeading(title: text(.welcomeHeading), message: text(.welcomeBody))
            }
        } actions: {
            PrimaryButton(text(.welcomeGetStarted), action: onGetStarted)
            OnboardingLinkButton(text(.welcomePrivacyLink), symbol: .privacy, action: onShowPrivacy)
        }
    }
}

/// The three calendar marks on the Welcome hero, drawn as on the calendar
/// (Req 5.2): a filled circle in the bleed colour for a logged day, a dashed
/// ring for a predicted day, and a small square for other entries. Here
/// they are decoration only, so VoiceOver skips them.
struct OnboardingCalendarMarks: View {
    @Environment(\.theme) private var theme
    @ScaledMetric(relativeTo: .title) private var scaledSize: CGFloat = 36

    /// Grows a little with the text, but never wider than the hero.
    private var size: CGFloat { min(scaledSize, 48) }

    var body: some View {
        HStack(spacing: size * 0.5) {
            Circle()
                .fill(Color(FixedColors.bleed))
                .overlay(Circle().strokeBorder(theme.colors.onAccentPrimary, lineWidth: 2))
                .frame(width: size, height: size)
            Circle()
                .strokeBorder(theme.colors.onAccentPrimary, style: StrokeStyle(lineWidth: 2.5, dash: [4, 3.5]))
                .frame(width: size, height: size)
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(theme.colors.onAccent)
                .frame(width: size * 0.36, height: size * 0.36)
                .frame(width: size, height: size)
        }
        .accessibilityHidden(true)
    }
}

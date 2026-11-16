import CycleCore
import CycleTheme
import SwiftUI

/// Shown when the app's data can't be opened at launch, usually because the
/// phone is locked and the Keychain can't be read (task 10.1; design.md,
/// error handling). A missing key would start fresh; this is not that, so
/// nothing is deleted and nothing is shown.
///
/// It is neutral like the lock screen: fixed copy in the default theme, no
/// data, nothing that says what the app is for. "Try again" retries at once,
/// and the app also retries by itself when it comes back to the foreground.
struct StartupUnavailableView: View {
    let onTryAgain: () -> Void

    @Environment(\.theme) private var theme
    @ScaledMetric(relativeTo: .largeTitle) private var iconSize: CGFloat = 34

    private func text(_ copy: Copy) -> String { render(copy, lexicon: Lexicon()) }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Spacer(minLength: 48)
                Image(symbol: .lock)
                    .font(.system(size: iconSize * 0.75, weight: .regular))
                    .foregroundStyle(theme.colors.ink)
                    .frame(width: iconSize * 2, height: iconSize * 2)
                    .background(Circle().fill(theme.colors.soft))
                    .accessibilityHidden(true)
                VStack(spacing: 12) {
                    Text(text(.startupUnavailableTitle))
                        .themeFont(.screenTitle)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text(text(.startupUnavailableBody))
                        .themeFont(.body)
                        .foregroundStyle(theme.colors.muted)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: 520)
                OutlineButton(text(.startupTryAgain), symbol: .refresh, action: onTryAgain)
                    .frame(maxWidth: 520)
                    .padding(.top, 8)
                Spacer(minLength: 24)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, theme.shapes.screenPadding + 8)
            .padding(.vertical, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(theme.colors.ground.ignoresSafeArea())
        .foregroundStyle(theme.colors.ink)
    }
}

#Preview("Startup unavailable") {
    StartupUnavailableView(onTryAgain: {})
        .cycleTheme(.default)
}

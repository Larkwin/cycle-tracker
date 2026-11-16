import CycleTheme
import SwiftUI

/// The top of each question screen (design.md, "Your word"): a back button,
/// "Step N of 3" and a three-part bar filled up to this step in `accent` on a
/// `soft` track.
///
/// VoiceOver reads the indicator as one element, "Step 1 of 3", and moves to
/// it when the screen appears, so a new step is announced. The bar itself is
/// decorative.
struct OnboardingStepHeader: View {
    let number: Int
    let total: Int
    let text: OnboardingText
    let onBack: () -> Void

    @Environment(\.theme) private var theme
    @AccessibilityFocusState private var isIndicatorFocused: Bool
    @ScaledMetric(relativeTo: .footnote) private var barHeight: CGFloat = 6
    @ScaledMetric(relativeTo: .body) private var scaledBackSize: CGFloat = 44

    /// 44 pt at the default size, growing with the text up to 64 pt.
    private var backSize: CGFloat { min(max(scaledBackSize, 44), 64) }

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Button(action: onBack) {
                Image(symbol: .back)
                    .font(.system(size: backSize * 0.4, weight: .semibold))
                    .foregroundStyle(theme.colors.ink)
                    .frame(width: backSize, height: backSize)
                    .background(Circle().fill(theme.colors.card))
                    .contentShape(Circle())
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityLabel(text(.commonBack))

            VStack(alignment: .leading, spacing: 8) {
                Text(text.step(number, of: total))
                    .themeFont(.label)
                    .foregroundStyle(theme.colors.muted)
                HStack(spacing: 6) {
                    ForEach(1...total, id: \.self) { part in
                        Capsule()
                            .fill(part <= number ? theme.colors.accent : theme.colors.soft)
                            .frame(height: barHeight)
                    }
                }
                .accessibilityHidden(true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityFocused($isIndicatorFocused)
        }
        .task {
            // After the screen swap settles, so VoiceOver lands here.
            try? await Task.sleep(for: .milliseconds(150))
            isIndicatorFocused = true
        }
    }
}

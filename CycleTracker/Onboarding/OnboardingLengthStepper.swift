import CycleTheme
import SwiftUI

/// The − / + stepper for the typical cycle length (design.md, "Your cycle"):
/// two round buttons on either side of "28 days". At accessibility text
/// sizes the value sits above the buttons, so it never gets squeezed.
///
/// VoiceOver and Voice Control get three elements: "One day shorter" and
/// "One day longer" buttons, and the value, which is also adjustable with a
/// swipe up or down. Each change gives a selection haptic. Disabled, as with
/// "I'm not sure" on, nothing responds.
struct OnboardingLengthStepper: View {
    let value: Int
    let text: OnboardingText
    let canShorten: Bool
    let canLengthen: Bool
    let onShorten: () -> Void
    let onLengthen: () -> Void

    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var scaledButtonSize: CGFloat = 48

    private var buttonSize: CGFloat { min(scaledButtonSize, 72) }

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(spacing: 12) {
                    valueText
                    HStack {
                        shortenButton
                        Spacer(minLength: 12)
                        lengthenButton
                    }
                }
            } else {
                HStack(spacing: 12) {
                    shortenButton
                    valueText
                    lengthenButton
                }
            }
        }
        .foregroundStyle(theme.colors.ink)
        .sensoryFeedback(.selection, trigger: value)
    }

    private var valueText: some View {
        Text(text.days(value))
            .themeFont(.sectionTitle)
            .monospacedDigit()
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
            // One element the size of the frame, so the adjustable area is not
            // only the glyphs.
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.updatesFrequently)
            .accessibilityAdjustableAction { direction in
                guard isEnabled else { return }
                switch direction {
                case .increment: if canLengthen { onLengthen() }
                case .decrement: if canShorten { onShorten() }
                @unknown default: break
                }
            }
    }

    private var shortenButton: some View {
        stepButton(.subtract, label: text(.cycleLengthShorter), enabled: canShorten, action: onShorten)
    }

    private var lengthenButton: some View {
        stepButton(.add, label: text(.cycleLengthLonger), enabled: canLengthen, action: onLengthen)
    }

    private func stepButton(_ symbol: AppSymbol, label: String, enabled: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(symbol: symbol)
                .font(.system(size: buttonSize * 0.42, weight: .semibold))
                .frame(width: buttonSize, height: buttonSize)
                .background(Circle().fill(theme.colors.card))
                .overlay(Circle().strokeBorder(theme.colors.fieldBorder, lineWidth: 1.5))
                .contentShape(Circle())
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .accessibilityLabel(label)
    }
}

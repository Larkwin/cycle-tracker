import CycleStore
import CycleTheme
import SwiftUI

// The passcode keypad, shared by the lock screen and the set, change and
// turn-off flows (task 8.11; Req 9.4, 11.5, 11.7, 11.8).

/// The app's passcode: exactly four digits, typed on the keypad.
///
/// Decision: a fixed four-digit code on a number pad, checked as soon as the
/// fourth digit is typed.
/// - `AppLock` keeps only a PBKDF2 hash, so the lock screen cannot know how
///   long a passcode is. A fixed length lets the pad check on the last digit
///   with no extra "OK" tap. Checking at every length from four up instead is
///   not possible, because each check counts as an attempt.
/// - Four is `PasscodeHasher.minimumLength` and the usual length for app
///   passcodes. With the escalating delay (four free tries, then 1, 5 and 15
///   minutes, then an hour per try) guessing all 10,000 codes takes over a year.
/// - Digits only, so there is no keyboard, nothing to autocorrect, and the dots
///   can say "2 of 4 digits entered".
///
/// Changing `length` would lock out everyone whose passcode has the old
/// length, unless the length is first stored with the passcode.
enum PasscodeFormat {
    static let length = 4
}

/// The digits typed so far. Its description never shows them.
struct PasscodeBuffer: Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    private(set) var digits = ""

    var count: Int { digits.count }
    var isEmpty: Bool { digits.isEmpty }
    var isComplete: Bool { digits.count == PasscodeFormat.length }

    /// Adds a digit. False when the buffer is full or `digit` is not 0 to 9.
    @discardableResult
    mutating func append(_ digit: Int) -> Bool {
        guard (0...9).contains(digit), !isComplete else { return false }
        digits.append(String(digit))
        return true
    }

    mutating func deleteBackward() {
        if !digits.isEmpty {
            digits.removeLast()
        }
    }

    mutating func clear() {
        digits = ""
    }

    var description: String { "PasscodeBuffer(\(count) of \(PasscodeFormat.length), redacted)" }
    var debugDescription: String { description }
}

/// The biometric key in the keypad's bottom-left corner.
struct PasscodeBiometricKey {
    let kind: BiometryKind
    let action: () -> Void

    var symbol: AppSymbol {
        switch kind {
        case .faceID: .biometrics
        case .touchID: .touchID
        case .opticID: .opticID
        }
    }
}

/// A title, optional help, the dots, a feedback line and the keypad.
///
/// Presentational only: the caller owns the digits and decides what a full
/// entry does. It shows how many digits there are, never which.
struct PasscodeEntryView: View {
    let title: String
    var subtitle: String?
    var message: PasscodeMessage?
    let enteredCount: Int
    /// Digit keys work. Off while waiting after wrong passcodes or checking.
    let isInputEnabled: Bool
    /// Bumped on each wrong entry or mismatch: shakes the dots (unless Reduce
    /// Motion is on) and plays the error haptic.
    var wrongEntries: Int = 0
    var biometricKey: PasscodeBiometricKey?
    let onDigit: (Int) -> Void
    let onDelete: () -> Void

    @Environment(\.theme) private var theme
    @ScaledMetric(relativeTo: .largeTitle) private var markSize: CGFloat = 64
    @ScaledMetric(relativeTo: .body) private var messageHeight: CGFloat = 48

    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView {
                content
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.colors.ground.ignoresSafeArea())
        .sensoryFeedback(.error, trigger: wrongEntries)
    }

    private var content: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 24)
            mark
                .padding(.bottom, 20)
            Text(title)
                .themeFont(.screenTitle)
                .foregroundStyle(theme.colors.ink)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let subtitle {
                Text(subtitle)
                    .themeFont(.bodySmall)
                    .foregroundStyle(theme.colors.muted)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
            }
            PasscodeDots(count: enteredCount, length: PasscodeFormat.length, wrongEntries: wrongEntries)
                .padding(.top, 28)
            feedback
                .padding(.top, 16)
            Spacer(minLength: 24)
            PasscodeKeypad(isEnabled: isInputEnabled, canDelete: isInputEnabled && enteredCount > 0,
                           biometricKey: biometricKey, onDigit: onDigit, onDelete: onDelete)
            Spacer(minLength: 16)
        }
        .padding(.horizontal, theme.shapes.screenPadding)
        .frame(maxWidth: .infinity)
    }

    /// A plain lock in a circle: says "locked" and nothing about the app.
    private var mark: some View {
        Image(symbol: .lock)
            .font(.system(size: markSize * 0.42, weight: .semibold))
            .foregroundStyle(theme.colors.onAccentPrimary)
            .frame(width: markSize, height: markSize)
            .background(Circle().fill(theme.colors.accent))
            .accessibilityHidden(true)
    }

    private var feedback: some View {
        Text(message?.text ?? " ")
            .themeFont(.body)
            .foregroundStyle(theme.colors.ink)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            // Reserves about two lines so the keypad does not jump when a
            // message appears; capped so the largest text sizes don't leave
            // a gap. A longer message still grows the line.
            .frame(maxWidth: .infinity, minHeight: min(messageHeight, 72), alignment: .top)
            .opacity(message == nil ? 0 : 1)
            .accessibilityHidden(message == nil)
            .accessibilityLabel(message?.spokenText ?? "")
            .accessibilityAddTraits(message?.isCountdown == true ? .updatesFrequently : [])
            .monospacedDigit()
    }
}

/// One dot per digit: filled for each digit typed, outlined for the rest.
struct PasscodeDots: View {
    let count: Int
    let length: Int
    var wrongEntries: Int = 0

    @Environment(\.theme) private var theme
    @Environment(\.motionPolicy) private var motion
    @ScaledMetric(relativeTo: .title) private var size: CGFloat = 16

    var body: some View {
        HStack(spacing: size * 1.25) {
            ForEach(0..<length, id: \.self) { index in
                Circle()
                    .fill(index < count ? theme.colors.ink : Color.clear)
                    .overlay(Circle().strokeBorder(theme.colors.ink, lineWidth: 1.5))
                    .frame(width: size, height: size)
            }
        }
        .animation(motion.animation(.shake)) { content in
            content.modifier(PasscodeShakeEffect(travel: CGFloat(wrongEntries)))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(LockText.digitsEntered(count, of: length))
    }
}

/// Moves side to side three times as `travel` goes from one whole number to
/// the next. At whole numbers it is at rest, so an instant change (Reduce
/// Motion) does not move at all.
struct PasscodeShakeEffect: GeometryEffect {
    var travel: CGFloat

    var animatableData: CGFloat {
        get { travel }
        set { travel = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 10 * sin(travel * .pi * 6), y: 0))
    }
}

/// Digits 1 to 9 and 0, with the biometric key bottom left and delete bottom
/// right. Keys are at least 44 × 44 pt at every text size.
struct PasscodeKeypad: View {
    let isEnabled: Bool
    let canDelete: Bool
    var biometricKey: PasscodeBiometricKey?
    let onDigit: (Int) -> Void
    let onDelete: () -> Void

    @Environment(\.theme) private var theme
    /// Grows with Dynamic Type up to a size where three keys still fit across
    /// a small phone. Larger text shrinks to fit, and a long press shows the
    /// large content viewer.
    @ScaledMetric(relativeTo: .largeTitle) private var scaledKeySize: CGFloat = 76
    @State private var taps = 0

    private var keySize: CGFloat {
        min(max(scaledKeySize, ThemeShapes.minimumTouchTarget), 92)
    }

    private static let rows = [[1, 2, 3], [4, 5, 6], [7, 8, 9]]

    var body: some View {
        Grid(horizontalSpacing: 28, verticalSpacing: 16) {
            ForEach(Self.rows, id: \.self) { row in
                GridRow {
                    ForEach(row, id: \.self) { digitKey($0) }
                }
            }
            GridRow {
                biometricSlot
                digitKey(0)
                deleteKey
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: taps)
    }

    private func digitKey(_ digit: Int) -> some View {
        Button {
            taps += 1
            onDigit(digit)
        } label: {
            Text(String(digit))
                .themeFont(.code)
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .frame(width: keySize, height: keySize)
        }
        .buttonStyle(PasscodeKeyStyle(filled: true, size: keySize))
        .disabled(!isEnabled)
        .accessibilityLabel(String(digit))
        .accessibilityShowsLargeContentViewer {
            Text(String(digit))
        }
    }

    @ViewBuilder
    private var biometricSlot: some View {
        if let biometricKey {
            Button {
                taps += 1
                biometricKey.action()
            } label: {
                Image(symbol: biometricKey.symbol)
                    .font(.system(size: keySize * 0.4, weight: .regular))
                    .frame(width: keySize, height: keySize)
            }
            .buttonStyle(PasscodeKeyStyle(filled: false, size: keySize))
            .accessibilityLabel(LockText.unlock(with: biometricKey.kind))
            .accessibilityShowsLargeContentViewer {
                Label(LockText.unlock(with: biometricKey.kind), symbol: biometricKey.symbol)
            }
        } else {
            Color.clear
                .frame(width: keySize, height: keySize)
                .accessibilityHidden(true)
        }
    }

    private var deleteKey: some View {
        Button {
            taps += 1
            onDelete()
        } label: {
            Image(symbol: .deleteBackward)
                .font(.system(size: keySize * 0.32, weight: .regular))
                .frame(width: keySize, height: keySize)
        }
        .buttonStyle(PasscodeKeyStyle(filled: false, size: keySize))
        .disabled(!canDelete)
        .opacity(canDelete ? 1 : 0)
        .accessibilityHidden(!canDelete)
        .accessibilityLabel(LockText.string(.lockDelete))
        .accessibilityShowsLargeContentViewer {
            Label(LockText.string(.lockDelete), symbol: .deleteBackward)
        }
    }
}

/// A round key. Filled keys are white cards with a 3:1 border; the biometric
/// and delete keys are bare icons. Pressing fills the key with `soft` at once,
/// so every tap shows inside 100 ms (Req 11.8).
struct PasscodeKeyStyle: ButtonStyle {
    let filled: Bool
    let size: CGFloat

    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(filled ? theme.colors.ink : theme.colors.link)
            .background {
                Circle()
                    .fill(fill(pressed: configuration.isPressed))
                    .overlay {
                        if filled {
                            Circle().strokeBorder(theme.colors.fieldBorder, lineWidth: 1)
                        }
                    }
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
            .opacity(isEnabled ? 1 : 0.4)
    }

    private func fill(pressed: Bool) -> Color {
        if pressed { return theme.colors.soft }
        return filled ? theme.colors.card : Color.clear
    }
}

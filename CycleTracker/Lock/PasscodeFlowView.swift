import CycleCore
import CycleStore
import CycleTheme
import SwiftUI

/// Set, change or turn off the passcode (task 8.11). Settings (task 8.10)
/// presents it from the App lock row, usually as a sheet:
///
/// ```swift
/// .sheet(isPresented: $choosingPasscode) {
///     PasscodeFlowView(lock: lock, purpose: .set,
///                      onCancel: { choosingPasscode = false },
///                      onFinish: { _ in choosingPasscode = false })
/// }
/// ```
///
/// `onFinish` runs once, after the passcode is saved (`.saved`) or the lock is
/// off (`.turnedOff`); read `lock.isEnabled` for the new state. With
/// `onCancel` the flow shows a Cancel button. Cancel and swipe-to-dismiss are
/// both off while a passcode is being checked or saved, so nothing is saved
/// after the flow has gone.
struct PasscodeFlowView: View {
    @State private var model: PasscodeFlowModel
    private let onCancel: (() -> Void)?
    private let onFinish: (PasscodeFlowModel.Outcome) -> Void

    @Environment(\.theme) private var theme

    init(lock: AppLock, purpose: PasscodeFlowModel.Purpose,
         onCancel: (() -> Void)? = nil,
         onFinish: @escaping (PasscodeFlowModel.Outcome) -> Void) {
        _model = State(initialValue: PasscodeFlowModel(lock: lock, purpose: purpose))
        self.onCancel = onCancel
        self.onFinish = onFinish
    }

    /// For previews and tests that need the model in a given state.
    init(model: PasscodeFlowModel, onCancel: (() -> Void)? = nil,
         onFinish: @escaping (PasscodeFlowModel.Outcome) -> Void = { _ in }) {
        _model = State(initialValue: model)
        self.onCancel = onCancel
        self.onFinish = onFinish
    }

    var body: some View {
        VStack(spacing: 0) {
            if let onCancel {
                HStack {
                    Button(LockText.string(.commonCancel), action: onCancel)
                        .themeFont(.button)
                        .foregroundStyle(theme.colors.link)
                        .frame(minWidth: ThemeShapes.minimumTouchTarget, minHeight: ThemeShapes.minimumTouchTarget)
                        .contentShape(Rectangle())
                        .disabled(!model.canCancel)
                    Spacer()
                }
                .padding(.horizontal, theme.shapes.screenPadding - 4)
                .padding(.top, 8)
            }
            PasscodeEntryView(
                title: model.title,
                subtitle: model.subtitle,
                message: model.message,
                enteredCount: model.passcode.count,
                isInputEnabled: model.canEnterDigits,
                wrongEntries: model.wrongEntries,
                onDigit: { model.enterDigit($0) },
                onDelete: { model.deleteBackward() }
            )
            // Each step is a fresh screen for VoiceOver and for the dots.
            .id(model.step)
        }
        .background(theme.colors.ground.ignoresSafeArea())
        .interactiveDismissDisabled(!model.canCancel)
        .sensoryFeedback(.success, trigger: model.outcome) { _, new in new != nil }
        .onChange(of: model.outcome) { _, outcome in
            if let outcome {
                onFinish(outcome)
            }
        }
        .onAppear { model.refreshRetryDelay() }
        .task(id: model.isWaiting) {
            await model.runCountdown()
        }
    }
}

#if DEBUG
#Preview("Set: choose") {
    UnlockedLockPreviewHost(hasPasscode: false) { lock in
        PasscodeFlowView(lock: lock, purpose: .set, onCancel: {}, onFinish: { _ in })
    }
}

#Preview("Change: current") {
    UnlockedLockPreviewHost(hasPasscode: true) { lock in
        PasscodeFlowView(lock: lock, purpose: .change, onCancel: {}, onFinish: { _ in })
    }
}

#Preview("Turn off") {
    UnlockedLockPreviewHost(hasPasscode: true) { lock in
        PasscodeFlowView(lock: lock, purpose: .turnOff, onCancel: {}, onFinish: { _ in })
    }
}
#endif

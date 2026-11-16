import CycleStore
import CycleTheme
import SwiftUI

/// The lock screen (task 8.11; Req 9.4, 9.5). `AppLockGate` shows it while the
/// app is locked.
///
/// It is built from the `AppLock` alone and shows a lock mark, "Enter your
/// passcode", the dots, one line of feedback and the keypad. Nothing on it
/// names the app's purpose, the user, their data or their Circle.
struct LockScreenView: View {
    @State private var model: LockScreenModel
    @Environment(\.scenePhase) private var scenePhase

    init(lock: AppLock) {
        _model = State(initialValue: LockScreenModel(lock: lock))
    }

    /// For previews and tests that need the model in a given state.
    init(model: LockScreenModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        PasscodeEntryView(
            title: LockText.string(.lockTitle),
            message: model.message,
            enteredCount: model.passcode.count,
            isInputEnabled: model.canEnterDigits,
            wrongEntries: model.wrongEntries,
            biometricKey: model.biometricKind.map { kind in
                PasscodeBiometricKey(kind: kind) {
                    Task { await model.useBiometrics() }
                }
            },
            onDigit: { model.enterDigit($0) },
            onDelete: { model.deleteBackward() }
        )
        .onChange(of: scenePhase, initial: true) { _, phase in
            model.scenePhaseChanged(to: LockScenePhase(phase))
        }
        .task(id: model.isWaiting) {
            await model.runCountdown()
        }
    }
}

#if DEBUG
#Preview("Lock screen") {
    LockPreviewHost(.empty) { LockScreenView(model: $0) }
}

#Preview("Partly entered") {
    LockPreviewHost(.partlyEntered) { LockScreenView(model: $0) }
}

#Preview("Wrong passcode") {
    LockPreviewHost(.wrong) { LockScreenView(model: $0) }
}

#Preview("Waiting") {
    LockPreviewHost(.waiting) { LockScreenView(model: $0) }
}

#Preview("Touch ID, dark") {
    LockPreviewHost(.empty, biometrics: .available(.touchID)) { LockScreenView(model: $0) }
        .preferredColorScheme(.dark)
}

#Preview("Largest text") {
    LockPreviewHost(.partlyEntered) { LockScreenView(model: $0) }
        .dynamicTypeSize(.accessibility5)
}
#endif

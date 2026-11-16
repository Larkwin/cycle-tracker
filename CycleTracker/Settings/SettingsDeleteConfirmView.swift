import CycleCore
import CycleFeatures
import CycleStore
import CycleTheme
import Observation
import SwiftUI

/// The delete everything confirmation (Req 9.7, 9.8). The design has none
/// yet, so it is a sheet of its own, which makes it hard to reach by
/// accident: the "Delete everything" row opens it, it says plainly what
/// happens and that it cannot be undone, and only its own button deletes.
/// With the app lock on, that button asks for the app passcode first, on the
/// same keypad as the lock screen.
///
/// Swipe-to-dismiss is off while the passcode is being checked or the delete
/// runs. Once the delete has started the app root shows the progress screen.
@MainActor
@Observable
final class SettingsDeleteConfirmModel {
    enum Step: Equatable {
        case confirm
        case passcode
    }

    private(set) var step: Step = .confirm
    private(set) var passcode = PasscodeBuffer()
    private(set) var message: PasscodeMessage?
    /// Bumped on each wrong passcode: shakes the dots and plays the haptic.
    private(set) var wrongEntries = 0
    private(set) var isWorking = false
    /// Seconds before the passcode can be tried again.
    private(set) var retryRemaining: TimeInterval = 0
    /// "Nothing was deleted. Try again."
    private(set) var notDeleted = false
    private(set) var started = false

    let needsPasscode: Bool
    @ObservationIgnored private let confirm: @MainActor (String?) async -> DeleteRequestOutcome
    @ObservationIgnored private(set) var pendingWork: Task<Void, Never>?

    init(needsPasscode: Bool, confirm: @escaping @MainActor (String?) async -> DeleteRequestOutcome) {
        self.needsPasscode = needsPasscode
        self.confirm = confirm
    }

    var canCancel: Bool { !isWorking && !started }
    var canEnterDigits: Bool { !isWorking && !started && retryRemaining <= 0 && !passcode.isComplete }

    /// The sheet's "Delete everything" button.
    func deleteTapped() {
        guard !isWorking, !started else { return }
        notDeleted = false
        if needsPasscode {
            step = .passcode
        } else {
            pendingWork = Task { await run(passcode: nil) }
        }
    }

    func enterDigit(_ digit: Int) {
        guard canEnterDigits, passcode.append(digit) else { return }
        if passcode.isComplete {
            let code = passcode.digits
            pendingWork = Task { await run(passcode: code) }
        }
    }

    func deleteBackward() {
        guard !isWorking else { return }
        passcode.deleteBackward()
    }

    /// Ticks the wait after wrong passcodes down to zero.
    func runCountdown() async {
        while retryRemaining > 0 {
            let tick = min(retryRemaining, 1)
            do { try await Task.sleep(for: .seconds(tick)) } catch { return }
            retryRemaining = max(0, retryRemaining - tick)
            if retryRemaining > 0 {
                message = .waiting(retryRemaining)
            } else {
                message = PasscodeMessage(LockText.string(.lockTryAgainNow))
            }
        }
    }

    private func run(passcode code: String?) async {
        isWorking = true
        defer { isWorking = false }
        let outcome = await confirm(code)
        passcode.clear()
        switch outcome {
        case .started:
            started = true
            message = nil
        case .passcodeNeeded:
            step = .passcode
        case .passcodeRejected(let retryAfter):
            wrongEntries += 1
            retryRemaining = retryAfter
            message = retryAfter > 0
                ? PasscodeMessage(LockText.string(.lockWrongPasscodeWait, [.time: LockWaitFormat.clock(retryAfter)]),
                                  spoken: LockText.string(.lockWrongPasscodeWait,
                                                          [.time: LockWaitFormat.spoken(retryAfter)]))
                : PasscodeMessage(LockText.string(.lockWrongPasscode))
            if let message { LockAnnouncement.post(message.spokenText) }
        case .tooSoon(let retryAfter):
            retryRemaining = retryAfter
            message = .waiting(retryAfter)
        case .notDeleted:
            step = .confirm
            notDeleted = true
            LockAnnouncement.post(render(.settingsDeleteNotDeleted, lexicon: Lexicon()))
        }
    }
}

struct SettingsDeleteConfirmView: View {
    @State private var model: SettingsDeleteConfirmModel
    let onCancel: () -> Void
    let onStarted: () -> Void

    init(model: SettingsDeleteConfirmModel, onCancel: @escaping () -> Void, onStarted: @escaping () -> Void) {
        _model = State(initialValue: model)
        self.onCancel = onCancel
        self.onStarted = onStarted
    }

    @Environment(\.theme) private var theme
    @ScaledMetric(relativeTo: .largeTitle) private var iconSize: CGFloat = 30

    /// No user data here: the default word is never needed.
    private func text(_ copy: Copy) -> String { render(copy, lexicon: Lexicon()) }

    var body: some View {
        Group {
            switch model.step {
            case .confirm: confirmation
            case .passcode: passcodeEntry
            }
        }
        .background(theme.colors.ground.ignoresSafeArea())
        .interactiveDismissDisabled(!model.canCancel)
        .onChange(of: model.started) { _, started in
            if started { onStarted() }
        }
        .task(id: model.retryRemaining > 0) {
            await model.runCountdown()
        }
    }

    private var confirmation: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Image(symbol: .delete)
                    .font(.system(size: iconSize, weight: .regular))
                    .foregroundStyle(theme.colors.ink)
                    .frame(width: iconSize * 1.9, height: iconSize * 1.9)
                    .background(Circle().fill(theme.colors.soft))
                    .accessibilityHidden(true)
                Text(text(.settingsDeleteConfirmTitle))
                    .themeFont(.screenTitle)
                    .foregroundStyle(theme.colors.ink)
                    .accessibilityAddTraits(.isHeader)
                    .fixedSize(horizontal: false, vertical: true)
                Text(text(.settingsDeleteConfirmBody))
                    .themeFont(.body)
                    .foregroundStyle(theme.colors.ink)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                if model.needsPasscode {
                    SettingsNote(text(.settingsDeletePasscodeNote), symbol: .lock)
                }
                if model.notDeleted {
                    SettingsNote(text(.settingsDeleteNotDeleted), symbol: .info)
                }
                VStack(spacing: 12) {
                    PrimaryButton(text(.settingsDeleteRow), symbol: .delete, action: model.deleteTapped)
                        .disabled(model.isWorking || model.started)
                    OutlineButton(text(.commonCancel), action: onCancel)
                        .disabled(!model.canCancel)
                }
                .padding(.top, 8)
            }
            .padding(.horizontal, theme.shapes.screenPadding + 4)
            .padding(.top, 32)
            .padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var passcodeEntry: some View {
        VStack(spacing: 0) {
            HStack {
                Button(text(.commonCancel), action: onCancel)
                    .themeFont(.button)
                    .foregroundStyle(theme.colors.link)
                    .frame(minWidth: ThemeShapes.minimumTouchTarget, minHeight: ThemeShapes.minimumTouchTarget)
                    .contentShape(Rectangle())
                    .disabled(!model.canCancel)
                Spacer()
            }
            .padding(.horizontal, theme.shapes.screenPadding - 4)
            .padding(.top, 8)
            PasscodeEntryView(
                title: text(.settingsDeletePasscodeTitle),
                message: model.message,
                enteredCount: model.passcode.count,
                isInputEnabled: model.canEnterDigits,
                wrongEntries: model.wrongEntries,
                onDigit: { model.enterDigit($0) },
                onDelete: { model.deleteBackward() }
            )
        }
    }
}

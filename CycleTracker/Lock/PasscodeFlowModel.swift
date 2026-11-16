import CycleCore
import CycleStore
import Foundation
import Observation

/// Setting, changing or turning off the passcode, step by step (task 8.11;
/// Req 9.4). Settings (task 8.10) presents these from its App lock row while
/// the app is unlocked.
///
/// - `.set`: choose four digits, then enter them again. A mismatch goes back to
///   choosing, with both entries cleared.
/// - `.change`: the current passcode, then a new one, then the new one again.
///   The current passcode is checked straight away, so a wrong one is caught
///   before the user picks a new one. `AppLock` has no check-only call, so the
///   check is `changePasscode(current: code, to: code)`: it checks and counts
///   the attempt like any other, and on a match stores the same passcode with a
///   fresh salt. The final step checks it again as part of the real change.
/// - `.turnOff`: the current passcode, then the lock and biometrics are off.
///
/// Wrong current passcodes count towards the escalating delay, and the
/// countdown shows here too.
@MainActor
@Observable
final class PasscodeFlowModel {
    enum Purpose: Equatable, Sendable {
        case set
        case change
        case turnOff
    }

    enum Step: Equatable, Sendable {
        /// The passcode in use now.
        case current
        /// A new passcode.
        case choose
        /// The new passcode again.
        case confirm
    }

    enum Feedback: Equatable {
        /// The confirmation did not match the choice.
        case mismatch
        /// The current passcode was wrong.
        case wrongPasscode
        case saveFailed
        case checkFailed
    }

    enum Outcome: Equatable, Sendable {
        /// A passcode was set or changed.
        case saved
        /// The lock was turned off.
        case turnedOff
    }

    let purpose: Purpose
    let lock: AppLock
    private(set) var step: Step
    private(set) var passcode = PasscodeBuffer()
    private(set) var feedback: Feedback?
    private(set) var retryRemaining: TimeInterval = 0
    /// Wrong current passcodes and mismatches, to trigger the shake and haptic.
    private(set) var wrongEntries = 0
    /// A hash or Keychain write is running. Cancel is off meanwhile, so a
    /// passcode cannot be saved after the flow was dismissed.
    private(set) var isWorking = false
    /// Set once, when the flow is done.
    private(set) var outcome: Outcome?

    @ObservationIgnored private(set) var pendingWork: Task<Void, Never>?
    @ObservationIgnored private var current: String?
    @ObservationIgnored private var chosen: String?
    @ObservationIgnored private let announce: @MainActor (String) -> Void

    init(lock: AppLock, purpose: Purpose, announce: @escaping @MainActor (String) -> Void = LockAnnouncement.post) {
        self.lock = lock
        self.purpose = purpose
        self.announce = announce
        step = purpose == .set ? .choose : .current
        retryRemaining = step == .current ? lock.retryDelay() : 0
    }

    var isWaiting: Bool { retryRemaining > 0 }

    var canEnterDigits: Bool {
        outcome == nil && !isWaiting && !isWorking && !passcode.isComplete
    }

    var canCancel: Bool { !isWorking && outcome == nil }

    var title: String {
        switch (step, purpose) {
        case (.current, .turnOff): LockText.string(.passcodeTurnOffTitle)
        case (.current, _): LockText.string(.passcodeCurrentTitle)
        case (.choose, .change): LockText.string(.passcodeNewTitle)
        case (.choose, _): LockText.string(.passcodeSetTitle)
        case (.confirm, _): LockText.string(.passcodeConfirmTitle)
        }
    }

    var subtitle: String? {
        step == .choose ? LockText.string(.passcodeSetBody) : nil
    }

    var message: PasscodeMessage? {
        if isWaiting { return .waiting(retryRemaining) }
        switch feedback {
        case .mismatch: return PasscodeMessage(LockText.string(.passcodeMismatch))
        case .wrongPasscode: return PasscodeMessage(LockText.string(.lockWrongPasscode))
        case .saveFailed: return PasscodeMessage(LockText.string(.passcodeSaveFailed))
        case .checkFailed: return PasscodeMessage(LockText.string(.lockCheckFailed))
        case nil: return nil
        }
    }

    // MARK: - Entry

    func enterDigit(_ digit: Int) {
        guard canEnterDigits, passcode.append(digit) else { return }
        if passcode.isComplete {
            pendingWork = Task { await submit() }
        }
    }

    func deleteBackward() {
        guard !isWorking else { return }
        passcode.deleteBackward()
    }

    /// Acts on a full entry for the current step.
    func submit() async {
        guard passcode.isComplete, !isWorking, outcome == nil else { return }
        let code = passcode.digits
        switch step {
        case .current:
            await checkCurrent(code)
        case .choose:
            chosen = code
            passcode.clear()
            feedback = nil
            move(to: .confirm)
        case .confirm:
            await confirm(code)
        }
    }

    // MARK: - Waiting

    func refreshRetryDelay() {
        guard step == .current else { return }
        let wasWaiting = isWaiting
        retryRemaining = lock.retryDelay()
        if wasWaiting, !isWaiting {
            feedback = nil
            announce(LockText.string(.lockTryAgainNow))
        }
    }

    func runCountdown() async {
        while isWaiting {
            do {
                try await Task.sleep(for: LockWaitFormat.tick(for: retryRemaining))
            } catch {
                return
            }
            refreshRetryDelay()
        }
    }

    // MARK: - Private

    private func checkCurrent(_ code: String) async {
        isWorking = true
        defer { isWorking = false }
        do {
            let result: PasscodeAttemptResult
            switch purpose {
            case .turnOff: result = try await lock.removePasscode(current: code)
            case .change, .set: result = try await lock.changePasscode(current: code, to: code)
            }
            passcode.clear()
            switch result {
            case .accepted:
                feedback = nil
                if purpose == .turnOff {
                    outcome = .turnedOff
                } else {
                    current = code
                    move(to: .choose)
                }
            case .rejected:
                rejectCurrent()
            case .tooSoon(let retryAfter):
                retryRemaining = retryAfter
                announce(LockText.tryAgainInSpoken(retryAfter))
            }
        } catch {
            passcode.clear()
            feedback = .checkFailed
            announce(LockText.string(.lockCheckFailed))
        }
    }

    private func confirm(_ code: String) async {
        guard code == chosen else {
            chosen = nil
            passcode.clear()
            wrongEntries += 1
            feedback = .mismatch
            step = .choose
            // The message already says to choose again.
            announce(LockText.string(.passcodeMismatch))
            return
        }
        isWorking = true
        defer { isWorking = false }
        do {
            switch purpose {
            case .set:
                try await lock.setPasscode(code)
                outcome = .saved
            case .change:
                // The current passcode was checked at the first step; this
                // checks it again as part of the change.
                let result = try await lock.changePasscode(current: current ?? "", to: code)
                if result == .accepted {
                    outcome = .saved
                } else {
                    restartFromCurrent(after: result)
                }
            case .turnOff:
                break
            }
            passcode.clear()
        } catch {
            passcode.clear()
            feedback = .saveFailed
            announce(LockText.string(.passcodeSaveFailed))
        }
    }

    private func rejectCurrent() {
        wrongEntries += 1
        feedback = .wrongPasscode
        retryRemaining = lock.retryDelay()
        if isWaiting {
            announce(LockText.string(.lockWrongPasscodeWait, [.time: LockWaitFormat.spoken(retryRemaining)]))
        } else {
            announce(LockText.string(.lockWrongPasscode))
        }
    }

    /// The passcode changed under the flow (it should not). Start again.
    private func restartFromCurrent(after result: PasscodeAttemptResult) {
        current = nil
        chosen = nil
        step = .current
        if case .tooSoon(let retryAfter) = result {
            retryRemaining = retryAfter
        } else {
            rejectCurrent()
        }
    }

    /// VoiceOver hears the new step's title.
    private func move(to next: Step) {
        step = next
        announce(title)
    }
}

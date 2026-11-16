import CycleCore
import CycleStore
import Foundation
import Observation

/// The lock screen's state and actions (task 8.11; Req 9.4, 9.5).
///
/// It holds only the `AppLock`: no store, view model, name or Circle detail
/// can reach the lock screen (design.md, Property 31).
///
/// - A full entry is checked at once. A wrong one clears the dots, shakes them,
///   plays the error haptic and is announced.
/// - After enough wrong entries `AppLock` makes the user wait. The wait is read
///   from the lock (`retryDelay()`), shown as a countdown, and the digit keys
///   are off until it ends. Biometrics still work while waiting.
/// - Biometrics are offered once each time the app comes to the foreground on
///   the lock screen, when they are on and the device can use them. The
///   prompt moves the scene through `.inactive`, not `.background`, so
///   cancelling it does not bring it straight back.
@MainActor
@Observable
final class LockScreenModel {
    enum Feedback: Equatable {
        case wrongPasscode
        /// The lock could not be read or checked, for example because the
        /// Keychain is not available yet.
        case checkFailed
        /// Biometric unlock was turned off because enrolment changed.
        case biometricsChanged
    }

    let lock: AppLock
    private(set) var passcode = PasscodeBuffer()
    private(set) var feedback: Feedback?
    /// Seconds before the next passcode can be tried. 0 when it can be now.
    private(set) var retryRemaining: TimeInterval = 0
    /// Wrong passcodes entered on this screen, to trigger the shake and haptic.
    private(set) var wrongEntries = 0
    private(set) var isChecking = false
    /// The biometric key to show, nil to show none.
    private(set) var biometricKind: BiometryKind?

    /// The check or prompt in flight, for tests.
    @ObservationIgnored private(set) var pendingWork: Task<Void, Never>?
    @ObservationIgnored private var hasOfferedBiometrics = false
    @ObservationIgnored private var phase: LockScenePhase = .inactive
    @ObservationIgnored private let announce: @MainActor (String) -> Void

    init(lock: AppLock, announce: @escaping @MainActor (String) -> Void = LockAnnouncement.post) {
        self.lock = lock
        self.announce = announce
        retryRemaining = lock.retryDelay()
        refreshBiometrics()
    }

    var isWaiting: Bool { retryRemaining > 0 }

    /// Digit keys work.
    var canEnterDigits: Bool {
        !isWaiting && !isChecking && !lock.isBusy && !passcode.isComplete
    }

    /// The line under the dots. The countdown wins over everything else.
    var message: PasscodeMessage? {
        if isWaiting { return .waiting(retryRemaining) }
        switch feedback {
        case .wrongPasscode: return PasscodeMessage(LockText.string(.lockWrongPasscode))
        case .checkFailed: return PasscodeMessage(LockText.string(.lockCheckFailed))
        case .biometricsChanged: return PasscodeMessage(LockText.string(.lockBiometricsChanged))
        case nil: return nil
        }
    }

    // MARK: - Passcode

    func enterDigit(_ digit: Int) {
        guard canEnterDigits, passcode.append(digit) else { return }
        if passcode.isComplete {
            pendingWork = Task { await submit() }
        }
    }

    func deleteBackward() {
        guard !isChecking else { return }
        passcode.deleteBackward()
    }

    /// Checks a full entry. Called by `enterDigit` on the last digit.
    func submit() async {
        guard passcode.isComplete, !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        let attempt = passcode.digits
        do {
            let result = try await lock.unlock(passcode: attempt)
            passcode.clear()
            switch result {
            case .accepted:
                feedback = nil
                retryRemaining = 0
            case .rejected:
                wrongEntries += 1
                feedback = .wrongPasscode
                retryRemaining = lock.retryDelay()
                if isWaiting {
                    announce(LockText.string(.lockWrongPasscodeWait, [.time: LockWaitFormat.spoken(retryRemaining)]))
                } else {
                    announce(LockText.string(.lockWrongPasscode))
                }
            case .tooSoon(let retryAfter):
                retryRemaining = retryAfter
                announce(LockText.tryAgainInSpoken(retryAfter))
            }
        } catch AppLockError.busy {
            // A biometric prompt is running. Drop the entry; nothing was counted.
            passcode.clear()
        } catch {
            passcode.clear()
            feedback = .checkFailed
            announce(LockText.string(.lockCheckFailed))
        }
    }

    // MARK: - Waiting

    /// Rereads the wait from the lock. When it has just ended, clears the
    /// feedback and says so.
    func refreshRetryDelay() {
        let wasWaiting = isWaiting
        retryRemaining = lock.retryDelay()
        if wasWaiting, !isWaiting {
            feedback = nil
            announce(LockText.string(.lockTryAgainNow))
        }
    }

    /// Counts the wait down until it ends or the task is cancelled. The view
    /// runs it while `isWaiting`.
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

    // MARK: - Scene and biometrics

    func scenePhaseChanged(to phase: LockScenePhase) {
        self.phase = phase
        switch phase {
        case .background:
            // Leaving the app: half-typed digits go, and the next return
            // offers biometrics again.
            hasOfferedBiometrics = false
            if !isChecking {
                passcode.clear()
            }
        case .inactive:
            break
        case .active:
            refreshRetryDelay()
            refreshBiometrics()
            offerBiometricsIfNeeded()
        }
    }

    /// Shows the biometric key when biometrics are on and the device can use
    /// them now.
    func refreshBiometrics() {
        guard lock.isBiometricsEnabled, case .available(let kind) = lock.biometricAvailability() else {
            biometricKind = nil
            return
        }
        biometricKind = kind
    }

    /// Offers the prompt once per visit to the foreground.
    private func offerBiometricsIfNeeded() {
        guard phase == .active, !hasOfferedBiometrics, biometricKind != nil,
              lock.state == .locked, !lock.isBusy, !isChecking else { return }
        hasOfferedBiometrics = true
        pendingWork = Task { await useBiometrics() }
    }

    /// The biometric key's action, and the automatic offer.
    func useBiometrics() async {
        guard biometricKind != nil, !isChecking else { return }
        let outcome: BiometricOutcome
        do {
            outcome = try await lock.unlockWithBiometrics(reason: LockText.string(.lockBiometricReason),
                                                          fallbackTitle: LockText.string(.lockBiometricFallback))
        } catch {
            // Busy, or the Keychain could not be read. The passcode still works.
            return
        }
        switch outcome {
        case .succeeded:
            feedback = nil
            retryRemaining = 0
        case .failed, .cancelled:
            // Keep the key, unless the device has now locked biometrics out.
            refreshBiometrics()
        case .unavailable, .notEnabled:
            biometricKind = nil
        case .enrollmentChanged:
            biometricKind = nil
            feedback = .biometricsChanged
            announce(LockText.string(.lockBiometricsChanged))
        }
    }
}

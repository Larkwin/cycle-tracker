import Foundation
import Observation

// The app lock (Req 9.4, 9.5; design.md, "LogStore and view models", `AppLock`).
//
// Where its state lives
// ---------------------
// Everything is in the `SecretStore` (the Keychain in the app), under the same
// service as the database key, so first-launch cleanup and delete everything
// find it with the other secrets:
//
// - `passcode_hash`: the PBKDF2 record of the passcode (`PasscodeRecord`). The
//   lock is on exactly when this item exists.
// - `passcode_attempts`: the run of wrong passcodes (`AttemptRecord`).
// - `biometrics_state`: present while biometrics are on. Holds the device's
//   enrolment state from when they were turned on.
//
// The `settings` table's `app_lock_enabled` and `biometrics_enabled` columns
// are not read. The lock decision is made at launch, before any view model
// exists, and must work in viewer-only mode where no database is opened, so
// the Keychain is the only source. A flag in the database could also disagree
// with the hash: "on" with no hash locks the user out for good, and "off" with
// a hash would skip the lock. Settings (task 8.10) shows `isEnabled` and
// `isBiometricsEnabled` from here; nothing may decide whether to lock from the
// database columns.
//
// When the app locks
// ------------------
// - At launch, whenever a passcode is set. If the Keychain cannot be read (for
//   example the app was launched in the background while the phone is locked),
//   the lock stays shut and reads again when the scene becomes active. Create
//   the lock after `FirstLaunchCleanup` has run, so a passcode left by an
//   earlier install is gone before it is read.
// - When the scene enters the background, at once by default. With a
//   `gracePeriod`, it locks on return when the app was away at least that long;
//   a relaunch always locks.
// - On `lock()`, for a "Lock now" control.
// - The shield (`isShielded`) covers the screen whenever the scene is not
//   active, with or without a passcode. Covering on `.inactive` and not only
//   `.background` is what keeps the task switcher's live card and its snapshot
//   blank. It also covers the screen behind system prompts such as Face ID,
//   which make the scene inactive.
//
// While locked, `UnlockedScope` drops the view models it built, and the gate
// view shows the lock screen in their place (Req 9.5).

extension SecretAccount {
    /// The app lock's passcode record: PBKDF2-HMAC-SHA256 hash, salt and
    /// iteration count. Present exactly when the lock is on.
    public static let passcodeHash = "passcode_hash"
    /// The count and time of wrong passcode attempts in a row.
    public static let passcodeAttempts = "passcode_attempts"
    /// Present while biometric unlock is on: the biometric enrolment state when
    /// it was turned on.
    public static let biometricsState = "biometrics_state"

    /// Every item the app lock keeps.
    public static let appLockAccounts = [passcodeHash, passcodeAttempts, biometricsState]
}

/// The scene's phase, as the lock needs it. The app maps SwiftUI's
/// `ScenePhase` onto this, so this package needs no SwiftUI.
public enum LockScenePhase: Sendable, Equatable {
    case active
    case inactive
    case background
}

/// The result of checking a passcode.
public enum PasscodeAttemptResult: Sendable, Equatable {
    case accepted
    /// Wrong passcode. `retryAfter` is the wait in seconds before the next
    /// try, 0 for none.
    case rejected(failedAttempts: Int, retryAfter: TimeInterval)
    /// Still waiting after earlier failures. The passcode was neither checked
    /// nor counted.
    case tooSoon(retryAfter: TimeInterval)
}

/// The result of a biometric unlock, or of turning biometrics on.
public enum BiometricOutcome: Sendable, Equatable {
    /// Unlocked, or biometrics turned on.
    case succeeded
    /// The face or finger did not match.
    case failed
    /// The user cancelled or chose the passcode instead.
    case cancelled
    /// The device cannot use biometrics now. Use the passcode.
    case unavailable
    /// Biometrics are off. Only from unlocking.
    case notEnabled
    /// Faces or fingers were added or removed since biometrics were turned on.
    /// Biometrics are now off and the passcode is needed. Only from unlocking.
    case enrollmentChanged
}

public enum AppLockError: Error, Equatable, Sendable {
    /// The new passcode is shorter than `PasscodeHasher.minimumLength`.
    case passcodeTooShort(minimum: Int)
    case passcodeAlreadySet
    case passcodeNotSet
    /// The action needs the app unlocked.
    case locked
    /// Another check is still running. The lock screen should not accept input
    /// while `isBusy`.
    case busy
    /// The stored passcode record cannot be decoded, so no passcode can match.
    /// There is no recovery path (design.md, error handling).
    case unreadablePasscodeRecord
    /// CommonCrypto rejected the PBKDF2 call.
    case keyDerivationFailed
}

/// Is told synchronously when the lock opens or shuts.
@MainActor
protocol AppLockObserver: AnyObject {
    func appLockStateDidChange(_ state: AppLock.State)
}

/// The app lock: passcode, optional biometrics, escalating delay, and the
/// locked and shielded state the app root observes.
@MainActor
@Observable
public final class AppLock {
    public enum State: Sendable, Equatable {
        case locked
        case unlocked
    }

    /// `.locked` only while a passcode is set.
    public private(set) var state: State
    /// The scene is not active, so the screen must be covered.
    public private(set) var isShielded = false
    /// A passcode is set. Assumed true until the Keychain has been read.
    public private(set) var isEnabled: Bool
    public private(set) var isBiometricsEnabled: Bool
    /// Wrong passcodes in a row, as persisted.
    public private(set) var failedAttempts: Int
    /// A passcode check, hash or biometric prompt is running.
    public private(set) var isBusy = false

    /// Seconds in the background before returning locks the app.
    public let gracePeriod: TimeInterval
    public let delays: EscalatingDelay

    private let secrets: any SecretStore
    private let biometrics: any BiometricAuthenticator
    private let clock: any LockClock
    private let hasher: PasscodeHasher

    @ObservationIgnored private var attempts: AttemptRecord?
    @ObservationIgnored private var needsReload = true
    @ObservationIgnored private var backgroundedAt: LockInstant?
    /// Bumped by every `lock()`, so a check that finishes after the app was
    /// locked again does not open it.
    @ObservationIgnored private var lockEpoch = 0
    @ObservationIgnored private var observers: [WeakObserver] = []

    public init(secrets: any SecretStore,
                biometrics: any BiometricAuthenticator,
                clock: any LockClock = SystemLockClock(),
                hasher: PasscodeHasher = PasscodeHasher(),
                delays: EscalatingDelay = .standard,
                gracePeriod: TimeInterval = 0) {
        self.secrets = secrets
        self.biometrics = biometrics
        self.clock = clock
        self.hasher = hasher
        self.delays = delays
        self.gracePeriod = gracePeriod
        // Shut until the Keychain says there is no passcode.
        state = .locked
        isEnabled = true
        isBiometricsEnabled = false
        failedAttempts = 0
        try? reload()
    }

    /// The app's lock: secrets in the Keychain, `LocalAuthentication`, and the
    /// system clocks.
    public static func live(gracePeriod: TimeInterval = 0) -> AppLock {
        AppLock(secrets: KeychainSecretStore(), biometrics: LocalAuthenticationBiometrics(),
                clock: SystemLockClock(), gracePeriod: gracePeriod)
    }

    // MARK: - Unlocking

    /// Seconds before the next passcode can be tried, 0 when it can be tried now.
    public func retryDelay() -> TimeInterval {
        currentWait()
    }

    /// What the device offers now, for the lock screen and Settings.
    public func biometricAvailability() -> BiometricAvailability {
        biometrics.availability()
    }

    /// Checks `passcode` and unlocks when it matches.
    ///
    /// During a wait it returns `.tooSoon` without checking. Each check is
    /// counted before it runs, so killing the app mid-check cannot skip the
    /// count. Does nothing when already unlocked. The app stays locked if
    /// `lock()` ran while the check was in progress.
    public func unlock(passcode: String) async throws -> PasscodeAttemptResult {
        try beginWork()
        defer { isBusy = false }
        try reloadIfNeeded()
        // With no passcode the state is always `.unlocked`.
        guard isEnabled, state == .locked else { return .accepted }
        let epoch = lockEpoch
        let result = try await checkPasscode(passcode)
        if result == .accepted, epoch == lockEpoch {
            setState(.unlocked)
        }
        return result
    }

    /// Unlocks with Face ID, Touch ID or Optic ID when they are on.
    ///
    /// Works during a passcode wait. A match also clears the run of wrong
    /// passcodes. Call it once each time the lock screen appears, not on every
    /// `.active` phase: the prompt itself moves the scene through `.inactive`.
    public func unlockWithBiometrics(reason: String, fallbackTitle: String? = nil) async throws -> BiometricOutcome {
        try beginWork()
        defer { isBusy = false }
        try reloadIfNeeded()
        guard isEnabled, state == .locked else { return .succeeded }
        guard isBiometricsEnabled, let stored = try secrets.data(for: SecretAccount.biometricsState) else {
            isBiometricsEnabled = false
            return .notEnabled
        }
        let epoch = lockEpoch
        switch await biometrics.authenticate(reason: reason, fallbackTitle: fallbackTitle) {
        case .success(let enrollment):
            guard Self.biometricsRecord(enrollment) == stored else {
                try secrets.removeData(for: SecretAccount.biometricsState)
                isBiometricsEnabled = false
                return .enrollmentChanged
            }
            clearAttempts()
            if epoch == lockEpoch {
                setState(.unlocked)
            }
            return .succeeded
        case .failed: return .failed
        case .cancelled: return .cancelled
        case .unavailable: return .unavailable
        }
    }

    /// Shuts the lock, when a passcode is set.
    public func lock() {
        lockEpoch += 1
        backgroundedAt = nil
        guard isEnabled else { return }
        setState(.locked)
    }

    /// Call on every change of the scene's phase, and once with the phase at
    /// launch.
    public func scenePhaseChanged(to phase: LockScenePhase) {
        if phase != .background, let since = backgroundedAt {
            backgroundedAt = nil
            if clock.now().secondsElapsed(since: since) >= gracePeriod {
                lock()
            }
        }
        switch phase {
        case .active:
            isShielded = false
            if needsReload {
                try? reload()
            }
        case .inactive:
            isShielded = true
        case .background:
            isShielded = true
            if gracePeriod <= 0 {
                lock()
            } else if backgroundedAt == nil, isEnabled, state == .unlocked {
                backgroundedAt = clock.now()
            }
        }
    }

    // MARK: - Settings

    /// Turns the lock on with a first passcode. The app stays unlocked.
    public func setPasscode(_ passcode: String) async throws {
        try requireAcceptable(passcode)
        try beginWork()
        defer { isBusy = false }
        try reloadIfNeeded()
        guard !isEnabled else { throw AppLockError.passcodeAlreadySet }
        let record = try await makeRecord(for: passcode)
        // Clear what an earlier passcode may have left, so biometrics are not
        // on by surprise and no old wait applies.
        try secrets.removeData(for: SecretAccount.biometricsState)
        try secrets.removeData(for: SecretAccount.passcodeAttempts)
        try secrets.setData(record.encoded, for: SecretAccount.passcodeHash)
        attempts = nil
        failedAttempts = 0
        isBiometricsEnabled = false
        isEnabled = true
    }

    /// Replaces the passcode after checking the current one, which counts as
    /// an attempt like any other.
    public func changePasscode(current: String, to new: String) async throws -> PasscodeAttemptResult {
        try requireAcceptable(new)
        try beginWork()
        defer { isBusy = false }
        try requireUnlockedWithPasscode()
        let result = try await checkPasscode(current)
        guard result == .accepted else { return result }
        let record = try await makeRecord(for: new)
        try secrets.setData(record.encoded, for: SecretAccount.passcodeHash)
        return .accepted
    }

    /// Turns the lock off after checking the current passcode. Also turns
    /// biometrics off.
    public func removePasscode(current: String) async throws -> PasscodeAttemptResult {
        try beginWork()
        defer { isBusy = false }
        try requireUnlockedWithPasscode()
        let result = try await checkPasscode(current)
        guard result == .accepted else { return result }
        // The hash goes last: while it exists the lock is on, so a failure part
        // way leaves the lock on rather than leaving stray items.
        try secrets.removeData(for: SecretAccount.biometricsState)
        try secrets.removeData(for: SecretAccount.passcodeAttempts)
        try secrets.removeData(for: SecretAccount.passcodeHash)
        attempts = nil
        failedAttempts = 0
        isBiometricsEnabled = false
        isEnabled = false
        setState(.unlocked)
        return .accepted
    }

    /// Turns biometric unlock on after one successful prompt, and records the
    /// enrolment state to compare against later.
    public func enableBiometrics(reason: String, fallbackTitle: String? = nil) async throws -> BiometricOutcome {
        try beginWork()
        defer { isBusy = false }
        try requireUnlockedWithPasscode()
        switch await biometrics.authenticate(reason: reason, fallbackTitle: fallbackTitle) {
        case .success(let enrollment):
            try secrets.setData(Self.biometricsRecord(enrollment), for: SecretAccount.biometricsState)
            isBiometricsEnabled = true
            return .succeeded
        case .failed: return .failed
        case .cancelled: return .cancelled
        case .unavailable: return .unavailable
        }
    }

    public func disableBiometrics() throws {
        try secrets.removeData(for: SecretAccount.biometricsState)
        isBiometricsEnabled = false
    }

    // MARK: - Observers

    func addObserver(_ observer: any AppLockObserver) {
        observers.append(WeakObserver(target: observer))
    }

    // MARK: - Private

    private struct WeakObserver {
        weak var target: (any AppLockObserver)?
    }

    private func setState(_ new: State) {
        guard state != new else { return }
        state = new
        observers.removeAll { $0.target == nil }
        for observer in observers {
            observer.target?.appLockStateDidChange(new)
        }
    }

    private func beginWork() throws {
        guard !isBusy else { throw AppLockError.busy }
        isBusy = true
    }

    private func requireAcceptable(_ passcode: String) throws {
        guard PasscodeHasher.isAcceptable(passcode) else {
            throw AppLockError.passcodeTooShort(minimum: PasscodeHasher.minimumLength)
        }
    }

    private func requireUnlockedWithPasscode() throws {
        try reloadIfNeeded()
        guard isEnabled else { throw AppLockError.passcodeNotSet }
        guard state == .unlocked else { throw AppLockError.locked }
    }

    private func reloadIfNeeded() throws {
        if needsReload {
            try reload()
        }
    }

    /// Reads the lock's items. On failure nothing changes, so a lock that was
    /// shut stays shut.
    private func reload() throws {
        let hasPasscode = try secrets.data(for: SecretAccount.passcodeHash) != nil
        let hasBiometrics = try secrets.data(for: SecretAccount.biometricsState) != nil
        let attempts = hasPasscode ? try loadAttempts() : nil
        needsReload = false
        self.attempts = attempts
        failedAttempts = attempts?.failures ?? 0
        isEnabled = hasPasscode
        isBiometricsEnabled = hasPasscode && hasBiometrics
        if !hasPasscode {
            setState(.unlocked)
        }
    }

    /// An attempt record that cannot be decoded fails closed: the longest
    /// wait, starting now.
    private func loadAttempts() throws -> AttemptRecord? {
        guard let data = try secrets.data(for: SecretAccount.passcodeAttempts) else { return nil }
        if let record = AttemptRecord(encoded: data) { return record }
        let record = AttemptRecord(failures: delays.freeAttempts + delays.delays.count, lastFailure: clock.now())
        try secrets.setData(record.encoded, for: SecretAccount.passcodeAttempts)
        return record
    }

    private func currentWait() -> TimeInterval {
        guard var attempts else { return 0 }
        let now = clock.now()
        let wait = delays.delay(afterFailures: attempts.failures)
        guard wait > 0 else { return 0 }
        let sameBoot = now.bootSession != nil && now.bootSession == attempts.lastFailure.bootSession
        if !sameBoot, now.wall < attempts.lastFailure.wall {
            // The wall clock is earlier than the last failure and there is no
            // time since boot to go by. Start the wait again from now, rather
            // than waiting for the clock to catch up.
            attempts.lastFailure = now
            self.attempts = attempts
            try? secrets.setData(attempts.encoded, for: SecretAccount.passcodeAttempts)
            return wait
        }
        return max(0, wait - now.secondsElapsed(since: attempts.lastFailure))
    }

    private func checkPasscode(_ passcode: String) async throws -> PasscodeAttemptResult {
        guard let data = try secrets.data(for: SecretAccount.passcodeHash) else {
            needsReload = true
            throw AppLockError.passcodeNotSet
        }
        guard let record = PasscodeRecord(encoded: data) else { throw AppLockError.unreadablePasscodeRecord }
        let wait = currentWait()
        guard wait <= 0 else { return .tooSoon(retryAfter: wait) }

        // Count the attempt as failed before checking it.
        let failures = (attempts?.failures ?? 0) + 1
        let counted = AttemptRecord(failures: failures, lastFailure: clock.now())
        try secrets.setData(counted.encoded, for: SecretAccount.passcodeAttempts)
        attempts = counted

        let hasher = self.hasher
        let matched = try await Task.detached(priority: .userInitiated) {
            try hasher.matches(passcode, record)
        }.value
        guard matched else {
            failedAttempts = failures
            return .rejected(failedAttempts: failures, retryAfter: delays.delay(afterFailures: failures))
        }
        clearAttempts()
        return .accepted
    }

    /// After a correct passcode or a biometric match. If the Keychain refuses
    /// the delete, the stale count only adds a wait later; it never opens the
    /// lock, so the unlock goes ahead.
    private func clearAttempts() {
        try? secrets.removeData(for: SecretAccount.passcodeAttempts)
        attempts = nil
        failedAttempts = 0
    }

    private func makeRecord(for passcode: String) async throws -> PasscodeRecord {
        let hasher = self.hasher
        return try await Task.detached(priority: .userInitiated) {
            try hasher.makeRecord(for: passcode)
        }.value
    }

    /// A version byte, then the enrolment state (empty when the device gave
    /// none), so the item is never empty.
    private static func biometricsRecord(_ enrollment: Data?) -> Data {
        Data([1]) + (enrollment ?? Data())
    }
}

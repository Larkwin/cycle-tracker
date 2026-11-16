import CycleStore
import Foundation
@testable import CycleTracker

/// What the lock screen and flows would have VoiceOver read.
@MainActor
final class LockAnnouncementLog {
    private(set) var items: [String] = []

    var post: @MainActor (String) -> Void {
        { [weak self] text in self?.items.append(text) }
    }
}

/// A secret store whose reads can be made to fail, as the Keychain does
/// before first unlock.
final class LockFlakySecretStore: SecretStore, @unchecked Sendable {
    struct ReadFailed: Error {}

    private let inner = InMemorySecretStore()
    private let lock = NSLock()
    private var failing = false

    func setFailing(_ failing: Bool) {
        lock.withLock { self.failing = failing }
    }

    func data(for account: String) throws -> Data? {
        if lock.withLock({ failing }) { throw ReadFailed() }
        return try inner.data(for: account)
    }

    func setData(_ data: Data, for account: String) throws {
        try inner.setData(data, for: account)
    }

    func removeData(for account: String) throws {
        try inner.removeData(for: account)
    }

    func removeAll() throws {
        try inner.removeAll()
    }
}

/// An `AppLock` with test doubles, and the doubles to steer it.
@MainActor
struct LockTestRig {
    let lock: AppLock
    let secrets: any SecretStore
    let biometrics: StubBiometricAuthenticator
    let clock: ManualLockClock

    /// One free wrong passcode, then waits of 30 and 60 seconds.
    static let shortDelays = EscalatingDelay(freeAttempts: 1, delays: [30, 60])

    /// - Parameters:
    ///   - passcode: set first, leaving the lock unlocked. nil for no passcode.
    ///   - biometricsOn: turn biometric unlock on after setting the passcode.
    ///   - locked: shut the lock at the end.
    static func make(passcode: String? = "2468", biometricsOn: Bool = false, locked: Bool = true,
                     delays: EscalatingDelay = shortDelays,
                     secrets: any SecretStore = InMemorySecretStore()) async throws -> LockTestRig {
        let biometrics = StubBiometricAuthenticator(availability: .available(.faceID),
                                                    result: .success(enrollment: Data([1])))
        let clock = ManualLockClock()
        let lock = AppLock(secrets: secrets, biometrics: biometrics, clock: clock,
                           hasher: PasscodeHasher(iterations: 1_000), delays: delays)
        if let passcode {
            try await lock.setPasscode(passcode)
            if biometricsOn {
                let outcome = try await lock.enableBiometrics(reason: "Test")
                precondition(outcome == .succeeded)
            }
            if locked {
                lock.lock()
            }
        }
        return LockTestRig(lock: lock, secrets: secrets, biometrics: biometrics, clock: clock)
    }
}

extension LockScreenModel {
    /// Types `code` on the keypad and waits for the check.
    func type(_ code: String) async {
        for character in code {
            enterDigit(Int(String(character))!)
        }
        await pendingWork?.value
    }
}

extension PasscodeFlowModel {
    /// Types `code` on the keypad and waits for the step to finish.
    func type(_ code: String) async {
        for character in code {
            enterDigit(Int(String(character))!)
        }
        await pendingWork?.value
    }
}

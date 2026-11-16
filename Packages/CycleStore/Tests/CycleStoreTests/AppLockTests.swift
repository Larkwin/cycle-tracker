@testable import CycleStore
import Foundation
import XCTest

/// The pieces an `AppLock` is built from. Making a second lock from the same
/// fixture is a relaunch of the app: the Keychain items and the clock carry
/// over, nothing in memory does.
@MainActor
struct LockFixture {
    let secrets: any SecretStore
    let clock = ManualLockClock()
    let biometrics = StubBiometricAuthenticator()
    let gracePeriod: TimeInterval

    init(secrets: any SecretStore = InMemorySecretStore(), gracePeriod: TimeInterval = 0) {
        self.secrets = secrets
        self.gracePeriod = gracePeriod
    }

    func launch() -> AppLock {
        AppLock(secrets: secrets, biometrics: biometrics, clock: clock,
                hasher: PasscodeHasher(iterations: 1_000), gracePeriod: gracePeriod)
    }

    /// A lock with passcode "2468", relaunched so it starts locked.
    func launchWithPasscode(biometrics enableBiometrics: Bool = false) async throws -> AppLock {
        let first = launch()
        try await first.setPasscode("2468")
        if enableBiometrics {
            let outcome = try await first.enableBiometrics(reason: "Unlock")
            XCTAssertEqual(outcome, .succeeded)
        }
        let lock = launch()
        XCTAssertEqual(lock.state, .locked)
        return lock
    }
}

/// Records every write, to check the order of Keychain changes.
final class RecordingSecretStore: SecretStore, @unchecked Sendable {
    private let base = InMemorySecretStore()
    private let lock = NSLock()
    private var log: [String] = []

    var writes: [String] { lock.withLock { log } }

    func data(for account: String) throws -> Data? { try base.data(for: account) }

    func setData(_ data: Data, for account: String) throws {
        lock.withLock { log.append("set \(account)") }
        try base.setData(data, for: account)
    }

    func removeData(for account: String) throws {
        lock.withLock { log.append("remove \(account)") }
        try base.removeData(for: account)
    }

    func removeAll() throws { try base.removeAll() }
}

/// A `SecretStore` whose reads can be made to fail, like the Keychain while
/// the device is locked.
final class SwitchableSecretStore: SecretStore, @unchecked Sendable {
    struct ReadError: Error {}
    private let base = InMemorySecretStore()
    private let lock = NSLock()
    private var readable = true

    var isReadable: Bool {
        get { lock.withLock { readable } }
        set { lock.withLock { readable = newValue } }
    }

    func data(for account: String) throws -> Data? {
        guard isReadable else { throw ReadError() }
        return try base.data(for: account)
    }

    func setData(_ data: Data, for account: String) throws { try base.setData(data, for: account) }
    func removeData(for account: String) throws { try base.removeData(for: account) }
    func removeAll() throws { try base.removeAll() }
}

@MainActor
final class AppLockTests: XCTestCase {
    // MARK: - Setting, changing and removing the passcode

    func testWithoutAPasscodeTheAppIsNeverLocked() {
        let lock = LockFixture().launch()
        XCTAssertFalse(lock.isEnabled)
        XCTAssertEqual(lock.state, .unlocked)
        lock.lock()
        lock.scenePhaseChanged(to: .background)
        XCTAssertEqual(lock.state, .unlocked)
    }

    func testSettingAPasscodeStoresOnlyAHashAndLocksTheNextLaunch() async throws {
        let fixture = LockFixture()
        let lock = fixture.launch()
        try await lock.setPasscode("2468")
        XCTAssertTrue(lock.isEnabled)
        XCTAssertEqual(lock.state, .unlocked, "setting a passcode does not lock the open app")

        let stored = try XCTUnwrap(try fixture.secrets.data(for: SecretAccount.passcodeHash))
        XCTAssertEqual(stored.count, 53)
        XCTAssertNil(stored.range(of: Data("2468".utf8)))

        let relaunched = fixture.launch()
        XCTAssertTrue(relaunched.isEnabled)
        XCTAssertEqual(relaunched.state, .locked)
    }

    func testPasscodeRulesAreChecked() async throws {
        let lock = LockFixture().launch()
        await assertThrows(AppLockError.passcodeTooShort(minimum: 4)) { try await lock.setPasscode("123") }
        XCTAssertFalse(lock.isEnabled)
        try await lock.setPasscode("2468")
        await assertThrows(AppLockError.passcodeAlreadySet) { try await lock.setPasscode("1357") }
        await assertThrows(AppLockError.passcodeTooShort(minimum: 4)) {
            _ = try await lock.changePasscode(current: "2468", to: "12")
        }
    }

    func testCorrectAndWrongPasscodes() async throws {
        let fixture = LockFixture()
        let lock = try await fixture.launchWithPasscode()

        let wrong = try await lock.unlock(passcode: "1111")
        XCTAssertEqual(wrong, .rejected(failedAttempts: 1, retryAfter: 0))
        XCTAssertEqual(lock.state, .locked)
        XCTAssertEqual(lock.failedAttempts, 1)

        let right = try await lock.unlock(passcode: "2468")
        XCTAssertEqual(right, .accepted)
        XCTAssertEqual(lock.state, .unlocked)
        XCTAssertEqual(lock.failedAttempts, 0)
        XCTAssertNil(try fixture.secrets.data(for: SecretAccount.passcodeAttempts))
    }

    func testChangingThePasscode() async throws {
        let fixture = LockFixture()
        let lock = try await fixture.launchWithPasscode()
        await assertThrows(AppLockError.locked) { _ = try await lock.changePasscode(current: "2468", to: "1357") }
        _ = try await lock.unlock(passcode: "2468")

        let wrong = try await lock.changePasscode(current: "1111", to: "1357")
        XCTAssertEqual(wrong, .rejected(failedAttempts: 1, retryAfter: 0))
        let right = try await lock.changePasscode(current: "2468", to: "1357")
        XCTAssertEqual(right, .accepted)
        XCTAssertEqual(lock.state, .unlocked)

        let relaunched = fixture.launch()
        let old = try await relaunched.unlock(passcode: "2468")
        XCTAssertEqual(old, .rejected(failedAttempts: 1, retryAfter: 0))
        let new = try await relaunched.unlock(passcode: "1357")
        XCTAssertEqual(new, .accepted)
    }

    func testRemovingThePasscodeTurnsTheLockOffAndClearsItsItems() async throws {
        let fixture = LockFixture()
        let lock = try await fixture.launchWithPasscode(biometrics: true)
        _ = try await lock.unlock(passcode: "2468")

        let wrong = try await lock.removePasscode(current: "1111")
        XCTAssertEqual(wrong, .rejected(failedAttempts: 1, retryAfter: 0))
        XCTAssertTrue(lock.isEnabled)

        let right = try await lock.removePasscode(current: "2468")
        XCTAssertEqual(right, .accepted)
        XCTAssertFalse(lock.isEnabled)
        XCTAssertFalse(lock.isBiometricsEnabled)
        for account in SecretAccount.appLockAccounts {
            XCTAssertNil(try fixture.secrets.data(for: account), account)
        }
        XCTAssertEqual(fixture.launch().state, .unlocked)
    }

    // MARK: - Escalating delay

    func testTheDelayEscalates() async throws {
        let fixture = LockFixture()
        let lock = try await fixture.launchWithPasscode()

        for attempt in 1...4 {
            let result = try await lock.unlock(passcode: "1111")
            XCTAssertEqual(result, .rejected(failedAttempts: attempt, retryAfter: 0))
        }
        let expected: [(failures: Int, wait: TimeInterval)] = [(5, 60), (6, 300), (7, 900), (8, 3600), (9, 3600)]
        for step in expected {
            let result = try await lock.unlock(passcode: "1111")
            XCTAssertEqual(result, .rejected(failedAttempts: step.failures, retryAfter: step.wait))
            XCTAssertEqual(lock.retryDelay(), step.wait)

            // During the wait even the right passcode is neither checked nor counted.
            fixture.clock.advance(by: step.wait - 1)
            let early = try await lock.unlock(passcode: "2468")
            XCTAssertEqual(early, .tooSoon(retryAfter: 1))
            XCTAssertEqual(lock.failedAttempts, step.failures)
            XCTAssertEqual(lock.state, .locked)
            fixture.clock.advance(by: 1)
            XCTAssertEqual(lock.retryDelay(), 0)
        }
        let right = try await lock.unlock(passcode: "2468")
        XCTAssertEqual(right, .accepted)
        XCTAssertEqual(lock.retryDelay(), 0)
    }

    func testTheDelaySurvivesARelaunch() async throws {
        let fixture = LockFixture()
        let lock = try await fixture.launchWithPasscode()
        for _ in 1...5 {
            _ = try await lock.unlock(passcode: "1111")
        }
        XCTAssertEqual(lock.retryDelay(), 60)
        fixture.clock.advance(by: 20)

        let relaunched = fixture.launch()
        XCTAssertEqual(relaunched.failedAttempts, 5)
        XCTAssertEqual(relaunched.retryDelay(), 40)
        let early = try await relaunched.unlock(passcode: "2468")
        XCTAssertEqual(early, .tooSoon(retryAfter: 40))

        fixture.clock.advance(by: 40)
        let next = try await relaunched.unlock(passcode: "1111")
        XCTAssertEqual(next, .rejected(failedAttempts: 6, retryAfter: 300))
    }

    /// Within one boot the wait runs on time since boot, which moving the
    /// device's date does not change.
    func testMovingTheWallClockForwardDoesNotShortenTheWait() async throws {
        let fixture = LockFixture()
        let lock = try await fixture.launchWithPasscode()
        for _ in 1...5 {
            _ = try await lock.unlock(passcode: "1111")
        }
        fixture.clock.setWallClock(by: 86_400)
        XCTAssertEqual(fixture.launch().retryDelay(), 60)
    }

    /// After a restart only the wall clock is left. One that went backwards
    /// starts the wait again instead of waiting for the clock to catch up.
    func testAWallClockBehindTheLastFailureRestartsTheWaitAfterARestart() async throws {
        let fixture = LockFixture()
        let lock = try await fixture.launchWithPasscode()
        for _ in 1...5 {
            _ = try await lock.unlock(passcode: "1111")
        }
        fixture.clock.restart()
        fixture.clock.setWallClock(by: -86_400)
        let relaunched = fixture.launch()
        XCTAssertEqual(relaunched.retryDelay(), 60)
        fixture.clock.advance(by: 60)
        XCTAssertEqual(relaunched.retryDelay(), 0)
        XCTAssertEqual(fixture.launch().retryDelay(), 0)
    }

    /// The attempt is stored as a failure before the check runs, so killing
    /// the app before a wrong result is stored cannot skip the count.
    func testAnAttemptIsCountedBeforeItIsChecked() async throws {
        let secrets = RecordingSecretStore()
        let lock = try await LockFixture(secrets: secrets).launchWithPasscode()
        let before = secrets.writes.count
        _ = try await lock.unlock(passcode: "2468")
        XCTAssertEqual(Array(secrets.writes[before...]),
                       ["set \(SecretAccount.passcodeAttempts)", "remove \(SecretAccount.passcodeAttempts)"])
    }

    func testAnUnreadableAttemptRecordGivesTheLongestWait() async throws {
        let fixture = LockFixture()
        _ = try await fixture.launchWithPasscode()
        try fixture.secrets.setData(Data([9, 9, 9]), for: SecretAccount.passcodeAttempts)
        let lock = fixture.launch()
        XCTAssertEqual(lock.retryDelay(), 3600)
        let result = try await lock.unlock(passcode: "2468")
        XCTAssertEqual(result, .tooSoon(retryAfter: 3600))
    }

    // MARK: - Biometrics

    func testBiometricUnlock() async throws {
        let fixture = LockFixture()
        let lock = try await fixture.launchWithPasscode(biometrics: true)
        XCTAssertTrue(lock.isBiometricsEnabled)

        let outcome = try await lock.unlockWithBiometrics(reason: "Unlock the app")
        XCTAssertEqual(outcome, .succeeded)
        XCTAssertEqual(lock.state, .unlocked)
        XCTAssertEqual(fixture.biometrics.promptReasons.last, "Unlock the app")
    }

    func testBiometricFailureOrCancelKeepsTheAppLocked() async throws {
        let fixture = LockFixture()
        let lock = try await fixture.launchWithPasscode(biometrics: true)

        fixture.biometrics.setResult(.failed)
        let failed = try await lock.unlockWithBiometrics(reason: "Unlock")
        XCTAssertEqual(failed, .failed)
        fixture.biometrics.setResult(.cancelled)
        let cancelled = try await lock.unlockWithBiometrics(reason: "Unlock")
        XCTAssertEqual(cancelled, .cancelled)
        XCTAssertEqual(lock.state, .locked)
        XCTAssertEqual(lock.failedAttempts, 0, "biometric failures are not passcode failures")
    }

    func testUnavailableBiometricsFallBackToThePasscode() async throws {
        let fixture = LockFixture()
        let lock = try await fixture.launchWithPasscode(biometrics: true)
        fixture.biometrics.setAvailability(.unavailable)
        XCTAssertEqual(lock.biometricAvailability(), .unavailable)

        let outcome = try await lock.unlockWithBiometrics(reason: "Unlock")
        XCTAssertEqual(outcome, .unavailable)
        XCTAssertEqual(lock.state, .locked)
        let result = try await lock.unlock(passcode: "2468")
        XCTAssertEqual(result, .accepted)
    }

    func testBiometricsAreOffUntilTurnedOn() async throws {
        let fixture = LockFixture()
        await assertThrows(AppLockError.passcodeNotSet) {
            _ = try await fixture.launch().enableBiometrics(reason: "Turn on")
        }
        let lock = try await fixture.launchWithPasscode()
        let outcome = try await lock.unlockWithBiometrics(reason: "Unlock")
        XCTAssertEqual(outcome, .notEnabled)
        XCTAssertTrue(fixture.biometrics.promptReasons.isEmpty)

        _ = try await lock.unlock(passcode: "2468")
        fixture.biometrics.setResult(.failed)
        let failedToEnable = try await lock.enableBiometrics(reason: "Turn on")
        XCTAssertEqual(failedToEnable, .failed)
        XCTAssertFalse(lock.isBiometricsEnabled)
    }

    /// A face or finger added since biometrics were turned on must not open
    /// the app: biometrics turn off and the passcode is needed.
    func testAChangedEnrolmentTurnsBiometricsOff() async throws {
        let fixture = LockFixture()
        fixture.biometrics.setResult(.success(enrollment: Data([1, 2, 3])))
        let lock = try await fixture.launchWithPasscode(biometrics: true)

        fixture.biometrics.setResult(.success(enrollment: Data([1, 2, 4])))
        let outcome = try await lock.unlockWithBiometrics(reason: "Unlock")
        XCTAssertEqual(outcome, .enrollmentChanged)
        XCTAssertEqual(lock.state, .locked)
        XCTAssertFalse(lock.isBiometricsEnabled)
        XCTAssertNil(try fixture.secrets.data(for: SecretAccount.biometricsState))

        let again = try await lock.unlockWithBiometrics(reason: "Unlock")
        XCTAssertEqual(again, .notEnabled)
    }

    func testBiometricsWorkDuringAPasscodeWaitAndEndIt() async throws {
        let fixture = LockFixture()
        let lock = try await fixture.launchWithPasscode(biometrics: true)
        for _ in 1...5 {
            _ = try await lock.unlock(passcode: "1111")
        }
        XCTAssertEqual(lock.retryDelay(), 60)

        let outcome = try await lock.unlockWithBiometrics(reason: "Unlock")
        XCTAssertEqual(outcome, .succeeded)
        XCTAssertEqual(lock.failedAttempts, 0)
        XCTAssertEqual(lock.retryDelay(), 0)
        XCTAssertEqual(fixture.launch().failedAttempts, 0)
    }

    // MARK: - When the app locks

    func testBackgroundLocksAndAnyInactivePhaseShields() async throws {
        let lock = try await LockFixture().launchWithPasscode()
        _ = try await lock.unlock(passcode: "2468")
        lock.scenePhaseChanged(to: .active)
        XCTAssertFalse(lock.isShielded)

        lock.scenePhaseChanged(to: .inactive)
        XCTAssertTrue(lock.isShielded)
        XCTAssertEqual(lock.state, .unlocked, "inactive alone only shields")

        lock.scenePhaseChanged(to: .active)
        XCTAssertFalse(lock.isShielded)

        lock.scenePhaseChanged(to: .inactive)
        lock.scenePhaseChanged(to: .background)
        XCTAssertTrue(lock.isShielded)
        XCTAssertEqual(lock.state, .locked)

        lock.scenePhaseChanged(to: .inactive)
        lock.scenePhaseChanged(to: .active)
        XCTAssertFalse(lock.isShielded)
        XCTAssertEqual(lock.state, .locked)
    }

    func testTheShieldCoversTheTaskSwitcherWithoutAPasscodeToo() {
        let lock = LockFixture().launch()
        lock.scenePhaseChanged(to: .inactive)
        XCTAssertTrue(lock.isShielded)
        lock.scenePhaseChanged(to: .active)
        XCTAssertFalse(lock.isShielded)
    }

    func testAGracePeriodLocksOnlyAfterTheAppWasAwayLongEnough() async throws {
        let fixture = LockFixture(gracePeriod: 60)
        let lock = try await fixture.launchWithPasscode()
        _ = try await lock.unlock(passcode: "2468")

        lock.scenePhaseChanged(to: .background)
        XCTAssertTrue(lock.isShielded)
        XCTAssertEqual(lock.state, .unlocked)
        fixture.clock.advance(by: 59)
        lock.scenePhaseChanged(to: .active)
        XCTAssertEqual(lock.state, .unlocked)

        lock.scenePhaseChanged(to: .background)
        fixture.clock.advance(by: 60)
        lock.scenePhaseChanged(to: .inactive)
        XCTAssertEqual(lock.state, .locked)
        XCTAssertEqual(fixture.launch().state, .locked, "a relaunch always locks")
    }

    /// A check that finishes after the app was locked again leaves it locked.
    func testLockingDuringACheckKeepsTheAppLocked() async throws {
        let lock = try await LockFixture().launchWithPasscode()
        let attempt = Task { try await lock.unlock(passcode: "2468") }
        while !lock.isBusy {
            await Task.yield()
        }
        lock.lock()
        let result = try await attempt.value
        XCTAssertEqual(result, .accepted)
        XCTAssertEqual(lock.state, .locked)
        XCTAssertFalse(lock.isBusy)
    }

    func testOnlyOneCheckRunsAtATime() async throws {
        let lock = try await LockFixture().launchWithPasscode()
        let attempt = Task { try await lock.unlock(passcode: "1111") }
        while !lock.isBusy {
            await Task.yield()
        }
        await assertThrows(AppLockError.busy) { _ = try await lock.unlock(passcode: "2468") }
        _ = try await attempt.value
        XCTAssertEqual(lock.failedAttempts, 1)
    }

    /// A Keychain that cannot be read at launch keeps the lock shut, and the
    /// lock reads again when the scene becomes active.
    func testAnUnreadableKeychainAtLaunchFailsClosed() async throws {
        let secrets = SwitchableSecretStore()
        secrets.isReadable = false
        let fixture = LockFixture(secrets: secrets)
        let lock = fixture.launch()
        XCTAssertEqual(lock.state, .locked)
        XCTAssertTrue(lock.isEnabled)
        lock.scenePhaseChanged(to: .active)
        XCTAssertEqual(lock.state, .locked)

        secrets.isReadable = true
        lock.scenePhaseChanged(to: .active)
        XCTAssertEqual(lock.state, .unlocked, "no passcode is stored")
        XCTAssertFalse(lock.isEnabled)

        try await lock.setPasscode("2468")
        secrets.isReadable = false
        let relaunched = fixture.launch()
        secrets.isReadable = true
        relaunched.scenePhaseChanged(to: .active)
        XCTAssertEqual(relaunched.state, .locked)
        let result = try await relaunched.unlock(passcode: "2468")
        XCTAssertEqual(result, .accepted)
    }

    // MARK: - Helpers

    private func assertThrows<E: Error & Equatable>(_ expected: E, file: StaticString = #filePath, line: UInt = #line,
                                                    _ body: () async throws -> Void) async {
        do {
            try await body()
            XCTFail("expected \(expected)", file: file, line: line)
        } catch let error as E {
            XCTAssertEqual(error, expected, file: file, line: line)
        } catch {
            XCTFail("expected \(expected), got \(error)", file: file, line: line)
        }
    }
}

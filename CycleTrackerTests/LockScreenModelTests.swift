import CycleStore
import Foundation
import XCTest
@testable import CycleTracker

/// The lock screen's behaviour (task 8.11; Req 9.4, 9.5): passcode entry,
/// feedback, the escalating delay, and when the biometric key shows.
@MainActor
final class LockScreenModelTests: XCTestCase {
    private var announcements = LockAnnouncementLog()

    override func setUp() async throws {
        announcements = LockAnnouncementLog()
    }

    private func model(_ rig: LockTestRig) -> LockScreenModel {
        LockScreenModel(lock: rig.lock, announce: announcements.post)
    }

    // MARK: - Passcode

    func testTheRightPasscodeUnlocks() async throws {
        let rig = try await LockTestRig.make()
        let screen = model(rig)
        XCTAssertEqual(rig.lock.state, .locked)

        await screen.type("2468")
        XCTAssertEqual(rig.lock.state, .unlocked)
        XCTAssertNil(screen.feedback)
        XCTAssertNil(screen.message)
        XCTAssertEqual(screen.passcode.count, 0)
        XCTAssertEqual(rig.lock.failedAttempts, 0)
        XCTAssertEqual(screen.wrongEntries, 0)
    }

    func testAWrongPasscodeShowsNeutralFeedbackAndIsCounted() async throws {
        let rig = try await LockTestRig.make()
        let screen = model(rig)

        await screen.type("1111")
        XCTAssertEqual(rig.lock.state, .locked)
        XCTAssertEqual(screen.feedback, .wrongPasscode)
        XCTAssertEqual(screen.message?.text, "Wrong passcode. Try again.")
        XCTAssertEqual(rig.lock.failedAttempts, 1)
        XCTAssertEqual(screen.wrongEntries, 1, "shakes and plays the error haptic")
        XCTAssertEqual(screen.passcode.count, 0, "the dots clear")
        XCTAssertTrue(screen.canEnterDigits, "one free wrong try, so no wait")
        XCTAssertEqual(announcements.items, ["Wrong passcode. Try again."])

        await screen.type("1112")
        XCTAssertEqual(rig.lock.failedAttempts, 2)
        XCTAssertEqual(screen.wrongEntries, 2)
    }

    func testTheKeypadTakesFourDigitsAndDeleteRemovesOne() async throws {
        let rig = try await LockTestRig.make()
        let screen = model(rig)

        screen.enterDigit(1)
        screen.enterDigit(2)
        XCTAssertEqual(screen.passcode.count, 2)
        XCTAssertEqual(LockText.digitsEntered(screen.passcode.count, of: PasscodeFormat.length), "2 of 4 digits entered")
        screen.deleteBackward()
        XCTAssertEqual(screen.passcode.count, 1)
        screen.enterDigit(10)
        XCTAssertEqual(screen.passcode.count, 1, "only 0 to 9")
        XCTAssertEqual(String(describing: screen.passcode), "PasscodeBuffer(1 of 4, redacted)")
        XCTAssertEqual(rig.lock.failedAttempts, 0, "nothing is checked before the fourth digit")
    }

    func testLeavingTheAppClearsAHalfTypedPasscode() async throws {
        let rig = try await LockTestRig.make()
        let screen = model(rig)
        screen.enterDigit(2)
        screen.enterDigit(4)
        screen.scenePhaseChanged(to: .inactive)
        XCTAssertEqual(screen.passcode.count, 2)
        screen.scenePhaseChanged(to: .background)
        XCTAssertEqual(screen.passcode.count, 0)
    }

    func testAKeychainFailureSaysSoWithoutCountingAnAttempt() async throws {
        let secrets = LockFlakySecretStore()
        let rig = try await LockTestRig.make(secrets: secrets)
        let screen = model(rig)
        secrets.setFailing(true)

        await screen.type("2468")
        XCTAssertEqual(rig.lock.state, .locked)
        XCTAssertEqual(screen.feedback, .checkFailed)
        XCTAssertEqual(screen.message?.text, "Couldn’t check your passcode. Try again.")
        XCTAssertEqual(screen.wrongEntries, 0, "not a wrong passcode, so no shake")

        secrets.setFailing(false)
        await screen.type("2468")
        XCTAssertEqual(rig.lock.state, .unlocked)
    }

    // MARK: - Escalating delay

    func testTheDelayDisablesInputAndCountsDown() async throws {
        let rig = try await LockTestRig.make()
        let screen = model(rig)

        await screen.type("1111")
        await screen.type("1112")
        XCTAssertTrue(screen.isWaiting)
        XCTAssertEqual(screen.retryRemaining, 30)
        XCTAssertFalse(screen.canEnterDigits)
        XCTAssertEqual(screen.message?.text, "Try again in 0:30")
        XCTAssertEqual(screen.message?.spokenText, "Try again in 30 seconds")
        XCTAssertEqual(screen.message?.isCountdown, true)
        XCTAssertEqual(announcements.items.last, "Wrong passcode. Try again in 30 seconds.")

        screen.enterDigit(2)
        XCTAssertEqual(screen.passcode.count, 0, "digits are off while waiting")

        rig.clock.advance(by: 10)
        screen.refreshRetryDelay()
        XCTAssertEqual(screen.retryRemaining, 20)
        XCTAssertEqual(screen.message?.text, "Try again in 0:20")
        XCTAssertFalse(screen.canEnterDigits)

        rig.clock.advance(by: 20)
        screen.refreshRetryDelay()
        XCTAssertFalse(screen.isWaiting)
        XCTAssertTrue(screen.canEnterDigits)
        XCTAssertNil(screen.message)
        XCTAssertEqual(announcements.items.last, "You can try again now.")

        await screen.type("2468")
        XCTAssertEqual(rig.lock.state, .unlocked)
    }

    func testTheNextWaitIsLongerAndSurvivesARelaunch() async throws {
        let rig = try await LockTestRig.make()
        let screen = model(rig)
        await screen.type("1111")
        await screen.type("1112")
        rig.clock.advance(by: 30)
        screen.refreshRetryDelay()
        await screen.type("1113")
        XCTAssertEqual(screen.retryRemaining, 60)
        XCTAssertEqual(screen.message?.text, "Try again in 1:00")
        XCTAssertEqual(screen.message?.spokenText, "Try again in 1 minute")

        rig.clock.advance(by: 15)
        let relaunched = LockScreenModel(lock: rig.lock, announce: announcements.post)
        XCTAssertTrue(relaunched.isWaiting, "a new lock screen shows the wait still running")
        XCTAssertEqual(relaunched.retryRemaining, 45)
        XCTAssertFalse(relaunched.canEnterDigits)
    }

    func testTheCountdownStopsWhenTheWaitEnds() async throws {
        let rig = try await LockTestRig.make(delays: EscalatingDelay(freeAttempts: 0, delays: [5]))
        let screen = model(rig)
        await screen.type("1111")
        XCTAssertEqual(screen.retryRemaining, 5)

        let countdown = Task { await screen.runCountdown() }
        rig.clock.advance(by: 5)
        await countdown.value
        XCTAssertFalse(screen.isWaiting)
        XCTAssertTrue(screen.canEnterDigits)
    }

    func testWaitFormatting() {
        XCTAssertEqual(LockWaitFormat.clock(45), "0:45")
        XCTAssertEqual(LockWaitFormat.clock(44.2), "0:45", "rounds up, never shows 0:00 while waiting")
        XCTAssertEqual(LockWaitFormat.clock(299), "4:59")
        XCTAssertEqual(LockWaitFormat.clock(3600), "1:00:00")
        XCTAssertEqual(LockWaitFormat.spoken(300), "5 minutes")
        XCTAssertEqual(LockWaitFormat.spoken(3600), "1 hour")
    }

    // MARK: - Biometric key

    func testNoBiometricKeyWhenBiometricsAreOff() async throws {
        let rig = try await LockTestRig.make(biometricsOn: false)
        let screen = model(rig)
        XCTAssertNil(screen.biometricKind)

        screen.scenePhaseChanged(to: .active)
        await screen.pendingWork?.value
        XCTAssertEqual(rig.biometrics.promptReasons, [], "nothing is offered")
    }

    func testNoBiometricKeyWhenTheDeviceCannotUseThem() async throws {
        let rig = try await LockTestRig.make(biometricsOn: true)
        rig.biometrics.setAvailability(.unavailable)
        let screen = model(rig)
        XCTAssertNil(screen.biometricKind)

        screen.scenePhaseChanged(to: .active)
        await screen.pendingWork?.value
        XCTAssertEqual(rig.biometrics.promptReasons, ["Test"], "only the prompt that turned biometrics on")
    }

    func testTheKeyMatchesTheDevicesBiometrics() async throws {
        let rig = try await LockTestRig.make(biometricsOn: true)
        let screen = model(rig)
        for kind in [BiometryKind.faceID, .touchID, .opticID] {
            rig.biometrics.setAvailability(.available(kind))
            screen.refreshBiometrics()
            XCTAssertEqual(screen.biometricKind, kind)
        }
        XCTAssertEqual(LockText.unlock(with: .faceID), "Unlock with Face ID")
        XCTAssertEqual(LockText.unlock(with: .touchID), "Unlock with Touch ID")
    }

    func testEachBiometricOutcome() async throws {
        struct Case {
            let name: String
            let setUp: @MainActor (LockTestRig) throws -> Void
            let expected: BiometricOutcome
            let keyShown: Bool
            let feedback: LockScreenModel.Feedback?
        }
        let cases: [Case] = [
            Case(name: "succeeded", setUp: { _ in }, expected: .succeeded, keyShown: true, feedback: nil),
            Case(name: "failed", setUp: { $0.biometrics.setResult(.failed) }, expected: .failed, keyShown: true, feedback: nil),
            Case(name: "cancelled", setUp: { $0.biometrics.setResult(.cancelled) }, expected: .cancelled, keyShown: true, feedback: nil),
            Case(name: "unavailable", setUp: { $0.biometrics.setAvailability(.unavailable) },
                 expected: .unavailable, keyShown: false, feedback: nil),
            Case(name: "notEnabled", setUp: { try $0.secrets.removeData(for: SecretAccount.biometricsState) },
                 expected: .notEnabled, keyShown: false, feedback: nil),
            Case(name: "enrollmentChanged", setUp: { $0.biometrics.setResult(.success(enrollment: Data([2]))) },
                 expected: .enrollmentChanged, keyShown: false, feedback: .biometricsChanged),
        ]
        for testCase in cases {
            announcements = LockAnnouncementLog()
            let rig = try await LockTestRig.make(biometricsOn: true)
            let screen = model(rig)
            XCTAssertEqual(screen.biometricKind, .faceID, testCase.name)
            try testCase.setUp(rig)

            await screen.useBiometrics()
            let unlocked = testCase.expected == .succeeded
            XCTAssertEqual(rig.lock.state, unlocked ? .unlocked : .locked, testCase.name)
            if !unlocked {
                XCTAssertEqual(screen.biometricKind != nil, testCase.keyShown, "\(testCase.name): key shown")
            }
            XCTAssertEqual(screen.feedback, testCase.feedback, testCase.name)
        }
    }

    func testAnEnrolmentChangeAsksForThePasscode() async throws {
        let rig = try await LockTestRig.make(biometricsOn: true)
        rig.biometrics.setResult(.success(enrollment: Data([2])))
        let screen = model(rig)
        await screen.useBiometrics()
        XCTAssertEqual(screen.message?.text, LockText.string(.lockBiometricsChanged))
        XCTAssertEqual(announcements.items, [LockText.string(.lockBiometricsChanged)])
        XCTAssertFalse(rig.lock.isBiometricsEnabled)

        await screen.type("2468")
        XCTAssertEqual(rig.lock.state, .unlocked)
    }

    func testBiometricsAreOfferedOnceEachTimeTheAppComesForward() async throws {
        let rig = try await LockTestRig.make(biometricsOn: true)
        rig.biometrics.setResult(.cancelled)
        let screen = model(rig)
        // Prompts on the lock screen, after the one that turned biometrics on.
        let baseline = rig.biometrics.promptReasons.count
        var offers: [String] { Array(rig.biometrics.promptReasons.dropFirst(baseline)) }

        screen.scenePhaseChanged(to: .active)
        await screen.pendingWork?.value
        XCTAssertEqual(offers, ["Unlock the app"])

        // The prompt itself passes through inactive; cancelling must not bring it back.
        screen.scenePhaseChanged(to: .inactive)
        screen.scenePhaseChanged(to: .active)
        await screen.pendingWork?.value
        XCTAssertEqual(offers.count, 1)

        screen.scenePhaseChanged(to: .inactive)
        screen.scenePhaseChanged(to: .background)
        screen.scenePhaseChanged(to: .inactive)
        screen.scenePhaseChanged(to: .active)
        await screen.pendingWork?.value
        XCTAssertEqual(offers.count, 2, "offered again after a return from the background")
        XCTAssertEqual(rig.lock.state, .locked)
    }

    func testTheAutomaticOfferUnlocks() async throws {
        let rig = try await LockTestRig.make(biometricsOn: true)
        let screen = model(rig)
        screen.scenePhaseChanged(to: .active)
        await screen.pendingWork?.value
        XCTAssertEqual(rig.lock.state, .unlocked)
    }

    func testBiometricsStillWorkDuringTheWait() async throws {
        let rig = try await LockTestRig.make(biometricsOn: true,
                                             delays: EscalatingDelay(freeAttempts: 0, delays: [60]))
        let screen = model(rig)
        await screen.type("1111")
        XCTAssertTrue(screen.isWaiting)
        XCTAssertEqual(screen.biometricKind, .faceID, "the key stays while waiting")

        await screen.useBiometrics()
        XCTAssertEqual(rig.lock.state, .unlocked)
        XCTAssertEqual(rig.lock.failedAttempts, 0)
    }
}

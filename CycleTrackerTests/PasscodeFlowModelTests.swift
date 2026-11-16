import CycleStore
import Foundation
import XCTest
@testable import CycleTracker

/// The set, change and turn-off passcode flows that Settings presents
/// (task 8.11; Req 9.4).
@MainActor
final class PasscodeFlowModelTests: XCTestCase {
    private var announcements = LockAnnouncementLog()

    override func setUp() async throws {
        announcements = LockAnnouncementLog()
    }

    private func flow(_ rig: LockTestRig, _ purpose: PasscodeFlowModel.Purpose) -> PasscodeFlowModel {
        PasscodeFlowModel(lock: rig.lock, purpose: purpose, announce: announcements.post)
    }

    /// Locks and checks which passcode opens the lock now.
    private func assertOpens(_ rig: LockTestRig, with passcode: String, not old: String? = nil,
                             file: StaticString = #filePath, line: UInt = #line) async throws {
        rig.lock.lock()
        if let old {
            let result = try await rig.lock.unlock(passcode: old)
            XCTAssertNotEqual(result, .accepted, "the old passcode no longer opens the lock", file: file, line: line)
        }
        let result = try await rig.lock.unlock(passcode: passcode)
        XCTAssertEqual(result, .accepted, file: file, line: line)
    }

    // MARK: - Set

    func testSetAsksTwiceThenSavesThePasscode() async throws {
        let rig = try await LockTestRig.make(passcode: nil)
        let model = flow(rig, .set)
        XCTAssertEqual(model.step, .choose)
        XCTAssertEqual(model.title, "Choose a passcode")
        XCTAssertNotNil(model.subtitle)

        await model.type("1357")
        XCTAssertEqual(model.step, .confirm)
        XCTAssertEqual(model.title, "Enter it again")
        XCTAssertEqual(model.passcode.count, 0)
        XCTAssertFalse(rig.lock.isEnabled, "nothing is saved before the confirmation")
        XCTAssertEqual(announcements.items.last, "Enter it again")

        await model.type("1357")
        XCTAssertEqual(model.outcome, .saved)
        XCTAssertTrue(rig.lock.isEnabled)
        XCTAssertEqual(rig.lock.state, .unlocked, "setting a passcode does not lock the app")
        XCTAssertFalse(model.canEnterDigits, "the finished flow takes no more input")
        try await assertOpens(rig, with: "1357")
    }

    func testSetMismatchClearsBothAndStartsAgain() async throws {
        let rig = try await LockTestRig.make(passcode: nil)
        let model = flow(rig, .set)

        await model.type("1357")
        await model.type("1358")
        XCTAssertEqual(model.step, .choose)
        XCTAssertEqual(model.feedback, .mismatch)
        XCTAssertEqual(model.message?.text, "Those didn’t match. Choose a passcode again.")
        XCTAssertEqual(model.wrongEntries, 1, "shakes and plays the error haptic")
        XCTAssertNil(model.outcome)
        XCTAssertFalse(rig.lock.isEnabled)
        XCTAssertEqual(announcements.items.last, "Those didn’t match. Choose a passcode again.")

        await model.type("2468")
        XCTAssertNil(model.feedback, "choosing again clears the mismatch")
        await model.type("2468")
        XCTAssertEqual(model.outcome, .saved)
        try await assertOpens(rig, with: "2468", not: "1357")
    }

    func testSetWhenAPasscodeExistsDoesNotReplaceIt() async throws {
        let rig = try await LockTestRig.make(locked: false)
        let model = flow(rig, .set)
        await model.type("1357")
        await model.type("1357")
        XCTAssertEqual(model.feedback, .saveFailed)
        XCTAssertNil(model.outcome)
        try await assertOpens(rig, with: "2468")
    }

    // MARK: - Change

    func testChangeNeedsTheCurrentPasscode() async throws {
        let rig = try await LockTestRig.make(locked: false)
        let model = flow(rig, .change)
        XCTAssertEqual(model.step, .current)
        XCTAssertEqual(model.title, "Enter your current passcode")

        await model.type("1111")
        XCTAssertEqual(model.step, .current, "a wrong current passcode goes no further")
        XCTAssertEqual(model.feedback, .wrongPasscode)
        XCTAssertEqual(model.message?.text, "Wrong passcode. Try again.")
        XCTAssertEqual(rig.lock.failedAttempts, 1, "counted like any other attempt")
        XCTAssertEqual(model.wrongEntries, 1)

        await model.type("2468")
        XCTAssertEqual(model.step, .choose)
        XCTAssertEqual(model.title, "Choose a new passcode")
        XCTAssertNil(model.feedback)
        XCTAssertEqual(rig.lock.failedAttempts, 0)

        await model.type("1357")
        XCTAssertEqual(model.step, .confirm)
        await model.type("1357")
        XCTAssertEqual(model.outcome, .saved)
        XCTAssertTrue(rig.lock.isEnabled)
        try await assertOpens(rig, with: "1357", not: "2468")
    }

    func testCheckingTheCurrentPasscodeKeepsIt() async throws {
        let rig = try await LockTestRig.make(locked: false)
        let model = flow(rig, .change)
        await model.type("2468")
        XCTAssertEqual(model.step, .choose)
        // Abandoned here (Cancel): the passcode is unchanged.
        try await assertOpens(rig, with: "2468")
    }

    func testChangeMismatchGoesBackToChoosingNotToTheStart() async throws {
        let rig = try await LockTestRig.make(locked: false)
        let model = flow(rig, .change)
        await model.type("2468")
        await model.type("1357")
        await model.type("9999")
        XCTAssertEqual(model.step, .choose)
        XCTAssertEqual(model.feedback, .mismatch)

        await model.type("1357")
        await model.type("1357")
        XCTAssertEqual(model.outcome, .saved)
        try await assertOpens(rig, with: "1357")
    }

    func testWrongCurrentPasscodesHitTheDelay() async throws {
        let rig = try await LockTestRig.make(locked: false, delays: EscalatingDelay(freeAttempts: 0, delays: [30]))
        let model = flow(rig, .change)
        await model.type("1111")
        XCTAssertTrue(model.isWaiting)
        XCTAssertFalse(model.canEnterDigits)
        XCTAssertEqual(model.message?.text, "Try again in 0:30")
        XCTAssertEqual(announcements.items.last, "Wrong passcode. Try again in 30 seconds.")

        model.enterDigit(2)
        XCTAssertEqual(model.passcode.count, 0)

        rig.clock.advance(by: 30)
        model.refreshRetryDelay()
        XCTAssertTrue(model.canEnterDigits)
        await model.type("2468")
        XCTAssertEqual(model.step, .choose)
    }

    func testAFlowOpenedDuringAWaitShowsIt() async throws {
        let rig = try await LockTestRig.make(locked: false, delays: EscalatingDelay(freeAttempts: 0, delays: [30]))
        await flow(rig, .change).type("1111")
        rig.clock.advance(by: 10)

        let reopened = flow(rig, .change)
        XCTAssertEqual(reopened.retryRemaining, 20)
        XCTAssertFalse(reopened.canEnterDigits)
    }

    // MARK: - Turn off

    func testTurnOffNeedsTheCurrentPasscode() async throws {
        let rig = try await LockTestRig.make(biometricsOn: true, locked: false)
        let model = flow(rig, .turnOff)
        XCTAssertEqual(model.step, .current)
        XCTAssertEqual(model.title, "Enter your passcode to turn the lock off")

        await model.type("1111")
        XCTAssertEqual(model.feedback, .wrongPasscode)
        XCTAssertTrue(rig.lock.isEnabled)

        await model.type("2468")
        XCTAssertEqual(model.outcome, .turnedOff)
        XCTAssertFalse(rig.lock.isEnabled)
        XCTAssertFalse(rig.lock.isBiometricsEnabled)
        rig.lock.lock()
        XCTAssertEqual(rig.lock.state, .unlocked, "no passcode, so nothing locks")
    }
}

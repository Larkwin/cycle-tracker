@testable import CycleStore
import Foundation
import XCTest

/// Stands in for the view models the app root builds inside the scope. It
/// holds log data, so it must not exist while the app is locked.
@MainActor
private final class FakeScreenModels {
    let visibleLog = ["2026-11-01: bleed, heavy"]
}

@MainActor
final class UnlockedScopeTests: XCTestCase {
    func testContentIsBuiltOnlyWhileUnlockedAndDroppedOnLock() async throws {
        let lock = try await LockFixture().launchWithPasscode()
        var builds = 0
        let scope = UnlockedScope(lock: lock) { () -> FakeScreenModels in
            builds += 1
            return FakeScreenModels()
        }
        XCTAssertNil(scope.content, "nothing is built while locked")
        XCTAssertEqual(builds, 0)

        _ = try await lock.unlock(passcode: "2468")
        weak let first = scope.content
        XCTAssertNotNil(first)
        XCTAssertEqual(builds, 1)

        lock.lock()
        XCTAssertNil(scope.content)
        XCTAssertNil(first, "the models are released as soon as the app locks")

        _ = try await lock.unlock(passcode: "2468")
        XCTAssertEqual(builds, 2, "each unlock builds fresh models")
        XCTAssertNotNil(scope.content)
    }

    func testFailedAttemptsBuildNothing() async throws {
        let fixture = LockFixture()
        let lock = try await fixture.launchWithPasscode(biometrics: true)
        var builds = 0
        let scope = UnlockedScope(lock: lock) { () -> FakeScreenModels in
            builds += 1
            return FakeScreenModels()
        }
        _ = try await lock.unlock(passcode: "1111")
        fixture.biometrics.setResult(.failed)
        _ = try await lock.unlockWithBiometrics(reason: "Unlock")
        lock.scenePhaseChanged(to: .active)
        XCTAssertNil(scope.content)
        XCTAssertEqual(builds, 0)
    }

    func testGoingToTheBackgroundDropsTheContent() async throws {
        let lock = try await LockFixture().launchWithPasscode()
        _ = try await lock.unlock(passcode: "2468")
        let scope = UnlockedScope(lock: lock) { FakeScreenModels() }
        XCTAssertNotNil(scope.content)

        lock.scenePhaseChanged(to: .inactive)
        XCTAssertNotNil(scope.content, "inactive only shields, so the user keeps their place")
        lock.scenePhaseChanged(to: .background)
        XCTAssertNil(scope.content)
    }

    func testWithoutAPasscodeContentIsBuiltAtOnceAndKept() {
        let lock = LockFixture().launch()
        let scope = UnlockedScope(lock: lock) { FakeScreenModels() }
        XCTAssertNotNil(scope.content)
        lock.scenePhaseChanged(to: .background)
        XCTAssertNotNil(scope.content)
    }
}

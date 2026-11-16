import CycleFeatures
import XCTest
@testable import CycleTracker

/// The built Info.plist permits the sharing sync background task (task 6.8):
/// `Config/CycleTracker-Info.plist` is merged into the generated one, and the
/// generated keys are still there.
final class BackgroundSyncInfoPlistTests: XCTestCase {
    func testTheShareSyncTaskIsPermittedAndBackgroundFetchIsOn() throws {
        let info = Bundle.main.infoDictionary ?? [:]
        let permitted = try XCTUnwrap(info["BGTaskSchedulerPermittedIdentifiers"] as? [String])
        XCTAssertEqual(permitted, [BackgroundShareSync.taskIdentifier()])
        XCTAssertEqual(BackgroundShareSync.taskIdentifier(), "\(Bundle.main.bundleIdentifier ?? "").share-sync")
        let modes = try XCTUnwrap(info["UIBackgroundModes"] as? [String])
        XCTAssertTrue(modes.contains("fetch"))

        XCTAssertNotNil(info["NSFaceIDUsageDescription"])
        XCTAssertNotNil(info["UIApplicationSceneManifest"])
        XCTAssertNotNil(info["UILaunchScreen"])
    }
}

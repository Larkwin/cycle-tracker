import CycleStore
import XCTest
@testable import CycleTracker

/// The built Info.plist carries the Sharing Service's base URL (task 7.3).
/// Tests run the Debug configuration, which Config/Debug.xcconfig points at
/// SharingDev; Release builds get SharingProd from Config/Release.xcconfig.
final class SharingServiceInfoPlistTests: XCTestCase {
    /// The host of SharingDev's ApiUrl output.
    private let sharingDevHost = "r6kujnythd.execute-api.us-east-1.amazonaws.com"

    func testDebugBuildsPointAtSharingDev() throws {
        let text = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: SharingServiceConfiguration.infoPlistKey)
            as? String)
        XCTAssertEqual(text, "https://\(sharingDevHost)", "the xcconfig value was substituted")
        let url = try XCTUnwrap(SharingServiceConfiguration.baseURL())
        XCTAssertEqual(url.scheme, "https")
        XCTAssertEqual(url.host, sharingDevHost)
        XCTAssertEqual(url.path, "")
    }

    func testThereIsNoPushBackgroundMode() throws {
        let modes = try XCTUnwrap(Bundle.main.infoDictionary?["UIBackgroundModes"] as? [String])
        XCTAssertFalse(modes.contains("remote-notification"), "the first version has no push")
    }
}

import CycleFeatures
import CycleStore
import XCTest
@testable import CycleTracker

/// Confirms the app test target builds, links the app and runs on the simulator.
/// Later tasks add app-level unit tests (themes, copy, view models) here.
final class CycleTrackerSmokeTests: XCTestCase {
    @MainActor
    func testRootViewRendersABody() {
        let view = ContentView(backgroundSync: BackgroundShareSync(availability: AlwaysAvailableProtectedData()))
        XCTAssertNotNil(view.body)
    }
}

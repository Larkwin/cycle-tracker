import XCTest
@testable import CycleTheme

/// The WCAG contrast maths against known values.
final class ContrastTests: XCTestCase {
    func testKnownRatios() {
        XCTAssertEqual(Contrast.ratio(RGB(0x000000), .white), 21, accuracy: 0.001)
        XCTAssertEqual(Contrast.ratio(RGB(0x3B3FB6), RGB(0x3B3FB6)), 1, accuracy: 0.001)
        // #767676 is the lightest grey that passes 4.5:1 on white.
        XCTAssertEqual(Contrast.ratio(RGB(0x767676), .white), 4.54, accuracy: 0.01)
        XCTAssertLessThan(Contrast.ratio(RGB(0x777777), .white), 4.5)
    }

    func testOrderDoesNotMatter() {
        XCTAssertEqual(Contrast.ratio(RGB(0x1E2148), RGB(0xEEF0FA)), Contrast.ratio(RGB(0xEEF0FA), RGB(0x1E2148)))
    }

    func testHexRoundTrips() {
        XCTAssertEqual(RGB(0x0F2E2E).hex, "#0F2E2E")
        XCTAssertEqual(RGB(0x0F2E2E), RGB(red: 0x0F, green: 0x2E, blue: 0x2E))
    }
}

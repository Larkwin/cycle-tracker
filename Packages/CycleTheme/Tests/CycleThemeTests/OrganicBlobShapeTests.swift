import SwiftUI
import XCTest
import CycleTheme

/// The hero blob's shape is public in CycleTheme, so the start-up sequences
/// can draw it (implementation plan, phase 3).
final class OrganicBlobShapeTests: XCTestCase {
    func testTheBlobFillsItsRect() {
        let rect = CGRect(x: 24, y: 137, width: 342, height: 306)
        for shape in [OrganicBlobShape.heroFront, .heroBack] {
            let bounds = shape.path(in: rect).boundingRect
            XCTAssertEqual(bounds.minX, rect.minX, accuracy: 0.01)
            XCTAssertEqual(bounds.minY, rect.minY, accuracy: 0.01)
            XCTAssertEqual(bounds.maxX, rect.maxX, accuracy: 0.01)
            XCTAssertEqual(bounds.maxY, rect.maxY, accuracy: 0.01)
        }
    }

    func testTheHeroShapesAreTheDesignsRadii() {
        XCTAssertEqual(OrganicBlobShape.heroFront.horizontal, [0.58, 0.42, 0.52, 0.48])
        XCTAssertEqual(OrganicBlobShape.heroFront.vertical, [0.46, 0.54, 0.46, 0.54])
        XCTAssertEqual(OrganicBlobShape.heroBack.horizontal, [0.46, 0.54, 0.41, 0.59])
        XCTAssertEqual(OrganicBlobShape.heroBack.vertical, [0.55, 0.43, 0.57, 0.45])
    }
}

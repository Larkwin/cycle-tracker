import SwiftUI
import XCTest
@testable import CycleTheme

/// The bundled timelines are the designed ones, byte for byte, and decode into
/// the values the Today dressing reads (docs/costume-launch/<variant>/
/// timeline.json). Values are literals copied from the JSON.
final class CostumeTimelineTests: XCTestCase {
    /// The repository's docs/costume-launch folder, found from this file.
    private var docs: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // CycleThemeTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // CycleTheme
            .deletingLastPathComponent() // Packages
            .deletingLastPathComponent() // the repository
            .appendingPathComponent("docs/costume-launch", isDirectory: true)
    }

    func testTheBundledCopiesMatchTheDocs() throws {
        for variant in CostumeVariant.allCases {
            let designed = try Data(contentsOf: docs.appendingPathComponent("\(variant.rawValue)/timeline.json"))
            XCTAssertEqual(try CostumeTimelines.data(variant), designed,
                           "copy docs/costume-launch/\(variant.rawValue)/timeline.json into Timelines/\(variant.rawValue).json")
        }
    }

    func testEachVariantIsACostumeTheme() {
        XCTAssertEqual(CostumeVariant.allCases.map(\.themeID), ThemeID.costumes)
        for id in ThemeID.allCases {
            XCTAssertEqual(CostumeVariant(themeID: id)?.themeID, ThemeID.costumes.contains(id) ? id : nil)
        }
    }

    func testTheFrameCounts() {
        let elevator = CostumeTimelines.elevator
        let vampire = CostumeTimelines.vampire
        let slasher = CostumeTimelines.slasher
        XCTAssertEqual([elevator.fps, vampire.fps, slasher.fps], [12, 12, 12])
        XCTAssertEqual([elevator.lastFrame, vampire.lastFrame, slasher.lastFrame], [61, 40, 61])
        XCTAssertEqual([elevator.todayInteractiveFrame, vampire.todayInteractiveFrame, slasher.todayInteractiveFrame],
                       [30, 28, 47])
    }

    func testTheElevatorDressing() {
        let elevator = CostumeTimelines.elevator
        XCTAssertEqual(elevator.colors["blood"], RGB(0xD0021B))
        XCTAssertEqual(elevator.topDrips.map(\.x), [14, 58, 112, 168, 240, 278, 302, 352])
        XCTAssertEqual(elevator.topDrips.map(\.width), [7, 6, 8, 6, 9, 6, 8, 7])
        XCTAssertEqual(elevator.topDrips.map(\.finalLength), [44, 30, 50, 26, 96, 54, 110, 40])
        XCTAssertEqual(elevator.tabBarDrips.map(\.x), [104, 194, 284])
        XCTAssertEqual(elevator.tabBarDrips.map(\.finalLength), [40, 58, 30])
        XCTAssertEqual(elevator.heroDrips.map(\.x), [150, 206, 244])
        XCTAssertEqual(elevator.heroDrips.map(\.width), [7, 9, 6])
        XCTAssertEqual(elevator.heroDrips.map(\.finalLength), [30, 31, 24])
        XCTAssertEqual(elevator.spatter.map(\.x), [362, 376, 348, 28, 16, 44, 330, 346])
        XCTAssertEqual(elevator.spatter.map(\.y), [166, 190, 148, 402, 378, 424, 708, 722])
        XCTAssertEqual(elevator.spatter.map(\.radius), [5, 3, 2.5, 4.5, 2.5, 2.5, 4, 2.5])
        XCTAssertTrue(elevator.shapes.topBand.d.hasPrefix("M-10 -10 L400 -10 L400 10 C392 14"))
        XCTAssertTrue(elevator.shapes.tabBarBand.d.hasPrefix("M64 762 C66 753"))
        for drip in elevator.topDrips + elevator.tabBarDrips + elevator.heroDrips {
            XCTAssertEqual(drip.offsetY.last, 0, "every drip ends at full length")
        }
    }

    /// The drip formula reproduces the JSON's own worked example.
    func testTheDripShapeMatchesTheWorkedExample() throws {
        let expected = try SVGPath.parse(
            "M10.5 -40 L10.5 32.8 C10.5 35.6 8.4 36.3 8.4 39.8 A5.6 5.6 0 0 0 19.6 39.8 C19.6 36.3 17.5 35.6 17.5 32.8 L17.5 -40 Z")
        let drip = DripShape.path(x: 14, width: 7, length: 44)
        XCTAssertEqual(drip.boundingRect.minX, expected.boundingRect.minX, accuracy: 0.01)
        XCTAssertEqual(drip.boundingRect.maxX, expected.boundingRect.maxX, accuracy: 0.01)
        XCTAssertEqual(drip.boundingRect.minY, expected.boundingRect.minY, accuracy: 0.01)
        XCTAssertEqual(drip.boundingRect.maxY, expected.boundingRect.maxY, accuracy: 0.01)
        XCTAssertEqual(drip.boundingRect.maxY, 44 - 0.6 * 7 + 0.8 * 7, accuracy: 0.01, "the bead's bottom")
    }

    func testTheCoffinDressing() {
        let vampire = CostumeTimelines.vampire
        XCTAssertEqual(vampire.colors["batfill"], RGB(0x07050A))
        XCTAssertEqual(vampire.colors["glow"], RGB(0xFF2E4D))
        XCTAssertEqual(vampire.hangingBats.map(\.x), [238, 288])
        XCTAssertEqual(vampire.perch.at, [328, 756])
        XCTAssertEqual(vampire.shapes.cobweb.paths.count, 7)
        XCTAssertEqual(vampire.shapes.cobweb.paths.first, "M390 0 L316 0")
        XCTAssertEqual(vampire.shapes.cobweb.width, 1)
        XCTAssertEqual(vampire.shapes.hangingBat.eyes, [[-2, 44.5], [2, 44.5]])
        XCTAssertEqual(vampire.shapes.perchedBat.eyes, [[-2, -27.5], [2, -27.5]])
        XCTAssertEqual(vampire.shapes.bat.outlineWidth, 1.1)
        XCTAssertEqual(vampire.shapes.bat.eyeRadius, 1.1)
    }

    func testTheShowerDressing() {
        let slasher = CostumeTimelines.slasher
        XCTAssertEqual(slasher.colors["metal"], RGB(0x5C5A57))
        XCTAssertEqual(slasher.colors["blood"], RGB(0x3B3937))
        XCTAssertEqual(slasher.dressing.rod.y, 22)
        XCTAssertEqual(slasher.dressing.rings.map(\.x), [60, 196, 312])
        XCTAssertEqual(slasher.dressing.spatter.map(\.x), [368, 380, 30, 18, 352])
        XCTAssertEqual(slasher.dressing.spatter.map(\.y), [170, 196, 410, 386, 440])
        XCTAssertEqual(slasher.dressing.spatter.map(\.radius), [4.5, 2.5, 4, 2.2, 3])
        XCTAssertEqual(slasher.shapes.ring.d, "M8 0 A8 8 0 1 1 5.7 -5.7")
        XCTAssertEqual(slasher.shapes.ring.width, 2)
        XCTAssertEqual(slasher.shapes.rod.width, 2.6)
    }
}

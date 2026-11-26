import SwiftUI
import XCTest
@testable import CycleTheme

/// Acceptance checks from the variants' READMEs that no other test pins
/// (implementation plan, phase 8). Both hold for the code as built; these
/// keep them holding.
final class CostumeAcceptanceTests: XCTestCase {
    /// Coffin: "Bat outlines stay 1.1 pt at every scale." A flying bat is
    /// scaled before it is stroked.
    func testBatOutlinesStay1Point1AtEveryScale() {
        let scene = VampireScene.shared
        let bat = FlyingBat(shape: scene.shapes.bat, colors: scene.colors)
        for scale in [0.2, 1, 3.5] {
            for wingsUp in [true, false] {
                let widths = bat.layers(wingsUp: wingsUp, transform: CGAffineTransform(scaleX: scale, y: scale),
                                        outlineScale: 1).compactMap { layer -> CGFloat? in
                    if case .stroke(_, let width) = layer.paint { width } else { nil }
                }
                XCTAssertFalse(widths.isEmpty)
                for width in widths {
                    XCTAssertEqual(width, 1.1, accuracy: 1e-9, "scale \(scale)")
                }
            }
        }
    }

    /// Shower: "No colour appears anywhere in the start-up animation or on
    /// Today, other than the fixed colours, if they are kept." They are not
    /// kept: its fixed set is grey too. Every colour its scene, palette and
    /// fixed set use is a grey, its channels within 10 of each other (warm
    /// film greys, not neutral ones).
    func testTheShowerHasNoColour() throws {
        func assertGrey(_ colour: RGB, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
            let channels = [colour.red, colour.green, colour.blue]
            XCTAssertLessThanOrEqual((channels.max() ?? 0) - (channels.min() ?? 0), 10, "\(what): \(colour)",
                                     file: file, line: line)
        }
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: CostumeTimelines.data(.slasher))
            as? [String: Any])
        let scene = try XCTUnwrap(json["colors"] as? [String: String])
        XCTAssertFalse(scene.isEmpty)
        for (name, hex) in scene {
            assertGrey(RGB(try XCTUnwrap(UInt32(hex.dropFirst(), radix: 16))), "scene \(name)")
        }
        let theme = Theme.costumeSlasher
        for token in PaletteToken.allCases {
            for appearance in Appearance.allCases {
                assertGrey(theme.palette[token][appearance], "palette \(token), \(appearance)")
            }
        }
        let fixed = theme.fixed
        for family in ColorFamily.allCases {
            for appearance in Appearance.allCases {
                assertGrey(fixed[family].soft[appearance], "\(family) soft")
                assertGrey(fixed[family].optionBorder[appearance], "\(family) border")
            }
            assertGrey(fixed[family].strong, "\(family) strong")
        }
        assertGrey(fixed.bleed, "bleed")
        assertGrey(fixed.logButtonDot, "log button dot")
        assertGrey(fixed.onStrong, "on strong")
    }
}

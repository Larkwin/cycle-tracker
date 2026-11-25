import XCTest
@testable import CycleTheme

/// Every theme's fixed colour set (`Theme.fixed`) keeps the contrast pairs
/// listed in FixedColors.swift, in both appearances (Req 11.7). A costume
/// variant may replace the standard set (design.md, "Tracker and category
/// colours"), and its replacement must meet the same pairs.
final class FixedColorContrastTests: XCTestCase {
    func testEveryThemesFixedSetKeepsItsPairs() {
        for theme in Theme.all {
            let fixed = theme.fixed
            for appearance in Appearance.allCases {
                let where_ = "\(theme.name), \(appearance)"
                let palette = theme.palette
                let ground = palette.ground[appearance]
                let card = palette.card[appearance]
                for family in ColorFamily.allCases {
                    let colors = fixed[family]
                    let soft = colors.soft[appearance]
                    let border = colors.optionBorder[appearance]
                    assertRatio(palette.ink[appearance], soft, Contrast.minimumForText, "\(where_): ink on \(family) soft")
                    assertRatio(palette.muted[appearance], soft, Contrast.minimumForText, "\(where_): muted on \(family) soft")
                    assertRatio(fixed.onStrong, colors.strong, Contrast.minimumForText, "\(where_): onStrong on \(family) strong")
                    assertRatio(border, soft, Contrast.minimumForNonText, "\(where_): \(family) optionBorder on soft")
                    assertRatio(border, card, Contrast.minimumForNonText, "\(where_): \(family) optionBorder on card")
                    assertRatio(fixed.onStrong, border, Contrast.minimumForNonText,
                                "\(where_): onStrong against \(family) optionBorder")
                }
                assertRatio(fixed.onStrong, fixed.bleed, Contrast.minimumForText, "\(where_): onStrong on bleed")
                assertRatio(fixed.bleed, ground, Contrast.minimumForNonText, "\(where_): bleed on ground")
                assertRatio(fixed.bleed, card, Contrast.minimumForNonText, "\(where_): bleed on card")
            }
        }
    }

    func testAThemeWithoutItsOwnSetUsesTheStandardOne() {
        for theme in Theme.all where theme.fixedColors == nil {
            XCTAssertEqual(theme.fixed, .standard, theme.name)
        }
        for theme in Theme.neutral {
            XCTAssertNil(theme.fixedColors, "\(theme.name): the neutral themes keep the standard set")
        }
    }

    private func assertRatio(_ a: RGB, _ b: RGB, _ minimum: Double, _ message: String,
                             file: StaticString = #filePath, line: UInt = #line) {
        let ratio = Contrast.ratio(a, b)
        XCTAssertGreaterThanOrEqual(ratio, minimum, "\(message): \(a) and \(b) are \(ratio)", file: file, line: line)
    }
}

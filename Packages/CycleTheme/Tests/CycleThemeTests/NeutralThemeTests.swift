import CycleCore
import XCTest
@testable import CycleTheme

/// The six neutral themes carry the design's tokens, and every theme, the
/// costumes included, keeps the palette's contrast promises (Req 7.3, 7.9,
/// 11.6, 11.7). The full token audit is task 8.2.
final class NeutralThemeTests: XCTestCase {
    func testSixNeutralThemesWithDuskAsDefault() {
        XCTAssertEqual(Theme.neutral.map(\.name), ["Dusk", "Lagoon", "Moss", "Saffron", "Sky", "Plum"])
        XCTAssertEqual(Theme.neutral.map(\.id), ThemeID.allCases.filter { !ThemeID.costumes.contains($0) })
        XCTAssertEqual(Theme.default.id, .dusk)
        for id in ThemeID.allCases {
            XCTAssertEqual(id.theme.id, id)
        }
    }

    /// The light values of the design's ten tokens, copied from design.md,
    /// "Theme tokens", so a mistyped token fails here.
    func testLightTokensMatchTheDesignTable() {
        let order: [PaletteToken] = [.ground, .ink, .muted, .accent, .soft, .line, .edge, .onAccent, .nav, .navMuted]
        let design: [ThemeID: [String]] = [
            .dusk: ["#EEF0FA", "#1E2148", "#4F557A", "#3B3FB6", "#DADDF5", "#E3E5F3", "#B9BDDB", "#E4E5FA", "#1E2148", "#B4B8E0"],
            .lagoon: ["#E8F3F2", "#0F2E2E", "#476563", "#0F6E6E", "#CDE6E3", "#DCEBE9", "#A9CBC7", "#D4ECEA", "#0F2E2E", "#A9CFCB"],
            .moss: ["#EEF3E8", "#1F2D17", "#52604A", "#3F6B2E", "#DCE7D0", "#E2E9D9", "#BCCDAE", "#E1EBD8", "#1F2D17", "#BFD0B0"],
            .saffron: ["#FAF3E3", "#2F2410", "#6A5A3A", "#8C5300", "#F2E2BC", "#EFE5CC", "#DCC79A", "#F6E7C8", "#2F2410", "#E0CFA8"],
            .sky: ["#EAF1FA", "#12253D", "#4A5D75", "#1D5FA8", "#D3E2F4", "#DDE7F3", "#ADC4E2", "#DCE8F6", "#12253D", "#A9C2E0"],
            .plum: ["#F3EEF7", "#2A1838", "#5F4E6E", "#6B3F8A", "#E4D8EE", "#EAE1F0", "#CDBBDB", "#EADFF2", "#2A1838", "#CDB8DD"],
        ]
        for theme in Theme.neutral {
            XCTAssertNil(theme.appearance, "\(theme.name) follows the device")
            XCTAssertNil(theme.startUp, "\(theme.name) has no start-up animation")
            let actual = order.map { theme.palette[$0].light.hex }
            XCTAssertEqual(actual, design[theme.id], "\(theme.name)")
            XCTAssertEqual(theme.palette.card.light, .white, "\(theme.name): cards are white")
            XCTAssertEqual(theme.palette.onAccentPrimary.light, .white, "\(theme.name): text on accent is white")
            XCTAssertEqual(theme.palette.primaryFill.light, theme.palette.ink.light, "\(theme.name): primary button is ink")
            XCTAssertEqual(theme.palette.onPrimary.light, .white, "\(theme.name): text on ink is white")
        }
    }

    func testEveryContrastRuleHoldsInBothAppearances() {
        for theme in Theme.all {
            for appearance in Appearance.allCases {
                for rule in ThemePalette.contrastRules {
                    let ratio = theme.palette.ratio(of: rule, in: appearance)
                    XCTAssertGreaterThanOrEqual(ratio, rule.minimum, "\(theme.name), \(appearance): \(rule) is \(ratio)")
                }
            }
        }
    }

    func testFixedColoursFollowTheTrackerAndCategoryMapping() {
        let standard = FixedColorSet.standard
        XCTAssertEqual(standard.bleed, standard[.flow].strong)
        XCTAssertEqual(standard.bleed.hex, "#C2410C")
        XCTAssertEqual(standard.logButtonDot.hex, "#F08A5D")
        XCTAssertEqual(standard.onStrong, .white)
        // A category with several trackers uses its first tracker's colours.
        let firstTrackers: [BuiltinTracker] = [.flow, .mood, .pain, .sexDrive, .sexualActivity, .medication, .notes]
        for tracker in firstTrackers {
            XCTAssertEqual(tracker.shareCategory?.colorFamily, tracker.colorFamily, "\(tracker)")
        }
        XCTAssertEqual(standard[ShareCategory.cycleAndPrediction.colorFamily].strong.hex, "#4A4FC4")
        // The trackers added at step 25e borrow a family until they are designed
        // (design.md, the tracker colour table).
        XCTAssertEqual(BuiltinTracker.symptoms.colorFamily, .pain)
        XCTAssertEqual(BuiltinTracker.physicalActivity.colorFamily, .energy)
        XCTAssertEqual(BuiltinTracker.digestion.colorFamily, .discharge)
        XCTAssertEqual(BuiltinTracker.pregnancyTest.colorFamily, .notes)
        XCTAssertNil(BuiltinTracker.pregnancyTest.shareCategory)
    }
}

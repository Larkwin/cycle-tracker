import XCTest
@testable import CycleTheme

/// The three costume looks carry the values in their READMEs
/// (docs/costume-launch/<variant>/README.md, section 1), and the values the
/// READMEs leave out are the ones chosen in the implementation plan. Literal
/// hex, so a mistyped token fails here.
final class CostumeThemeTests: XCTestCase {
    private let order: [PaletteToken] = [
        .ground, .card, .ink, .muted, .accent, .soft, .line, .edge, .fieldBorder, .link,
        .onAccentPrimary, .onAccent, .primaryFill, .onPrimary, .nav, .navMuted, .navSelected, .onNavSelected,
    ]

    private func hexes(_ palette: ThemePalette) -> [String] {
        order.map { palette[$0].light.hex }
    }

    func testTheElevatorPalette() {
        // README: paper, surface (card), ink, secondary text, blood, stain,
        // white on blood, #FFE3E3 for the softer hero lines, the ink button and
        // tab bar, the blood tab pill. Chosen: line, edge, fieldBorder, link (a
        // darker blood: blood on stain is 4.28:1) and navMuted (the mockup's
        // tab label grey).
        XCTAssertEqual(hexes(.elevator), [
            "#FFFFFF", "#F4F0EC", "#1C1A17", "#5A5650", "#D0021B", "#F6D9DC", "#E8E8E8", "#BFBFBE", "#878684",
            "#C6021A", "#FFFFFF", "#FFE3E3", "#1C1A17", "#FFFFFF", "#1C1A17", "#CFC8C0", "#D0021B", "#FFFFFF",
        ])
    }

    func testTheCoffinPalette() {
        // README: night, surface (card), bone, sec, crimson, soft, white on
        // crimson, pink, the bone button with night text, the tab bar, sec tab
        // labels, the crimson tab pill. Chosen: line, edge, fieldBorder and
        // link (a lighter tone: crimson on night is 2.4:1).
        XCTAssertEqual(hexes(.vampire), [
            "#140E17", "#21182A", "#EFE6D8", "#B8AEC0", "#A3132B", "#3B1B2C", "#2A242A", "#514A4D", "#716A69",
            "#C97583", "#FFFFFF", "#F3D9DE", "#EFE6D8", "#140E17", "#0B080D", "#B8AEC0", "#A3132B", "#FFFFFF",
        ])
    }

    func testTheShowerPalette() {
        // README: paper, surface (card), ink, hero, soft, herotext and
        // herosoft, the hero-grey log button, tab and tablabel, and the active
        // pill in paper with ink. muted is the plan's #4A4845 (the README's
        // #5C5A57 is 3.8:1 on soft). Chosen: line, edge, fieldBorder, and link
        // as the hero grey, as `link` equals `accent` in the neutral themes.
        XCTAssertEqual(hexes(.slasher), [
            "#E9E7E3", "#D6D3CE", "#1E1D1C", "#4A4845", "#2F2E2D", "#C4C1BB", "#D5D3CF", "#B0AEAB", "#737270",
            "#2F2E2D", "#F2F0EC", "#C9C6C0", "#2F2E2D", "#F2F0EC", "#262524", "#A8A5A0", "#E9E7E3", "#1E1D1C",
        ])
    }

    func testACostumeLooksTheSameInBothAppearances() {
        for theme in Theme.costumes {
            for token in PaletteToken.allCases {
                XCTAssertEqual(theme.palette[token].light, theme.palette[token].dark, "\(theme.name): \(token)")
            }
            let fixed = theme.fixed
            for family in ColorFamily.allCases {
                XCTAssertEqual(fixed[family].soft.light, fixed[family].soft.dark, "\(theme.name): \(family)")
                XCTAssertEqual(fixed[family].optionBorder.light, fixed[family].optionBorder.dark, "\(theme.name): \(family)")
            }
        }
    }

    func testTheNeutralThemesShowTheSelectedTabInAccent() {
        for theme in Theme.neutral {
            XCTAssertEqual(theme.palette.navSelected, theme.palette.accent, theme.name)
            XCTAssertEqual(theme.palette.onNavSelected, theme.palette.onAccentPrimary, theme.name)
        }
    }

    // MARK: Fixed colours

    private func rows(_ set: FixedColorSet) -> [String] {
        ColorFamily.allCases.map { family in
            let colors = set[family]
            return "\(colors.soft.light.hex) \(colors.strong.hex) \(colors.optionBorder.light.hex)"
        }
    }

    func testTheElevatorFixedColours() throws {
        let set = try XCTUnwrap(Theme.costumeElevator.fixedColors)
        XCTAssertEqual(rows(set), [
            "#F9E1E4 #D0021B #DE4B5D", "#F0EAE6 #86542D #9F7859", "#EDEBE4 #66561D #8C8055",
            "#E8ECE6 #426031 #718864", "#E7EBF0 #395C82 #67819F", "#E5EBEA #245A53 #5F8781",
            "#EEE9EE #75496E #977692", "#EAEBF1 #4F5888 #777EA3", "#EAEAE9 #4F4E49 #82817E",
            "#E4E4E3 #1C1A17 #7E7C7B",
        ])
        XCTAssertEqual([set.bleed.hex, set.logButtonDot.hex, set.onStrong.hex], ["#D0021B", "#E3001B", "#FFFFFF"])
    }

    func testTheCoffinFixedColours() throws {
        let set = try XCTUnwrap(Theme.costumeVampire.fixedColors)
        XCTAssertEqual(rows(set), [
            "#411926 #E2425A #D23E55", "#3F2A24 #D98E54 #B27448", "#3E321A #D5B026 #AE9023",
            "#293324 #75B852 #629646", "#272C3F #6998CC #587CA8", "#1C3538 #38BDAC #319A8E",
            "#382738 #B97FAF #9B6B94", "#2F2C3E #8D95C6 #757AA3", "#2F292F #8D8B83 #7C7A74",
            "#3C2F26 #C9A45C #A5864E",
        ])
        XCTAssertEqual([set.bleed.hex, set.logButtonDot.hex, set.onStrong.hex], ["#E2425A", "#A3132B", "#140E17"])
    }

    /// The Shower's greys are chosen (implementation plan, "Decisions"): ten
    /// grey families, `bleed` is its blood, and `onStrong` and `logButtonDot`
    /// are palette greys, so no pure black or white appears.
    func testTheShowerFixedColours() throws {
        let set = try XCTUnwrap(Theme.costumeSlasher.fixedColors)
        XCTAssertEqual(rows(set), [
            "#DEDBD6 #3B3937 #74726F", "#D9D6D1 #55524E #75726D", "#E0DDD8 #625F5A #75726D",
            "#D4D1CB #4A4844 #72706B", "#DBD8D3 #2F2E2D #74726F", "#D1CEC8 #5C5A56 #706E69",
            "#DDDAD5 #44423F #73716D", "#D6D3CD #514F4B #74716D", "#E2DFDB #67645F #75726D",
            "#CFCCC6 #1E1D1C #6F6D6A",
        ])
        XCTAssertEqual([set.bleed.hex, set.logButtonDot.hex, set.onStrong.hex], ["#3B3937", "#C9C6C0", "#F2F0EC"])
        for family in ColorFamily.allCases {
            let colors = set[family]
            for rgb in [colors.soft.light, colors.strong, colors.optionBorder.light] {
                XCTAssertTrue(rgb.red - rgb.blue < 12 && rgb.red >= rgb.green && rgb.green >= rgb.blue,
                              "\(family): \(rgb) is a warm grey")
            }
        }
    }

    /// Promises only the costume sets make, in each costume's own appearance:
    /// the switch thumb (`onStrong`) shows on the `link` and `fieldBorder`
    /// tracks, and the log button's dot shows on the button. The standard
    /// white thumb on a neutral theme's dark `link` is about 2.9:1, which
    /// predates the costumes, so these are not rules for every theme.
    func testCostumeThumbsAndLogDotsShow() throws {
        for theme in Theme.costumes {
            let appearance = try XCTUnwrap(theme.appearance)
            let palette = theme.palette
            let fixed = theme.fixed
            for (token, minimum) in [(PaletteToken.link, 3.0), (.fieldBorder, 3.0)] {
                let ratio = Contrast.ratio(fixed.onStrong, palette[token][appearance])
                XCTAssertGreaterThanOrEqual(ratio, minimum, "\(theme.name): onStrong on \(token) is \(ratio)")
            }
            let dot = Contrast.ratio(fixed.logButtonDot, palette.primaryFill[appearance])
            XCTAssertGreaterThanOrEqual(dot, 3, "\(theme.name): logButtonDot on primaryFill is \(dot)")
        }
    }

    // MARK: Type

    func testEachCostumeHasItsDisplayFace() {
        XCTAssertEqual(Theme.costumeElevator.typography, .standard)
        XCTAssertEqual(Theme.costumeVampire.typography.display, .cormorantGaramondBold)
        XCTAssertEqual(Theme.costumeSlasher.typography.display, .bebasNeueRegular)
        for theme in [Theme.costumeVampire, .costumeSlasher] {
            XCTAssertEqual(theme.typography.regular, Typography.standard.regular, "DM Sans for everything else")
            XCTAssertEqual(theme.typography.bold, Typography.standard.bold)
        }
    }
}

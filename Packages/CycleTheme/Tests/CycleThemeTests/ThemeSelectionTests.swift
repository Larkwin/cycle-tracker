import CycleTheme
import SwiftUI
import XCTest

/// The costume family, the stored selection and Shuffle (Req 7.9;
/// docs/costume-launch/README.md, sections 1 and 4).
final class ThemeSelectionTests: XCTestCase {
    // MARK: The family

    func testThreeCostumesAfterTheNeutralThemes() {
        XCTAssertEqual(Theme.costumes.map(\.id), [.costumeElevator, .costumeVampire, .costumeSlasher])
        XCTAssertEqual(Theme.costumes.map(\.name), ["Elevator", "Coffin", "Shower"])
        XCTAssertEqual(Theme.all, Theme.neutral + Theme.costumes)
        XCTAssertFalse(Theme.costumes.contains(.default), "a costume is never the default (Req 7.9)")
        XCTAssertEqual(Set(Theme.costumes.map(\.id)), Set(ThemeID.costumes))
    }

    func testEachCostumeIsPinnedToTheAppearanceItWasDesignedIn() {
        XCTAssertEqual(Theme.costumes.map(\.appearance), [.light, .dark, .light])
        for theme in Theme.neutral {
            XCTAssertNil(theme.appearance, "\(theme.name) follows the device")
        }
    }

    func testAPinnedAppearanceBecomesTheColourSchemeToPrefer() {
        XCTAssertEqual(Theme.costumeElevator.preferredColorScheme, .light)
        XCTAssertEqual(Theme.costumeVampire.preferredColorScheme, .dark)
        XCTAssertEqual(Theme.costumeSlasher.preferredColorScheme, .light)
        XCTAssertNil(Theme.dusk.preferredColorScheme, "nil follows the device")
    }

    func testOnlyCostumesAreCostumes() {
        XCTAssertEqual(Theme.all.filter(\.isCostume), Theme.costumes)
    }

    // MARK: The stored value

    func testStoredValuesRoundTrip() {
        XCTAssertEqual(ThemeSelection(storedValue: "costumeShuffle"), .costumeShuffle)
        XCTAssertEqual(ThemeSelection.costumeShuffle.storedValue, "costumeShuffle")
        for id in ThemeID.allCases {
            XCTAssertEqual(ThemeSelection(storedValue: id.rawValue), .theme(id))
            XCTAssertEqual(ThemeSelection.theme(id).storedValue, id.rawValue)
        }
        XCTAssertEqual(ThemeID.allCases.map(\.rawValue).filter { $0.hasPrefix("costume") },
                       ["costumeElevator", "costumeVampire", "costumeSlasher"])
    }

    func testNoValueOrAnUnknownOneIsNoSelection() {
        XCTAssertNil(ThemeSelection(storedValue: nil))
        XCTAssertNil(ThemeSelection(storedValue: ""))
        XCTAssertNil(ThemeSelection(storedValue: "CostumeShuffle"), "values are exact")
        XCTAssertNil(ThemeSelection(storedValue: "no-such-theme"))
    }

    // MARK: Resolving

    func testAChosenThemeIgnoresThePick() {
        for theme in Theme.all {
            XCTAssertEqual(Theme.resolved(themeId: theme.id.rawValue, costumePick: nil), theme)
            XCTAssertEqual(Theme.resolved(themeId: theme.id.rawValue, costumePick: "costumeVampire"), theme)
        }
    }

    func testShuffleShowsThePick() {
        for costume in Theme.costumes {
            XCTAssertEqual(Theme.resolved(themeId: "costumeShuffle", costumePick: costume.id.rawValue), costume)
        }
    }

    func testShuffleWithNoUsablePickShowsTheFirstCostume() {
        for pick in [nil, "", "dusk", "no-such-theme", "costumeShuffle"] {
            XCTAssertEqual(Theme.resolved(themeId: "costumeShuffle", costumePick: pick), Theme.costumes[0],
                           "\(pick ?? "nil")")
        }
    }

    func testNoChoiceOrAnUnknownOneIsTheDefault() {
        XCTAssertEqual(Theme.resolved(themeId: nil, costumePick: nil), .default)
        XCTAssertEqual(Theme.resolved(themeId: nil, costumePick: "costumeSlasher"), .default)
        XCTAssertEqual(Theme.resolved(themeId: "no-such-theme", costumePick: "costumeSlasher"), .default)
    }

    // MARK: Shuffle

    func testShuffleNeverPicksTheSameCostumeTwiceInARow() {
        var generator = SeededGenerator(seed: 0x5EED)
        var last: ThemeID?
        for _ in 0..<10_000 {
            let pick = CostumeShuffle.pick(excluding: last, using: &generator)
            XCTAssertNotEqual(pick, last)
            XCTAssertTrue(ThemeID.costumes.contains(pick), "\(pick)")
            last = pick
        }
    }

    func testShuffleReachesEveryCostume() {
        var generator = SeededGenerator(seed: 42)
        var last: ThemeID?
        var seen: Set<ThemeID> = []
        for _ in 0..<10_000 {
            let pick = CostumeShuffle.pick(excluding: last, using: &generator)
            seen.insert(pick)
            last = pick
        }
        XCTAssertEqual(seen, Set(ThemeID.costumes))
        // From each costume, both of the others can follow.
        for previous in ThemeID.costumes {
            var next: Set<ThemeID> = []
            for _ in 0..<200 {
                next.insert(CostumeShuffle.pick(excluding: previous, using: &generator))
            }
            XCTAssertEqual(next, Set(ThemeID.costumes).subtracting([previous]), "\(previous)")
        }
    }

    func testANonCostumeOrMissingLastPickExcludesNothing() {
        var generator = SeededGenerator(seed: 7)
        for last in [nil, ThemeID.dusk, .plum] {
            var seen: Set<ThemeID> = []
            for _ in 0..<300 {
                seen.insert(CostumeShuffle.pick(excluding: last, using: &generator))
            }
            XCTAssertEqual(seen, Set(ThemeID.costumes), "\(String(describing: last))")
        }
    }

    func testStoredPicksAreRawValuesAndUnknownOnesExcludeNothing() {
        var generator = SeededGenerator(seed: 11)
        var seen: Set<String> = []
        for _ in 0..<300 {
            let pick = CostumeShuffle.pick(excludingStored: "no-such-theme", using: &generator)
            seen.insert(pick)
        }
        XCTAssertEqual(seen, Set(ThemeID.costumes.map(\.rawValue)))
        for _ in 0..<100 {
            XCTAssertNotEqual(CostumeShuffle.pick(excludingStored: "costumeVampire", using: &generator), "costumeVampire")
        }
    }
}

/// The Costume swatch and its row in the theme picker
/// (docs/costume-launch/README.md, section 4; implementation plan, phase 6).
final class CostumePickerTests: XCTestCase {
    func testShuffleAndEveryVariantAreCostume() {
        XCTAssertTrue(ThemeSelection.costumeShuffle.isCostume)
        for id in ThemeID.costumes {
            XCTAssertTrue(ThemeSelection.theme(id).isCostume, "\(id)")
        }
        for theme in Theme.neutral {
            XCTAssertFalse(ThemeSelection.theme(theme.id).isCostume, "\(theme.id)")
        }
    }

    func testTheRowIsShuffleThenEachVariant() {
        XCTAssertEqual(ThemeSelection.costumeOptions,
                       [.costumeShuffle, .theme(.costumeElevator), .theme(.costumeVampire), .theme(.costumeSlasher)])
    }

    /// Shuffle is selected when Costume is chosen from another theme. With a
    /// costume already chosen, the Costume swatch changes nothing.
    func testChoosingCostumeSelectsShuffleFromAnotherTheme() {
        for theme in Theme.neutral {
            XCTAssertEqual(ThemeSelection.theme(theme.id).choosingCostume, .costumeShuffle, "\(theme.id)")
        }
        XCTAssertNil(ThemeSelection.costumeShuffle.choosingCostume)
        for id in ThemeID.costumes {
            XCTAssertNil(ThemeSelection.theme(id).choosingCostume, "\(id)")
        }
    }

    /// The Costume swatch shows the costume on screen, or the first costume
    /// while another theme is chosen.
    func testTheCostumeSwatchShowsTheCostumeOnScreen() {
        XCTAssertEqual(Theme.costumeSwatch(themeId: nil, costumePick: nil).id, .costumeElevator)
        XCTAssertEqual(Theme.costumeSwatch(themeId: "lagoon", costumePick: "costumeSlasher").id, .costumeElevator)
        XCTAssertEqual(Theme.costumeSwatch(themeId: "costumeVampire", costumePick: "costumeSlasher").id,
                       .costumeVampire)
        XCTAssertEqual(Theme.costumeSwatch(themeId: "costumeShuffle", costumePick: "costumeSlasher").id,
                       .costumeSlasher)
    }
}

/// SplitMix64, so the Shuffle tests are repeatable.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

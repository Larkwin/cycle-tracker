import CycleTheme
import XCTest

/// `Theme.stored(_:)` turns the stored theme id back into a theme (task 8.10).
final class ThemeLookupTests: XCTestCase {
    func testEveryThemeIsFoundByItsStoredID() {
        for theme in Theme.all {
            XCTAssertEqual(Theme.stored(theme.id.rawValue), theme)
        }
    }

    func testNoChoiceOrAnUnknownIDGivesTheDefault() {
        XCTAssertEqual(Theme.stored(nil), Theme.default)
        XCTAssertEqual(Theme.stored(""), Theme.default)
        XCTAssertEqual(Theme.stored("Lagoon"), Theme.default, "ids are exact raw values")
        XCTAssertEqual(Theme.stored("no-such-theme"), Theme.default)
        XCTAssertEqual(Theme.stored("costumeShuffle"), Theme.default, "Shuffle needs its pick: Theme.resolved")
    }

    func testTheCostumesAreFoundByTheirStoredIDs() {
        XCTAssertEqual(Theme.stored("costumeElevator").name, "Elevator")
        XCTAssertEqual(Theme.stored("costumeVampire").name, "Coffin")
        XCTAssertEqual(Theme.stored("costumeSlasher").name, "Shower")
    }
}

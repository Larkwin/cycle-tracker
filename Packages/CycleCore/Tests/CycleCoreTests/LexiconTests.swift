// Unit tests for Lexicon, isReserved and render (task 3.1; Req 1.8, 1.9, 1.11, 7.2).
// The property test for the chosen word (design Property 15) is task 3.2.
import XCTest
@testable import CycleCore

final class LexiconTests: XCTestCase {
    func testDefaultWordIsBleedWhenNoWordIsChosen() {
        XCTAssertEqual(Lexicon().word, "bleed")
        XCTAssertEqual(Lexicon(periodWord: "   ").word, "bleed")
        XCTAssertEqual(render(.todayLogButton, lexicon: Lexicon()), "Log bleed today")
        XCTAssertEqual(render(.todayLoggedTitle, lexicon: Lexicon()), "Bleed logged today")
    }

    func testCustomWordFillsEveryPlaceholder() {
        let lexicon = Lexicon(periodWord: "  visitor ")
        XCTAssertEqual(lexicon.word, "visitor")
        XCTAssertEqual(render(.todayLogButton, lexicon: lexicon), "Log visitor today")
        XCTAssertEqual(render(.todayLoggedTitle, lexicon: lexicon), "Visitor logged today")
        XCTAssertEqual(
            render(.calendarHistoryRow, lexicon: lexicon, values: [.cycleLength: "26 days", .bleedLength: "5 days"]),
            "26 days · visitor 5 days"
        )
        // Only the first character changes for `{Bleed}`.
        XCTAssertEqual(render(.trackerFlow, lexicon: Lexicon(periodWord: "aunt Flo")), "Aunt Flo flow")
        XCTAssertEqual(render(.trackerFlow, lexicon: Lexicon(periodWord: "TOTM")), "TOTM flow")
    }

    func testOtherPlaceholdersComeFromValuesAndInsertedTextIsNotScannedAgain() {
        XCTAssertEqual(render(.previewTitle, lexicon: Lexicon(), values: [.label: "Sam"]), "What Sam sees")
        // A missing value leaves its placeholder visible.
        XCTAssertEqual(render(.previewTitle, lexicon: Lexicon()), "What {label} sees")
        // A label or word that looks like a placeholder is inserted as typed.
        XCTAssertEqual(render(.previewTitle, lexicon: Lexicon(), values: [.label: "{bleed}"]), "What {bleed} sees")
        XCTAssertEqual(
            render(.todayLogButton, lexicon: Lexicon(periodWord: "{label}"), values: [.label: "Sam"]),
            "Log {label} today"
        )
    }

    func testReservedWordsAreRefusedInAnyLetterCase() {
        for word in ["cycle", "CYCLE", "Cycle", "cYcLe", "  Cycle  ", "Sex  DRIVE", "Flow", "TODAY"] {
            XCTAssertTrue(isReserved(word), "\"\(word)\" should be reserved")
        }
        for word in ["period", "Bleed", "visitor", "my cycle", "cycl", ""] {
            XCTAssertFalse(isReserved(word), "\"\(word)\" should not be reserved")
        }
        // A reserved word that reaches the Lexicon anyway (for example from another device) is not used.
        XCTAssertEqual(Lexicon(periodWord: "CyClE").word, "bleed")
    }
}

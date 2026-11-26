// Copy lint over the whole catalogue (task 3.1; design.md "Testing Strategy";
// Req 1.3, 4.5, 4.6, 6.3, 6.4, 7.1, 7.2, 7.5, 9.8, 9.9, 11.9).
// Task 8.14 extends this with UI-level checks.
import Foundation
import XCTest
@testable import CycleCore

final class CopyLintTests: XCTestCase {
    /// Patterns are matched against lowercased text with curly apostrophes made straight.
    private static let banned: [(pattern: String, reason: String)] = [
        // Gendered wording (Req 7.1) and "partner" (Req 8.2)
        (#"\bwom[ae]n"#, "gendered"), (#"female"#, "gendered"), (#"feminin"#, "gendered"),
        (#"\blad(y|ies)\b"#, "gendered"), (#"\bgirl"#, "gendered"), (#"\bmale\b"#, "gendered"),
        (#"\b(she|her|hers|herself|he|him|his|himself)\b"#, "gendered pronoun"),
        (#"\bmother|\b(mom|mum|moms|mums)\b|\bwi(fe|ves)\b|\bhusband|\b(boy|girl)friend"#, "gendered role"),
        (#"\bpartner"#, "assumes a partner"),
        // Pregnancy and fertility (Req 1.3, 4.6, 7.5); "pregnan" and naming a test are
        // checked separately
        (#"fertil"#, "fertility"), (#"ovulat"#, "ovulation"), (#"conceiv|conception|\bttc\b"#, "conception"),
        (#"\bbab(y|ies)\b"#, "baby content"),
        // A prompt, reminder or suggestion to take a test, anywhere (Req 7.5)
        (#"\b(take|taking|took|do|doing|get|getting|try|trying|buy|buying|use|using|consider|considering)\b[^.!?]{0,30}\btest(s|ing|ed)?\b"#,
         "prompt to take a test"),
        (#"\b(test|testing) (yourself|again|now|today|soon)\b|\btime (to|for a) test\b|\b(should|could|might|may want to) (test|get tested)\b|\bget tested\b"#,
         "prompt to take a test"),
        // Streak and guilt wording (Req 11.9)
        (#"streak"#, "streak"), (#"(don't|do not) (forget|break)|you forgot"#, "guilt"),
        (#"\bmiss(ed|ing)?\b"#, "guilt"), (#"keep it up|fall(ing)? behind|should have"#, "guilt"),
        (#"you (haven't|have not)"#, "guilt"), (#"overdue|\blate\b"#, "warning about lateness"),
        (#"\bfail"#, "failure wording"),
        // Norms, diagnosis and condition names (Req 6.3, 6.4)
        (#"normal|healthy"#, "compares to a norm"), (#"diagnos|disorder|syndrome|\bdisease"#, "diagnosis"),
        (#"\bpcos\b|\bpmdd\b|endometrio|menopaus|deficien"#, "condition name"),
        // Medical jargon (Req 11.9)
        (#"menstru|luteal|follicular|menorrh"#, "medical jargon"),
    ]

    /// Answers the user picks about their own day, in Diya's wording (step 25e), that
    /// match a rule word without doing what the rule is about. "All normal" is the
    /// user's own answer, not the app comparing them to a norm. "Partnered" is a kind
    /// of activity beside "Solo": it neither assumes nor labels a partner, and asks
    /// nothing about anyone (Req 3.5, 8.2).
    private static let allowed: [Copy: String] = [
        .digestionAllNormal: "compares to a norm",
        .sexualActivityPartnered: "assumes a partner",
    ]

    func testNoEntryUsesBannedTerms() {
        for copy in Copy.allCases {
            let text = Self.normalised(copy.template)
            for rule in Self.banned where Self.matches(rule.pattern, in: text) && Self.allowed[copy] != rule.reason {
                XCTFail("\(copy.rawValue) matches \(rule.pattern) (\(rule.reason)): \(copy.template)")
            }
        }
    }

    func testTheAllowedAnswersAreExactlyThoseWords() {
        XCTAssertEqual(Copy.digestionAllNormal.template, "All normal")
        XCTAssertEqual(Copy.sexualActivityPartnered.template, "Partnered")
    }

    /// Pregnancy is mentioned only in the More reasons list and in the optional
    /// pregnancy test tracker's own strings: its name, which is also its Settings
    /// row, and its choices (Req 7.5).
    func testPregnancyAppearsOnlyInTheMoreReasonsListAndThePregnancyTestTracker() {
        let mentioning = Set(Copy.allCases.filter { Self.normalised($0.template).contains("pregnan") })
        XCTAssertFalse(mentioning.isDisjoint(with: Copy.moreReasonsList),
                       "The More reasons list should name pregnancy as one reason")
        XCTAssertEqual(mentioning.subtracting(Copy.moreReasonsList).subtracting(Copy.pregnancyTestTracker), [],
                       "Pregnancy mentioned outside the More reasons list and the pregnancy test tracker")
        XCTAssertTrue(Copy.moreReasonsList.allSatisfy { $0.section == .moreReasons })
        XCTAssertTrue(Copy.pregnancyTestTracker.allSatisfy { $0.section == .dailyEntry })
        XCTAssertEqual(Copy.trackerPregnancyTest.template, "Pregnancy test")
    }

    /// A test is named only as the tracker itself, and the lint catches a prompt
    /// to take one in any wording it checks (Req 7.5).
    func testNothingPromptsAnyoneToTakeATest() {
        for copy in Copy.allCases where copy != .trackerPregnancyTest {
            let text = Self.normalised(copy.template)
            XCTAssertFalse(Self.matches(#"\btest(s|ing|ed)?\b"#, in: text), "\(copy.rawValue) names a test: \(copy.template)")
        }
        let prompts = [
            "Take a pregnancy test", "Time to test", "You might want to take a test", "Consider taking a test today",
            "Test yourself", "Try a test", "You should test again", "Get a test",
            // Step 25e review: "testing" and "tested" are caught too.
            "Consider pregnancy testing soon", "Get tested", "Testing today could help", "You might want to get tested",
        ]
        for prompt in prompts {
            let text = Self.normalised(prompt)
            XCTAssertTrue(Self.banned.contains { $0.reason == "prompt to take a test" && Self.matches($0.pattern, in: text) },
                          "not caught: \(prompt)")
        }
    }

    func testPeriodWordIsAlwaysAPlaceholder() {
        // The word-choice options on the onboarding screen are the only literal uses.
        let literalAllowed: Set<Copy> = [.wordChoicePeriod, .wordChoiceBleed, .wordSkip]
        for copy in Copy.allCases where !literalAllowed.contains(copy) {
            let text = Self.normalised(Self.strippingPlaceholders(copy.template))
            XCTAssertFalse(Self.matches(#"\b(bleed|period)"#, in: text), "\(copy.rawValue) spells out the word: \(copy.template)")
        }
    }

    func testPlaceholdersAreKnownAndTheWordIsNeverInflected() {
        let known = Set(["bleed", "Bleed"] + CopyArgument.allCases.map(\.rawValue))
        for copy in Copy.allCases {
            XCTAssertEqual(copy.placeholders.subtracting(known), [], "\(copy.rawValue) has an unknown placeholder")
            let text = Self.normalised(copy.template)
            XCTAssertFalse(Self.matches(#"\b(a|an)\s+\{bleed\}"#, in: text), "\(copy.rawValue) puts an article before the word")
            XCTAssertFalse(Self.matches(#"\{bleed\}('?s)\b"#, in: text), "\(copy.rawValue) makes the word plural or possessive")
        }
    }

    func testEveryReservedWordIsAFixedLabelInTheCatalogue() {
        let corpus = Copy.allCases.map { Self.normalised(Self.strippingPlaceholders($0.template)) }.joined(separator: "\n")
        for word in Lexicon.reservedWords {
            let pattern = #"\b"# + NSRegularExpression.escapedPattern(for: word).replacingOccurrences(of: " ", with: #"\s+"#) + #"\b"#
            XCTAssertTrue(Self.matches(pattern, in: corpus), "Reserved word \"\(word)\" is not used by any fixed label")
            XCTAssertTrue(isReserved(word))
        }
    }

    func testPrivacySummaryAndDeleteConfirmationWording() {
        let summary = render(.privacySummary, lexicon: Lexicon())
        XCTAssertLessThanOrEqual(summary.split(whereSeparator: \.isWhitespace).count, 200)
        XCTAssertTrue(summary.contains("If you lose or replace your phone, your data can’t be recovered."))
        XCTAssertTrue(Copy.settingsDeleteConfirmBody.template.contains("cannot be undone"))
    }

    /// The Costume swatch and its row (docs/costume-launch/implementation-plan.md,
    /// "Names" and phase 6): the names agreed with Ian, and a VoiceOver hint
    /// for what Costume, Shuffle and "Play start-up" do.
    func testCostumePickerWording() {
        XCTAssertEqual(Copy.settingsThemeCostume.template, "Costume")
        XCTAssertEqual(Copy.settingsThemeShuffle.template, "Shuffle")
        XCTAssertEqual(Copy.settingsPlayStartUp.template, "Play start-up")
        for entry in [Copy.settingsThemeCostume, .settingsThemeCostumeHint, .settingsThemeShuffle,
                      .settingsThemeShuffleHint, .settingsPlayStartUp, .settingsPlayStartUpHint] {
            XCTAssertEqual(entry.section, .settings, "\(entry)")
        }
        XCTAssertTrue(Copy.settingsThemeShuffleHint.template.contains("different costume"))
    }

    // MARK: - Helpers

    private static func normalised(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: "’", with: "'")
    }

    private static func strippingPlaceholders(_ text: String) -> String {
        text.replacingOccurrences(of: #"\{[A-Za-z0-9]+\}"#, with: " ", options: .regularExpression)
    }

    private static func matches(_ pattern: String, in text: String) -> Bool {
        let regex = try! NSRegularExpression(pattern: pattern)
        return regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}

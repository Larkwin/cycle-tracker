import CycleCore
import CycleFeatures
import CycleStore
import Foundation
import XCTest
@testable import CycleTracker

/// Every string the Insights screen can show, for a range of histories and
/// words, is an observation about the user's own data: no norm, no "should",
/// no condition name, no diagnosis or medical advice, no fertility wording,
/// and no streak or guilt wording (task 8.7; Req 6.3, 6.4, 7.1, 11.9).
/// CopyLintTests in CycleCore checks the templates; this checks them filled in.
final class InsightsCopyLintTests: XCTestCase {
    /// Matched against lowercased text with curly apostrophes made straight.
    private static let banned: [(pattern: String, reason: String)] = [
        // Norms (Req 6.3)
        (#"normal"#, "compares to a norm"), (#"average for"#, "compares to other people"),
        (#"\bshould\b"#, "says what the user's cycle should be"),
        (#"\birregular\b"#, "labels the cycle"), (#"irregular period"#, "labels the cycle"),
        (#"\btypical\b|\bhealthy\b|\busual\b|\bexpected\b|\bstandard\b|\bideal\b"#, "compares to a norm"),
        (#"too (short|long)|\bshort cycle|\blong cycle"#, "judges the length"),
        // Diagnosis, condition names and medical advice (Req 6.4)
        (#"diagnos|disorder|syndrome|diseas|deficien|condition"#, "diagnosis"),
        (#"\bpcos\b|\bpmdd\b|\bpms\b|endometrio|menopaus|amenorr|dysmenorr|menorrhag|oligomenorr|fibroid|an(a)?emi|thyroid"#,
         "condition name"),
        (#"doctor|clinician|consult|health professional|medical|symptom of|sign of"#, "medical advice"),
        // Fertility and pregnancy (Req 4.6, 7.5)
        (#"fertil|ovulat|conceiv|conception|\bttc\b|pregnan|\bbab(y|ies)\b"#, "fertility"),
        // Streak and guilt (Req 11.9)
        (#"streak|\bmiss(ed|ing)?\b|forget|keep it up|you (haven't|have not)|\blate\b|overdue|behind"#, "guilt"),
        // Gendered wording (Req 7.1)
        (#"\bwom[ae]n|female|feminin|\blad(y|ies)\b|\bgirl"#, "gendered"),
    ]

    /// Words the user might choose. None of them is a banned term.
    private static let words: [String?] = [nil, "period", "visitor", "moon time", "IUD days"]

    func testEveryInsightsStringIsAPlainObservation() {
        var checked = 0
        for content in Self.contents() {
            for string in InsightsText(content: content).allStrings {
                checked += 1
                let text = string.lowercased().replacingOccurrences(of: "’", with: "'")
                for rule in Self.banned where Self.matches(rule.pattern, in: text) {
                    XCTFail("\"\(string)\" matches \(rule.pattern) (\(rule.reason))")
                }
                XCTAssertFalse(string.contains("{") || string.contains("}"), "unfilled placeholder in \"\(string)\"")
                XCTAssertFalse(string.isEmpty)
            }
        }
        XCTAssertGreaterThan(checked, 1000)
    }

    /// Each statistic is said about the user's own data ("Your cycles…").
    func testEveryStatisticSentenceIsAboutTheUsersOwnCycles() {
        var ready = 0
        for content in Self.contents() {
            guard case .ready(let basis, let averageCycle, let range, _, let averageBleed)
                    = InsightsText(content: content).body else { continue }
            ready += 1
            for stat in [averageCycle, range, averageBleed] {
                XCTAssertTrue(stat.sentence.hasPrefix("Your "), stat.sentence)
            }
            XCTAssertTrue(basis.hasPrefix("Based on "), basis)
            XCTAssertTrue(averageBleed.sentence.contains(content.lexicon.word), averageBleed.sentence)
            XCTAssertTrue(averageBleed.title.contains(content.lexicon.word), averageBleed.title)
        }
        XCTAssertGreaterThan(ready, 100)
    }

    func testTheNotYetStateSaysHowManyMoreCyclesAndUsesTheSingularForOne() {
        let expected = [0: "3 more cycles needed", 1: "2 more cycles needed", 2: "1 more cycle needed"]
        for (count, remaining) in expected {
            let lengths = Array(repeating: 28, count: count)
            let content = InsightsPreviewFixture.content(InsightsPreviewFixture.log(lengths: lengths))
            guard case .notYet(_, let shown, _) = InsightsText(content: content).body else {
                return XCTFail("\(count) cycles should not show statistics")
            }
            XCTAssertEqual(shown, remaining)
        }
    }

    // MARK: - States

    /// The preview fixtures, plus histories of 0 to 12 full cycles of varied
    /// lengths and bleed lengths, some with excluded cycles, in every word.
    private static func contents() -> [InsightsContent] {
        var logs: [RawLog] = []
        for count in 0...12 {
            for variant in 0..<4 {
                let lengths = (0..<count).map { 10 + (($0 * 7 + variant * 13) % 81) }      // 10 to 90
                let bleeds = (0...count).map { 1 + (($0 + variant) % 9) }                // 1 to 9
                for word in words {
                    logs.append(InsightsPreviewFixture.log(lengths: lengths, bleeds: bleeds, word: word))
                }
            }
        }
        // Cycles that are left out: too short, too long, and paused.
        for word in words {
            logs.append(InsightsPreviewFixture.log(lengths: [9, 95, 28, 30, 29, 31], word: word,
                                                   pauses: [PauseSpan(from: InsightsPreviewFixture.today - 50,
                                                                      to: InsightsPreviewFixture.today - 45)]))
        }
        return logs.map(InsightsPreviewFixture.content) + InsightsPreviewFixture.all.compactMap(\.content)
    }

    private static func matches(_ pattern: String, in text: String) -> Bool {
        let regex = try! NSRegularExpression(pattern: pattern)
        return regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}

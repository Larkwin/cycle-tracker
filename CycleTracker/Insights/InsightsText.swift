import CycleCore
import CycleFeatures
import Foundation

/// One statistic card's text: a title, the figure shown large, and the
/// sentence that says it as an observation (Req 6.3). VoiceOver reads the
/// title and the sentence.
struct InsightsStatText: Hashable {
    var title: String
    var figure: String
    var sentence: String
}

/// The text on the shortest-and-longest card's strip. The strip is hidden
/// from VoiceOver, so none of this is read; the card's sentence carries it.
struct InsightsStripText: Hashable {
    /// The shortest and longest cycle, as numbers, under the strip's ends.
    var shortest: String
    var longest: String
    var caption: String
}

/// Every string the Insights screen shows, built from one `InsightsContent`.
/// The sentences come from `insightSummary(for:)` and the titles from the
/// catalogue's `.insights` section, filled with the user's word (Req 6.3,
/// 6.4, 7.2). Nothing user-facing is written here, and no statistic is
/// computed: the figures are the summary's own values.
struct InsightsText: Hashable {
    enum Body: Hashable {
        /// Before the store's first value.
        case loading
        /// Fewer than three full cycles (Req 6.5).
        case notYet(title: String, remaining: String, explanation: String)
        /// Three or more (Req 6.1).
        /// `strip` is nil when every counted cycle had the same length.
        case ready(basis: String, averageCycle: InsightsStatText, range: InsightsStatText,
                   strip: InsightsStripText?, averageBleed: InsightsStatText)
    }

    var title: String
    var whatCounts: String
    var body: Body

    init(content: InsightsContent?) {
        let lexicon = content?.lexicon ?? Lexicon()
        func text(_ copy: Copy, _ values: [CopyArgument: String] = [:]) -> String {
            render(copy, lexicon: lexicon, values: values)
        }
        title = text(.tabInsights)
        whatCounts = text(.insightsWhatCounts)

        guard let content else {
            body = .loading
            return
        }
        switch content.summary {
        case .notYet(let remaining):
            body = .notYet(title: text(.insightsNotYetTitle), remaining: content.text(remaining),
                           explanation: text(.insightsNotYetBody))
        case .ready(let averageCycle, let cycleRange, let averageBleed, let basis):
            // The line for equal lengths carries one `.length` instead.
            let shortest = cycleRange.values[.min] ?? cycleRange.values[.length] ?? ""
            let longest = cycleRange.values[.max] ?? cycleRange.values[.length] ?? ""
            // "26–31 days", or "28 days" when every counted cycle was the same length.
            let span = shortest == longest ? shortest : shortest + "–" + longest
            body = .ready(
                basis: content.text(basis),
                averageCycle: InsightsStatText(title: text(.insightsAverageCycleTitle),
                                               figure: averageCycle.values[.average] ?? "",
                                               sentence: content.text(averageCycle)),
                range: InsightsStatText(title: text(.insightsRangeTitle),
                                        figure: text(.commonDays, [.count: span]),
                                        sentence: content.text(cycleRange)),
                strip: shortest == longest ? nil
                    : InsightsStripText(shortest: shortest, longest: longest,
                                        caption: text(.insightsRangeStripCaption)),
                averageBleed: InsightsStatText(title: text(.insightsAverageBleedTitle),
                                               figure: averageBleed.values[.average] ?? "",
                                               sentence: content.text(averageBleed))
            )
        }
    }

    /// Every string this value puts on screen, for the copy lint.
    var allStrings: [String] {
        var strings = [title]
        switch body {
        case .loading:
            break
        case .notYet(let title, let remaining, let explanation):
            strings += [title, remaining, explanation, whatCounts]
        case .ready(let basis, let averageCycle, let range, let strip, let averageBleed):
            strings.append(basis)
            for stat in [averageCycle, range, averageBleed] {
                strings += [stat.title, stat.figure, stat.sentence]
            }
            if let strip {
                strings += [strip.shortest, strip.longest, strip.caption]
            }
            strings.append(whatCounts)
        }
        return strings
    }
}

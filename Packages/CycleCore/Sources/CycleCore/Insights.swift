// Insights: plain statistics over the user's own cycles, and the copy that
// shows them (design.md, "CycleCore (pure)"; Req 6.1, 6.3, 6.4, 6.5;
// Property 12).
//
// Choices where the design leaves room:
//
// - Every statistic, average bleed length included, is over the same set of
//   cycles: the valid full cycles (`isValid` and a length). A cycle outside
//   10 to 90 days or touching a pause is left out of insights (glossary, "Full
//   cycle"), and so is the cycle in progress, whose bleed may not be over yet.
// - All valid full cycles count, not only the six newest that prediction uses.
//   Insights describe the whole history.
// - The averages are exact: `Double(sum) / Double(count)`. A reference model
//   that computes them the same way gets bit-identical values (Property 12).
// - The text uses only the observation templates in the `.insights` section
//   of the copy catalogue, which CopyLintTests check for norms, diagnoses and
//   condition names (Req 6.3, 6.4). `insightSummary(for:)` picks the template
//   and fills its values, so a screen has no wording of its own to get wrong.
//   Averages are shown in whole days, rounded half up; `stats` keeps the exact
//   values for any screen that wants more.

extension InsightStats {
    /// Insights appear from this many valid full cycles (Req 6.1, 6.5).
    public static let minimumCycleCount = 3
}

/// Statistics over the valid full cycles in `cycles`, or nil when fewer than
/// `InsightStats.minimumCycleCount` exist (Req 6.1).
///
/// `cycles` can be in any order. Invalid cycles and the cycle in progress stay
/// in history but are not counted.
public func insights(from cycles: [Cycle]) -> InsightStats? {
    let counted = validFullCycles(in: cycles)
    guard counted.count >= InsightStats.minimumCycleCount,
          let shortest = counted.lazy.map(\.length).min(),
          let longest = counted.lazy.map(\.length).max() else { return nil }

    let count = Double(counted.count)
    let lengthSum = counted.reduce(0) { $0 + $1.length }
    let bleedSum = counted.reduce(0) { $0 + $1.bleedLength }
    return InsightStats(
        validCycleCount: counted.count,
        averageCycleLength: Double(lengthSum) / count,
        shortestCycleLength: shortest,
        longestCycleLength: longest,
        averageBleedLength: Double(bleedSum) / count
    )
}

/// How many more valid full cycles are needed before insights appear:
/// `max(0, 3 - n)` for `n` valid full cycles (Req 6.5). 0 exactly when
/// `insights(from: cycles)` is not nil.
public func remainingCyclesNeeded(for cycles: [Cycle]) -> Int {
    max(0, InsightStats.minimumCycleCount - validFullCycles(in: cycles).count)
}

extension CycleState {
    /// How many more valid full cycles are needed before `stats` appears
    /// (Req 6.5). Computed from `cycles`, so it always matches the history.
    public var remainingCyclesNeeded: Int {
        CycleCore.remainingCyclesNeeded(for: cycles)
    }
}

// MARK: - Text

/// One piece of insight text: a catalogue entry and the values for its
/// placeholders. Show it with `render(line.copy, lexicon:, values: line.values)`.
public struct InsightLine: Hashable, Sendable {
    public var copy: Copy
    public var values: [CopyArgument: String]

    public init(_ copy: Copy, values: [CopyArgument: String] = [:]) {
        self.copy = copy
        self.values = values
    }
}

/// The text for the Insights screen in its two states (Req 6.1, 6.5).
///
/// Only the lines that carry the user's numbers are here. Titles such as
/// `Copy.insightsAverageCycleTitle`, and `insightsNotYetTitle`,
/// `insightsNotYetBody` and `insightsWhatCounts`, have no values, so the screen
/// uses them directly.
public enum InsightSummary: Hashable, Sendable {
    /// Fewer than three valid full cycles: "1 more cycle needed" or
    /// "N more cycles needed".
    case notYet(remaining: InsightLine)
    /// Three or more: one line for each statistic and one for how many cycles
    /// they are based on.
    case ready(averageCycle: InsightLine, cycleRange: InsightLine,
               averageBleed: InsightLine, basis: InsightLine)
}

/// The insight text for `state`, using `state.stats` when present and
/// `state.remainingCyclesNeeded` otherwise. Every line is an observation
/// template from the catalogue's `.insights` section (Req 6.3, 6.4).
public func insightSummary(for state: CycleState) -> InsightSummary {
    guard let stats = state.stats else {
        let remaining = state.remainingCyclesNeeded
        return .notYet(remaining: remaining == 1
            ? InsightLine(.insightsOneMoreCycle)
            : InsightLine(.insightsMoreCycles, values: [.count: String(remaining)]))
    }
    return .ready(
        averageCycle: InsightLine(.insightsAverageCycleBody,
                                  values: [.average: wholeDays(stats.averageCycleLength)]),
        // "Your cycles ran 28 days." when they were all the same length, not
        // "28 to 28".
        cycleRange: stats.shortestCycleLength == stats.longestCycleLength
            ? InsightLine(.insightsRangeBodySame, values: [.length: String(stats.shortestCycleLength)])
            : InsightLine(.insightsRangeBody, values: [
                .min: String(stats.shortestCycleLength),
                .max: String(stats.longestCycleLength),
            ]),
        averageBleed: InsightLine(.insightsAverageBleedBody,
                                  values: [.average: wholeDays(stats.averageBleedLength)]),
        basis: InsightLine(.insightsBasis, values: [.count: String(stats.validCycleCount)])
    )
}

// MARK: - Helpers

/// A cycle that insights count, with its length unwrapped.
private struct CountedCycle {
    var length: Int
    var bleedLength: Int
}

/// The valid full cycles. `isValid` already implies a length for derived
/// cycles; the length check guards hand-built ones.
private func validFullCycles(in cycles: [Cycle]) -> [CountedCycle] {
    cycles.compactMap { cycle in
        guard cycle.isValid, let length = cycle.length else { return nil }
        return CountedCycle(length: length, bleedLength: cycle.bleedLength)
    }
}

/// An average as a day count from the catalogue: "1 day" or "N days", rounded
/// half up. `commonOneDay` and `commonDays` have no `{bleed}`, so the lexicon
/// does not matter here.
private func wholeDays(_ average: Double) -> String {
    let days = Int(average.rounded())
    return days == 1
        ? render(.commonOneDay, lexicon: Lexicon())
        : render(.commonDays, lexicon: Lexicon(), values: [.count: String(days)])
}

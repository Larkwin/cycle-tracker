import CycleCore
import CycleStore
import Foundation
import Observation

// InsightsViewModel: what the Insights screen shows (design.md, "CycleCore
// (pure)", `insights(from:)`; Req 6.1, 6.3, 6.4, 6.5, 7.2).
//
// - It reads the `LogState` of a `LogViewModel` and maps it to
//   `insightSummary(for:)` with the user's word. Nothing is cached, so the
//   Insights content changes in the same state update as Today and the
//   Calendar, which read the same `LogState` (Req 2.6, 2.8).
// - It computes no statistics. CycleCore decides which cycles count, the
//   averages and their rounding, and every sentence comes from the
//   catalogue's `.insights` section, which only holds observations about the
//   user's own data (Req 6.3, 6.4).
// - The tracker-position insight (Req 6.2) is deferred and not built.

/// Everything the Insights screen shows, as one value.
public struct InsightsContent: Hashable, Sendable {
    /// The user's word, for `{bleed}` (Req 7.2).
    public var lexicon: Lexicon
    /// "N more cycles needed", or the statistics (Req 6.1, 6.5).
    public var summary: InsightSummary
    /// The lengths in days of the cycles the statistics count, oldest first,
    /// for the range strip. Empty while `summary` is `.notYet`.
    public var cycleLengths: [Int]

    public init(lexicon: Lexicon, summary: InsightSummary, cycleLengths: [Int]) {
        self.lexicon = lexicon
        self.summary = summary
        self.cycleLengths = cycleLengths
    }

    /// Derives the content from one `LogState`.
    public init(state: LogState) {
        let summary = insightSummary(for: state.cycle)
        var lengths: [Int] = []
        if case .ready = summary {
            // The same cycles `insights(from:)` counts: valid and full.
            // `cycles` is newest first.
            lengths = state.cycle.cycles.reversed().filter(\.isValid).compactMap(\.length)
        }
        self.init(lexicon: Lexicon(periodWord: state.log.settings.periodWord), summary: summary,
                  cycleLengths: lengths)
    }

    /// True once three valid full cycles exist and the statistics show.
    public var isReady: Bool {
        if case .ready = summary { return true }
        return false
    }

    /// A summary line filled with its values and the user's word.
    public func text(_ line: InsightLine) -> String {
        render(line.copy, lexicon: lexicon, values: line.values)
    }

    /// A catalogue entry filled with the user's word, such as a card title.
    public func text(_ copy: Copy, _ values: [CopyArgument: String] = [:]) -> String {
        render(copy, lexicon: lexicon, values: values)
    }
}

/// The Insights screen's state.
///
/// It reads the `state` of a `LogViewModel`. Whoever owns that log view
/// model runs it: `run()` runs it only when this view model made it, with
/// `init(store:clock:)`. With `init(log:)` the log view model is shared, for
/// example with `TodayViewModel`, and must be run by its owner, because a
/// `LogViewModel` should not be run twice at the same time.
@MainActor
@Observable
public final class InsightsViewModel {
    /// The log view model whose state this one reads.
    public let log: LogViewModel
    @ObservationIgnored private let ownsLog: Bool

    /// A view model over a shared `LogViewModel`, run by its owner.
    public init(log: LogViewModel) {
        self.log = log
        ownsLog = false
    }

    /// A view model with its own `LogViewModel`, which `run()` runs.
    public init(store: any LogStore, clock: DayClock = .system) {
        log = LogViewModel(store: store, clock: clock)
        ownsLog = true
    }

    /// What to show, or nil until the store's first value arrives.
    public var content: InsightsContent? {
        log.state.map(InsightsContent.init(state:))
    }

    /// Follows the store until the calling task is cancelled, when this view
    /// model owns its `LogViewModel`. With a shared one it returns at once.
    public func run() async {
        guard ownsLog else { return }
        await log.run()
    }
}

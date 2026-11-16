// The next-bleed prediction (design.md, "CycleCore (pure)", prediction
// algorithm steps 1 to 8, and Properties 5 to 11).
//
// Choices where the design leaves room:
//
// - S, the day the range is counted from, is the latest bleed start whatever
//   its origin. Once the user has logged a bleed in the app (step 1), an
//   onboarding seed that is still the latest start is the newest thing known
//   about the cycle. Counting from an older user start instead could put the
//   range before the seed. A seed on its own still never predicts (Req 1.10).
// - A pause never moves S. It only takes the cycles it touches out of L
//   (`Cycle.isValid`, Req 4.8). A closed pause inside the cycle in progress
//   leaves the range counted from that cycle's start.
// - L is the six newest *valid* full cycles, not the valid ones among the six
//   newest full cycles. Leaving out a paused or out-of-range cycle brings in
//   the next older valid one (Properties 8 and 9).
// - Any open pause span pauses predictions, even one that starts after today,
//   which only happens when the clock moved backwards (Property 5, Req 4.7).
// - When there is no user bleed and an open pause, the reason is
//   `.noUserBleedYet`, because step 1 runs before step 2.
// - round(mean(L)) rounds half up, so a mean of 28.5 gives 29. It uses integer
//   arithmetic, so it is exact. For positive values this is the same as Swift's
//   default `Double.rounded()` (half away from zero), not banker's rounding.
// - A typical length from onboarding outside 10 to 90 days (for example from
//   an imported file) is treated as not given, like a cycle of that length
//   (design assumption 2). The onboarding stepper offers only 10 to 90.

/// How many of the newest valid full cycles feed the prediction (Req 4.4).
let predictionWindow = 6

/// The cycle length used when no length is known (design assumption 1).
let fallbackCycleLength = 28

/// The next-bleed prediction for the derived history.
///
/// - Parameters:
///   - days: the raw log, for the `origin == .user` check (Req 1.5, 1.10).
///   - cycles: derived history, newest first. `cycles.first?.start` is `S`, and
///     the valid full cycles give `L`.
///   - pauses: every pause span, for the open-pause check (Req 4.7).
///   - settings: the typical length from onboarding, used when `L` is empty.
///   - today: the user's current local day.
func predict(days: [LocalDay: DayEntry], cycles: [Cycle], pauses: [PauseSpan],
             settings: CycleSettings, today: LocalDay) -> PredictionState {
    // Step 1: seed days from onboarding never predict by themselves (Req 1.5, 1.10).
    // A user bleed day always starts or extends a run, so `cycles` is not empty here.
    guard days.values.contains(where: { $0.bleed?.origin == .user }),
          let s = cycles.first?.start else {
        return .none(reason: .noUserBleedYet)
    }

    // Step 2: logging carries on while paused, but no dates are shown (Req 4.7).
    if pauses.contains(where: \.isOpen) {
        return .none(reason: .paused)
    }

    // Step 3: `cycles` is newest first, so the prefix is the most recent.
    // `isValid` already leaves out cycles that touch a pause (Req 4.8).
    let lengths = Array(cycles.lazy.filter(\.isValid).compactMap(\.length).prefix(predictionWindow))
    let centre = roundedMean(lengths) ?? usableTypicalLength(settings) ?? fallbackCycleLength

    // Steps 4 to 7.
    let estimate = predictedRange(after: s, centre: centre, lengths: lengths)

    // Step 8 (Req 4.5). S is the latest start, so no start exists after it,
    // and the range having passed is the whole test.
    if today > estimate.range.upperBound {
        return .later(range: estimate.range, recentLengths: span(of: lengths))
    }
    return .estimate(range: estimate.range, early: estimate.early, irregular: estimate.irregular)
}

/// Steps 4 to 7: the labels and the range for latest start `s`, centre `c`
/// and the recent valid lengths `L`.
///
/// `predict` passes lengths and a centre of 10 to 90 days, so the low end is
/// always at least `s + 6` and the clamp in step 7 never changes it. The clamp
/// stays so that any centre of at least one day still gives a range that
/// starts after `s` (Property 6).
func predictedRange(after s: LocalDay, centre c: Int, lengths: [Int])
    -> (range: ClosedRange<LocalDay>, early: Bool, irregular: Bool) {
    precondition(c >= 1, "the centre must be at least one day")
    precondition(lengths.allSatisfy { $0 >= 1 }, "cycle lengths must be at least one day")

    // Step 4: two independent labels (Req 4.3, 4.4).
    let early = lengths.count < 3
    let observed = span(of: lengths)
    let irregular = lengths.count >= 2 && observed.map { $0.upperBound - $0.lowerBound > 7 } == true

    // Step 5: the base range.
    let h = early ? 4 : 2
    var low = s + c - h
    var high = s + c + h

    // Step 6: an irregular range covers every recent length, one day either side.
    if irregular, let observed {
        low = s + observed.lowerBound - 1
        high = s + observed.upperBound + 1
    }

    // Step 7. `high` is at least `s + 3` here, so the range stays well-formed.
    low = max(low, s + 1)
    return (low...high, early, irregular)
}

/// The shortest to the longest of `lengths`, or nil when there are none.
private func span(of lengths: [Int]) -> ClosedRange<Int>? {
    guard let shortest = lengths.min(), let longest = lengths.max() else { return nil }
    return shortest...longest
}

/// The mean rounded half up, or nil for no values. `values` are positive, so
/// integer division here is floor(mean + 1/2).
private func roundedMean(_ values: [Int]) -> Int? {
    guard !values.isEmpty else { return nil }
    let sum = values.reduce(0, +)
    return (2 * sum + values.count) / (2 * values.count)
}

/// The onboarding answer, when it is a length that prediction would accept
/// from a logged cycle (10 to 90 days).
private func usableTypicalLength(_ settings: CycleSettings) -> Int? {
    guard let typical = settings.typicalCycleLength, Cycle.validLengths.contains(typical) else { return nil }
    return typical
}

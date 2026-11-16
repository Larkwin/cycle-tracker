// `derive`: the one function that turns the raw log into a CycleState
// (design.md, "CycleCore (pure)" and "Atomic recalculation").

/// Derives history, current cycle day, prediction, calendar marks and insight
/// statistics from the raw log in one call (Req 2.6, 2.8).
///
/// - Parameters:
///   - days: the raw log. A day is a bleed day when its entry has a bleed,
///     spotting included. Days after `today` are derived like any other day,
///     so a clock moved backwards cannot hide logged data.
///   - pauses: every pause span, open or closed.
///   - settings: the cycle settings from onboarding.
///   - today: the user's current local day. CycleCore never reads the clock.
public func derive(days: [LocalDay: DayEntry], pauses: [PauseSpan],
                   settings: CycleSettings, today: LocalDay) -> CycleState {
    let cycles = deriveCycles(days: days, pauses: pauses)
    let prediction = predict(days: days, cycles: cycles, pauses: pauses, settings: settings, today: today)
    return CycleState(
        cycles: cycles,
        currentCycleDay: currentCycleDay(cycles: cycles, today: today),
        prediction: prediction,
        marks: calendarMarks(days: days, prediction: prediction),
        stats: insights(from: cycles)
    )
}

/// Cycle history, newest first.
///
/// Each maximal run of consecutive bleed days begins a cycle (Req 2.2). A
/// cycle's length is the gap to the next start, and its bleed length is the
/// length of its run. The newest cycle is in progress and has no length.
func deriveCycles(days: [LocalDay: DayEntry], pauses: [PauseSpan]) -> [Cycle] {
    let bleedDays = days.compactMap { $0.value.isBleedDay ? $0.key : nil }.sorted()

    var runs: [(start: LocalDay, length: Int)] = []
    var previous: LocalDay?
    for day in bleedDays {
        // Wrapping add: `previous` can be LocalDay.max only when no later day exists.
        if let previous, day == previous &+ 1 {
            runs[runs.count - 1].length += 1
        } else {
            runs.append((start: day, length: 1))
        }
        previous = day
    }

    var cycles: [Cycle] = []
    cycles.reserveCapacity(runs.count)
    for (index, run) in runs.enumerated() {
        let length = index + 1 < runs.count ? runs[index + 1].start - run.start : nil
        cycles.append(Cycle(
            start: run.start,
            length: length,
            bleedLength: run.length,
            isValid: isValidFullCycle(start: run.start, length: length, pauses: pauses)
        ))
    }
    return cycles.reversed()
}

/// A full cycle counts in prediction and insights when its length is 10 to 90
/// days and it shares no day with a pause span (design assumption 2, Req 4.8).
func isValidFullCycle(start: LocalDay, length: Int?, pauses: [PauseSpan]) -> Bool {
    guard let length, Cycle.validLengths.contains(length) else { return false }
    let span = start...(start + length - 1)
    return !pauses.contains { $0.intersects(span) }
}

/// Today's day number in the cycle that contains today, 1 on the start day.
/// nil when today is before the first bleed start.
func currentCycleDay(cycles: [Cycle], today: LocalDay) -> Int? {
    // `cycles` is newest first, so the first start on or before today is the
    // start of the cycle that contains today.
    guard let cycle = cycles.first(where: { $0.start <= today }) else { return nil }
    return today - cycle.start + 1
}

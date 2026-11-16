// Calendar marks (design.md, "CycleCore (pure)" and Property 19; Req 5.1).
// The shapes (filled circle, dashed ring, small square, Req 5.2) are drawn by
// the calendar screen; this file only decides which marks each day gets.
//
// Choices where the design leaves room:
//
// - `otherEntry` counts every value in the entry, including those of trackers
//   that are switched off (`DayEntry.hasNonBleedEntry`). Req 3.3 hides an off
//   tracker from the log screen and insights and keeps its data; it does not
//   name the calendar. Counting every value keeps the mark a plain fact about
//   the stored day (Property 19: "if and only if it has any other entry") and
//   keeps `derive` free of tracker settings. The cost: a day whose only entry
//   is for an off tracker shows the mark, and its daily entry shows nothing
//   for that tracker until it is switched back on.
// - The predicted range of both `.estimate` and `.later` is marked. `.later`
//   keeps showing the range that has passed, as context for the "later than
//   usual" message. `.none` (no user bleed yet, or paused) marks nothing
//   (Req 4.7).
// - A bleed day inside the predicted range gets `loggedBleed`, not
//   `predictedBleed` (Property 19), so a day never carries both bleed marks.
// - Only marked days are keys. A day with no marks has no entry in the
//   dictionary, never an empty set.

/// The marks for each day: logged bleed, predicted bleed (in the predicted
/// range and not a bleed day) and other entries (Req 5.1).
func calendarMarks(days: [LocalDay: DayEntry], prediction: PredictionState) -> [LocalDay: Set<CalendarMark>] {
    var marks: [LocalDay: Set<CalendarMark>] = [:]

    for (day, entry) in days {
        var dayMarks: Set<CalendarMark> = []
        if entry.isBleedDay { dayMarks.insert(.loggedBleed) }
        if entry.hasNonBleedEntry { dayMarks.insert(.otherEntry) }
        if !dayMarks.isEmpty { marks[day] = dayMarks }
    }

    if let range = markedRange(of: prediction) {
        for day in range where days[day]?.isBleedDay != true {
            marks[day, default: []].insert(.predictedBleed)
        }
    }
    return marks
}

/// The range to mark as predicted, or nil when there is no prediction.
private func markedRange(of prediction: PredictionState) -> ClosedRange<LocalDay>? {
    switch prediction {
    case .none: nil
    case .estimate(let range, _, _), .later(let range, _): range
    }
}

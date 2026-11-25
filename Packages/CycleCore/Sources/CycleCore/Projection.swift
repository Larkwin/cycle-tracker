// `project`: the only function that builds what a Viewer sees (design.md,
// "CycleCore (pure)", category mapping; Req 8.1, 8.5 to 8.7, 8.10). The preview
// (Req 8.8) and the upload both call it, so the preview matches what is sent.

/// The categories one person may see. Starts with none (Req 8.1, 8.6). Kept on
/// the owner's device only.
public struct ShareGrantSettings: Hashable, Codable, Sendable {
    public var categories: Set<ShareCategory>

    public init(categories: Set<ShareCategory> = []) {
        self.categories = categories
    }
}

extension BuiltinTracker {
    /// The share category that carries this tracker's data. nil for the
    /// pregnancy test, which is never shared, with anyone, in any category
    /// (Req 7.5, 8.5).
    ///
    /// `.cycleAndPrediction` carries no tracker: it comes from the bleed days,
    /// which are not a tracker.
    public var shareCategory: ShareCategory? {
        switch self {
        case .flow: .bleedDays
        case .mood, .energy, .sleep, .physicalActivity: .moodAndEnergy
        case .pain, .symptoms, .discharge, .digestion: .painAndSymptoms
        case .sexDrive, .sexualActivity: .sexualActivityAndSexDrive
        case .medication: .medicationAndHormones
        case .notes: .notes
        case .pregnancyTest: nil
        }
    }
}

/// Builds the snapshot one Viewer may read.
///
/// - Every slot is present. A category not in `grant` is `.empty`, and so is a
///   category with nothing to show, so the two look the same (Req 8.10).
/// - Entries come from the last `ViewerSnapshot.windowDays` days, today
///   included. Days after `today` are left out.
/// - A tracker that is off in `trackers` contributes nothing, even when its
///   category is on. With flow off, bleed days are shared without flow levels.
/// - Notes are shared only when marked shareable (Req 8.7).
/// - The pregnancy test is in no category, so nothing here reads it.
/// - Several choices are shared as arrays in option order.
/// - Custom trackers are deferred, so nothing from them exists to project.
///
/// - Parameters:
///   - state: `derive` run on `days`. Gives the cycle day and the prediction.
///   - trackers: the owner's tracker switches. Required, so that a caller cannot
///     forget them and share data from a tracker that is off.
///   - today: the owner's current local day. CycleCore never reads the clock.
///   - seq: copied into the snapshot. The uploader passes the next sequence
///     number; a preview can leave it at 0.
public func project(
    state: CycleState,
    days: [LocalDay: DayEntry],
    owner: OwnerDisplay,
    grant: ShareGrantSettings,
    trackers: TrackerSettings,
    today: LocalDay,
    seq: UInt64 = 0
) -> ViewerSnapshot {
    let (start, overflow) = today.subtractingReportingOverflow(ViewerSnapshot.windowDays - 1)
    let firstDay = overflow ? LocalDay.min : start
    let entries = days
        .filter { $0.key >= firstDay && $0.key <= today }
        .sorted { $0.key < $1.key }
        .map { (day: $0.key, entry: $0.value) }

    var slots: [ShareCategory: CategoryPayload] = [:]
    for category in grant.categories {
        slots[category] = payload(for: category, state: state, days: days, entries: entries,
                                  trackers: trackers, today: today)
    }
    return ViewerSnapshot(seq: seq, owner: owner, slots: slots)
}

// MARK: - Per-category payloads

private typealias WindowEntry = (day: LocalDay, entry: DayEntry)

private func payload(
    for category: ShareCategory,
    state: CycleState,
    days: [LocalDay: DayEntry],
    entries: [WindowEntry],
    trackers: TrackerSettings,
    today: LocalDay
) -> CategoryPayload {
    let on = trackers.isEnabled
    switch category {
    case .cycleAndPrediction:
        return .cycleAndPrediction(cycle: sharedCycle(state: state, days: days, today: today))

    case .bleedDays:
        return .bleedDays(days: entries.compactMap { day, entry in
            entry.bleed.map { SharedBleedDay(day: day, flow: on(.flow) ? $0.flow : nil) }
        })

    case .moodAndEnergy:
        return .moodAndEnergy(days: entries.compactMap { day, entry in
            let mood = on(.mood) ? entry.mood.ordered : []
            let energy = on(.energy) ? entry.energy : nil
            let sleep = on(.sleep) ? entry.sleep : nil
            let activity = on(.physicalActivity) ? entry.physicalActivity.ordered : []
            guard !mood.isEmpty || energy != nil || sleep != nil || !activity.isEmpty else { return nil }
            return SharedMoodAndEnergyDay(day: day, mood: mood, energy: energy, sleep: sleep,
                                          physicalActivity: activity)
        })

    case .painAndSymptoms:
        return .painAndSymptoms(days: entries.compactMap { day, entry in
            let pain = on(.pain) ? entry.pain : nil
            let symptoms = on(.symptoms) ? entry.symptoms.ordered : []
            let discharge = on(.discharge) ? entry.discharge.ordered : []
            let digestion = on(.digestion) ? entry.digestion.ordered : []
            guard pain != nil || !symptoms.isEmpty || !discharge.isEmpty || !digestion.isEmpty else { return nil }
            return SharedPainAndSymptomsDay(day: day, pain: pain, symptoms: symptoms, discharge: discharge,
                                            digestion: digestion)
        })

    case .sexualActivityAndSexDrive:
        return .sexualActivityAndSexDrive(days: entries.compactMap { day, entry in
            let sexDrive = on(.sexDrive) ? entry.sexDrive : nil
            // Only activity that happened is shared. A "No" is left out, as
            // if nothing were logged: `SharedSexualActivity` means it happened,
            // and a Viewer's copy has no way to say no.
            let activity = on(.sexualActivity)
                ? entry.sexualActivity.flatMap {
                    $0.happened ? SharedSexualActivity(choices: $0.choices.ordered, tags: $0.tags.sorted()) : nil
                }
                : nil
            guard sexDrive != nil || activity != nil else { return nil }
            return SharedSexualActivityDay(day: day, sexDrive: sexDrive, sexualActivity: activity)
        })

    case .medicationAndHormones:
        guard on(.medication) else { return .empty }
        return .medicationAndHormones(days: entries.compactMap { day, entry in
            let names = Set(entry.medicationsTaken.map(\.name)).sorted()
            return names.isEmpty ? nil : SharedMedicationDay(day: day, taken: names)
        })

    case .notes:
        guard on(.notes) else { return .empty }
        return .notes(notes: entries.flatMap { day, entry in
            entry.notes.filter(\.shareable).map { SharedNote(day: day, text: $0.text) }
        })
    }
}

/// Cycle day, phase and predicted range. All nil before the first bleed start
/// with no prediction, which `ViewerSnapshot` stores as `.empty`.
private func sharedCycle(state: CycleState, days: [LocalDay: DayEntry], today: LocalDay) -> SharedCycle {
    let range: ClosedRange<LocalDay>? = switch state.prediction {
    case .none: nil
    case .estimate(let range, _, _): range
    case .later(let range, _): range
    }
    return SharedCycle(
        currentCycleDay: state.currentCycleDay,
        phase: phase(currentCycleDay: state.currentCycleDay, isBleedDay: days[today]?.isBleedDay == true,
                     range: range, today: today),
        predictedRange: range
    )
}

/// `.bleeding` on a bleed day; otherwise `.beforeNext` from `beforeNextDays`
/// before the predicted range onwards; otherwise `.after`. nil when today is
/// before the first bleed start.
private func phase(currentCycleDay: Int?, isBleedDay: Bool, range: ClosedRange<LocalDay>?,
                   today: LocalDay) -> CyclePhase? {
    guard currentCycleDay != nil else { return nil }
    if isBleedDay { return .bleeding }
    guard let range else { return .after }
    if today >= range.lowerBound { return .beforeNext }
    let (gap, overflow) = range.lowerBound.subtractingReportingOverflow(today)
    return !overflow && gap <= CyclePhase.beforeNextDays ? .beforeNext : .after
}

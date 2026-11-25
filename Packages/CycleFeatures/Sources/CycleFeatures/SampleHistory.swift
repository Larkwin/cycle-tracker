#if DEBUG
import CycleCore
import CycleStore
import Foundation

// Sample history for trying the app in the simulator (task 10.1). DEBUG builds
// only: everything in this file is inside `#if DEBUG`, so a Release build has
// none of it.
//
// - The app seeds it when launched with `-SampleHistory <scenario>` (see
//   CycleTracker/App/SampleHistoryLaunch.swift and the "CycleTracker (Sample: …)"
//   schemes).
// - It writes only through the public `LogStore` methods, so the data is
//   exactly what the app itself would store, and it marks onboarding as done.
// - It seeds only a store with no days and no finished onboarding. Anything
//   else is left untouched, so relaunching never seeds twice. To start over,
//   delete the app from the simulator, or use Settings > Delete everything.
// - Dates are relative to `today`. The same scenario on the same day always
//   gives the same data: the "random" values come from a fixed seed.
//
// Scenarios, and what Today shows:
// - regular: nine full cycles of 26 to 30 days and today mid-cycle: an
//   estimate with no labels. Insights shows statistics. Flow, pain, mood,
//   energy, sleep, two medication items taken, some notes with one shareable.
//   Name "Sam", pronouns "they/them". Sam also has the digestion and stool and
//   the physical activity trackers on, and logs symptoms (more on the first
//   bleed days and the days before a bleed), physical activity on about half
//   the days, discharge with one or two choices, and digestion, with the
//   stand-alone answers ("No symptoms", "Rest day", "All normal") on their
//   own. No sample has any pregnancy test value.
// - early: two full cycles: the "Early estimate" label, "1 more cycle needed".
// - irregular: lengths from 24 to 36 days: the "Irregular cycles" label and a
//   wide range. Uses the word "visitor".
// - later: today is day 40, past the predicted range: "Later than usual".
//   Uses the word "period".
// - paused: an open pause from nine days ago: "Predictions are paused". Uses
//   the Lagoon theme, so the stored theme shows on every tab.
// - offer: no bleed for about 96 days and the offer never shown: the one-time
//   "Pause predictions?" card.
//
// For the scenarios that show an estimate, today is cycle day 9 to 16, chosen
// so that the current month in the Calendar shows the logged bleed and the
// start of the predicted range whenever the date allows both.

/// DEBUG-only sample data for the simulator.
public enum SampleHistory {
    public enum Scenario: String, CaseIterable, Sendable {
        case regular, early, irregular, later, paused, offer
    }

    public enum Outcome: Equatable, Sendable {
        /// The sample was written. `days` is how many days hold an entry.
        case seeded(days: Int)
        /// The store already had days or a finished onboarding. Nothing was written.
        case refusedNotEmpty
    }

    /// Writes `scenario` into `store` when the store is empty.
    public static func seed(_ scenario: Scenario, into store: any LogStore, today: LocalDay) async throws -> Outcome {
        let existing = try await store.snapshot()
        guard existing.days.isEmpty, existing.settings.onboardingCompletedDay == nil else {
            return .refusedNotEmpty
        }
        let plan = SamplePlan(scenario, today: today)
        let days = try await plan.write(to: store)
        return .seeded(days: days)
    }
}

/// One scenario's shape, resolved for a given day.
struct SamplePlan {
    let scenario: SampleHistory.Scenario
    let today: LocalDay
    /// Full cycle lengths, oldest first.
    let lengths: [Int]
    /// Today's day in the cycle in progress, 1 on its first day.
    let currentCycleDay: Int
    let word: String?
    let name: String?
    let pronouns: String?
    let typicalLength: Int?
    /// A `ThemeID.rawValue`, nil for the default theme.
    let themeId: String?
    /// An open pause from this many days ago.
    let pausedDaysAgo: Int?

    init(_ scenario: SampleHistory.Scenario, today: LocalDay) {
        self.scenario = scenario
        self.today = today
        var word: String?
        var name: String?
        var pronouns: String?
        var typicalLength: Int? = 28
        var pausedDaysAgo: Int?
        var themeId: String?
        let lengths: [Int]
        let cycleDay: Int
        switch scenario {
        case .regular:
            lengths = [28, 27, 29, 26, 30, 28, 27, 29, 28]
            cycleDay = Self.midCycleDay(today: today, lengths: lengths)
            name = "Sam"
            pronouns = "they/them"
        case .early:
            lengths = [29, 27]
            cycleDay = Self.midCycleDay(today: today, lengths: lengths)
        case .irregular:
            lengths = [29, 36, 25, 33, 27, 35, 24, 31]
            cycleDay = Self.midCycleDay(today: today, lengths: lengths)
            word = "visitor"
            typicalLength = nil
        case .later:
            lengths = [28, 29, 27, 28, 30, 28, 29]
            cycleDay = 40
            word = "period"
        case .paused:
            lengths = [28, 27, 29, 28, 30, 27]
            cycleDay = 20
            pausedDaysAgo = 9
            themeId = "lagoon"
        case .offer:
            lengths = [28, 29, 27, 30, 28, 29]
            cycleDay = 101
        }
        self.lengths = lengths
        currentCycleDay = cycleDay
        self.word = word
        self.name = name
        self.pronouns = pronouns
        self.typicalLength = typicalLength
        self.themeId = themeId
        self.pausedDaysAgo = pausedDaysAgo
    }

    /// Every bleed start, oldest first; the last one starts the cycle in progress.
    var starts: [LocalDay] {
        let current = today - (currentCycleDay - 1)
        var starts = [current]
        for length in lengths.reversed() {
            starts.insert(starts[0] - length, at: 0)
        }
        return starts
    }

    /// Writes the plan and returns how many days hold an entry.
    func write(to store: any LogStore) async throws -> Int {
        var random = SampleRandom(seed: UInt64(SampleHistory.Scenario.allCases.firstIndex(of: scenario)! + 1))
        let starts = self.starts
        let first = starts[0]
        var bleedDays: [LocalDay: (index: Int, flow: FlowLevel)] = [:]
        for start in starts {
            let length = random.int(in: 4...6)
            let opening: FlowLevel = random.chance(0.5) ? .medium : .light
            let flows: [FlowLevel] = [opening, .heavy, .medium, .light, .spotting, .spotting]
            for index in 0..<length where start + index <= today {
                bleedDays[start + index] = (index, flows[index])
            }
        }

        let iron = try await store.addMedication(named: "Iron tablet")
        let vitaminD = try await store.addMedication(named: "Vitamin D")
        var written: Set<LocalDay> = []
        // Sam's symptoms, physical activity, discharge and digestion (step 25e).
        let detailed = scenario == .regular
        if detailed {
            try await store.setTrackerEnabled(.digestion, enabled: true)
            try await store.setTrackerEnabled(.physicalActivity, enabled: true)
        }

        for day in first...today {
            let bleed = bleedDays[day]
            if let bleed {
                try await store.setBleed(day, flow: bleed.flow)
                written.insert(day)
            }
            var values: [TrackerValue] = []
            if let bleed, bleed.index < 2 {
                values.append(.pain(random.chance(0.6) ? .moderate : .mild))
            } else if random.chance(0.12) {
                values.append(.pain(.mild))
            }
            if random.chance(0.55) {
                var moods: Set<Mood> = [random.pick(Mood.allCases)]
                if random.chance(0.35) { moods.insert(random.pick(Mood.allCases)) }
                values.append(.mood(moods))
            }
            if random.chance(0.5) {
                values.append(.energy(bleed != nil && random.chance(0.6) ? .low : random.pick(EnergyLevel.allCases)))
            }
            if random.chance(0.5) {
                values.append(.sleep(random.pick(SleepQuality.allCases)))
            }
            if detailed {
                let beforeBleed = starts.contains { $0 > day && $0 - day <= 5 }
                values += Self.detailedValues(bleedIndex: bleed?.index, beforeBleed: beforeBleed, random: &random)
            } else if bleed == nil, random.chance(0.1) {
                values.append(.discharge([random.pick([Discharge.sticky, .creamy, .watery])]))
            }
            var taken: Set<UUID> = []
            if bleed != nil, random.chance(0.8) { taken.insert(iron.id) }
            if today - day < 60, random.chance(0.4) { taken.insert(vitaminD.id) }
            if !taken.isEmpty { values.append(.medication(taken)) }

            for value in values {
                try await store.setTracker(value.tracker, day: day, value: value)
            }
            if !values.isEmpty { written.insert(day) }
        }

        for note in notes(starts: starts) where note.day >= first && note.day <= today {
            _ = try await store.addNote(day: note.day, text: note.text, shareable: note.shareable)
            written.insert(note.day)
        }
        if let pausedDaysAgo {
            try await store.startPause(on: today - pausedDaysAgo)
        }

        // Last, because a finished onboarding is what stops a second seeding.
        let word = self.word
        let name = self.name
        let pronouns = self.pronouns
        let typicalLength = self.typicalLength
        let themeId = self.themeId
        try await store.updateSettings { settings in
            settings.periodWord = word
            settings.name = name
            settings.pronouns = pronouns
            settings.typicalCycleLength = typicalLength
            settings.themeId = themeId
            settings.appMode = .tracker
            settings.onboardingCompletedDay = first
        }
        return written.count
    }

    /// One day of Sam's symptoms, physical activity, discharge and digestion:
    /// more symptoms on the first two bleed days and the five days before a
    /// bleed, activity on about half the days, discharge on about a third of
    /// the days without a bleed, sometimes with two choices, and stand-alone
    /// answers alone. Never a pregnancy test.
    private static func detailedValues(bleedIndex: Int?, beforeBleed: Bool,
                                       random: inout SampleRandom) -> [TrackerValue] {
        var values: [TrackerValue] = []
        let earlyBleed = bleedIndex.map { $0 < 2 } ?? false

        var symptoms: Set<Symptom> = []
        if earlyBleed {
            if random.chance(0.7) { symptoms.insert(.cramps) }
            if random.chance(0.4) { symptoms.insert(.fatigue) }
            if random.chance(0.3) { symptoms.insert(.backache) }
        } else if beforeBleed {
            if random.chance(0.4) { symptoms.insert(.tenderChest) }
            if random.chance(0.35) { symptoms.insert(.cravings) }
            if random.chance(0.25) { symptoms.insert(.acne) }
            if random.chance(0.2) { symptoms.insert(.headache) }
        } else if random.chance(0.15) {
            symptoms.insert(random.pick([Symptom.headache, .fatigue, .brainFog]))
        }
        if !symptoms.isEmpty {
            values.append(.symptoms(symptoms))
        } else if random.chance(0.15) {
            values.append(.symptoms([.noSymptoms]))
        }

        if random.chance(bleedIndex == nil ? 0.55 : 0.3) {
            let kinds: [PhysicalActivity] = [.walking, .walking, .running, .cycling, .yogaOrStretching,
                                             .strengthTraining, .swimming, .dancing, .teamSports]
            var activity: Set<PhysicalActivity> = [random.pick(kinds)]
            if random.chance(0.25) { activity.insert(random.pick([PhysicalActivity.walking, .yogaOrStretching])) }
            values.append(.physicalActivity(activity))
        } else if random.chance(0.2) {
            values.append(.physicalActivity([.restDay]))
        }

        if bleedIndex == nil, random.chance(0.3) {
            var discharge: Set<Discharge> = [random.pick([Discharge.sticky, .creamy, .watery, .stretchy])]
            if random.chance(0.3) { discharge.insert(random.pick([Discharge.creamy, .watery, .stretchy])) }
            values.append(.discharge(discharge))
        }

        if earlyBleed, random.chance(0.4) {
            values.append(.digestion(random.chance(0.3) ? [.bloating, .diarrhoea] : [.bloating]))
        } else if beforeBleed, random.chance(0.4) {
            values.append(.digestion(random.chance(0.3) ? [.bloating, .constipation] : [.bloating]))
        } else if random.chance(0.08) {
            values.append(.digestion([random.pick([Digestion.nausea, .gas, .heartburn, .stomachAche])]))
        } else if random.chance(0.2) {
            values.append(.digestion([.allNormal]))
        }
        return values
    }

    private func notes(starts: [LocalDay]) -> [(day: LocalDay, text: String, shareable: Bool)] {
        let current = starts[starts.count - 1]
        let previous = starts[max(0, starts.count - 2)]
        let older = starts[max(0, starts.count - 4)]
        return [
            (older + 1, "Cramps eased by the afternoon with a hot water bottle.", false),
            (previous + 12, "Busy week at work, slept badly.", false),
            (current + 1, "Started the new iron tablets.", false),
            (today - 2, "Long walk at lunch, felt much better after.", true),
        ]
    }

    /// A cycle day from 9 to 16 for today, picked so that the current month
    /// shows the cycle's logged bleed and the start of the predicted range
    /// when the date allows both.
    static func midCycleDay(today: LocalDay, lengths: [Int]) -> Int {
        let offset = predictedStartOffset(lengths: lengths)
        let parts = LocalDayCalendar.components(of: today)
        let monthStart = LocalDayCalendar.day(year: parts.year, month: parts.month, day: 1)
        let nextMonth = parts.month == 12 ? (year: parts.year + 1, month: 1) : (year: parts.year, month: parts.month + 1)
        let monthEnd = LocalDayCalendar.day(year: nextMonth.year, month: nextMonth.month, day: 1) - 1
        var best = (day: 12, score: Int.min)
        for day in 9...16 {
            let start = today - (day - 1)
            let predictedStart = start + offset
            let score = (start >= monthStart ? 10 : 0) + min(5, max(0, monthEnd - predictedStart + 1))
            if score > best.score { best = (day, score) }
        }
        return best.day
    }

    /// Days from the cycle's start to the start of its predicted range: the
    /// same steps as CycleCore's prediction, for choosing a nice day only.
    static func predictedStartOffset(lengths: [Int]) -> Int {
        let recent = Array(lengths.suffix(6))
        guard let shortest = recent.min(), let longest = recent.max() else { return 24 }
        if recent.count >= 2, longest - shortest > 7 { return max(1, shortest - 1) }
        let mean = (2 * recent.reduce(0, +) + recent.count) / (2 * recent.count)
        return max(1, mean - (recent.count < 3 ? 4 : 2))
    }
}

/// SplitMix64: small, fast and the same on every platform.
struct SampleRandom {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func chance(_ probability: Double) -> Bool {
        Double(next() >> 11) / Double(UInt64(1) << 53) < probability
    }

    mutating func int(in range: ClosedRange<Int>) -> Int {
        range.lowerBound + Int(next() % UInt64(range.count))
    }

    mutating func pick<Element>(_ items: [Element]) -> Element {
        items[int(in: 0...(items.count - 1))]
    }
}
#endif

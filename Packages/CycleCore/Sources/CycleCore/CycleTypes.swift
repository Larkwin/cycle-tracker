// Core value types for cycle derivation (design.md, "CycleCore (pure)" and
// "Data Models"). Raw data (DayEntry, PauseSpan, CycleSettings) is what the
// app stores. Everything else is derived by `derive` and never stored.

// MARK: - Raw data

/// How heavy a bleed day was. Optional on every bleed day (Req 2.3).
public enum FlowLevel: String, CaseIterable, Codable, Sendable {
    case spotting, light, medium, heavy
}

/// Where a bleed day came from.
///
/// The "last bleed start" answer from onboarding is stored as one `.onboarding`
/// bleed day (design assumption 6). It counts as a cycle start in history, but
/// it never triggers a prediction by itself (Req 1.10).
public enum BleedOrigin: String, CaseIterable, Codable, Sendable {
    case user, onboarding
}

/// A bleed recorded on one day. Every bleed counts, spotting included, with or
/// without a flow level.
public struct Bleed: Hashable, Codable, Sendable {
    public var flow: FlowLevel?
    public var origin: BleedOrigin

    public init(flow: FlowLevel? = nil, origin: BleedOrigin = .user) {
        self.flow = flow
        self.origin = origin
    }
}

/// Everything recorded for one calendar day (glossary: "log entry").
///
/// One field per built-in tracker (Req 3.1); the tracker types are in
/// `Trackers.swift`. nil or empty means nothing was logged for that tracker.
/// Values stay here when their tracker is switched off (Req 3.3): whoever reads
/// them checks `TrackerSettings`. `derive` reads only `bleed`.
public struct DayEntry: Hashable, Codable, Sendable {
    /// nil means the day is not a bleed day. The flow tracker is `bleed.flow`.
    public var bleed: Bleed?
    public var pain: PainLevel?
    /// Several choices. Empty means none logged; likewise for every set below.
    public var symptoms: Set<Symptom>
    public var mood: Set<Mood>
    public var energy: EnergyLevel?
    public var sleep: SleepQuality?
    public var physicalActivity: Set<PhysicalActivity>
    public var discharge: Set<Discharge>
    /// "Digestion and stool".
    public var digestion: Set<Digestion>
    public var sexDrive: SexDriveLevel?
    /// nil means nothing logged. Otherwise a yes, with any choices and tags,
    /// or a No: `happened` false, which records that it didn't happen (Req 3.5).
    public var sexualActivity: SexualActivity?
    /// Never shared (Req 7.5, 8.5).
    public var pregnancyTest: PregnancyTestResult?
    /// Medication and hormone items marked taken on this day (Req 3.6).
    public var medicationsTaken: Set<MedicationItem>
    /// In the order the store returns them. Each is private unless marked
    /// shareable (Req 8.7).
    public var notes: [Note]

    public init(
        bleed: Bleed? = nil,
        pain: PainLevel? = nil,
        symptoms: Set<Symptom> = [],
        mood: Set<Mood> = [],
        energy: EnergyLevel? = nil,
        sleep: SleepQuality? = nil,
        physicalActivity: Set<PhysicalActivity> = [],
        discharge: Set<Discharge> = [],
        digestion: Set<Digestion> = [],
        sexDrive: SexDriveLevel? = nil,
        sexualActivity: SexualActivity? = nil,
        pregnancyTest: PregnancyTestResult? = nil,
        medicationsTaken: Set<MedicationItem> = [],
        notes: [Note] = []
    ) {
        self.bleed = bleed
        self.pain = pain
        self.symptoms = symptoms
        self.mood = mood
        self.energy = energy
        self.sleep = sleep
        self.physicalActivity = physicalActivity
        self.discharge = discharge
        self.digestion = digestion
        self.sexDrive = sexDrive
        self.sexualActivity = sexualActivity
        self.pregnancyTest = pregnancyTest
        self.medicationsTaken = medicationsTaken
        self.notes = notes
    }

    public var isBleedDay: Bool { bleed != nil }

    /// True when the day has anything logged besides the bleed and its flow
    /// level: a tracker value, a medication taken or a note. This is the
    /// calendar's "other entry" mark (Req 5.1). It looks at every value,
    /// including those of trackers that are switched off.
    public var hasNonBleedEntry: Bool {
        pain != nil || !symptoms.isEmpty || !mood.isEmpty || energy != nil || sleep != nil
            || !physicalActivity.isEmpty || !discharge.isEmpty || !digestion.isEmpty || sexDrive != nil
            || sexualActivity != nil || pregnancyTest != nil || !medicationsTaken.isEmpty || !notes.isEmpty
    }
}

/// A span with predictions paused (Req 4.7, 4.8).
///
/// Both ends are included. `to` is nil while the pause is on, and resuming sets
/// it to that day, so an open span covers every day from `from` onwards.
public struct PauseSpan: Hashable, Codable, Sendable {
    public var from: LocalDay
    public var to: LocalDay?

    public init(from: LocalDay, to: LocalDay? = nil) {
        self.from = from
        self.to = to
    }

    public var isOpen: Bool { to == nil }

    public func contains(_ day: LocalDay) -> Bool {
        day >= from && day <= (to ?? .max)
    }

    /// True when the span and `days` share at least one day. A closed span whose
    /// `to` is before `from` covers no days.
    public func intersects(_ days: ClosedRange<LocalDay>) -> Bool {
        let end = to ?? .max
        guard end >= from else { return false }
        return from <= days.upperBound && end >= days.lowerBound
    }
}

/// The settings that derivation reads.
public struct CycleSettings: Hashable, Codable, Sendable {
    /// Typical cycle length from onboarding, or nil for "I'm not sure" (Req 1.4).
    /// Prediction uses it only while no valid full cycle exists.
    public var typicalCycleLength: Int?

    public init(typicalCycleLength: Int? = nil) {
        self.typicalCycleLength = typicalCycleLength
    }
}

// MARK: - Derived data

/// One cycle in history (Req 5.4): from a bleed start to the day before the
/// next bleed start.
public struct Cycle: Hashable, Sendable {
    /// Full cycles with a length outside this range stay in history but do not
    /// feed prediction or insights (design assumption 2).
    public static let validLengths: ClosedRange<Int> = 10...90

    /// The first bleed day of the cycle: a bleed day whose previous day is not
    /// a bleed day (Req 2.2).
    public var start: LocalDay
    /// Days from this start to the next start. nil for the newest cycle, which
    /// is still in progress and is not a full cycle.
    public var length: Int?
    /// The number of consecutive bleed days from `start`.
    public var bleedLength: Int
    /// True for a full cycle whose length is in `validLengths` and that shares
    /// no day with any pause span. Only valid cycles count in prediction and
    /// insights (Req 4.8).
    public var isValid: Bool

    public init(start: LocalDay, length: Int?, bleedLength: Int, isValid: Bool) {
        self.start = start
        self.length = length
        self.bleedLength = bleedLength
        self.isValid = isValid
    }

    public var isFull: Bool { length != nil }

    /// The day before the next start. nil while the cycle is in progress.
    public var lastDay: LocalDay? { length.map { start + $0 - 1 } }
}

/// Why there is no prediction.
public enum NoPredictionReason: Hashable, Sendable {
    /// No bleed day with `origin == .user` exists yet (Req 1.5, 1.10).
    case noUserBleedYet
    /// Today is inside an open pause span (Req 4.7).
    case paused
}

/// The next-bleed prediction. Never a single day and never a fertile window
/// (Req 4.2, 4.6). Computed by `predict`, which task 2.4 implements.
public enum PredictionState: Hashable, Sendable {
    case none(reason: NoPredictionReason)
    /// `early` (Req 4.3) and `irregular` (Req 4.4) are independent labels.
    case estimate(range: ClosedRange<LocalDay>, early: Bool, irregular: Bool)
    /// The predicted range has passed with no new bleed start (Req 4.5).
    /// `recentLengths` is nil when no valid full cycle exists, and the message
    /// then leaves out the range of lengths.
    case later(range: ClosedRange<LocalDay>, recentLengths: ClosedRange<Int>?)
}

/// A mark on a calendar day (Req 5.1). Each mark has its own shape (Req 5.2).
public enum CalendarMark: Hashable, CaseIterable, Sendable {
    case loggedBleed
    case predictedBleed
    case otherEntry
}

/// Plain statistics over valid full cycles (Req 6.1). Present only from three
/// valid full cycles. Computed by `insights(from:)`; every field, average bleed
/// length included, is over the same valid full cycles.
public struct InsightStats: Hashable, Sendable {
    public var validCycleCount: Int
    public var averageCycleLength: Double
    public var shortestCycleLength: Int
    public var longestCycleLength: Int
    public var averageBleedLength: Double

    public init(validCycleCount: Int, averageCycleLength: Double, shortestCycleLength: Int,
                longestCycleLength: Int, averageBleedLength: Double) {
        self.validCycleCount = validCycleCount
        self.averageCycleLength = averageCycleLength
        self.shortestCycleLength = shortestCycleLength
        self.longestCycleLength = longestCycleLength
        self.averageBleedLength = averageBleedLength
    }
}

/// Everything derived from the raw log in one value, so history, marks,
/// prediction and insights always come from the same edit (Req 2.6, 2.8).
public struct CycleState: Hashable, Sendable {
    /// History, newest first (Req 5.4). The first element, if any, is the
    /// cycle in progress.
    public var cycles: [Cycle]
    /// Today's day number in the cycle that contains today, 1 on the start day
    /// (Req 11.1). nil when today is before the first bleed start.
    public var currentCycleDay: Int?
    public var prediction: PredictionState
    public var marks: [LocalDay: Set<CalendarMark>]
    /// nil until three valid full cycles exist (Req 6.1). Until then,
    /// `remainingCyclesNeeded` says how many more are needed (Req 6.5).
    public var stats: InsightStats?

    public init(cycles: [Cycle], currentCycleDay: Int?, prediction: PredictionState,
                marks: [LocalDay: Set<CalendarMark>], stats: InsightStats?) {
        self.cycles = cycles
        self.currentCycleDay = currentCycleDay
        self.prediction = prediction
        self.marks = marks
        self.stats = stats
    }
}

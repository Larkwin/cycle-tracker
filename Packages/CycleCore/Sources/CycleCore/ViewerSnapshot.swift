import CryptoKit
import Foundation

// What a Viewer receives (design.md, "CycleCore (pure)" and "Sharing and
// encryption"; Req 8.5, 8.10). `project` in Projection.swift is the only
// function that builds one.
//
// Withheld and empty must look the same (Req 8.10). Three rules make that hold:
// - A snapshot always has all seven slots. A slot the Viewer may not see holds
//   `.empty`, exactly like a slot with nothing logged.
// - A slot whose content would be empty is stored as `.empty`, never as an
//   empty list, so the two cases have one encoding.
// - Payloads use arrays in a fixed order, never sets, and `ShareCrypto` encodes
//   with sorted keys, so equal snapshots give equal bytes.

/// How the owner appears to a Viewer: name and pronouns as typed (Req 1.7) and
/// the owner's word for a period (Req 7.2).
public struct OwnerDisplay: Codable, Hashable, Sendable {
    public var name: String?
    public var pronouns: String?
    /// The owner's resolved word: `Lexicon.word`, so "bleed" when none is chosen.
    public var periodWord: String

    public init(name: String? = nil, pronouns: String? = nil, lexicon: Lexicon = Lexicon()) {
        self.name = name
        self.pronouns = pronouns
        self.periodWord = lexicon.word
    }
}

/// Where today falls in the owner's cycle. There are no ovulatory or fertile
/// phases (Req 4.6).
public enum CyclePhase: String, Codable, CaseIterable, Hashable, Sendable {
    /// Today is a bleed day.
    case bleeding
    /// After the bleed, and more than `beforeNextDays` days before the predicted range.
    case after
    /// Within `beforeNextDays` days of the predicted range, inside it, or past it.
    case beforeNext

    /// How many days before the predicted range `.beforeNext` starts.
    public static let beforeNextDays = 7
}

/// The cycle phase and prediction category.
public struct SharedCycle: Codable, Hashable, Sendable {
    /// Today's day in the current cycle, 1 on the start day (Req 11.1).
    public var currentCycleDay: Int?
    public var phase: CyclePhase?
    /// The predicted range for the next bleed. nil while there is no prediction,
    /// including while predictions are paused. It stays set once the range has
    /// passed; the early, irregular and later-than-usual labels are not shared.
    public var predictedRange: ClosedRange<LocalDay>?

    public init(currentCycleDay: Int? = nil, phase: CyclePhase? = nil, predictedRange: ClosedRange<LocalDay>? = nil) {
        self.currentCycleDay = currentCycleDay
        self.phase = phase
        self.predictedRange = predictedRange
    }
}

/// What a Viewer card says about the next bleed on a given day.
public enum NextBleedCountdown: Hashable, Sendable {
    /// The whole predicted range is still ahead: days until it starts and
    /// until it ends, each at least 1. "Next {bleed} in 5–8 days", or "in 1
    /// day" for `1...1`.
    case inDays(ClosedRange<Int>)
    /// The range has started and has not ended, its last day included:
    /// "Next {bleed} expected any day now".
    case anyDayNow
}

extension SharedCycle {
    /// The countdown for the card on `today`: nil with no predicted range, and
    /// once the range has passed, when there is no "next" to count down to.
    public func nextBleed(on today: LocalDay) -> NextBleedCountdown? {
        guard let range = predictedRange, range.upperBound >= today else { return nil }
        guard range.lowerBound > today else { return .anyDayNow }
        return .inDays((range.lowerBound - today)...(range.upperBound - today))
    }
}

/// One bleed day. `flow` is nil when none was logged or the flow tracker is off.
public struct SharedBleedDay: Codable, Hashable, Sendable {
    public var day: LocalDay
    public var flow: FlowLevel?

    public init(day: LocalDay, flow: FlowLevel? = nil) {
        self.day = day
        self.flow = flow
    }
}

// The day types below decode a copy that lacks a list field: it reads as
// empty. Schema 1 copies, made before symptoms, digestion, physical activity
// and the sexual activity choices existed, lack them, and hold discharge as one
// value, which reads as a one-item list. They always encode every field.

/// Mood, energy, sleep and physical activity on one day.
public struct SharedMoodAndEnergyDay: Codable, Hashable, Sendable {
    public var day: LocalDay
    /// In `Mood.allCases` order.
    public var mood: [Mood]
    public var energy: EnergyLevel?
    public var sleep: SleepQuality?
    /// In `PhysicalActivity.allCases` order.
    public var physicalActivity: [PhysicalActivity]

    public init(day: LocalDay, mood: [Mood] = [], energy: EnergyLevel? = nil, sleep: SleepQuality? = nil,
                physicalActivity: [PhysicalActivity] = []) {
        self.day = day
        self.mood = mood
        self.energy = energy
        self.sleep = sleep
        self.physicalActivity = physicalActivity
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(day: try container.decode(LocalDay.self, forKey: .day),
                  mood: try container.decodeIfPresent([Mood].self, forKey: .mood) ?? [],
                  energy: try container.decodeIfPresent(EnergyLevel.self, forKey: .energy),
                  sleep: try container.decodeIfPresent(SleepQuality.self, forKey: .sleep),
                  physicalActivity: try container.decodeIfPresent([PhysicalActivity].self, forKey: .physicalActivity) ?? [])
    }
}

/// Pain, symptoms, discharge, and digestion and stool on one day.
public struct SharedPainAndSymptomsDay: Codable, Hashable, Sendable {
    public var day: LocalDay
    public var pain: PainLevel?
    /// In `Symptom.allCases` order.
    public var symptoms: [Symptom]
    /// In `Discharge.allCases` order.
    public var discharge: [Discharge]
    /// In `Digestion.allCases` order.
    public var digestion: [Digestion]

    public init(day: LocalDay, pain: PainLevel? = nil, symptoms: [Symptom] = [], discharge: [Discharge] = [],
                digestion: [Digestion] = []) {
        self.day = day
        self.pain = pain
        self.symptoms = symptoms
        self.discharge = discharge
        self.digestion = digestion
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let discharge: [Discharge]
        if let one = try? container.decodeIfPresent(Discharge.self, forKey: .discharge) {
            discharge = [one]  // Schema 1: one value.
        } else {
            discharge = try container.decodeIfPresent([Discharge].self, forKey: .discharge) ?? []
        }
        self.init(day: try container.decode(LocalDay.self, forKey: .day),
                  pain: try container.decodeIfPresent(PainLevel.self, forKey: .pain),
                  symptoms: try container.decodeIfPresent([Symptom].self, forKey: .symptoms) ?? [],
                  discharge: discharge,
                  digestion: try container.decodeIfPresent([Digestion].self, forKey: .digestion) ?? [])
    }
}

/// Sexual activity as shared: the yes flag (a value is present), its
/// built-in choices and its tags.
public struct SharedSexualActivity: Codable, Hashable, Sendable {
    /// In `SexualActivityChoice.allCases` order.
    public var choices: [SexualActivityChoice]
    /// Sorted.
    public var tags: [String]

    public init(choices: [SexualActivityChoice] = [], tags: [String] = []) {
        self.choices = choices
        self.tags = tags
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(choices: try container.decodeIfPresent([SexualActivityChoice].self, forKey: .choices) ?? [],
                  tags: try container.decodeIfPresent([String].self, forKey: .tags) ?? [])
    }
}

/// Sex drive and sexual activity on one day.
public struct SharedSexualActivityDay: Codable, Hashable, Sendable {
    public var day: LocalDay
    public var sexDrive: SexDriveLevel?
    public var sexualActivity: SharedSexualActivity?

    public init(day: LocalDay, sexDrive: SexDriveLevel? = nil, sexualActivity: SharedSexualActivity? = nil) {
        self.day = day
        self.sexDrive = sexDrive
        self.sexualActivity = sexualActivity
    }
}

/// The medication and hormone items taken on one day, by name.
public struct SharedMedicationDay: Codable, Hashable, Sendable {
    public var day: LocalDay
    /// Item names, sorted, each once.
    public var taken: [String]

    public init(day: LocalDay, taken: [String]) {
        self.day = day
        self.taken = taken
    }
}

/// One note the owner marked shareable (Req 8.7).
public struct SharedNote: Codable, Hashable, Sendable {
    public var day: LocalDay
    public var text: String

    public init(day: LocalDay, text: String) {
        self.day = day
        self.text = text
    }
}

/// The content of one slot. Each non-empty case belongs to the category of the
/// same name. Day lists are sorted by day.
public enum CategoryPayload: Codable, Hashable, Sendable {
    /// Nothing to show: either withheld or nothing logged. The Viewer cannot
    /// tell which (Req 8.10).
    case empty
    case cycleAndPrediction(cycle: SharedCycle)
    case bleedDays(days: [SharedBleedDay])
    case moodAndEnergy(days: [SharedMoodAndEnergyDay])
    case painAndSymptoms(days: [SharedPainAndSymptomsDay])
    case sexualActivityAndSexDrive(days: [SharedSexualActivityDay])
    case medicationAndHormones(days: [SharedMedicationDay])
    case notes(notes: [SharedNote])

    /// True for `.empty` and for a case with no content.
    public var isEmpty: Bool {
        switch self {
        case .empty: true
        case .cycleAndPrediction(let cycle): cycle == SharedCycle()
        case .bleedDays(let days): days.isEmpty
        case .moodAndEnergy(let days): days.isEmpty
        case .painAndSymptoms(let days): days.isEmpty
        case .sexualActivityAndSexDrive(let days): days.isEmpty
        case .medicationAndHormones(let days): days.isEmpty
        case .notes(let notes): notes.isEmpty
        }
    }

    /// `.empty` for any payload with no content, so empty has one encoding.
    var normalized: CategoryPayload { isEmpty ? .empty : self }
}

/// Encode `[ShareCategory: X]` as a JSON object keyed by the raw value rather
/// than as a flat array of alternating keys and values.
extension ShareCategory: CodingKeyRepresentable {}

/// Everything one Viewer can read from one owner, sealed per grant by `ShareCrypto`.
public struct ViewerSnapshot: Codable, Hashable, Sendable {
    /// The payload format. Also the schema version in the sealed blob's
    /// associated data. 2 since symptoms, digestion, physical activity and
    /// the sexual activity choices were added and discharge became a list.
    public static let currentSchema = 2

    /// The schemas a Viewer opens, newest first. A schema 1 copy lacks the
    /// fields schema 2 added, which read as empty, so a Viewer still shows a
    /// copy from an owner whose app has not been updated.
    public static let readableSchemas = [2, 1]

    /// Viewers see entries from the last 90 days, today included, plus the
    /// current prediction (design assumption 3).
    public static let windowDays = 90

    public var schema: Int
    /// Set by the uploader; the service refuses a `seq` older than the one it has.
    public var seq: UInt64
    public var owner: OwnerDisplay
    /// Always has all seven keys. `.empty` when withheld or when nothing is logged.
    public private(set) var slots: [ShareCategory: CategoryPayload]

    /// Missing slots become `.empty`, and empty payloads are stored as `.empty`.
    public init(
        schema: Int = ViewerSnapshot.currentSchema,
        seq: UInt64 = 0,
        owner: OwnerDisplay,
        slots: [ShareCategory: CategoryPayload] = [:]
    ) {
        self.schema = schema
        self.seq = seq
        self.owner = owner
        self.slots = Self.complete(slots)
    }

    /// The payload for `category`. Never missing.
    public subscript(category: ShareCategory) -> CategoryPayload {
        slots[category] ?? .empty
    }

    private enum CodingKeys: String, CodingKey {
        case schema, seq, owner, slots
    }

    /// Decodes with the same rules as `init`, so a decoded snapshot also has
    /// all seven slots.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            schema: try container.decode(Int.self, forKey: .schema),
            seq: try container.decode(UInt64.self, forKey: .seq),
            owner: try container.decode(OwnerDisplay.self, forKey: .owner),
            slots: try container.decode([ShareCategory: CategoryPayload].self, forKey: .slots)
        )
    }

    private static func complete(_ slots: [ShareCategory: CategoryPayload]) -> [ShareCategory: CategoryPayload] {
        var all: [ShareCategory: CategoryPayload] = [:]
        for category in ShareCategory.allCases {
            all[category] = (slots[category] ?? .empty).normalized
        }
        return all
    }
}

public enum ViewerSnapshotError: Error, Equatable, Sendable {
    /// `schema` does not fit the sealed blob's 32-bit schema version.
    case invalidSchema
}

extension ShareCrypto {
    /// Seals a snapshot for upload: JSON with sorted keys, padded to the next
    /// 4 KiB bucket, ChaChaPoly with `grantId || schema` as associated data.
    public static func seal(_ snapshot: ViewerSnapshot, grantKey: SymmetricKey, grantId: UUID) throws -> Data {
        guard let version = UInt32(exactly: snapshot.schema) else { throw ViewerSnapshotError.invalidSchema }
        return try seal(encoding: snapshot, schemaVersion: version, grantKey: grantKey, grantId: grantId)
    }

    /// Opens a snapshot sealed with one of `ViewerSnapshot.readableSchemas`.
    /// The schema is in the associated data, so each is tried in turn, and the
    /// copy must claim the schema it was sealed with. Fails closed with
    /// `ShareCryptoError.openFailed`, including for a blob that opens but does
    /// not decode or claims a different schema.
    public static func open(_ blob: Data, grantKey: SymmetricKey, grantId: UUID) throws -> ViewerSnapshot {
        for schema in ViewerSnapshot.readableSchemas {
            guard let snapshot = try? open(
                ViewerSnapshot.self,
                from: blob,
                schemaVersion: UInt32(schema),
                grantKey: grantKey,
                grantId: grantId
            ) else { continue }
            guard snapshot.schema == schema else { throw ShareCryptoError.openFailed }
            return snapshot
        }
        throw ShareCryptoError.openFailed
    }
}

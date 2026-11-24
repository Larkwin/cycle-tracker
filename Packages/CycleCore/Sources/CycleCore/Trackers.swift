import Foundation

// Built-in trackers and the values they record (Req 3.1, 3.2, 3.5, 3.6, 3.8;
// design.md, "Data Models" and the daily entry options table).
//
// How the on-device schema maps onto these types:
// - `day_entry.bleed_flow` is the flow tracker. It lives in `Bleed`, not here.
// - `tracker_value` rows for pain, mood, energy, sleep, discharge, sex drive and
//   sexual activity become the typed fields on `DayEntry`. `tracker_def.builtin_kind`
//   is `BuiltinTracker.rawValue` and `tracker_def.enabled` feeds `TrackerSettings`.
// - `medication_taken` rows, joined to `medication_item`, become `MedicationItem`s.
// - `note` rows become `Note`s.
//
// Raw values are storage and export names, so they must not change. The options
// are the design's proposals for the team to confirm (open question 1). Sex drive
// was not mocked; its options are a proposal too. Custom trackers are deferred
// (Req 3.4), so nothing here models them.

/// A built-in tracker (Req 3.1). Each one can be switched on or off (Req 3.2).
/// Switching one off hides it but keeps its data (Req 3.3), so `DayEntry` keeps
/// every value whatever the settings; readers such as `project` check `TrackerSettings`.
public enum BuiltinTracker: String, Codable, CaseIterable, Hashable, Sendable {
    /// The flow level on a bleed day. The bleed day itself is not a tracker: the
    /// main log button records it whatever this setting (Req 2.1).
    case flow
    case pain
    case mood
    case energy
    case sleep
    case discharge
    case sexDrive
    case sexualActivity
    /// Medication and hormone items taken (Req 3.6).
    case medication
    /// Free-text notes.
    case notes

    /// Sex drive and sexual activity start off (Req 3.8). Every other tracker starts on.
    public var isOnByDefault: Bool {
        switch self {
        case .sexDrive, .sexualActivity: false
        default: true
        }
    }
}

/// Which built-in trackers are switched on (Req 3.2). One value for the whole app,
/// not per person: sharing is controlled by `ShareGrantSettings`.
public struct TrackerSettings: Hashable, Codable, Sendable {
    /// Every tracker except sex drive and sexual activity (Req 3.8).
    public static let defaultEnabled: Set<BuiltinTracker> = Set(BuiltinTracker.allCases.filter(\.isOnByDefault))

    public var enabled: Set<BuiltinTracker>

    public init(enabled: Set<BuiltinTracker> = TrackerSettings.defaultEnabled) {
        self.enabled = enabled
    }

    public func isEnabled(_ tracker: BuiltinTracker) -> Bool {
        enabled.contains(tracker)
    }
}

/// Pain on a day. One choice.
public enum PainLevel: String, Codable, CaseIterable, Hashable, Sendable {
    /// "None". Named `noPain` so it never reads as `Optional.none`.
    case noPain = "none"
    case mild, moderate, strong
}

/// Mood on a day. The only multi-select built-in tracker ("Pick any").
public enum Mood: String, Codable, CaseIterable, Hashable, Sendable {
    case calm, happy, low, irritable, anxious, sensitive
}

/// Energy on a day. One choice.
public enum EnergyLevel: String, Codable, CaseIterable, Hashable, Sendable {
    case low, okay, high
}

/// How the night's sleep was. One choice.
public enum SleepQuality: String, Codable, CaseIterable, Hashable, Sendable {
    case poor, okay, good
}

/// Discharge on a day. One choice.
public enum Discharge: String, Codable, CaseIterable, Hashable, Sendable {
    /// "None". Named `noDischarge` so it never reads as `Optional.none`.
    case noDischarge = "none"
    case sticky, creamy, watery, other
}

/// Sex drive on a day. One choice. Proposed options; not mocked yet.
public enum SexDriveLevel: String, Codable, CaseIterable, Hashable, Sendable {
    case low, okay, high
}

/// Sexual activity on a day (Req 3.5): whether it happened, and user-defined
/// tags when it did. No partner and no protection fields. A day with no value
/// has nothing logged; `.no` records that it didn't happen.
public struct SexualActivity: Hashable, Codable, Sendable {
    /// false for "No": the user recorded that it didn't happen.
    public private(set) var happened: Bool
    /// Tags as the user typed them, only when it happened. Order carries no
    /// meaning. Setting tags on a "No" makes it a yes.
    public var tags: Set<String> {
        didSet { if !tags.isEmpty { happened = true } }
    }

    /// It happened, with these tags.
    public init(tags: Set<String> = []) {
        happened = true
        self.tags = tags
    }

    private init(didNotHappen: Void) {
        happened = false
        tags = []
    }

    /// "No": it didn't happen. It has no tags.
    public static let no = SexualActivity(didNotHappen: ())

    private enum CodingKeys: String, CodingKey {
        case happened, tags
    }

    /// `happened` is written only for a "No", and read as true when absent,
    /// so a yes keeps the form it had before "No" existed.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let tags = try container.decode(Set<String>.self, forKey: .tags)
        if try container.decodeIfPresent(Bool.self, forKey: .happened) == false {
            guard tags.isEmpty else {
                throw DecodingError.dataCorruptedError(forKey: .tags, in: container,
                                                       debugDescription: "A \"No\" has no tags")
            }
            self = .no
        } else {
            self.init(tags: tags)
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if !happened { try container.encode(false, forKey: .happened) }
        try container.encode(tags, forKey: .tags)
    }
}

/// A medication or hormone item the user added by name, such as hormone therapy
/// or contraception (Req 3.6). `id` is `medication_item.id`, so renaming an item
/// keeps the days it was taken.
public struct MedicationItem: Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String

    public init(id: UUID, name: String) {
        self.id = id
        self.name = name
    }
}

/// A free-text note on a day. Each note is shared or not on its own, and a new
/// note is private (Req 8.7).
public struct Note: Hashable, Codable, Sendable {
    public var id: UUID
    public var text: String
    /// Only notes marked shareable can reach a Viewer, and only through the
    /// notes category.
    public var shareable: Bool

    public init(id: UUID, text: String, shareable: Bool = false) {
        self.id = id
        self.text = text
        self.shareable = shareable
    }
}

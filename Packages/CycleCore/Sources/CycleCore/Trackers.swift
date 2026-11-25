import Foundation

// Built-in trackers and the values they record (Req 3.1, 3.2, 3.5, 3.6, 3.8,
// 3.9; design.md, "Data Models" and the daily entry options table).
//
// How the on-device schema maps onto these types:
// - `day_entry.bleed_flow` is the flow tracker. It lives in `Bleed`, not here.
// - `tracker_value` rows for every other tracker except medication and notes
//   become the typed fields on `DayEntry`. `tracker_def.builtin_kind` is
//   `BuiltinTracker.rawValue` and `tracker_def.enabled` feeds `TrackerSettings`.
// - `medication_taken` rows, joined to `medication_item`, become `MedicationItem`s.
// - `note` rows become `Note`s.
//
// Raw values are storage and export names, so they must not change; cases are
// declared in display order, and reordering them changes nothing stored. The
// first options were the design's proposals for the team to confirm (open
// question 1). The symptoms, physical activity, digestion and pregnancy test
// trackers, the longer mood and discharge lists and the sexual activity
// choices were decided by Diya on 25 November 2026. Custom trackers are
// deferred (Req 3.4), so nothing here models them.

/// A built-in tracker (Req 3.1). Each one can be switched on or off (Req 3.2).
/// Switching one off hides it but keeps its data (Req 3.3), so `DayEntry` keeps
/// every value whatever the settings; readers such as `project` check `TrackerSettings`.
///
/// Declared in the order the daily entry and Settings > Trackers show them
/// (Req 3.1), which is also the export's order. The raw values are storage
/// names, so reordering the cases changes nothing stored.
public enum BuiltinTracker: String, Codable, CaseIterable, Hashable, Sendable {
    /// The flow level on a bleed day. The bleed day itself is not a tracker: the
    /// main log button records it whatever this setting (Req 2.1).
    case flow
    case pain
    /// Several choices (`Symptom`).
    case symptoms
    case mood
    case energy
    case sleep
    /// Several choices (`PhysicalActivity`).
    case physicalActivity
    case discharge
    /// "Digestion and stool": several choices (`Digestion`).
    case digestion
    case sexDrive
    case sexualActivity
    /// One choice (`PregnancyTestResult`). In no share category, so it is
    /// never shared (Req 7.5, 8.5).
    case pregnancyTest
    /// Medication and hormone items taken (Req 3.6).
    case medication
    /// Free-text notes.
    case notes

    /// Sex drive, sexual activity, digestion and stool, physical activity and
    /// the pregnancy test start off (Req 3.8). Every other tracker starts on.
    public var isOnByDefault: Bool {
        switch self {
        case .sexDrive, .sexualActivity, .digestion, .physicalActivity, .pregnancyTest: false
        default: true
        }
    }
}

/// Which built-in trackers are switched on (Req 3.2). One value for the whole app,
/// not per person: sharing is controlled by `ShareGrantSettings`.
public struct TrackerSettings: Hashable, Codable, Sendable {
    /// Every tracker that `isOnByDefault` (Req 3.8).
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

// MARK: - Choosing several options (Req 3.9)

/// An option of a tracker that takes several choices on a day ("Pick any").
/// The cases are declared in display order, which is also the order stored,
/// exported and shared.
public protocol SeveralChoiceOption: Hashable, CaseIterable, Sendable {
    /// Picking it clears the tracker's other choices, and picking any other
    /// choice clears it: "No symptoms", "All normal", "Rest day" and
    /// discharge's "None".
    var standsAlone: Bool { get }
}

extension SeveralChoiceOption {
    public var standsAlone: Bool { false }
}

extension Set where Element: SeveralChoiceOption {
    /// The day's choices after a tap on `choice`: a chosen one is removed. A
    /// new one is added, alone when it stands alone, and otherwise with any
    /// stand-alone choice removed.
    public func toggling(_ choice: Element) -> Set<Element> {
        if contains(choice) { return subtracting([choice]) }
        if choice.standsAlone { return [choice] }
        return filter { !$0.standsAlone }.union([choice])
    }

    /// The choices in option order, for storage, export and sharing.
    public var ordered: [Element] {
        Element.allCases.filter(contains)
    }
}

/// Symptoms on a day. Several choices.
public enum Symptom: String, Codable, CaseIterable, Hashable, Sendable, SeveralChoiceOption {
    case cramps, headache, backache, tenderChest, acne, fatigue, cravings, hotFlushes, brainFog
    /// "No symptoms". Stands alone.
    case noSymptoms

    public var standsAlone: Bool { self == .noSymptoms }
}

/// Mood on a day. Several choices ("Pick any").
public enum Mood: String, Codable, CaseIterable, Hashable, Sendable, SeveralChoiceOption {
    case calm, happy, confident, sensitive, low, irritable, anxious, stressed, moodSwings, unmotivated
}

/// Physical activity on a day. Several choices.
public enum PhysicalActivity: String, Codable, CaseIterable, Hashable, Sendable, SeveralChoiceOption {
    case walking, running, cycling, swimming, yogaOrStretching, strengthTraining, dancing, teamSports
    /// "Rest day". Stands alone.
    case restDay

    public var standsAlone: Bool { self == .restDay }
}

/// Digestion and stool on a day. Several choices.
public enum Digestion: String, Codable, CaseIterable, Hashable, Sendable, SeveralChoiceOption {
    case nausea, bloating, gas, constipation, diarrhoea, heartburn, stomachAche, lossOfAppetite
    /// "All normal". Stands alone.
    case allNormal

    public var standsAlone: Bool { self == .allNormal }
}

/// A pregnancy test's result on a day. One choice. Nothing in the app asks or
/// reminds anyone to take a test (Req 7.5).
public enum PregnancyTestResult: String, Codable, CaseIterable, Hashable, Sendable {
    case positive, negative, unclear
}

/// Energy on a day. One choice.
public enum EnergyLevel: String, Codable, CaseIterable, Hashable, Sendable {
    case low, okay, high
}

/// How the night's sleep was. One choice.
public enum SleepQuality: String, Codable, CaseIterable, Hashable, Sendable {
    case poor, okay, good
}

/// Discharge on a day. Several choices; it took one before step 25e, so a
/// stored single value reads as a one-item set.
public enum Discharge: String, Codable, CaseIterable, Hashable, Sendable, SeveralChoiceOption {
    /// "None". Named `noDischarge` so it never reads as `Optional.none`.
    /// Stands alone.
    case noDischarge = "none"
    case sticky, creamy, watery, stretchy, clumpy, unusualColour, unusualSmell, other

    public var standsAlone: Bool { self == .noDischarge }
}

/// Sex drive on a day. One choice. Proposed options; not mocked yet.
public enum SexDriveLevel: String, Codable, CaseIterable, Hashable, Sendable {
    case low, okay, high
}

/// A built-in choice on the sexual activity card, recorded only with a yes.
/// Any number can be picked together, beside the user's own tags (Req 3.5).
/// None stands alone.
public enum SexualActivityChoice: String, Codable, CaseIterable, Hashable, Sendable, SeveralChoiceOption {
    case solo, partnered, oral, anal, touch, toys, orgasm, noOrgasm

    /// The choice's label in the copy catalogue. The daily entry shows it, and
    /// a typed tag that matches it picks the choice instead of making a tag.
    public var copy: Copy {
        switch self {
        case .solo: .sexualActivitySolo
        case .partnered: .sexualActivityPartnered
        case .oral: .sexualActivityOral
        case .anal: .sexualActivityAnal
        case .touch: .sexualActivityTouch
        case .toys: .sexualActivityToys
        case .orgasm: .sexualActivityOrgasm
        case .noOrgasm: .sexualActivityNoOrgasm
        }
    }
}

/// Sexual activity on a day (Req 3.5): whether it happened, and when it did,
/// built-in choices and user-defined tags. No partner and no protection
/// fields. A day with no value has nothing logged; `.no` records that it
/// didn't happen.
public struct SexualActivity: Hashable, Codable, Sendable {
    /// false for "No": the user recorded that it didn't happen.
    public private(set) var happened: Bool
    /// The built-in choices, only when it happened. Setting any on a "No"
    /// makes it a yes.
    public var choices: Set<SexualActivityChoice> {
        didSet { if !choices.isEmpty { happened = true } }
    }
    /// Tags as the user typed them, only when it happened. Order carries no
    /// meaning. Setting tags on a "No" makes it a yes.
    public var tags: Set<String> {
        didSet { if !tags.isEmpty { happened = true } }
    }

    /// It happened, with these choices and tags.
    public init(choices: Set<SexualActivityChoice> = [], tags: Set<String> = []) {
        happened = true
        self.choices = choices
        self.tags = tags
    }

    private init(didNotHappen: Void) {
        happened = false
        choices = []
        tags = []
    }

    /// "No": it didn't happen. It has no choices and no tags.
    public static let no = SexualActivity(didNotHappen: ())

    private enum CodingKeys: String, CodingKey {
        case happened, choices, tags
    }

    /// `happened` is written only for a "No", and read as true when absent,
    /// and `choices` only when there are some, so a yes without choices keeps
    /// the form it had before either existed.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let tags = try container.decode(Set<String>.self, forKey: .tags)
        let choices = try container.decodeIfPresent(Set<SexualActivityChoice>.self, forKey: .choices) ?? []
        if try container.decodeIfPresent(Bool.self, forKey: .happened) == false {
            guard tags.isEmpty, choices.isEmpty else {
                throw DecodingError.dataCorruptedError(forKey: .tags, in: container,
                                                       debugDescription: "A \"No\" has no choices and no tags")
            }
            self = .no
        } else {
            self.init(choices: choices, tags: tags)
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if !happened { try container.encode(false, forKey: .happened) }
        if !choices.isEmpty { try container.encode(choices.ordered, forKey: .choices) }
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

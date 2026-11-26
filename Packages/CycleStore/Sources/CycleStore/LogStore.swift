import CycleCore
import Foundation

// LogStore: the write API and the one observation over the user's raw data
// (design.md, "LogStore and view models" and "Atomic recalculation").
//
// - Every write method is one database transaction. It either commits whole or
//   throws and changes nothing (error handling: "No partial state is published,
//   because the transaction rolled back").
// - `observe()` publishes a new immutable `RawLog` after committed changes,
//   each read in one transaction, so a view model derives history and
//   prediction from one consistent value (Req 2.8). Changes committed in quick
//   succession can arrive as one value; it never shows half of a write.
// - There is no save step: each write is the save (Req 3.7).
// - Only raw data is stored. Cycles, predictions and insights are derived.
// - Dates are not checked here. Rejecting future bleed days (Req 2.5) is the
//   view model's job, before it calls the store.
//
// The design's `TrackerID` is `BuiltinTracker`, because custom trackers are
// deferred (Req 3.4). Its `TrackerValue` is the enum below. Flow and notes
// have their own writes: flow is part of the bleed (`setBleed`) and a day can
// hold several notes.

/// A tracker the store can hold a value for. Only built-in trackers exist in
/// the first version.
public typealias TrackerID = BuiltinTracker

/// One tracker's value on one day, for `LogStore.setTracker`.
public enum TrackerValue: Hashable, Sendable {
    case pain(PainLevel)
    /// For every set of choices: an empty set is the same as clearing the tracker.
    case symptoms(Set<Symptom>)
    case mood(Set<Mood>)
    case energy(EnergyLevel)
    case sleep(SleepQuality)
    case physicalActivity(Set<PhysicalActivity>)
    case discharge(Set<Discharge>)
    case digestion(Set<Digestion>)
    case sexDrive(SexDriveLevel)
    /// Activity happened, with optional choices and tags, or "No"
    /// (`SexualActivity.no`) (Req 3.5).
    case sexualActivity(SexualActivity)
    case pregnancyTest(PregnancyTestResult)
    /// Replaces the set of medication items taken that day, by
    /// `MedicationItem.id`. An empty set is the same as clearing the tracker.
    case medication(Set<UUID>)

    /// The tracker this value belongs to.
    public var tracker: TrackerID {
        switch self {
        case .pain: .pain
        case .symptoms: .symptoms
        case .mood: .mood
        case .energy: .energy
        case .sleep: .sleep
        case .physicalActivity: .physicalActivity
        case .discharge: .discharge
        case .digestion: .digestion
        case .sexDrive: .sexDrive
        case .sexualActivity: .sexualActivity
        case .pregnancyTest: .pregnancyTest
        case .medication: .medication
        }
    }
}

/// Whether the app tracks a cycle or only views what others share
/// (design.md, "Viewer-only mode").
public enum AppMode: String, CaseIterable, Codable, Hashable, Sendable {
    case tracker
    case viewerOnly
}

/// The user's settings as stored. Tracker switches are `RawLog.trackers`.
/// The passcode hash is never here: it lives in the Keychain (task 6.6).
public struct StoredSettings: Hashable, Sendable {
    /// The word as the user typed or chose it; nil when skipped (Req 1.8, 1.9).
    public var periodWord: String?
    /// Free text (Req 1.7).
    public var name: String?
    /// Free text (Req 1.7).
    public var pronouns: String?
    /// nil for the default theme. A `ThemeID` raw value, or "costumeShuffle"
    /// for Costume with Shuffle.
    public var themeId: String?
    /// The costume variant Shuffle picked at the last cold launch, as a theme
    /// id; nil before the first pick. Read only while `themeId` is Shuffle.
    public var costumeLastPick: String?
    /// From onboarding; nil for "I'm not sure" (Req 1.4).
    public var typicalCycleLength: Int?
    public var reminders: ReminderSettings
    /// The one-time pause offer (Req 7.7, 7.8).
    public var offerState: OfferState
    public var appLockEnabled: Bool
    public var biometricsEnabled: Bool
    /// The local day onboarding finished, for `PauseOfferPolicy`. nil until then.
    public var onboardingCompletedDay: LocalDay?
    public var appMode: AppMode
    /// The predicted range whose "later than usual" message an earlier version
    /// let the user hide on Today. Since step 25c the message always shows
    /// and the app neither reads nor writes this; it stays in the schema
    /// (`settings.later_hidden_from` and `later_hidden_to`) so that no
    /// migration is needed, and keeps whatever an earlier version stored.
    public var hiddenLaterRange: ClosedRange<LocalDay>?

    public init(
        periodWord: String? = nil,
        name: String? = nil,
        pronouns: String? = nil,
        themeId: String? = nil,
        costumeLastPick: String? = nil,
        typicalCycleLength: Int? = nil,
        reminders: ReminderSettings = ReminderSettings(),
        offerState: OfferState = .neverShown,
        appLockEnabled: Bool = false,
        biometricsEnabled: Bool = false,
        onboardingCompletedDay: LocalDay? = nil,
        appMode: AppMode = .tracker,
        hiddenLaterRange: ClosedRange<LocalDay>? = nil
    ) {
        self.periodWord = periodWord
        self.name = name
        self.pronouns = pronouns
        self.themeId = themeId
        self.costumeLastPick = costumeLastPick
        self.typicalCycleLength = typicalCycleLength
        self.reminders = reminders
        self.offerState = offerState
        self.appLockEnabled = appLockEnabled
        self.biometricsEnabled = biometricsEnabled
        self.onboardingCompletedDay = onboardingCompletedDay
        self.appMode = appMode
        self.hiddenLaterRange = hiddenLaterRange
    }
}

/// A person in the user's Circle, as kept on this device only.
public struct CircleMember: Hashable, Sendable {
    public enum Status: String, CaseIterable, Hashable, Sendable {
        case invited, bound, active
    }

    public var id: UUID
    /// The user's own label for the person (Req 8.3).
    public var label: String
    /// The grant the owner's phone made for this person: set from just before
    /// the first approve is sent (`bound`), and kept once it answered (`active`).
    /// nil while `invited`.
    public var grantID: GrantID?
    /// The `bindMac` of the bind `grantID` was made for. The approval card
    /// makes one grant id per bind and sends it with every retry of that
    /// approve. nil without a grant id.
    public var grantBindMac: Data?
    public var categories: Set<ShareCategory>
    public var status: Status

    public init(id: UUID, label: String, grantID: GrantID? = nil, grantBindMac: Data? = nil,
                categories: Set<ShareCategory> = [], status: Status) {
        self.id = id
        self.label = label
        self.grantID = grantID
        self.grantBindMac = grantBindMac
        self.categories = categories
        self.status = status
    }
}

/// Everything the user has recorded, read in one transaction.
///
/// Lists come in a fixed order, so the same data always gives the same value
/// and the same export: notes in the order they were added to their day,
/// medication items and Circle members in the order they were added, pauses by
/// first day.
public struct RawLog: Hashable, Sendable {
    /// Every day with anything recorded. A day with nothing recorded is absent,
    /// never an empty `DayEntry`. Values of trackers that are switched off stay
    /// here (Req 3.3); readers check `trackers`.
    public var days: [LocalDay: DayEntry]
    public var pauses: [PauseSpan]
    public var trackers: TrackerSettings
    /// Every medication or hormone item the user has added, taken or not.
    public var medications: [MedicationItem]
    public var settings: StoredSettings
    public var circle: [CircleMember]

    public init(days: [LocalDay: DayEntry] = [:], pauses: [PauseSpan] = [],
                trackers: TrackerSettings = TrackerSettings(), medications: [MedicationItem] = [],
                settings: StoredSettings = StoredSettings(), circle: [CircleMember] = []) {
        self.days = days
        self.pauses = pauses
        self.trackers = trackers
        self.medications = medications
        self.settings = settings
        self.circle = circle
    }

    /// What a new install holds.
    public static let empty = RawLog()

    /// The settings `derive` reads.
    public var cycleSettings: CycleSettings {
        CycleSettings(typicalCycleLength: settings.typicalCycleLength)
    }
}

public enum LogStoreError: Error, Equatable, Sendable {
    /// `setTracker` was called for flow or notes, which have their own writes.
    case trackerHasOwnWrite(TrackerID)
    /// The value given to `setTracker` belongs to a different tracker.
    case valueDoesNotMatchTracker(expected: TrackerID, got: TrackerID)
    case medicationNotFound(UUID)
    case noteNotFound(UUID)
    /// A medication name with no visible characters.
    case blankMedicationName
    case pauseAlreadyOpen
    case noOpenPause
    /// A Circle label with no visible characters.
    case blankLabel
    case circleMemberNotFound(UUID)
    /// `setCircleMemberState` was given a grant that does not fit the status:
    /// `bound` and `active` need a grant id, `invited` has none, and a
    /// `bindMac` needs a grant id.
    case invalidGrantState(CircleMember.Status)
    /// A stored value this version cannot read. The schema's constraints
    /// should make this impossible.
    case unreadableValue(String)
}

/// The store for the user's own data (design.md, "LogStore and view models").
public protocol LogStore: Sendable {
    // MARK: Design methods

    /// Marks `day` as a bleed day logged by the user, with an optional flow
    /// level (Req 2.1, 2.3). Replaces any bleed already on that day, including
    /// an onboarding seed.
    func setBleed(_ day: LocalDay, flow: FlowLevel?) async throws

    /// Removes the bleed from `day`. Other values on the day stay (Req 2.4).
    func clearBleed(_ day: LocalDay) async throws

    /// Saves one tracker's value for a day on tap (Req 3.7). nil clears it.
    ///
    /// Throws `trackerHasOwnWrite` for flow and notes, and
    /// `valueDoesNotMatchTracker` when `value` is for another tracker. A value
    /// can be saved for a tracker that is switched off.
    func setTracker(_ id: TrackerID, day: LocalDay, value: TrackerValue?) async throws

    /// The current `RawLog` at once, then a new one after committed changes.
    /// The stream finishes if a read fails. Values that arrive faster than they
    /// are consumed are dropped except the newest.
    func observe() -> AsyncStream<RawLog>

    // MARK: Onboarding

    /// Sets the onboarding answer "last bleed start" as a seed bleed day with
    /// `origin = onboarding` (design assumption 6). Replaces any earlier seed;
    /// nil removes it. A day that already has a user-logged bleed keeps it.
    func setOnboardingBleedStart(_ day: LocalDay?) async throws

    // MARK: Undo

    /// Sets `day`'s bleed to exactly `bleed`, flow and origin included, or
    /// removes it when nil, in one transaction. Other values on the day stay.
    ///
    /// This is the compensating write behind undo (Req 2.7). Unlike `setBleed`
    /// it can put back an onboarding seed. It does not touch any other day,
    /// so it never removes a seed elsewhere.
    func restoreBleed(_ day: LocalDay, to bleed: Bleed?) async throws

    // MARK: Trackers

    /// Switches a built-in tracker on or off (Req 3.2). Its data stays (Req 3.3).
    func setTrackerEnabled(_ id: TrackerID, enabled: Bool) async throws

    // MARK: Medication and hormones (Req 3.6)

    /// Adds an item with any name, such as hormone therapy or contraception.
    /// The name is stored as given; a name with no visible characters throws
    /// `blankMedicationName`.
    func addMedication(named name: String) async throws -> MedicationItem

    /// Renames an item. Days it was taken keep it.
    func renameMedication(_ id: UUID, to name: String) async throws

    /// Marks an item as taken on a day, or not.
    func setMedicationTaken(_ id: UUID, day: LocalDay, taken: Bool) async throws

    // MARK: Notes

    /// Adds a note at the end of the day's notes. A new note is private unless
    /// `shareable` is true (Req 8.7).
    func addNote(day: LocalDay, text: String, shareable: Bool) async throws -> Note
    func setNoteText(_ id: UUID, text: String) async throws
    func setNoteShareable(_ id: UUID, shareable: Bool) async throws
    /// Deleting a note that does not exist is not an error.
    func deleteNote(_ id: UUID) async throws

    // MARK: Pauses (Req 4.7, 4.8)

    /// Opens a pause span from `day`. Throws `pauseAlreadyOpen` when one is open.
    func startPause(on day: LocalDay) async throws
    /// Closes the open span on `day`. Throws `noOpenPause` when none is open.
    func endPause(on day: LocalDay) async throws

    // MARK: Settings

    /// Reads the settings, applies `change` and writes the result, in one
    /// transaction. If `change` throws, nothing is written.
    func updateSettings(_ change: @escaping @Sendable (inout StoredSettings) throws -> Void) async throws

    // MARK: Circle (Req 8.2, 8.3, 8.5, 8.6, 8.9, 8.15)
    //
    // These are ordinary log writes: `observe()` publishes them like any other
    // change, so the outbox sees a category switched or a person removed
    // without being told.

    /// Adds a person at the end of the Circle, `invited` and with no grant.
    /// `categories` are the switches set on "Add a person", where every one
    /// starts off (Req 8.6). The label is stored as given; one with no visible
    /// characters throws `blankLabel`.
    func addCircleMember(label: String, categories: Set<ShareCategory>) async throws -> CircleMember

    /// Replaces what a person can see (Req 8.5). Throws `circleMemberNotFound`.
    func setCircleCategories(_ categories: Set<ShareCategory>, for member: UUID) async throws

    /// Sets a person's status and grant together. `bound` and `active` need a
    /// grant id and `invited` has none; `grantBindMac` needs a grant id.
    /// Anything else throws `invalidGrantState`. Throws `circleMemberNotFound`.
    func setCircleMemberState(_ status: CircleMember.Status, grantID: GrantID?, grantBindMac: Data?,
                              for member: UUID) async throws

    /// Removes a person. Removing one that is not there is not an error.
    func removeCircleMember(_ member: UUID) async throws

    // MARK: Reading

    /// The current `RawLog`, read once.
    func snapshot() async throws -> RawLog
}

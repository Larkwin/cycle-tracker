import CycleCore
import CycleStore
import Foundation
import Observation

// DailyEntryViewModel: everything logged for one day, today or earlier
// (design.md, "UI > Screens > Daily entry"; Req 2.4, 2.5, 3.1 to 3.3, 3.5 to
// 3.8, 8.7, 11.2, 11.8).
//
// - Cards: the bleed card first, then each built-in tracker that is switched
//   on, in `BuiltinTracker` order. Values of a tracker that is switched off
//   stay in the store (Req 3.3) but are left out of `DailyEntryContent`.
// - The bleed card is always shown, because the bleed day itself is not a
//   tracker: it has a "{Bleed} on this day" switch, and the flow levels when
//   the flow tracker is on. Without the switch, someone who turned flow off
//   could not add or remove a past bleed day (Req 2.4).
//   - Tapping a level makes the day a bleed day the user logged, with that
//     level (one tap).
//   - Tapping the selected level again clears the level and keeps the bleed
//     day, as on Today's flow card.
//   - Turning the switch off removes the bleed day; the day's other values
//     stay. Turning it on logs a bleed day with no level.
// - Every tap saves at once (Req 3.7). The screen changes before the write
//   finishes (Req 11.8): each tap records a pending edit that is laid over
//   the store's latest value until the store sends a value that has it. A
//   failed write drops its edit, so the screen goes back to what is stored,
//   and sets `failedCard`. A successful one adds one to that card's count in
//   `savedCounts`, which drives "Saved".
// - Writes run one at a time in tap order, so two quick taps on one option
//   end as the second tap says.
// - Nothing is written for a day after today (Req 2.5): every action checks
//   first, and bleed and tracker writes also go through `LogViewModel`,
//   which rejects them with `LogEditError.futureDay`.
// - Notes: one text field per note, plus an empty field when the day has no
//   note. Text saves `noteSaveDelay` after the last keystroke, and at once on
//   `flushNotes()`, which the screen calls when it closes. An empty field is
//   stored only once it has text, with the "Share this note" switch as set
//   (off by default, Req 8.7). Clearing a note's text deletes the stored note
//   but keeps the field and its switch, so typing again stores it again. A
//   failed text save keeps what was typed, shows the failure and saves again
//   on the next keystroke or on close.

/// The daily entry's cards, in display order (Req 3.1): the trackers' order,
/// `BuiltinTracker.allCases`, with the bleed card in flow's place.
public enum DailyEntryCard: String, CaseIterable, Hashable, Sendable {
    /// "{Bleed} flow": the bleed-day switch, and the flow levels when the flow
    /// tracker is on. Always shown.
    case bleed
    case pain
    /// Pick any; "No symptoms" stands alone.
    case symptoms
    /// Pick any.
    case mood
    case energy
    case sleep
    /// Off by default (Req 3.8). Pick any; "Rest day" stands alone.
    case physicalActivity
    /// Pick any; "None" stands alone.
    case discharge
    /// "Digestion and stool". Off by default (Req 3.8). Pick any; "All
    /// normal" stands alone.
    case digestion
    /// Off by default (Req 3.8).
    case sexDrive
    /// Off by default (Req 3.8). Yes or no, plus built-in choices and
    /// optional tags with a yes (Req 3.5).
    case sexualActivity
    /// Off by default (Req 3.8). One choice. Never shared (Req 7.5).
    case pregnancyTest
    /// Medication and hormones (Req 3.6).
    case medication
    case notes

    /// The tracker whose setting shows or hides the card. The bleed card
    /// maps to flow, which hides only its levels.
    public var tracker: BuiltinTracker {
        switch self {
        case .bleed: .flow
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
        case .notes: .notes
        }
    }
}

/// One note field on the daily entry.
public struct EntryNote: Hashable, Sendable, Identifiable {
    /// Stays the same while the screen is open, also when an empty field is
    /// first stored, so the text field keeps its focus.
    public let id: UUID
    public var text: String
    /// "Share this note". Off for a new note (Req 8.7).
    public var shareable: Bool
    /// The note is in the store. False for an empty field and for one whose
    /// text has not been saved yet.
    public var isSaved: Bool

    public init(id: UUID, text: String, shareable: Bool = false, isSaved: Bool) {
        self.id = id
        self.text = text
        self.shareable = shareable
        self.isSaved = isSaved
    }

    /// A stored note, as the store has it.
    public init(saved note: Note) {
        self.init(id: note.id, text: note.text, shareable: note.shareable, isSaved: true)
    }

    /// No visible characters.
    public var isBlank: Bool { !text.contains { !$0.isWhitespace } }
}

/// What the daily entry shows for one day, as one value.
public struct DailyEntryContent: Hashable, Sendable {
    /// The day being edited.
    public var day: LocalDay
    /// Today, when the content was made.
    public var today: LocalDay
    public var lexicon: Lexicon
    /// The cards to show, in order: `.bleed` always, then the switched-on trackers.
    public var cards: [DailyEntryCard]
    /// The day's values as the screen shows them, pending taps included.
    /// Values of switched-off trackers are left out (Req 3.3), and so is the
    /// flow level when flow is off.
    public var entry: DayEntry
    /// The flow tracker is on, so the bleed card shows the four levels.
    public var showsFlowLevels: Bool
    /// Every medication or hormone item, in the order added. Empty when the
    /// tracker is off.
    public var medications: [MedicationItem]
    /// The note fields. Empty when the notes tracker is off.
    public var notes: [EntryNote]
    /// Tags to offer on the sexual activity card: every tag used on any day,
    /// sorted. Empty when the tracker is off.
    public var activityTags: [String]
    /// Sex drive and sexual activity are both off, so the footer says so.
    public var sexualTrackersOff: Bool
    /// Successful saves per card since the screen opened. Each change shows
    /// and announces "Saved" on that card.
    public var savedCounts: [DailyEntryCard: Int]
    /// The card whose last write failed ("Couldn't save, try again"), until
    /// the next action.
    public var failedCard: DailyEntryCard?

    /// - Parameters:
    ///   - log: the store's value, with any pending edits applied.
    ///   - notes: the note fields; nil uses the day's stored notes.
    public init(day: LocalDay, today: LocalDay, log: RawLog, notes: [EntryNote]? = nil,
                savedCounts: [DailyEntryCard: Int] = [:], failedCard: DailyEntryCard? = nil) {
        let trackers = log.trackers
        let stored = log.days[day] ?? DayEntry()
        var visible = stored
        if !trackers.isEnabled(.flow) { visible.bleed?.flow = nil }
        if !trackers.isEnabled(.pain) { visible.pain = nil }
        if !trackers.isEnabled(.symptoms) { visible.symptoms = [] }
        if !trackers.isEnabled(.mood) { visible.mood = [] }
        if !trackers.isEnabled(.energy) { visible.energy = nil }
        if !trackers.isEnabled(.sleep) { visible.sleep = nil }
        if !trackers.isEnabled(.physicalActivity) { visible.physicalActivity = [] }
        if !trackers.isEnabled(.discharge) { visible.discharge = [] }
        if !trackers.isEnabled(.digestion) { visible.digestion = [] }
        if !trackers.isEnabled(.sexDrive) { visible.sexDrive = nil }
        if !trackers.isEnabled(.sexualActivity) { visible.sexualActivity = nil }
        if !trackers.isEnabled(.pregnancyTest) { visible.pregnancyTest = nil }
        if !trackers.isEnabled(.medication) { visible.medicationsTaken = [] }
        if !trackers.isEnabled(.notes) { visible.notes = [] }

        self.day = day
        self.today = today
        lexicon = Lexicon(periodWord: log.settings.periodWord)
        cards = DailyEntryCard.allCases.filter { $0 == .bleed || trackers.isEnabled($0.tracker) }
        entry = visible
        showsFlowLevels = trackers.isEnabled(.flow)
        medications = trackers.isEnabled(.medication) ? log.medications : []
        self.notes = trackers.isEnabled(.notes) ? (notes ?? stored.notes.map(EntryNote.init(saved:))) : []
        if trackers.isEnabled(.sexualActivity) {
            let tags = log.days.values.reduce(into: Set<String>()) { $0.formUnion($1.sexualActivity?.tags ?? []) }
                .union(visible.sexualActivity?.tags ?? [])
            activityTags = tags.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        } else {
            activityTags = []
        }
        sexualTrackersOff = !trackers.isEnabled(.sexDrive) && !trackers.isEnabled(.sexualActivity)
        self.savedCounts = savedCounts
        self.failedCard = failedCard
    }

    public var isToday: Bool { day == today }
    /// False for a day after today, which cannot be logged (Req 2.5).
    public var canEdit: Bool { day <= today }
    /// The day is a bleed day, logged by the user or from onboarding.
    public var isBleedDay: Bool { entry.bleed != nil }
    /// The selected flow level, when the flow levels are shown.
    public var flow: FlowLevel? { entry.bleed?.flow }
    public var saveFailed: Bool { failedCard != nil }
    /// Every note field has text, so "Add another note" is offered.
    public var canAddNote: Bool { !notes.isEmpty && notes.allSatisfy { !$0.isBlank } }

    public func isTaken(_ item: UUID) -> Bool {
        entry.medicationsTaken.contains { $0.id == item }
    }

    public func savedCount(_ card: DailyEntryCard) -> Int {
        savedCounts[card] ?? 0
    }
}

/// The daily entry's state and actions for one day.
///
/// Call `run()` from SwiftUI's `.task`, so that the content follows the
/// store while the screen is shown, and `flushNotes()` when the screen
/// closes. Actions never throw: a failed write shows as `failedCard`.
@MainActor
@Observable
public final class DailyEntryViewModel {
    /// How long after the last keystroke a note's text is saved.
    nonisolated public static let defaultNoteSaveDelay: Duration = .seconds(1)
    /// Store values that may arrive after a write returns without having it
    /// yet, before its pending edit is dropped anyway.
    nonisolated static let staleValueLimit = 3

    /// The day this entry is for.
    public let day: LocalDay
    /// Successful saves per card since the screen opened.
    public private(set) var savedCounts: [DailyEntryCard: Int] = [:]
    /// The card whose last write failed. Cleared by the next action.
    public private(set) var failedCard: DailyEntryCard?
    /// The last write failed ("Couldn't save, try again").
    public var saveFailed: Bool { failedCard != nil }

    private let store: any LogStore
    private let clock: DayClock
    private let log: LogViewModel
    private let noteSaveDelay: Duration
    private let sleep: @Sendable (Duration) async throws -> Void

    /// The store's latest value.
    private var latest: RawLog?
    private var pending: [PendingEdit] = []
    private var noteFields: [NoteField] = []
    @ObservationIgnored private var addingNotes: Set<UUID> = []
    @ObservationIgnored private var deletedNoteIDs: Set<UUID> = []
    @ObservationIgnored private var noteSaveTimers: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var writeChain: Task<Void, Never>?

    /// - Parameters:
    ///   - day: the day to edit; nil for today. The Calendar passes the
    ///     tapped day.
    ///   - clock: where "today" comes from.
    ///   - noteSaveDelay: how long after the last keystroke a note saves.
    ///   - sleep: waits out `noteSaveDelay`, and throws when its task is
    ///     cancelled. Tests pass one that they end by hand.
    public init(store: any LogStore, day: LocalDay? = nil, clock: DayClock = .system,
                noteSaveDelay: Duration = DailyEntryViewModel.defaultNoteSaveDelay,
                sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.store = store
        self.clock = clock
        self.day = day ?? clock.today()
        self.noteSaveDelay = noteSaveDelay
        self.sleep = sleep
        log = LogViewModel(store: store, clock: clock, sleep: sleep)
    }

    // MARK: Content

    /// What to show, or nil until the store's first value arrives.
    public var content: DailyEntryContent? {
        guard let latest else { return nil }
        return DailyEntryContent(day: day, today: clock.today(), log: effectiveLog(latest),
                                 notes: noteFields.map(\.entryNote), savedCounts: savedCounts,
                                 failedCard: failedCard)
    }

    /// False for a day after today (Req 2.5). Every action then does nothing.
    public var canEdit: Bool { day <= clock.today() }

    // MARK: Running

    /// Follows the store until the calling task is cancelled.
    public func run() async {
        for await value in store.observe() {
            latest = value
            prune(countingNewValue: true)
            reconcileNotes()
        }
    }

    // MARK: Bleed and flow (Req 2.3, 2.4, 2.5)

    /// Selects a flow level, which makes the day a bleed day the user logged.
    /// Tapping the selected level again clears the level and keeps the day.
    public func toggleFlow(_ level: FlowLevel) async {
        guard let current = editableEntry(for: .bleed), isFlowShown else { return }
        let flow: FlowLevel? = current.bleed?.flow == level ? nil : level
        let day = self.day
        await perform(.bleed, .bleed(Bleed(flow: flow, origin: .user))) { [log] in
            try await log.setBleed(on: day, flow: flow)
        }
    }

    /// "{Bleed} on this day". On logs a bleed day with no level; off removes
    /// the bleed day and keeps the day's other values (Req 2.4).
    public func setBleedDay(_ isBleedDay: Bool) async {
        guard let current = editableEntry(for: .bleed), (current.bleed != nil) != isBleedDay else { return }
        let day = self.day
        if isBleedDay {
            await perform(.bleed, .bleed(Bleed(flow: nil, origin: .user))) { [log] in
                try await log.setBleed(on: day, flow: nil)
            }
        } else {
            await perform(.bleed, .bleed(nil)) { [log] in
                try await log.removeBleed(on: day)
            }
        }
    }

    // MARK: Single-choice trackers: tap selects, tap again clears

    public func togglePain(_ level: PainLevel) async {
        guard let current = editableEntry(for: .pain) else { return }
        await saveTracker(.pain, current.pain == level ? nil : .pain(level))
    }

    public func toggleEnergy(_ level: EnergyLevel) async {
        guard let current = editableEntry(for: .energy) else { return }
        await saveTracker(.energy, current.energy == level ? nil : .energy(level))
    }

    public func toggleSleep(_ quality: SleepQuality) async {
        guard let current = editableEntry(for: .sleep) else { return }
        await saveTracker(.sleep, current.sleep == quality ? nil : .sleep(quality))
    }

    public func toggleSexDrive(_ level: SexDriveLevel) async {
        guard let current = editableEntry(for: .sexDrive) else { return }
        await saveTracker(.sexDrive, current.sexDrive == level ? nil : .sexDrive(level))
    }

    /// Positive, Negative or Unclear. Never shared (Req 7.5, 8.5).
    public func togglePregnancyTest(_ result: PregnancyTestResult) async {
        guard let current = editableEntry(for: .pregnancyTest) else { return }
        await saveTracker(.pregnancyTest, current.pregnancyTest == result ? nil : .pregnancyTest(result))
    }

    // MARK: Several choices: pick any (Req 3.9)
    //
    // Each tap adds or removes one choice, and removing the last one clears the
    // tracker. A stand-alone choice ("No symptoms", "All normal", "Rest day",
    // discharge's "None") clears the others, and any other choice clears it
    // (`Set.toggling`).

    public func toggleSymptom(_ symptom: Symptom) async {
        guard let current = editableEntry(for: .symptoms) else { return }
        let next = current.symptoms.toggling(symptom)
        await saveTracker(.symptoms, next.isEmpty ? nil : .symptoms(next))
    }

    public func toggleMood(_ mood: Mood) async {
        guard let current = editableEntry(for: .mood) else { return }
        let next = current.mood.toggling(mood)
        await saveTracker(.mood, next.isEmpty ? nil : .mood(next))
    }

    public func togglePhysicalActivity(_ activity: PhysicalActivity) async {
        guard let current = editableEntry(for: .physicalActivity) else { return }
        let next = current.physicalActivity.toggling(activity)
        await saveTracker(.physicalActivity, next.isEmpty ? nil : .physicalActivity(next))
    }

    public func toggleDischarge(_ discharge: Discharge) async {
        guard let current = editableEntry(for: .discharge) else { return }
        let next = current.discharge.toggling(discharge)
        await saveTracker(.discharge, next.isEmpty ? nil : .discharge(next))
    }

    public func toggleDigestion(_ digestion: Digestion) async {
        guard let current = editableEntry(for: .digestion) else { return }
        let next = current.digestion.toggling(digestion)
        await saveTracker(.digestion, next.isEmpty ? nil : .digestion(next))
    }

    // MARK: Sexual activity: yes or no, and optional tags (Req 3.5)

    /// "Yes": records that activity happened, or clears it when it is the
    /// chosen answer, choices and tags included. After "No" it records the yes.
    public func toggleSexualActivity() async {
        guard let current = editableEntry(for: .sexualActivity) else { return }
        let isYes = current.sexualActivity?.happened == true
        await saveTracker(.sexualActivity, isYes ? nil : .sexualActivity(SexualActivity()))
    }

    /// "No": records that activity didn't happen (step 25c), or clears it when
    /// it is the chosen answer. After a yes it records the no, and the day's
    /// choices and tags go.
    public func toggleNoSexualActivity() async {
        guard let current = editableEntry(for: .sexualActivity) else { return }
        await saveTracker(.sexualActivity, current.sexualActivity == .no ? nil : .sexualActivity(.no))
    }

    /// Adds or removes one built-in choice (Solo, Partnered, …), which can be
    /// picked together. Adding one also records the yes, also after "No";
    /// removing the last one keeps the yes.
    public func toggleActivityChoice(_ choice: SexualActivityChoice) async {
        guard let current = editableEntry(for: .sexualActivity) else { return }
        var activity = current.sexualActivity ?? SexualActivity()
        activity.choices = activity.choices.toggling(choice)
        await saveTracker(.sexualActivity, .sexualActivity(activity))
    }

    /// Adds or removes a tag on the day. Adding one also records the yes, also
    /// after "No"; removing the last one keeps the yes.
    public func toggleActivityTag(_ tag: String) async {
        guard let current = editableEntry(for: .sexualActivity) else { return }
        var activity = current.sexualActivity ?? SexualActivity()
        if activity.tags.remove(tag) == nil { activity.tags.insert(tag) }
        await saveTracker(.sexualActivity, .sexualActivity(activity))
    }

    /// Adds a tag the user typed, trimmed. A tag already used on another day
    /// in a different letter case keeps that spelling. Text that matches a
    /// built-in choice in any letter case, such as "solo", picks that choice
    /// instead, so the card never shows a tag beside the same choice.
    ///
    /// - Returns: false, with nothing written, for a name with no visible
    ///   characters. True otherwise, including when the save fails, which
    ///   shows as `failedCard`.
    @discardableResult
    public func addActivityTag(_ typed: String) async -> Bool {
        let trimmed = Self.trimmed(typed)
        guard !trimmed.isEmpty else { return false }
        guard let current = editableEntry(for: .sexualActivity) else { return false }
        if let choice = SexualActivityChoice.allCases.first(where: {
            $0.copy.template.caseInsensitiveCompare(trimmed) == .orderedSame
        }) {
            var activity = current.sexualActivity ?? SexualActivity()
            guard !activity.choices.contains(choice) else { return true }
            activity.choices = activity.choices.toggling(choice)
            await saveTracker(.sexualActivity, .sexualActivity(activity))
            return true
        }
        let known = content?.activityTags.first { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
        let tag = known ?? trimmed
        var activity = current.sexualActivity ?? SexualActivity()
        guard !activity.tags.contains(tag) else { return true }
        activity.tags.insert(tag)
        await saveTracker(.sexualActivity, .sexualActivity(activity))
        return true
    }

    // MARK: Medication and hormones (Req 3.6)

    /// "Mark taken" or "Taken" for one item on this day.
    public func setMedicationTaken(_ item: UUID, taken: Bool) async {
        guard let current = editableEntry(for: .medication),
              latest?.medications.contains(where: { $0.id == item }) == true,
              current.medicationsTaken.contains(where: { $0.id == item }) != taken else { return }
        let day = self.day
        await perform(.medication, .medicationTaken(item, taken)) { [store] in
            try await store.setMedicationTaken(item, day: day, taken: taken)
        }
    }

    /// Adds an item with any name, such as hormone therapy or contraception.
    /// It is not marked taken.
    ///
    /// - Returns: the new item, or nil when the name has no visible
    ///   characters (nothing is written) or the save failed (`failedCard`).
    @discardableResult
    public func addMedication(named typed: String) async -> MedicationItem? {
        let name = Self.trimmed(typed)
        guard !name.isEmpty, editableEntry(for: .medication) != nil else { return nil }
        failedCard = nil
        return await serialized { [store] () -> MedicationItem? in
            do {
                let item = try await store.addMedication(named: name)
                // Shown at once, before the store's next value.
                self.pending.append(PendingEdit(id: UUID(), edit: .medicationAdded(item), settled: true))
                self.prune(countingNewValue: false)
                self.savedCounts[.medication, default: 0] += 1
                return item
            } catch {
                self.failedCard = .medication
                return nil
            }
        }
    }

    // MARK: Notes (Req 8.7)

    /// Adds an empty note field at the end and returns its id, so the screen
    /// can focus it. Nothing is stored until it has text. Returns the
    /// existing empty field when there is one.
    @discardableResult
    public func addNote() -> UUID? {
        guard editableEntry(for: .notes) != nil else { return nil }
        if let empty = noteFields.first(where: { $0.storedID == nil && $0.entryNote.isBlank }) { return empty.id }
        let field = NoteField.empty()
        noteFields.append(field)
        return field.id
    }

    /// The text field changed. The text shows at once and saves
    /// `noteSaveDelay` after the last change.
    public func editNote(_ id: UUID, text: String) {
        guard editableEntry(for: .notes) != nil, let index = noteIndex(id), noteFields[index].text != text else { return }
        if failedCard == .notes { failedCard = nil }
        noteFields[index].text = text
        noteFields[index].textEdited = true
        scheduleNoteSave(id)
    }

    /// "Share this note". A note that is not stored yet takes the setting
    /// with it when it is stored.
    public func setNoteShareable(_ id: UUID, shareable: Bool) async {
        guard editableEntry(for: .notes) != nil, let index = noteIndex(id),
              noteFields[index].shareable != shareable else { return }
        failedCard = nil
        noteFields[index].shareable = shareable
        noteFields[index].shareTouched = true
        guard noteFields[index].storedID != nil else { return }
        await serialized { [store] in
            guard let storedID = self.noteFields.first(where: { $0.id == id })?.storedID else { return }
            do {
                try await store.setNoteShareable(storedID, shareable: shareable)
                self.savedCounts[.notes, default: 0] += 1
            } catch {
                if let index = self.noteIndex(id), self.noteFields[index].shareable == shareable {
                    self.noteFields[index].shareable = !shareable
                }
                self.failedCard = .notes
            }
        }
    }

    /// Deletes a note. When it was the last one, an empty field takes its place.
    public func deleteNote(_ id: UUID) async {
        guard editableEntry(for: .notes) != nil, let index = noteIndex(id) else { return }
        failedCard = nil
        noteSaveTimers.removeValue(forKey: id)?.cancel()
        let field = noteFields.remove(at: index)
        var placeholder: UUID?
        if noteFields.isEmpty {
            let empty = NoteField.empty()
            placeholder = empty.id
            noteFields.append(empty)
        }
        guard let storedID = field.storedID else { return }
        deletedNoteIDs.insert(storedID)
        await serialized { [store] in
            do {
                try await store.deleteNote(storedID)
                self.savedCounts[.notes, default: 0] += 1
            } catch {
                // Put it back where it was.
                self.deletedNoteIDs.remove(storedID)
                if let placeholder, let at = self.noteIndex(placeholder), self.noteFields[at].entryNote.isBlank {
                    self.noteFields.remove(at: at)
                }
                self.noteFields.insert(field, at: min(index, self.noteFields.count))
                self.failedCard = .notes
            }
        }
    }

    /// Saves every note's unsaved text now. The screen calls this when it
    /// closes.
    public func flushNotes() async {
        for timer in noteSaveTimers.values { timer.cancel() }
        noteSaveTimers.removeAll()
        for field in noteFields where field.needsSave {
            await saveNote(field.id)
        }
    }

    // MARK: Writes

    private var isFlowShown: Bool { latest?.trackers.isEnabled(.flow) == true }

    /// The day's entry as shown, when `card` is shown and the day can be
    /// edited. nil means the action must do nothing.
    private func editableEntry(for card: DailyEntryCard) -> DayEntry? {
        guard canEdit, let latest else { return nil }
        if card != .bleed, !latest.trackers.isEnabled(card.tracker) { return nil }
        return effectiveLog(latest).days[day] ?? DayEntry()
    }

    private func saveTracker(_ id: TrackerID, _ value: TrackerValue?) async {
        guard let card = DailyEntryCard.allCases.first(where: { $0.tracker == id && $0 != .bleed }) else { return }
        let day = self.day
        await perform(card, .tracker(id, value)) { [log] in
            try await log.setTracker(id, value: value, on: day)
        }
    }

    /// Shows `edit` at once, then writes it after any earlier writes.
    private func perform(_ card: DailyEntryCard, _ edit: Edit,
                         _ write: @escaping @MainActor @Sendable () async throws -> Void) async {
        failedCard = nil
        let id = UUID()
        pending.append(PendingEdit(id: id, edit: edit))
        await serialized {
            do {
                try await write()
                if let index = self.pending.firstIndex(where: { $0.id == id }) {
                    self.pending[index].settled = true
                    self.prune(countingNewValue: false)
                }
                self.savedCounts[card, default: 0] += 1
            } catch {
                self.pending.removeAll { $0.id == id }
                self.failedCard = card
            }
        }
    }

    /// Runs `work` after every write started before it has finished, so the
    /// store sees writes in tap order. The write finishes even if the
    /// calling task is cancelled.
    @discardableResult
    private func serialized<Result: Sendable>(_ work: @escaping @MainActor @Sendable () async -> Result) async -> Result {
        let previous = writeChain
        let task = Task { @MainActor in
            await previous?.value
            return await work()
        }
        writeChain = Task { _ = await task.value }
        return await task.value
    }

    // MARK: Pending edits

    private enum EditTarget: Hashable {
        case bleed
        case tracker(TrackerID)
        case medicationTaken(UUID)
        case medicationAdded(UUID)
    }

    private enum Edit: Hashable {
        case bleed(Bleed?)
        case tracker(TrackerID, TrackerValue?)
        case medicationTaken(UUID, Bool)
        case medicationAdded(MedicationItem)

        var target: EditTarget {
            switch self {
            case .bleed: .bleed
            case .tracker(let id, _): .tracker(id)
            case .medicationTaken(let id, _): .medicationTaken(id)
            case .medicationAdded(let item): .medicationAdded(item.id)
            }
        }

        func apply(to log: inout RawLog, day: LocalDay) {
            if case .medicationAdded(let item) = self {
                if !log.medications.contains(where: { $0.id == item.id }) { log.medications.append(item) }
                return
            }
            var entry = log.days[day] ?? DayEntry()
            switch self {
            case .bleed(let bleed):
                entry.bleed = bleed
            case .tracker(let id, let value):
                entry.set(id, to: value)
            case .medicationTaken(let id, let taken):
                if !taken {
                    entry.medicationsTaken = entry.medicationsTaken.filter { $0.id != id }
                } else if !entry.medicationsTaken.contains(where: { $0.id == id }),
                          let item = log.medications.first(where: { $0.id == id }) {
                    entry.medicationsTaken.insert(item)
                }
            case .medicationAdded:
                break
            }
            log.days[day] = entry == DayEntry() ? nil : entry
        }

        func isReflected(in log: RawLog, day: LocalDay) -> Bool {
            var applied = log
            apply(to: &applied, day: day)
            return applied == log
        }
    }

    /// An edit laid over the store's value. `settled` once its write has
    /// returned; it is dropped when a store value has it.
    private struct PendingEdit {
        let id: UUID
        let edit: Edit
        var settled = false
        var staleValues = 0
    }

    private func effectiveLog(_ log: RawLog) -> RawLog {
        guard !pending.isEmpty else { return log }
        var log = log
        for edit in pending { edit.edit.apply(to: &log, day: day) }
        return log
    }

    /// Drops settled edits that the store's latest value already has. An
    /// edit waits for every earlier edit to the same thing, so a store value
    /// from before an earlier write never removes a later one. One that a
    /// few new values have not had is dropped anyway, so the store always
    /// wins in the end.
    private func prune(countingNewValue: Bool) {
        guard let latest, !pending.isEmpty else { return }
        var waiting: Set<EditTarget> = []
        var kept: [PendingEdit] = []
        for var edit in pending {
            if edit.settled, !waiting.contains(edit.edit.target) {
                if edit.edit.isReflected(in: latest, day: day) { continue }
                if countingNewValue {
                    edit.staleValues += 1
                    if edit.staleValues > Self.staleValueLimit { continue }
                }
            }
            waiting.insert(edit.edit.target)
            kept.append(edit)
        }
        if countingNewValue || kept.count != pending.count { pending = kept }
    }

    // MARK: Note fields

    private struct NoteField: Hashable {
        let id: UUID
        /// The stored note's id; nil until the field's text is first stored.
        var storedID: UUID?
        var text: String
        var shareable: Bool
        /// The text the store has, as far as this model knows.
        var savedText: String?
        /// Typed in since the screen opened, so the typed text wins over the store's.
        var textEdited = false
        /// The switch was used since the screen opened.
        var shareTouched = false

        static func empty() -> NoteField {
            NoteField(id: UUID(), storedID: nil, text: "", shareable: false, savedText: nil)
        }

        var entryNote: EntryNote {
            EntryNote(id: id, text: text, shareable: shareable, isSaved: storedID != nil)
        }

        var needsSave: Bool {
            storedID == nil ? !entryNote.isBlank : text != savedText
        }
    }

    private func noteIndex(_ id: UUID) -> Int? {
        noteFields.firstIndex { $0.id == id }
    }

    /// Brings the fields up to date with the store's notes. Fields keep
    /// their order and are never removed here; notes this model does not
    /// know are added at the end, except while one of its own adds is
    /// running, since the new note may be that one.
    private func reconcileNotes() {
        guard let latest else { return }
        let stored = latest.days[day]?.notes ?? []
        var fields = noteFields
        for index in fields.indices {
            guard let storedID = fields[index].storedID, let note = stored.first(where: { $0.id == storedID }) else { continue }
            if !fields[index].textEdited {
                fields[index].text = note.text
                fields[index].savedText = note.text
            }
            if !fields[index].shareTouched { fields[index].shareable = note.shareable }
        }
        if addingNotes.isEmpty {
            for note in stored where !deletedNoteIDs.contains(note.id) && !fields.contains(where: { $0.storedID == note.id }) {
                fields.append(NoteField(id: note.id, storedID: note.id, text: note.text, shareable: note.shareable,
                                        savedText: note.text))
            }
        }
        if fields.isEmpty { fields.append(.empty()) }
        if fields != noteFields { noteFields = fields }
    }

    private func scheduleNoteSave(_ id: UUID) {
        noteSaveTimers[id]?.cancel()
        let sleep = self.sleep
        let delay = noteSaveDelay
        noteSaveTimers[id] = Task { [weak self] in
            do {
                try await sleep(delay)
            } catch {
                return  // Cancelled: a later keystroke, a flush or a delete.
            }
            guard let self, !Task.isCancelled else { return }
            self.noteSaveTimers[id] = nil
            await self.saveNote(id)
        }
    }

    private func saveNote(_ id: UUID) async {
        await serialized { await self.writeNote(id) }
    }

    /// Writes one field's text: adds the note, changes its text, or deletes
    /// it when the text is now empty.
    private func writeNote(_ id: UUID) async {
        guard canEdit, let field = noteFields.first(where: { $0.id == id }), field.needsSave else { return }
        let text = field.text
        do {
            if let storedID = field.storedID {
                if field.entryNote.isBlank {
                    deletedNoteIDs.insert(storedID)
                    try await store.deleteNote(storedID)
                    if let index = noteIndex(id) {
                        noteFields[index].storedID = nil
                        noteFields[index].savedText = nil
                    }
                } else {
                    try await store.setNoteText(storedID, text: text)
                    if let index = noteIndex(id) { noteFields[index].savedText = text }
                }
            } else {
                addingNotes.insert(id)
                defer { addingNotes.remove(id) }
                let note = try await store.addNote(day: day, text: text, shareable: field.shareable)
                if let index = noteIndex(id) {
                    noteFields[index].storedID = note.id
                    noteFields[index].savedText = text
                    // The switch may have moved while the note was being added.
                    let shareable = noteFields[index].shareable
                    if shareable != note.shareable {
                        try await store.setNoteShareable(note.id, shareable: shareable)
                    }
                } else {
                    // The field was deleted while its note was being added.
                    deletedNoteIDs.insert(note.id)
                    try await store.deleteNote(note.id)
                }
            }
            savedCounts[.notes, default: 0] += 1
        } catch {
            failedCard = .notes
        }
        reconcileNotes()
    }

    // MARK: Helpers

    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension DayEntry {
    /// Sets one tracker's field from a `TrackerValue`; nil clears it. Flow,
    /// medication and notes have their own writes and are left alone.
    fileprivate mutating func set(_ id: TrackerID, to value: TrackerValue?) {
        switch (id, value) {
        case (.pain, .pain(let level)?): pain = level
        case (.pain, _): pain = nil
        case (.symptoms, .symptoms(let value)?): symptoms = value
        case (.symptoms, _): symptoms = []
        case (.mood, .mood(let moods)?): mood = moods
        case (.mood, _): mood = []
        case (.energy, .energy(let level)?): energy = level
        case (.energy, _): energy = nil
        case (.sleep, .sleep(let quality)?): sleep = quality
        case (.sleep, _): sleep = nil
        case (.physicalActivity, .physicalActivity(let value)?): physicalActivity = value
        case (.physicalActivity, _): physicalActivity = []
        case (.discharge, .discharge(let value)?): discharge = value
        case (.discharge, _): discharge = []
        case (.digestion, .digestion(let value)?): digestion = value
        case (.digestion, _): digestion = []
        case (.sexDrive, .sexDrive(let level)?): sexDrive = level
        case (.sexDrive, _): sexDrive = nil
        case (.sexualActivity, .sexualActivity(let activity)?): sexualActivity = activity
        case (.sexualActivity, _): sexualActivity = nil
        case (.pregnancyTest, .pregnancyTest(let result)?): pregnancyTest = result
        case (.pregnancyTest, _): pregnancyTest = nil
        case (.flow, _), (.medication, _), (.notes, _): break
        }
    }
}

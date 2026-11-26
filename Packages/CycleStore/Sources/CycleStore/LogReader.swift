import CycleCore
import Foundation
import GRDB

// Reads the stored rows back into CycleCore types, and the encodings the
// writes use. Every list is read with ORDER BY, so equal data gives an equal
// `RawLog` and a deterministic export.

enum LogReader {
    /// The whole log. Callers run it inside one read transaction (GRDB's
    /// `read` and `ValueObservation` both do), so the value is consistent.
    static func fetch(_ db: Database) throws -> RawLog {
        var days: [LocalDay: DayEntry] = [:]

        let bleeds = try Row.fetchAll(db, sql: """
            SELECT day, bleed_flow, origin FROM day_entry WHERE has_bleed = 1 ORDER BY day
            """)
        for row in bleeds {
            let day = try row.decode(LocalDay.self, forColumn: "day")
            let flow = try row.decode(String?.self, forColumn: "bleed_flow")
                .map { try raw(FlowLevel.self, $0, "day_entry.bleed_flow") }
            let origin = try raw(BleedOrigin.self, try row.decode(String.self, forColumn: "origin"), "day_entry.origin")
            days[day, default: DayEntry()].bleed = Bleed(flow: flow, origin: origin)
        }

        let values = try Row.fetchAll(db, sql: "SELECT tracker_id, day, value FROM tracker_value ORDER BY day, tracker_id")
        for row in values {
            let tracker = try raw(BuiltinTracker.self, try row.decode(String.self, forColumn: "tracker_id"),
                                  "tracker_value.tracker_id")
            let day = try row.decode(LocalDay.self, forColumn: "day")
            try TrackerValueCoding.decode(try row.decode(String.self, forColumn: "value"), tracker: tracker,
                                          into: &days[day, default: DayEntry()])
        }

        let medications = try Row.fetchAll(db, sql: "SELECT id, name FROM medication_item ORDER BY position, id")
            .map { row in
                MedicationItem(id: try uuid(try row.decode(String.self, forColumn: "id"), "medication_item.id"),
                               name: try row.decode(String.self, forColumn: "name"))
            }
        let itemsByID = Dictionary(uniqueKeysWithValues: medications.map { ($0.id, $0) })
        for row in try Row.fetchAll(db, sql: "SELECT item_id, day FROM medication_taken ORDER BY day, item_id") {
            let id = try uuid(try row.decode(String.self, forColumn: "item_id"), "medication_taken.item_id")
            guard let item = itemsByID[id] else { throw LogStoreError.unreadableValue("medication_taken.item_id") }
            days[try row.decode(LocalDay.self, forColumn: "day"), default: DayEntry()].medicationsTaken.insert(item)
        }

        for row in try Row.fetchAll(db, sql: "SELECT id, day, text, shareable FROM note ORDER BY day, position, id") {
            let note = Note(id: try uuid(try row.decode(String.self, forColumn: "id"), "note.id"),
                            text: try row.decode(String.self, forColumn: "text"),
                            shareable: try row.decode(Bool.self, forColumn: "shareable"))
            days[try row.decode(LocalDay.self, forColumn: "day"), default: DayEntry()].notes.append(note)
        }

        let pauses = try Row.fetchAll(db, sql: "SELECT from_day, to_day FROM pause_span ORDER BY from_day, id")
            .map { row in
                PauseSpan(from: try row.decode(LocalDay.self, forColumn: "from_day"),
                          to: try row.decode(LocalDay?.self, forColumn: "to_day"))
            }

        return RawLog(
            days: days.filter { $0.value != DayEntry() },
            pauses: pauses,
            trackers: try fetchTrackers(db),
            medications: medications,
            settings: try fetchSettings(db),
            circle: try fetchCircle(db)
        )
    }

    /// A tracker with no row keeps its default switch.
    static func fetchTrackers(_ db: Database) throws -> TrackerSettings {
        var enabled = TrackerSettings.defaultEnabled
        for row in try Row.fetchAll(db, sql: "SELECT builtin_kind, enabled FROM tracker_def ORDER BY id") {
            let tracker = try raw(BuiltinTracker.self, try row.decode(String.self, forColumn: "builtin_kind"),
                                  "tracker_def.builtin_kind")
            if try row.decode(Bool.self, forColumn: "enabled") {
                enabled.insert(tracker)
            } else {
                enabled.remove(tracker)
            }
        }
        return TrackerSettings(enabled: enabled)
    }

    static func fetchSettings(_ db: Database) throws -> StoredSettings {
        guard let row = try Row.fetchOne(db, sql: "SELECT * FROM settings WHERE id = 1") else {
            return StoredSettings()
        }
        let reminders = try row.decode(String?.self, forColumn: "reminders").map { text in
            do {
                return try JSONDecoder().decode(ReminderSettings.self, from: Data(text.utf8))
            } catch {
                throw LogStoreError.unreadableValue("settings.reminders")
            }
        }
        return StoredSettings(
            periodWord: try row.decode(String?.self, forColumn: "period_word"),
            name: try row.decode(String?.self, forColumn: "name"),
            pronouns: try row.decode(String?.self, forColumn: "pronouns"),
            themeId: try row.decode(String?.self, forColumn: "theme_id"),
            costumeLastPick: try row.decode(String?.self, forColumn: "costume_last_pick"),
            typicalCycleLength: try row.decode(Int?.self, forColumn: "typical_cycle_length"),
            reminders: reminders ?? ReminderSettings(),
            offerState: try raw(OfferState.self, try row.decode(String.self, forColumn: "offer_state"),
                                "settings.offer_state"),
            appLockEnabled: try row.decode(Bool.self, forColumn: "app_lock_enabled"),
            biometricsEnabled: try row.decode(Bool.self, forColumn: "biometrics_enabled"),
            onboardingCompletedDay: try row.decode(LocalDay?.self, forColumn: "onboarding_completed_day"),
            appMode: try raw(AppMode.self, try row.decode(String.self, forColumn: "app_mode"), "settings.app_mode"),
            hiddenLaterRange: try hiddenLaterRange(row)
        )
    }

    /// `later_hidden_from` and `later_hidden_to` (migration v2). The schema's
    /// CHECK keeps both set or both NULL, with `to` not before `from`.
    private static func hiddenLaterRange(_ row: Row) throws -> ClosedRange<LocalDay>? {
        let from = try row.decode(LocalDay?.self, forColumn: "later_hidden_from")
        let to = try row.decode(LocalDay?.self, forColumn: "later_hidden_to")
        switch (from, to) {
        case (nil, nil): return nil
        case let (from?, to?) where from <= to: return from...to
        default: throw LogStoreError.unreadableValue("settings.later_hidden_from")
        }
    }

    static func writeSettings(_ settings: StoredSettings, _ db: Database) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let reminders = String(decoding: try encoder.encode(settings.reminders), as: UTF8.self)
        // An upsert, never INSERT OR REPLACE: replacing the row would reset the
        // columns `StoredSettings` doesn't hold, such as
        // `stop_all_pending_since`, which must survive until `DELETE /grants`
        // answers.
        try db.execute(sql: """
            INSERT INTO settings (
                id, period_word, name, pronouns, theme_id, typical_cycle_length, reminders, offer_state,
                app_lock_enabled, biometrics_enabled, onboarding_completed_day, app_mode,
                later_hidden_from, later_hidden_to, costume_last_pick
            ) VALUES (1, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                period_word = excluded.period_word, name = excluded.name, pronouns = excluded.pronouns,
                theme_id = excluded.theme_id, typical_cycle_length = excluded.typical_cycle_length,
                reminders = excluded.reminders, offer_state = excluded.offer_state,
                app_lock_enabled = excluded.app_lock_enabled, biometrics_enabled = excluded.biometrics_enabled,
                onboarding_completed_day = excluded.onboarding_completed_day, app_mode = excluded.app_mode,
                later_hidden_from = excluded.later_hidden_from, later_hidden_to = excluded.later_hidden_to,
                costume_last_pick = excluded.costume_last_pick
            """, arguments: [
                settings.periodWord, settings.name, settings.pronouns, settings.themeId,
                settings.typicalCycleLength, reminders, settings.offerState.rawValue,
                settings.appLockEnabled, settings.biometricsEnabled, settings.onboardingCompletedDay,
                settings.appMode.rawValue,
                settings.hiddenLaterRange?.lowerBound, settings.hiddenLaterRange?.upperBound,
                settings.costumeLastPick,
            ])
    }

    static func fetchCircle(_ db: Database) throws -> [CircleMember] {
        try Row.fetchAll(db, sql: """
            SELECT id, label, grant_id, grant_bind_mac, categories, status FROM circle_member ORDER BY position, id
            """)
            .map { row in
                CircleMember(
                    id: try uuid(try row.decode(String.self, forColumn: "id"), "circle_member.id"),
                    label: try row.decode(String.self, forColumn: "label"),
                    grantID: try row.decode(String?.self, forColumn: "grant_id").map(GrantID.init(rawValue:)),
                    grantBindMac: try row.decode(Data?.self, forColumn: "grant_bind_mac"),
                    categories: try CategoryBits.decode(try row.decode(Int64.self, forColumn: "categories")),
                    status: try raw(CircleMember.Status.self, try row.decode(String.self, forColumn: "status"),
                                    "circle_member.status")
                )
            }
    }

    private static func raw<Value: RawRepresentable>(_ type: Value.Type, _ text: String, _ column: String) throws -> Value
        where Value.RawValue == String
    {
        guard let value = Value(rawValue: text) else { throw LogStoreError.unreadableValue(column) }
        return value
    }

    /// Ids are stored as upper-case UUID text (`UUID.uuidString`), never as
    /// GRDB's default 16-byte blob.
    static func uuid(_ text: String, _ column: String) throws -> UUID {
        guard let id = UUID(uuidString: text) else { throw LogStoreError.unreadableValue(column) }
        return id
    }
}

/// `tracker_value.value` for each tracker:
/// - pain, energy, sleep, sex drive, pregnancy test: the option's raw value,
///   such as `mild`.
/// - symptoms, mood, physical activity, discharge, digestion: a JSON array of
///   raw values in `allCases` order, never empty.
/// - discharge before step 25e, when it took one choice: the option's raw
///   value. It still reads, as a one-item set, so no migration rewrites it;
///   the next save writes an array.
/// - sexual activity: `{"tags":[...]}` with the tags sorted when it happened,
///   plus `"choices":[...]` in `allCases` order when any are picked, and
///   `{"happened":false,"tags":[]}` for "No". A yes has no `happened` key, and
///   one with no choices no `choices` key, as before either existed, so no
///   migration is needed.
/// Medication taken is rows in `medication_taken`, and flow and notes have
/// their own tables, so none of them is stored here.
enum TrackerValueCoding {
    private struct StoredSexualActivity: Codable {
        /// Present only for "No", as false.
        var happened: Bool?
        /// Present only when there are some.
        var choices: [String]?
        var tags: [String]
    }

    /// The text to store, or nil when the value means nothing logged (an empty
    /// set of choices or of medication items).
    static func text(for value: TrackerValue) throws -> String? {
        switch value {
        case .pain(let level): return level.rawValue
        case .energy(let level): return level.rawValue
        case .sleep(let quality): return quality.rawValue
        case .sexDrive(let level): return level.rawValue
        case .pregnancyTest(let result): return result.rawValue
        case .symptoms(let symptoms): return try choices(symptoms)
        case .mood(let moods): return try choices(moods)
        case .physicalActivity(let activity): return try choices(activity)
        case .discharge(let discharge): return try choices(discharge)
        case .digestion(let digestion): return try choices(digestion)
        case .sexualActivity(let activity):
            let choices = activity.choices.ordered.map(\.rawValue)
            return try json(StoredSexualActivity(happened: activity.happened ? nil : false,
                                                 choices: choices.isEmpty ? nil : choices,
                                                 tags: activity.tags.sorted()))
        case .medication(let items):
            // Not stored in tracker_value; `setTracker` writes medication_taken rows.
            guard !items.isEmpty else { return nil }
            throw LogStoreError.trackerHasOwnWrite(.medication)
        }
    }

    static func decode(_ text: String, tracker: BuiltinTracker, into entry: inout DayEntry) throws {
        func option<Value: RawRepresentable>(_ type: Value.Type) throws -> Value where Value.RawValue == String {
            guard let value = Value(rawValue: text) else { throw unreadable(tracker) }
            return value
        }
        func options<Value: RawRepresentable>(_ names: [String], _ type: Value.Type) throws -> Set<Value>
        where Value.RawValue == String {
            Set(try names.map { name in
                guard let value = Value(rawValue: name) else { throw unreadable(tracker) }
                return value
            })
        }
        func choices<Value: RawRepresentable>(_ type: Value.Type) throws -> Set<Value> where Value.RawValue == String {
            try options(try decodeJSON([String].self, text, tracker), type)
        }
        switch tracker {
        case .pain: entry.pain = try option(PainLevel.self)
        case .energy: entry.energy = try option(EnergyLevel.self)
        case .sleep: entry.sleep = try option(SleepQuality.self)
        case .sexDrive: entry.sexDrive = try option(SexDriveLevel.self)
        case .pregnancyTest: entry.pregnancyTest = try option(PregnancyTestResult.self)
        case .symptoms: entry.symptoms = try choices(Symptom.self)
        case .mood: entry.mood = try choices(Mood.self)
        case .physicalActivity: entry.physicalActivity = try choices(PhysicalActivity.self)
        case .digestion: entry.digestion = try choices(Digestion.self)
        case .discharge:
            // One choice before step 25e: a bare raw value.
            if let one = Discharge(rawValue: text) {
                entry.discharge = [one]
            } else {
                entry.discharge = try choices(Discharge.self)
            }
        case .sexualActivity:
            let stored = try decodeJSON(StoredSexualActivity.self, text, tracker)
            let choices: Set<SexualActivityChoice> = try options(stored.choices ?? [], SexualActivityChoice.self)
            if stored.happened == false {
                guard stored.tags.isEmpty, choices.isEmpty else { throw unreadable(tracker) }
                entry.sexualActivity = .no
            } else {
                entry.sexualActivity = SexualActivity(choices: choices, tags: Set(stored.tags))
            }
        case .flow, .medication, .notes:
            throw unreadable(tracker)
        }
    }

    /// A JSON array of raw values in `allCases` order, or nil for none.
    private static func choices<Option: SeveralChoiceOption & RawRepresentable>(_ set: Set<Option>) throws -> String?
    where Option.RawValue == String {
        guard !set.isEmpty else { return nil }
        return try json(set.ordered.map(\.rawValue))
    }

    private static func json(_ value: some Encodable) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    private static func decodeJSON<Value: Decodable>(_ type: Value.Type, _ text: String,
                                                    _ tracker: BuiltinTracker) throws -> Value {
        do {
            return try JSONDecoder().decode(type, from: Data(text.utf8))
        } catch {
            throw unreadable(tracker)
        }
    }

    private static func unreadable(_ tracker: BuiltinTracker) -> LogStoreError {
        .unreadableValue("tracker_value.value (\(tracker.rawValue))")
    }
}

/// `circle_member.categories`: one fixed bit per share category. The bits are
/// storage, so they must not change.
enum CategoryBits {
    static func bit(_ category: ShareCategory) -> Int64 {
        switch category {
        case .cycleAndPrediction: 1 << 0
        case .bleedDays: 1 << 1
        case .moodAndEnergy: 1 << 2
        case .painAndSymptoms: 1 << 3
        case .sexualActivityAndSexDrive: 1 << 4
        case .medicationAndHormones: 1 << 5
        case .notes: 1 << 6
        }
    }

    static func encode(_ categories: Set<ShareCategory>) -> Int64 {
        categories.reduce(0) { $0 | bit($1) }
    }

    /// Throws for a bit no category uses.
    static func decode(_ bits: Int64) throws -> Set<ShareCategory> {
        let categories = Set(ShareCategory.allCases.filter { bits & bit($0) != 0 })
        guard encode(categories) == bits else { throw LogStoreError.unreadableValue("circle_member.categories") }
        return categories
    }
}

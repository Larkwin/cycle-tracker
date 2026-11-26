import Foundation

// ExportCodec: all of the user's data as a JSON file and as a CSV file (design.md,
// "Export schema" and "LogStore and view models"; Req 9.6).
//
// The codec only turns an `ExportBundle` into text or bytes and back. Writing the file
// and showing the share sheet is the app's job. Nothing here reads the clock, so an
// export carries no timestamp.
//
// Decisions:
// - Both formats carry `ExportCodec.currentVersion`. `decodeJSON` and `decodeCSV` read
//   the version before anything else and refuse any other version with
//   `.unsupportedVersion`, so a newer file with a different shape gets a clear error
//   rather than a parse failure.
// - Output is deterministic, so exports diff cleanly: days sorted by date, JSON keys
//   sorted, and sets written in a fixed order (the choices of every several-choice
//   tracker, trackers and categories in declaration order, tags sorted, medication
//   items by name then id). Arrays keep the
//   order they are given in (the notes on a day, medication items, pauses, the Circle),
//   because that order is part of the data.
// - Dates are ISO 8601 calendar dates, YYYY-MM-DD. Years outside 0000 to 9999 use the
//   expanded form with a sign, such as +10000-01-01 or -0001-12-31.
// - `decodeJSON(encodeJSON(x)) == x` and `decodeCSV(encodeCSV(x)) == x` for every
//   bundle, field for field. The CSV layout is documented on `encodeCSV`.
// - CSV quoting, list escaping and CSV parsing work on Unicode scalars, not Characters:
//   "\r\n" is a single Character, and so is a quote followed by a combining mark, so a
//   Character test would miss both.
// - The CSV decoder is strict: it refuses anything `encodeCSV` could not have written,
//   with three exceptions for files saved again by a spreadsheet (a byte order mark,
//   LF-only line endings, no line ending after the last record). Like `decodeJSON`, it
//   treats a missing tracker as switched off.
// - No secrets ever appear in an export. See `ExportBundle`.

// MARK: - Export model

/// Everything the user can export (Req 9.6): every day in the log with all of its
/// tracker values, medication items taken and notes; the tracker switches; the
/// medication items; pauses; settings; and the people in the user's Circle.
///
/// An export never contains secrets. There is no field for them, and the codec writes
/// nothing beyond these fields: no database key, identity or grant keys, passcode or
/// passcode hash, invite tokens or codes, and no account, grant, invite or device ids.
/// Circle members appear only as the user's own label and the categories switched on
/// for them. What other people share with the user (Viewer connections) is their data,
/// not the user's, and is not exported. Internal state such as the onboarding
/// timestamp, the app mode and the account offer state is left out too.
public struct ExportBundle: Hashable, Sendable {
    /// Every day the log has an entry for, including an entry with nothing logged.
    public var days: [LocalDay: DayEntry]
    /// Which built-in trackers are switched on.
    public var trackers: TrackerSettings
    /// Every medication or hormone item the user has added, taken or not.
    public var medications: [MedicationItem]
    /// Every pause span, open or closed.
    public var pauses: [PauseSpan]
    public var settings: ExportSettings
    /// The people in the user's Circle.
    public var circle: [ExportCircleMember]

    public init(
        days: [LocalDay: DayEntry] = [:],
        trackers: TrackerSettings = TrackerSettings(),
        medications: [MedicationItem] = [],
        pauses: [PauseSpan] = [],
        settings: ExportSettings = ExportSettings(),
        circle: [ExportCircleMember] = []
    ) {
        self.days = days
        self.trackers = trackers
        self.medications = medications
        self.pauses = pauses
        self.settings = settings
        self.circle = circle
    }
}

/// The user's settings as exported. The property names are the JSON keys and the CSV
/// setting names, so they must not change.
///
/// Holds whether the app lock is on, never the passcode or its hash.
public struct ExportSettings: Hashable, Codable, Sendable {
    /// The word as stored (`Lexicon.periodWord`). nil when the user skipped the choice.
    public var periodWord: String?
    /// The user's name as typed (Req 1.7). nil when not given.
    public var name: String?
    /// The user's pronouns as typed (Req 1.7). nil when not given.
    public var pronouns: String?
    /// The chosen theme's identifier. nil for the default theme.
    public var themeId: String?
    /// From onboarding (`CycleSettings.typicalCycleLength`). nil for "I'm not sure".
    public var typicalCycleLength: Int?
    public var reminders: ReminderSettings
    /// True when the user has set a passcode lock (Req 9.4).
    public var appLockEnabled: Bool
    /// True when biometric unlock is switched on (Req 9.4).
    public var biometricsEnabled: Bool

    public init(
        periodWord: String? = nil,
        name: String? = nil,
        pronouns: String? = nil,
        themeId: String? = nil,
        typicalCycleLength: Int? = nil,
        reminders: ReminderSettings = ReminderSettings(),
        appLockEnabled: Bool = false,
        biometricsEnabled: Bool = false
    ) {
        self.periodWord = periodWord
        self.name = name
        self.pronouns = pronouns
        self.themeId = themeId
        self.typicalCycleLength = typicalCycleLength
        self.reminders = reminders
        self.appLockEnabled = appLockEnabled
        self.biometricsEnabled = biometricsEnabled
    }
}

/// One person in the user's Circle, as exported: the user's label and what they share.
public struct ExportCircleMember: Hashable, Sendable {
    /// The user's own label for the person. It never leaves the device except in an
    /// export the user makes.
    public var label: String
    /// The categories switched on for this person.
    public var categories: Set<ShareCategory>

    public init(label: String, categories: Set<ShareCategory> = []) {
        self.label = label
        self.categories = categories
    }
}

/// Why `ExportCodec.decodeJSON` or `ExportCodec.decodeCSV` refused a file.
///
/// In the CSV cases, `row` is the record's number counting the header as row 1, the
/// way a spreadsheet numbers rows. A quoted field with line breaks in it is still one
/// row. `column` is a header name, such as "noteShareable".
public enum ExportCodecError: Error, Equatable, Sendable {
    /// The file has no `version`, so it is not an export from this app. In CSV, the
    /// version row must come straight after the header.
    case missingVersion
    /// The file's version is not one this build reads.
    case unsupportedVersion(Int)
    /// A date that is not a real YYYY-MM-DD date, such as "2026-02-30".
    case invalidDate(String)
    /// The same date appears twice in `days`, or in two CSV day rows.
    case duplicateDay(String)
    /// One tracker has two values on the same day.
    case duplicateTrackerValue(date: String, tracker: BuiltinTracker)
    /// A tracker value for flow or notes. Flow belongs in `days` and notes in `notes`.
    case misplacedTrackerValue(BuiltinTracker)
    /// JSON: not valid JSON, a missing field, or a field of the wrong type. CSV: bytes
    /// that are not UTF-8, a CR outside quotes with no LF after it, or a second version
    /// row. The text says where.
    case malformed(String)

    /// CSV: the first row is not the 25 column names in their order.
    case invalidHeader
    /// CSV: a row with `count` fields instead of 25.
    case wrongColumnCount(row: Int, count: Int)
    /// CSV: a quoted field with no closing quote before the end of the file. `row` is
    /// where the field starts.
    case unterminatedQuote(row: Int)
    /// CSV: a double quote inside a field that does not start with one, or anything
    /// other than a comma or a line ending right after a quoted field's closing quote.
    case strayQuote(row: Int)
    /// CSV: a `record` cell that is not one of the row kinds.
    case unknownRecord(row: Int, kind: String)
    /// CSV: a list cell `encodeCSV` cannot have written: "\" followed by anything but
    /// "\", ";" or "e"; "\e" with other text in the same item; or an empty item not
    /// written as "\e", as in "a;;b".
    case invalidList(row: Int, column: String)
    /// CSV: parallel lists (`medication` and `medicationIds`, or `notes`,
    /// `noteShareable` and `noteIds`) with different numbers of items. `columns` names
    /// the group.
    case mismatchedLists(row: Int, columns: [String])
    /// CSV: a cell, or one item of a list cell, that is not a value its column can
    /// hold, such as "maybe" in `bleed`, a flow level on a day that is not a bleed day,
    /// or any text in a cell the row's kind leaves empty.
    case invalidValue(row: Int, column: String, value: String)
    /// CSV: two `tracker` rows for the same tracker.
    case duplicateTracker(BuiltinTracker)
    /// CSV: two `setting` rows with the same name.
    case duplicateSetting(String)
    /// CSV: a `setting` row whose name is not one `encodeCSV` writes.
    case unknownSetting(String)
    /// CSV: no row for a setting that always has a value, such as `appLockEnabled`.
    case missingSetting(String)
}

// MARK: - Codec

public enum ExportCodec {
    /// The format version written by `encodeJSON` and `encodeCSV`, and the only one
    /// `decodeJSON` and `decodeCSV` read. 2 since the symptoms, physical activity,
    /// digestion and pregnancy test trackers and the sexual activity choices were
    /// added, discharge became a list and the trackers took the daily entry's order.
    /// The app has no import, so no older version is read.
    public static let currentVersion = 2

    /// The export as UTF-8 JSON: pretty-printed with sorted keys, so equal bundles give
    /// equal bytes.
    ///
    /// Layout of version 2 (key order in the file is alphabetical):
    ///
    /// ```
    /// {
    ///   "version": 2,
    ///   "days": [{ "date": "2026-11-01", "bleed": { "flow": "light", "origin": "user" } }],
    ///   "trackers": [{ "tracker": "flow", "enabled": true }, ...],
    ///   "trackerValues": [{ "date": "2026-11-01", "tracker": "pain", "value": "mild" }, ...],
    ///   "medications": [{ "id": "<UUID>", "name": "Ibuprofen" }],
    ///   "notes": [{ "id": "<UUID>", "date": "2026-11-01", "text": "...", "shareable": false }],
    ///   "pauses": [{ "from": "2026-01-01", "to": "2026-02-01" }, { "from": "2026-06-01" }],
    ///   "settings": { "periodWord": "...", "name": "...", "pronouns": "...", "themeId": "...",
    ///                 "typicalCycleLength": 28, "reminders": { ... },
    ///                 "appLockEnabled": false, "biometricsEnabled": false },
    ///   "circle": [{ "label": "Sam", "categories": ["bleedDays", "notes"] }]
    /// }
    /// ```
    ///
    /// - `days` has every day in the bundle, sorted by date. `bleed` is left out on a day
    ///   that is not a bleed day, and `flow` when no flow level was logged.
    /// - `trackers` has every built-in tracker in declaration order.
    /// - `trackerValues` has one record per logged value, sorted by date and then by
    ///   tracker in declaration order. `value` depends on the tracker: the option's raw
    ///   value for pain, energy, sleep, sex drive and the pregnancy test; an array of raw
    ///   values in declaration order for symptoms, mood, physical activity, discharge and
    ///   digestion; `{ "choices": [...], "tags": [...] }` for sexual activity (the record
    ///   itself is the yes flag), with `"happened": false` and both lists empty for a
    ///   "No"; an array of `{ "id", "name" }` items for medication. Flow is in `days`
    ///   and notes are in `notes`.
    /// - `medications` lists every item the user added, taken or not.
    /// - `notes` is sorted by date, keeping each day's own order.
    /// - In `pauses`, an open span has no `to`. In `settings`, a value that is not set is
    ///   left out. `reminders` uses `ReminderSettings`' own keys.
    public static func encodeJSON(_ bundle: ExportBundle) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(JSONExport(bundle))
    }

    /// Reads a JSON export. Throws `ExportCodecError`: `.unsupportedVersion` for any
    /// version other than `currentVersion`, checked before anything else is read.
    ///
    /// Unknown keys are ignored. Tracker values and notes on a date missing from `days`
    /// still create that day.
    public static func decodeJSON(_ data: Data) throws -> ExportBundle {
        let decoder = JSONDecoder()
        do {
            guard let version = try decoder.decode(JSONVersionProbe.self, from: data).version else {
                throw ExportCodecError.missingVersion
            }
            guard version == currentVersion else { throw ExportCodecError.unsupportedVersion(version) }
            return try decoder.decode(JSONExport.self, from: data).bundle()
        } catch let error as DecodingError {
            throw ExportCodecError.malformed(describe(error))
        }
    }

    /// The export as CSV text (RFC 4180). The app writes it as UTF-8.
    ///
    /// Layout of version 2:
    ///
    /// - Records end with CRLF, the last one included. The first record is the header.
    ///   A field is quoted when it contains a comma, a double quote, CR or LF, and a
    ///   double quote inside it is doubled. Every other field is written as it is.
    ///   Fields that start with "=" or "+" are not altered, so the file round-trips; a
    ///   spreadsheet may treat them as formulas.
    /// - The columns, always these 25 in this order:
    ///   `record, date, bleed, flow, bleedOrigin, pain, symptoms, mood, energy, sleep,
    ///   physicalActivity, discharge, digestion, sexDrive, sexualActivity,
    ///   sexualActivityChoices, sexualActivityTags, pregnancyTest, medication, notes,
    ///   noteShareable, medicationIds, noteIds, key, value`.
    /// - `record` says what the row holds. Rows come in this order:
    ///   - `version`: one row; `value` is the format version, "2".
    ///   - `day`: one row per day in the bundle, sorted by date, using `date` to
    ///     `noteIds`. A day with nothing logged still has a row.
    ///   - `tracker`: one row per built-in tracker in declaration order; `key` is the
    ///     tracker, `value` "yes" when switched on and "no" when off.
    ///   - `medication`: one row per item the user added; `key` is its id, `value` its name.
    ///   - `pause`: one row per pause span; `key` is the first day, `value` the last day,
    ///     or empty while the pause is on.
    ///   - `setting`: one row per setting that has a value, in a fixed order; `key` is
    ///     the setting's name, `value` its value. A setting that is not set has no row,
    ///     so an empty `value` means an empty string. Names: `periodWord`, `name`,
    ///     `pronouns`, `themeId`, `typicalCycleLength`, `appLockEnabled`,
    ///     `biometricsEnabled`, `reminders.notificationsEnabled`, `reminders.daysAhead`,
    ///     then for each of `expectedSoon`, `dailyLog`, `medication`:
    ///     `reminders.<kind>.isOn`, `reminders.<kind>.time` (HH:MM) and
    ///     `reminders.<kind>.customText`.
    ///   - `circle`: one row per person; `key` is the label, `value` the list of
    ///     categories switched on.
    /// - Day cells. An empty cell means nothing logged. `date` is YYYY-MM-DD. `bleed` is
    ///   "yes" on a bleed day; `flow` is the flow level and `bleedOrigin` "user" or
    ///   "onboarding" (both empty when there is no bleed). Single-choice trackers hold
    ///   the option's raw value. `symptoms`, `mood`, `physicalActivity`, `discharge` and
    ///   `digestion` are lists of raw values in declaration order. `sexualActivity` is
    ///   "yes" when activity was logged and "no" for a "No" (it didn't happen), and
    ///   `sexualActivityChoices` and `sexualActivityTags` the built-in choices of a yes,
    ///   in declaration order, and its tags, sorted.
    ///   `medication` and `medicationIds` are parallel lists of the
    ///   names and ids of the items taken, sorted by name then id. `notes`,
    ///   `noteShareable` ("yes" or "no") and `noteIds` are parallel lists, in the day's
    ///   note order.
    /// - A list cell is its items joined by ";". Inside an item, "\" is written as "\\"
    ///   and ";" as "\;". An empty item is written as "\e", so an empty cell is always an
    ///   empty list.
    /// - Booleans are "yes" and "no". Ids are upper-case UUID strings.
    public static func encodeCSV(_ bundle: ExportBundle) -> String {
        var rows: [[CSVColumn: String]] = [[.record: CSVRecord.version.rawValue, .value: String(currentVersion)]]
        for (day, entry) in bundle.days.sorted(by: { $0.key < $1.key }) {
            rows.append(csvDayRow(day, entry))
        }
        for tracker in BuiltinTracker.allCases {
            rows.append(csvKeyValueRow(.tracker, tracker.rawValue, yesNo(bundle.trackers.isEnabled(tracker))))
        }
        for item in bundle.medications {
            rows.append(csvKeyValueRow(.medication, item.id.uuidString, item.name))
        }
        for pause in bundle.pauses {
            rows.append(csvKeyValueRow(.pause, ExportDate.string(pause.from), pause.to.map(ExportDate.string) ?? ""))
        }
        for (name, value) in csvSettings(bundle.settings) {
            rows.append(csvKeyValueRow(.setting, name, value))
        }
        for member in bundle.circle {
            rows.append(csvKeyValueRow(.circle, member.label, csvList(ordered(member.categories).map(\.rawValue))))
        }

        let header = CSVColumn.allCases.map(\.rawValue)
        let records = [header] + rows.map { row in CSVColumn.allCases.map { row[$0] ?? "" } }
        return records.map { $0.map(csvField).joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
    }

    /// Reads a CSV export: `decodeCSV(encodeCSV(x)) == x` for every bundle. Throws
    /// `ExportCodecError`.
    ///
    /// - Records are split per RFC 4180, scanning Unicode scalars. Inside quotes, commas,
    ///   CR and LF are kept exactly as they are, and a doubled quote is one quote. Besides
    ///   what `encodeCSV` writes, it accepts what a spreadsheet may write when it saves
    ///   the file again: a byte order mark first, records that end with LF alone, and no
    ///   line ending after the last record. A CR outside quotes must have LF after it.
    /// - The header and the version row are read first, before the rest of the file is
    ///   parsed. The version is found through the header's `record` and `value` columns,
    ///   so a file from another version gets `.unsupportedVersion` even if its columns
    ///   differ. Without a version row straight after the header, the error is
    ///   `.missingVersion`.
    /// - After the version row, rows may come in any order. Medication, pause and Circle
    ///   rows keep the order they are in.
    /// - Everything else must be something `encodeCSV` could have written: the 25
    ///   columns, known row kinds and setting names, valid values and list escapes,
    ///   parallel lists of the same length, and empty cells wherever the row's kind has
    ///   nothing. Each day, tracker and setting may appear once. Every setting that
    ///   always has a value needs its row. As in `decodeJSON`, a tracker with no row is
    ///   switched off.
    public static func decodeCSV(_ text: String) throws -> ExportBundle {
        var reader = CSVReader(text)
        guard let header = try reader.next(), let versionFields = try reader.next() else {
            throw ExportCodecError.missingVersion
        }
        try checkCSVVersion(header: header, versionRow: versionFields)
        guard header == CSVColumn.allCases.map(\.rawValue) else { throw ExportCodecError.invalidHeader }
        try CSVRow(number: reader.row, fields: versionFields).requireEmpty(except: [.record, .value])

        var builder = CSVBundleBuilder()
        while let fields = try reader.next() {
            try builder.read(CSVRow(number: reader.row, fields: fields))
        }
        // The settings written even for default settings are the ones that always have a value.
        return try builder.bundle(requiredSettings: csvSettings(ExportSettings()).map(\.name))
    }

    /// Reads a CSV export from UTF-8 bytes, as the app writes it. Bytes that are not
    /// UTF-8 throw `.malformed`. Everything else is as in `decodeCSV(_ text:)`.
    public static func decodeCSV(_ data: Data) throws -> ExportBundle {
        guard let text = String(data: data, encoding: .utf8) else {
            throw ExportCodecError.malformed("The file is not UTF-8 text.")
        }
        return try decodeCSV(text)
    }
}

// MARK: - Shared helpers

/// One tracker value on one day, as an export writes it. Flow lives in `Bleed` and
/// notes have their own list, so neither is a case here.
enum ExportTrackerValue: Hashable, Sendable {
    case pain(PainLevel)
    case symptoms(Set<Symptom>)
    case mood(Set<Mood>)
    case energy(EnergyLevel)
    case sleep(SleepQuality)
    case physicalActivity(Set<PhysicalActivity>)
    case discharge(Set<Discharge>)
    case digestion(Set<Digestion>)
    case sexDrive(SexDriveLevel)
    case sexualActivity(SexualActivity)
    case pregnancyTest(PregnancyTestResult)
    case medication(Set<MedicationItem>)

    var tracker: BuiltinTracker {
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

    /// The values logged on `entry`, in `BuiltinTracker.allCases` order. An empty set
    /// of choices or of medication items is nothing logged.
    static func values(of entry: DayEntry) -> [ExportTrackerValue] {
        var values: [ExportTrackerValue] = []
        if let pain = entry.pain { values.append(.pain(pain)) }
        if !entry.symptoms.isEmpty { values.append(.symptoms(entry.symptoms)) }
        if !entry.mood.isEmpty { values.append(.mood(entry.mood)) }
        if let energy = entry.energy { values.append(.energy(energy)) }
        if let sleep = entry.sleep { values.append(.sleep(sleep)) }
        if !entry.physicalActivity.isEmpty { values.append(.physicalActivity(entry.physicalActivity)) }
        if !entry.discharge.isEmpty { values.append(.discharge(entry.discharge)) }
        if !entry.digestion.isEmpty { values.append(.digestion(entry.digestion)) }
        if let sexDrive = entry.sexDrive { values.append(.sexDrive(sexDrive)) }
        if let activity = entry.sexualActivity { values.append(.sexualActivity(activity)) }
        if let result = entry.pregnancyTest { values.append(.pregnancyTest(result)) }
        if !entry.medicationsTaken.isEmpty { values.append(.medication(entry.medicationsTaken)) }
        return values
    }

    func apply(to entry: inout DayEntry) {
        switch self {
        case .pain(let value): entry.pain = value
        case .symptoms(let value): entry.symptoms = value
        case .mood(let value): entry.mood = value
        case .energy(let value): entry.energy = value
        case .sleep(let value): entry.sleep = value
        case .physicalActivity(let value): entry.physicalActivity = value
        case .discharge(let value): entry.discharge = value
        case .digestion(let value): entry.digestion = value
        case .sexDrive(let value): entry.sexDrive = value
        case .sexualActivity(let value): entry.sexualActivity = value
        case .pregnancyTest(let value): entry.pregnancyTest = value
        case .medication(let value): entry.medicationsTaken = value
        }
    }
}

extension ExportCodec {
    /// The choices in declaration order.
    static func ordered<Option: SeveralChoiceOption>(_ choices: Set<Option>) -> [Option] {
        choices.ordered
    }

    static func ordered(_ categories: Set<ShareCategory>) -> [ShareCategory] {
        ShareCategory.allCases.filter(categories.contains)
    }

    /// By name, then by id, so two items with the same name keep a fixed order.
    static func ordered(_ items: Set<MedicationItem>) -> [MedicationItem] {
        items.sorted { ($0.name, $0.id.uuidString) < ($1.name, $1.id.uuidString) }
    }

    static func yesNo(_ flag: Bool) -> String { flag ? "yes" : "no" }

    /// `value` (zero or more) as decimal digits, left-padded with zeros to `width`.
    static func zeroPadded(_ value: Int, width: Int) -> String {
        let digits = String(value)
        return String(repeating: "0", count: max(0, width - digits.count)) + digits
    }

    private static func describe(_ error: DecodingError) -> String {
        let context: DecodingError.Context
        let detail: String
        switch error {
        case let .keyNotFound(key, keyContext):
            context = keyContext
            detail = "missing key \"\(key.stringValue)\""
        case let .typeMismatch(_, valueContext), let .valueNotFound(_, valueContext), let .dataCorrupted(valueContext):
            context = valueContext
            detail = valueContext.debugDescription
        @unknown default:
            return String(describing: error)
        }
        let path = context.codingPath.map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: ".")
        return path.isEmpty ? detail : "\(path): \(detail)"
    }
}

/// ISO 8601 calendar dates for `LocalDay`.
enum ExportDate {
    /// YYYY-MM-DD. A year outside 0000 to 9999 gets a sign: "+10000-01-01", "-0001-12-31".
    static func string(_ day: LocalDay) -> String {
        let date = LocalDayCalendar.components(of: day)
        let year: String
        if date.year < 0 {
            year = "-" + ExportCodec.zeroPadded(-date.year, width: 4)
        } else if date.year > 9999 {
            year = "+" + String(date.year)
        } else {
            year = ExportCodec.zeroPadded(date.year, width: 4)
        }
        return year + "-" + ExportCodec.zeroPadded(date.month, width: 2) + "-" + ExportCodec.zeroPadded(date.day, width: 2)
    }

    /// The day for "YYYY-MM-DD" with a 4 to 6 digit year and an optional sign. nil for
    /// anything else, including a date that does not exist, such as "2026-02-30".
    static func day(from text: String) -> LocalDay? {
        var body = Substring(text)
        var sign = 1
        if let first = body.first, first == "+" || first == "-" {
            if first == "-" { sign = -1 }
            body = body.dropFirst()
        }
        let parts = body.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
              (4...6).contains(parts[0].count), parts[1].count == 2, parts[2].count == 2,
              parts.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }),
              let unsignedYear = Int(parts[0]), let month = Int(parts[1]), let dayOfMonth = Int(parts[2]),
              (1...12).contains(month), (1...31).contains(dayOfMonth) else { return nil }
        let year = sign * unsignedYear
        let day = LocalDayCalendar.day(year: year, month: month, day: dayOfMonth)
        let check = LocalDayCalendar.components(of: day)
        guard check.year == year, check.month == month, check.day == dayOfMonth else { return nil }
        return day
    }

    static func parse(_ text: String) throws -> LocalDay {
        guard let day = day(from: text) else { throw ExportCodecError.invalidDate(text) }
        return day
    }
}

// MARK: - JSON

private struct JSONVersionProbe: Decodable {
    var version: Int?
}

private struct JSONExport: Codable {
    var version: Int
    var days: [JSONDay]
    var trackers: [JSONTracker]
    var trackerValues: [JSONTrackerValue]
    var medications: [MedicationItem]
    var notes: [JSONNote]
    var pauses: [JSONPause]
    var settings: ExportSettings
    var circle: [JSONCircleMember]

    init(_ bundle: ExportBundle) {
        let days = bundle.days.sorted { $0.key < $1.key }
        version = ExportCodec.currentVersion
        self.days = days.map { JSONDay(date: ExportDate.string($0.key), bleed: $0.value.bleed) }
        trackers = BuiltinTracker.allCases.map { JSONTracker(tracker: $0, enabled: bundle.trackers.isEnabled($0)) }
        trackerValues = days.flatMap { day, entry in
            ExportTrackerValue.values(of: entry).map { JSONTrackerValue(date: ExportDate.string(day), value: $0) }
        }
        medications = bundle.medications
        notes = days.flatMap { day, entry in
            entry.notes.map { JSONNote(id: $0.id, date: ExportDate.string(day), text: $0.text, shareable: $0.shareable) }
        }
        pauses = bundle.pauses.map { JSONPause(from: ExportDate.string($0.from), to: $0.to.map(ExportDate.string)) }
        settings = bundle.settings
        circle = bundle.circle.map { JSONCircleMember(label: $0.label, categories: ExportCodec.ordered($0.categories)) }
    }

    func bundle() throws -> ExportBundle {
        var entries: [LocalDay: DayEntry] = [:]
        for record in days {
            let day = try ExportDate.parse(record.date)
            guard entries[day] == nil else { throw ExportCodecError.duplicateDay(record.date) }
            entries[day] = DayEntry(bleed: record.bleed)
        }

        var logged: Set<TrackerOnDay> = []
        for record in trackerValues {
            let day = try ExportDate.parse(record.date)
            let tracker = record.value.tracker
            guard logged.insert(TrackerOnDay(day: day, tracker: tracker)).inserted else {
                throw ExportCodecError.duplicateTrackerValue(date: record.date, tracker: tracker)
            }
            record.value.apply(to: &entries[day, default: DayEntry()])
        }

        for note in notes {
            let day = try ExportDate.parse(note.date)
            entries[day, default: DayEntry()].notes.append(Note(id: note.id, text: note.text, shareable: note.shareable))
        }

        return ExportBundle(
            days: entries,
            trackers: TrackerSettings(enabled: Set(trackers.filter(\.enabled).map(\.tracker))),
            medications: medications,
            pauses: try pauses.map { PauseSpan(from: try ExportDate.parse($0.from), to: try $0.to.map(ExportDate.parse)) },
            settings: settings,
            circle: circle.map { ExportCircleMember(label: $0.label, categories: Set($0.categories)) }
        )
    }
}

private struct TrackerOnDay: Hashable {
    var day: LocalDay
    var tracker: BuiltinTracker
}

private struct JSONDay: Codable {
    var date: String
    var bleed: Bleed?
}

private struct JSONTracker: Codable {
    var tracker: BuiltinTracker
    var enabled: Bool
}

private struct JSONNote: Codable {
    var id: UUID
    var date: String
    var text: String
    var shareable: Bool
}

private struct JSONPause: Codable {
    var from: String
    var to: String?
}

private struct JSONCircleMember: Codable {
    var label: String
    var categories: [ShareCategory]
}

/// `{ "choices": [...], "tags": [...] }` when it happened, and
/// `{ "choices": [], "happened": false, "tags": [] }` for "No". Without
/// `happened` it reads as a yes, and without `choices` as no choices.
private struct JSONSexualActivity: Codable {
    /// Present only for "No", as false.
    var happened: Bool?
    var choices: [SexualActivityChoice]?
    var tags: [String]
}

/// `{ "date", "tracker", "value" }`, where the type of `value` depends on `tracker`.
private struct JSONTrackerValue: Codable {
    var date: String
    var value: ExportTrackerValue

    init(date: String, value: ExportTrackerValue) {
        self.date = date
        self.value = value
    }

    private enum CodingKeys: String, CodingKey {
        case date, tracker, value
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(date, forKey: .date)
        try container.encode(value.tracker, forKey: .tracker)
        switch value {
        case .pain(let level): try container.encode(level, forKey: .value)
        case .symptoms(let symptoms): try container.encode(symptoms.ordered, forKey: .value)
        case .mood(let moods): try container.encode(moods.ordered, forKey: .value)
        case .energy(let level): try container.encode(level, forKey: .value)
        case .sleep(let quality): try container.encode(quality, forKey: .value)
        case .physicalActivity(let activity): try container.encode(activity.ordered, forKey: .value)
        case .discharge(let discharge): try container.encode(discharge.ordered, forKey: .value)
        case .digestion(let digestion): try container.encode(digestion.ordered, forKey: .value)
        case .sexDrive(let level): try container.encode(level, forKey: .value)
        case .sexualActivity(let activity):
            try container.encode(JSONSexualActivity(happened: activity.happened ? nil : false,
                                                    choices: activity.choices.ordered,
                                                    tags: activity.tags.sorted()), forKey: .value)
        case .pregnancyTest(let result): try container.encode(result, forKey: .value)
        case .medication(let items): try container.encode(ExportCodec.ordered(items), forKey: .value)
        }
    }

    /// The choices of a several-choice tracker, from an array of raw values.
    private static func choices<Option: SeveralChoiceOption & Decodable>(
        _ type: Option.Type, _ container: KeyedDecodingContainer<CodingKeys>
    ) throws -> Set<Option> {
        Set(try container.decode([Option].self, forKey: .value))
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        date = try container.decode(String.self, forKey: .date)
        let tracker = try container.decode(BuiltinTracker.self, forKey: .tracker)
        switch tracker {
        case .flow, .notes:
            throw ExportCodecError.misplacedTrackerValue(tracker)
        case .pain: value = .pain(try container.decode(PainLevel.self, forKey: .value))
        case .symptoms: value = .symptoms(try Self.choices(Symptom.self, container))
        case .mood: value = .mood(try Self.choices(Mood.self, container))
        case .energy: value = .energy(try container.decode(EnergyLevel.self, forKey: .value))
        case .sleep: value = .sleep(try container.decode(SleepQuality.self, forKey: .value))
        case .physicalActivity: value = .physicalActivity(try Self.choices(PhysicalActivity.self, container))
        case .discharge: value = .discharge(try Self.choices(Discharge.self, container))
        case .digestion: value = .digestion(try Self.choices(Digestion.self, container))
        case .sexDrive: value = .sexDrive(try container.decode(SexDriveLevel.self, forKey: .value))
        case .sexualActivity:
            let activity = try container.decode(JSONSexualActivity.self, forKey: .value)
            let choices = Set(activity.choices ?? [])
            if activity.happened == false {
                guard activity.tags.isEmpty, choices.isEmpty else {
                    throw DecodingError.dataCorruptedError(
                        forKey: .value, in: container,
                        debugDescription: "A \"No\" for sexual activity has no choices and no tags")
                }
                value = .sexualActivity(.no)
            } else {
                value = .sexualActivity(SexualActivity(choices: choices, tags: Set(activity.tags)))
            }
        case .pregnancyTest: value = .pregnancyTest(try container.decode(PregnancyTestResult.self, forKey: .value))
        case .medication: value = .medication(Set(try container.decode([MedicationItem].self, forKey: .value)))
        }
    }
}

// MARK: - CSV

/// The columns of a CSV export, in file order. The raw values are the header names.
enum CSVColumn: String, CaseIterable, Sendable {
    case record, date, bleed, flow, bleedOrigin, pain, symptoms, mood, energy, sleep, physicalActivity
    case discharge, digestion, sexDrive, sexualActivity, sexualActivityChoices, sexualActivityTags
    case pregnancyTest, medication, notes, noteShareable, medicationIds, noteIds
    case key, value
}

/// What a CSV row holds, from its `record` column.
enum CSVRecord: String, CaseIterable, Sendable {
    case version, day, tracker, medication, pause, setting, circle
}

extension ExportCodec {
    /// One field, quoted per RFC 4180 when it contains a comma, a double quote, CR or LF.
    static func csvField(_ field: String) -> String {
        let needsQuotes = field.unicodeScalars.contains { $0 == "," || $0 == "\"" || $0 == "\r" || $0 == "\n" }
        guard needsQuotes else { return field }
        var quoted = String.UnicodeScalarView()
        quoted.append("\"")
        for scalar in field.unicodeScalars {
            if scalar == "\"" { quoted.append("\"") }
            quoted.append(scalar)
        }
        quoted.append("\"")
        return String(quoted)
    }

    /// Items joined by ";", with "\" written as "\\", ";" as "\;" and an empty item as "\e".
    static func csvList(_ items: [String]) -> String {
        var cell = String.UnicodeScalarView()
        for (index, item) in items.enumerated() {
            if index > 0 { cell.append(";") }
            if item.isEmpty {
                cell.append("\\")
                cell.append("e")
                continue
            }
            for scalar in item.unicodeScalars {
                if scalar == "\\" || scalar == ";" { cell.append("\\") }
                cell.append(scalar)
            }
        }
        return String(cell)
    }

    private static func csvDayRow(_ day: LocalDay, _ entry: DayEntry) -> [CSVColumn: String] {
        var row: [CSVColumn: String] = [.record: CSVRecord.day.rawValue, .date: ExportDate.string(day)]
        if let bleed = entry.bleed {
            row[.bleed] = yesNo(true)
            row[.flow] = bleed.flow?.rawValue
            row[.bleedOrigin] = bleed.origin.rawValue
        }
        row[.pain] = entry.pain?.rawValue
        row[.symptoms] = csvList(entry.symptoms.ordered.map(\.rawValue))
        row[.mood] = csvList(entry.mood.ordered.map(\.rawValue))
        row[.energy] = entry.energy?.rawValue
        row[.sleep] = entry.sleep?.rawValue
        row[.physicalActivity] = csvList(entry.physicalActivity.ordered.map(\.rawValue))
        row[.discharge] = csvList(entry.discharge.ordered.map(\.rawValue))
        row[.digestion] = csvList(entry.digestion.ordered.map(\.rawValue))
        row[.sexDrive] = entry.sexDrive?.rawValue
        if let activity = entry.sexualActivity {
            row[.sexualActivity] = yesNo(activity.happened)
            row[.sexualActivityChoices] = csvList(activity.choices.ordered.map(\.rawValue))
            row[.sexualActivityTags] = csvList(activity.tags.sorted())
        }
        row[.pregnancyTest] = entry.pregnancyTest?.rawValue
        let items = ordered(entry.medicationsTaken)
        row[.medication] = csvList(items.map(\.name))
        row[.medicationIds] = csvList(items.map(\.id.uuidString))
        row[.notes] = csvList(entry.notes.map(\.text))
        row[.noteShareable] = csvList(entry.notes.map { yesNo($0.shareable) })
        row[.noteIds] = csvList(entry.notes.map(\.id.uuidString))
        return row
    }

    private static func csvKeyValueRow(_ record: CSVRecord, _ key: String, _ value: String) -> [CSVColumn: String] {
        [.record: record.rawValue, .key: key, .value: value]
    }

    /// The `setting` rows in their fixed order. A setting that is not set has no row.
    private static func csvSettings(_ settings: ExportSettings) -> [(name: String, value: String)] {
        let reminders = settings.reminders
        var rows: [(String, String?)] = [
            ("periodWord", settings.periodWord),
            ("name", settings.name),
            ("pronouns", settings.pronouns),
            ("themeId", settings.themeId),
            ("typicalCycleLength", settings.typicalCycleLength.map(String.init)),
            ("appLockEnabled", yesNo(settings.appLockEnabled)),
            ("biometricsEnabled", yesNo(settings.biometricsEnabled)),
            ("reminders.notificationsEnabled", yesNo(reminders.notificationsEnabled)),
            ("reminders.daysAhead", String(reminders.daysAhead)),
        ]
        for kind in ReminderKind.allCases {
            let config = reminders[kind]
            let time = zeroPadded(config.time.hour, width: 2) + ":" + zeroPadded(config.time.minute, width: 2)
            rows.append(("reminders.\(kind.rawValue).isOn", yesNo(config.isOn)))
            rows.append(("reminders.\(kind.rawValue).time", time))
            rows.append(("reminders.\(kind.rawValue).customText", config.customText))
        }
        return rows.compactMap { name, value in value.map { (name, $0) } }
    }
}

// MARK: - CSV decoding

extension ExportCodec {
    /// The items of a list cell written by `csvList`, or nil when `csvList` cannot have
    /// written the cell. An empty cell is an empty list.
    static func csvListItems(_ cell: String) -> [String]? {
        guard !cell.isEmpty else { return [] }
        var items: [String] = []
        var item = String.UnicodeScalarView()
        var isEmptyItem = false
        var scalars = cell.unicodeScalars.makeIterator()
        while let scalar = scalars.next() {
            switch scalar {
            case ";":
                guard let finished = csvListItem(item, isEmptyItem: isEmptyItem) else { return nil }
                items.append(finished)
                item = String.UnicodeScalarView()
                isEmptyItem = false
            case "\\":
                guard !isEmptyItem, let escaped = scalars.next() else { return nil }
                switch escaped {
                case "\\", ";":
                    item.append(escaped)
                case "e":
                    guard item.isEmpty else { return nil }
                    isEmptyItem = true
                default:
                    return nil
                }
            default:
                guard !isEmptyItem else { return nil }
                item.append(scalar)
            }
        }
        guard let last = csvListItem(item, isEmptyItem: isEmptyItem) else { return nil }
        items.append(last)
        return items
    }

    /// An item that ended at ";" or at the end of the cell. Only "\e" stands for an
    /// empty item; an item with nothing in it at all is not something `csvList` writes.
    private static func csvListItem(_ item: String.UnicodeScalarView, isEmptyItem: Bool) -> String? {
        if isEmptyItem { return "" }
        return item.isEmpty ? nil : String(item)
    }

    /// "HH:MM" with two digits each, 00:00 to 23:59, as `encodeCSV` writes reminder times.
    static func csvTimeOfDay(_ text: String) -> TimeOfDay? {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2,
              parts.allSatisfy({ $0.unicodeScalars.count == 2 && $0.unicodeScalars.allSatisfy { ("0"..."9").contains($0) } }),
              let hour = Int(parts[0]), let minute = Int(parts[1]),
              (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        return TimeOfDay(hour: hour, minute: minute)
    }

    /// Checks the version row before anything else, as `decodeJSON` does. The version is
    /// found through the header's `record` and `value` columns, wherever they are.
    private static func checkCSVVersion(header: [String], versionRow: [String]) throws {
        guard let recordIndex = header.firstIndex(of: CSVColumn.record.rawValue),
              let valueIndex = header.firstIndex(of: CSVColumn.value.rawValue),
              recordIndex < versionRow.count, valueIndex < versionRow.count,
              versionRow[recordIndex] == CSVRecord.version.rawValue,
              !versionRow[valueIndex].isEmpty else {
            throw ExportCodecError.missingVersion
        }
        let text = versionRow[valueIndex]
        guard let version = Int(text) else {
            throw ExportCodecError.invalidValue(row: 2, column: CSVColumn.value.rawValue, value: text)
        }
        guard version == currentVersion else { throw ExportCodecError.unsupportedVersion(version) }
    }
}

/// Splits CSV text into records per RFC 4180, one Unicode scalar at a time.
struct CSVReader {
    private static let quote: Unicode.Scalar = "\""
    private static let comma: Unicode.Scalar = ","
    private static let carriageReturn: Unicode.Scalar = "\r"
    private static let lineFeed: Unicode.Scalar = "\n"
    private static let byteOrderMark: Unicode.Scalar = "\u{FEFF}"

    private let scalars: String.UnicodeScalarView
    private var position: String.UnicodeScalarView.Index
    /// The number of the record `next()` returned last, counting from 1.
    private(set) var row = 0

    init(_ text: String) {
        scalars = text.unicodeScalars
        position = scalars.startIndex
        if peek() == Self.byteOrderMark { advance() }
    }

    /// The fields of the next record, or nil at the end of the text. A line ending at
    /// the very end of the text closes the last record; it does not start another one.
    mutating func next() throws -> [String]? {
        guard position < scalars.endIndex else { return nil }
        row += 1
        var fields: [String] = []
        while true {
            let (field, endsRecord) = try readField()
            fields.append(field)
            if endsRecord { return fields }
        }
    }

    /// One field and the comma or line ending after it. `endsRecord` is true when a
    /// line ending or the end of the text follows the field.
    private mutating func readField() throws -> (text: String, endsRecord: Bool) {
        var text = String.UnicodeScalarView()
        guard peek() == Self.quote else {
            while true {
                if let endsRecord = try readSeparator() { return (String(text), endsRecord) }
                guard let scalar = peek(), scalar != Self.quote else { throw ExportCodecError.strayQuote(row: row) }
                text.append(scalar)
                advance()
            }
        }
        advance()
        while true {
            guard let scalar = peek() else { throw ExportCodecError.unterminatedQuote(row: row) }
            advance()
            if scalar == Self.quote {
                guard peek() == Self.quote else { break }
                advance()
            }
            text.append(scalar)
        }
        guard let endsRecord = try readSeparator() else { throw ExportCodecError.strayQuote(row: row) }
        return (String(text), endsRecord)
    }

    /// At a comma, a line ending or the end of the text, moves past it and says whether
    /// the record ends there. nil at any other scalar, which is left unread.
    private mutating func readSeparator() throws -> Bool? {
        guard let scalar = peek() else { return true }
        switch scalar {
        case Self.comma:
            advance()
            return false
        case Self.lineFeed:
            advance()
            return true
        case Self.carriageReturn:
            advance()
            guard peek() == Self.lineFeed else {
                throw ExportCodecError.malformed("Row \(row) has a carriage return outside quotes with no line feed after it.")
            }
            advance()
            return true
        default:
            return nil
        }
    }

    private func peek() -> Unicode.Scalar? {
        position < scalars.endIndex ? scalars[position] : nil
    }

    private mutating func advance() {
        scalars.formIndex(after: &position)
    }
}

/// One CSV record with exactly the 25 columns, and the checks that turn its cells into
/// values. Every error names this row.
private struct CSVRow {
    /// The cells a day row may use.
    static let dayColumns: Set<CSVColumn> = Set(CSVColumn.allCases).subtracting([.key, .value])
    /// The cells every other row kind except `version` uses.
    static let keyValueColumns: Set<CSVColumn> = [.record, .key, .value]

    let number: Int
    private let cells: [CSVColumn: String]

    init(number: Int, fields: [String]) throws {
        guard fields.count == CSVColumn.allCases.count else {
            throw ExportCodecError.wrongColumnCount(row: number, count: fields.count)
        }
        self.number = number
        cells = Dictionary(uniqueKeysWithValues: zip(CSVColumn.allCases, fields))
    }

    subscript(column: CSVColumn) -> String { cells[column] ?? "" }

    func invalid(_ column: CSVColumn, _ value: String) -> ExportCodecError {
        .invalidValue(row: number, column: column.rawValue, value: value)
    }

    /// Every cell outside `used` must be empty.
    func requireEmpty(except used: Set<CSVColumn>) throws {
        try requireEmpty(CSVColumn.allCases.filter { !used.contains($0) })
    }

    func requireEmpty(_ columns: [CSVColumn]) throws {
        for column in columns where !self[column].isEmpty {
            throw invalid(column, self[column])
        }
    }

    /// "yes" or "no".
    func flag(_ column: CSVColumn, _ text: String) throws -> Bool {
        switch text {
        case ExportCodec.yesNo(true): return true
        case ExportCodec.yesNo(false): return false
        default: throw invalid(column, text)
        }
    }

    func flag(_ column: CSVColumn) throws -> Bool {
        try flag(column, self[column])
    }

    /// "yes", or empty for nothing logged.
    func isMarked(_ column: CSVColumn) throws -> Bool {
        let text = self[column]
        guard text.isEmpty || text == ExportCodec.yesNo(true) else { throw invalid(column, text) }
        return !text.isEmpty
    }

    /// The option whose raw value is `text`.
    func option<Option: RawRepresentable>(_ column: CSVColumn, _ text: String) throws -> Option
    where Option.RawValue == String {
        guard let option = Option(rawValue: text) else { throw invalid(column, text) }
        return option
    }

    /// The option in the cell, or nil when the cell is empty.
    func option<Option: RawRepresentable>(_ column: CSVColumn) throws -> Option?
    where Option.RawValue == String {
        let text = self[column]
        guard !text.isEmpty else { return nil }
        return try option(column, text) as Option
    }

    func list(_ column: CSVColumn) throws -> [String] {
        guard let items = ExportCodec.csvListItems(self[column]) else {
            throw ExportCodecError.invalidList(row: number, column: column.rawValue)
        }
        return items
    }

    /// The choices of a several-choice tracker: a list of raw values, empty for none.
    func choices<Option: SeveralChoiceOption & RawRepresentable>(_ column: CSVColumn) throws -> Set<Option>
    where Option.RawValue == String {
        Set(try list(column).map { try option(column, $0) as Option })
    }

    func uuid(_ column: CSVColumn, _ text: String) throws -> UUID {
        guard let id = UUID(uuidString: text) else { throw invalid(column, text) }
        return id
    }

    func integer(_ column: CSVColumn) throws -> Int {
        guard let value = Int(self[column]) else { throw invalid(column, self[column]) }
        return value
    }

    func timeOfDay(_ column: CSVColumn) throws -> TimeOfDay {
        guard let time = ExportCodec.csvTimeOfDay(self[column]) else { throw invalid(column, self[column]) }
        return time
    }

    func date(_ column: CSVColumn) throws -> LocalDay {
        try ExportDate.parse(self[column])
    }

    func mismatchedLists(_ columns: [CSVColumn]) -> ExportCodecError {
        .mismatchedLists(row: number, columns: columns.map(\.rawValue))
    }
}

/// Collects the rows after the version row into an `ExportBundle`.
private struct CSVBundleBuilder {
    private var days: [LocalDay: DayEntry] = [:]
    private var trackersSeen: Set<BuiltinTracker> = []
    private var trackersEnabled: Set<BuiltinTracker> = []
    private var medications: [MedicationItem] = []
    private var pauses: [PauseSpan] = []
    private var settings = ExportSettings()
    private var settingsSeen: Set<String> = []
    private var circle: [ExportCircleMember] = []

    mutating func read(_ row: CSVRow) throws {
        guard let kind = CSVRecord(rawValue: row[.record]) else {
            throw ExportCodecError.unknownRecord(row: row.number, kind: row[.record])
        }
        try row.requireEmpty(except: kind == .day ? CSVRow.dayColumns : CSVRow.keyValueColumns)
        switch kind {
        case .version:
            throw ExportCodecError.malformed("Row \(row.number) is a second version row.")
        case .day:
            try readDay(row)
        case .tracker:
            let tracker: BuiltinTracker = try row.option(.key, row[.key])
            guard trackersSeen.insert(tracker).inserted else { throw ExportCodecError.duplicateTracker(tracker) }
            if try row.flag(.value) { trackersEnabled.insert(tracker) }
        case .medication:
            medications.append(MedicationItem(id: try row.uuid(.key, row[.key]), name: row[.value]))
        case .pause:
            let from = try row.date(.key)
            let to: LocalDay? = try row[.value].isEmpty ? nil : row.date(.value)
            pauses.append(PauseSpan(from: from, to: to))
        case .setting:
            try readSetting(row)
        case .circle:
            let categories: [ShareCategory] = try row.list(.value).map { try row.option(.value, $0) }
            circle.append(ExportCircleMember(label: row[.key], categories: Set(categories)))
        }
    }

    func bundle(requiredSettings: [String]) throws -> ExportBundle {
        if let missing = requiredSettings.first(where: { !settingsSeen.contains($0) }) {
            throw ExportCodecError.missingSetting(missing)
        }
        return ExportBundle(
            days: days,
            trackers: TrackerSettings(enabled: trackersEnabled),
            medications: medications,
            pauses: pauses,
            settings: settings,
            circle: circle
        )
    }

    private mutating func readDay(_ row: CSVRow) throws {
        let date = row[.date]
        let day = try row.date(.date)
        guard days[day] == nil else { throw ExportCodecError.duplicateDay(date) }

        var entry = DayEntry()
        if try row.isMarked(.bleed) {
            entry.bleed = Bleed(flow: try row.option(.flow), origin: try row.option(.bleedOrigin, row[.bleedOrigin]))
        } else {
            try row.requireEmpty([.flow, .bleedOrigin])
        }
        entry.pain = try row.option(.pain)
        entry.symptoms = try row.choices(.symptoms)
        entry.mood = try row.choices(.mood)
        entry.energy = try row.option(.energy)
        entry.sleep = try row.option(.sleep)
        entry.physicalActivity = try row.choices(.physicalActivity)
        entry.discharge = try row.choices(.discharge)
        entry.digestion = try row.choices(.digestion)
        entry.sexDrive = try row.option(.sexDrive)
        switch row[.sexualActivity] {
        case "":
            try row.requireEmpty([.sexualActivityChoices, .sexualActivityTags])
        case ExportCodec.yesNo(false):
            // "No": it didn't happen, so there are no choices and no tags.
            try row.requireEmpty([.sexualActivityChoices, .sexualActivityTags])
            entry.sexualActivity = .no
        default:
            _ = try row.flag(.sexualActivity)
            entry.sexualActivity = SexualActivity(choices: try row.choices(.sexualActivityChoices),
                                                  tags: Set(try row.list(.sexualActivityTags)))
        }
        entry.pregnancyTest = try row.option(.pregnancyTest)

        let names = try row.list(.medication)
        let ids = try row.list(.medicationIds)
        guard names.count == ids.count else { throw row.mismatchedLists([.medication, .medicationIds]) }
        let taken = try zip(ids, names).map { id, name in MedicationItem(id: try row.uuid(.medicationIds, id), name: name) }
        entry.medicationsTaken = Set(taken)

        let texts = try row.list(.notes)
        let shareable = try row.list(.noteShareable)
        let noteIds = try row.list(.noteIds)
        guard texts.count == shareable.count, texts.count == noteIds.count else {
            throw row.mismatchedLists([.notes, .noteShareable, .noteIds])
        }
        entry.notes = try texts.indices.map { index in
            Note(id: try row.uuid(.noteIds, noteIds[index]), text: texts[index],
                 shareable: try row.flag(.noteShareable, shareable[index]))
        }

        days[day] = entry
    }

    /// The names are the ones `ExportCodec.csvSettings` writes.
    private mutating func readSetting(_ row: CSVRow) throws {
        let name = row[.key]
        let value = row[.value]
        guard !settingsSeen.contains(name) else { throw ExportCodecError.duplicateSetting(name) }
        switch name {
        case "periodWord": settings.periodWord = value
        case "name": settings.name = value
        case "pronouns": settings.pronouns = value
        case "themeId": settings.themeId = value
        case "typicalCycleLength": settings.typicalCycleLength = try row.integer(.value)
        case "appLockEnabled": settings.appLockEnabled = try row.flag(.value)
        case "biometricsEnabled": settings.biometricsEnabled = try row.flag(.value)
        case "reminders.notificationsEnabled": settings.reminders.notificationsEnabled = try row.flag(.value)
        case "reminders.daysAhead": settings.reminders.daysAhead = try row.integer(.value)
        default:
            let parts = name.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count == 3, parts[0] == "reminders", let kind = ReminderKind(rawValue: String(parts[1])) else {
                throw ExportCodecError.unknownSetting(name)
            }
            switch parts[2] {
            case "isOn": settings.reminders[kind].isOn = try row.flag(.value)
            case "time": settings.reminders[kind].time = try row.timeOfDay(.value)
            case "customText": settings.reminders[kind].customText = value
            default: throw ExportCodecError.unknownSetting(name)
            }
        }
        settingsSeen.insert(name)
    }
}

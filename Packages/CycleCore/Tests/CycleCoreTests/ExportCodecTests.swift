// Unit tests for ExportCodec (task 4.18; Req 9.6). The round-trip property test
// (design Property 32) is task 11.2, after CSV decoding (task 11.1).
import Foundation
import XCTest
@testable import CycleCore

final class ExportCodecTests: XCTestCase {
    // MARK: - JSON

    func testJSONRoundTripsEveryField() throws {
        let bundle = richBundle()
        let decoded = try ExportCodec.decodeJSON(ExportCodec.encodeJSON(bundle))
        XCTAssertEqual(decoded, bundle)

        // String equality ignores normalisation, so also compare the exact scalars of
        // text with CRLF, emoji with a variation selector and accented letters.
        let original = try XCTUnwrap(bundle.days[day(2026, 11, 1)])
        let roundTripped = try XCTUnwrap(decoded.days[day(2026, 11, 1)])
        XCTAssertEqual(roundTripped.notes.map(scalars), original.notes.map(scalars))
        XCTAssertEqual(Set(roundTripped.sexualActivity?.tags.map(scalars) ?? []),
                       Set(original.sexualActivity?.tags.map(scalars) ?? []))
    }

    func testJSONLayoutFollowsTheExportSchema() throws {
        let object = try jsonObject(ExportCodec.encodeJSON(richBundle()))
        XCTAssertEqual(Set(object.keys), ["version", "days", "trackers", "trackerValues", "medications",
                                          "notes", "pauses", "settings", "circle"])
        XCTAssertEqual(object["version"] as? Int, 2)

        let days = try XCTUnwrap(object["days"] as? [[String: Any]])
        XCTAssertEqual(days.map { $0["date"] as? String },
                       ["1999-12-31", "2026-11-01", "2026-11-02", "2026-11-03", "2026-11-05"])
        XCTAssertEqual(days[0]["bleed"] as? [String: String], ["flow": "spotting", "origin": "onboarding"])
        XCTAssertEqual(days[2]["bleed"] as? [String: String], ["origin": "user"])
        XCTAssertNil(days[3]["bleed"])

        let trackers = try XCTUnwrap(object["trackers"] as? [[String: Any]])
        XCTAssertEqual(trackers.map { $0["tracker"] as? String }, BuiltinTracker.allCases.map(\.rawValue))
        XCTAssertEqual(trackers.map { $0["enabled"] as? Bool },
                       BuiltinTracker.allCases.map { [.flow, .pain, .sexualActivity, .notes].contains($0) })

        let values = try XCTUnwrap(object["trackerValues"] as? [[String: Any]])
        let first = values.filter { $0["date"] as? String == "2026-11-01" }
        XCTAssertEqual(first.map { $0["tracker"] as? String },
                       ["pain", "symptoms", "mood", "energy", "sleep", "physicalActivity", "discharge", "digestion",
                        "sexDrive", "sexualActivity", "pregnancyTest", "medication"])
        XCTAssertEqual(first[0]["value"] as? String, "strong")
        XCTAssertEqual(first[1]["value"] as? [String], ["cramps", "noSymptoms"], "declaration order")
        XCTAssertEqual(first[2]["value"] as? [String], ["low", "irritable"])
        XCTAssertEqual(first[5]["value"] as? [String], ["running", "yogaOrStretching"])
        XCTAssertEqual(first[6]["value"] as? [String], ["none"], "discharge is a list")
        XCTAssertEqual(first[7]["value"] as? [String], ["gas", "allNormal"])
        XCTAssertEqual((first[9]["value"] as? [String: [String]])?["choices"], ["partnered", "noOrgasm"])
        XCTAssertEqual((first[9]["value"] as? [String: [String]])?["tags"], ["", "after, \"late\"", "🌶️"])
        XCTAssertEqual(first[10]["value"] as? String, "unclear")
        XCTAssertEqual((first[11]["value"] as? [[String: String]])?.map { $0["name"] }, ["Ibuprofen, 200 mg", "The \"pill\""])
        XCTAssertEqual(values.filter { $0["date"] as? String == "2026-11-05" }.map { $0["value"] as? [String: [String]] },
                       [["choices": [], "tags": []]])

        let notes = try XCTUnwrap(object["notes"] as? [[String: Any]])
        XCTAssertEqual(notes.map { $0["date"] as? String }, ["2026-11-01", "2026-11-01", "2026-11-05"])
        XCTAssertEqual(notes.map { $0["shareable"] as? Bool }, [false, true, false])

        XCTAssertEqual(object["pauses"] as? [[String: String]],
                       [["from": "2025-01-01", "to": "2025-03-01"], ["from": "2026-12-01"]])
        XCTAssertEqual((object["medications"] as? [[String: String]])?.map { $0["name"] },
                       ["Iron 💊", "Ibuprofen, 200 mg", "The \"pill\""])

        // Settings hold exactly these keys: nothing secret can slip in unnoticed.
        let settings = try XCTUnwrap(object["settings"] as? [String: Any])
        XCTAssertEqual(Set(settings.keys), ["periodWord", "name", "pronouns", "themeId", "typicalCycleLength",
                                            "reminders", "appLockEnabled", "biometricsEnabled"])

        let circle = try XCTUnwrap(object["circle"] as? [[String: Any]])
        XCTAssertEqual(circle.map { $0["label"] as? String }, ["Sam, my \"person\" 💜", "Robin"])
        XCTAssertEqual(circle.map { $0["categories"] as? [String] }, [["bleedDays", "notes"], []])
    }

    func testJSONRejectsOtherVersions() throws {
        // The version is read first, so a newer file with another shape still gets this error.
        XCTAssertEqual(ExportCodec.currentVersion, 2)
        assertDecodeFails(#"{"version": 3, "days": "a newer shape"}"#, with: .unsupportedVersion(3))
        assertDecodeFails(#"{"version": 0}"#, with: .unsupportedVersion(0))
        // Version 1, from before step 25e: the app has no import, so it isn't read.
        assertDecodeFails(#"{"version": 1, "days": []}"#, with: .unsupportedVersion(1))
        assertDecodeFails(#"{"days": []}"#, with: .missingVersion)

        var object = try jsonObject(ExportCodec.encodeJSON(richBundle()))
        object["version"] = 3
        assertDecodeFails(try JSONSerialization.data(withJSONObject: object), with: .unsupportedVersion(3))
    }

    func testJSONRejectsBrokenFiles() throws {
        XCTAssertThrowsError(try ExportCodec.decodeJSON(Data("not json".utf8))) { error in
            guard case .malformed = error as? ExportCodecError else { return XCTFail("got \(error)") }
        }

        let empty = try jsonObject(ExportCodec.encodeJSON(ExportBundle()))
        func emptyExport(setting key: String, to value: Any) throws -> Data {
            var object = empty
            object[key] = value
            return try JSONSerialization.data(withJSONObject: object)
        }
        assertDecodeFails(try emptyExport(setting: "days", to: [["date": "2026-02-30"]]),
                          with: .invalidDate("2026-02-30"))
        assertDecodeFails(try emptyExport(setting: "days", to: [["date": "2026-11-01"], ["date": "2026-11-01"]]),
                          with: .duplicateDay("2026-11-01"))
        assertDecodeFails(try emptyExport(setting: "trackerValues",
                                          to: [["date": "2026-11-01", "tracker": "flow", "value": "light"]]),
                          with: .misplacedTrackerValue(.flow))
        assertDecodeFails(try emptyExport(setting: "trackerValues",
                                          to: [["date": "2026-11-01", "tracker": "pain", "value": "mild"],
                                               ["date": "2026-11-01", "tracker": "pain", "value": "strong"]]),
                          with: .duplicateTrackerValue(date: "2026-11-01", tracker: .pain))
        XCTAssertThrowsError(try ExportCodec.decodeJSON(
            emptyExport(setting: "trackerValues", to: [["date": "2026-11-01", "tracker": "pain", "value": "agony"]])
        )) { error in
            guard case .malformed(let detail) = error as? ExportCodecError else { return XCTFail("got \(error)") }
            XCTAssertTrue(detail.hasPrefix("trackerValues.0.value"), detail)
        }
    }

    func testDatesAreISOCalendarDates() {
        let cases: [(LocalDay, String)] = [
            (0, "2000-01-01"), (-1, "1999-12-31"), (day(2028, 2, 29), "2028-02-29"),
            (day(1, 1, 1), "0001-01-01"), (day(-1, 12, 31), "-0001-12-31"), (day(10_000, 1, 1), "+10000-01-01"),
        ]
        for (localDay, text) in cases {
            XCTAssertEqual(ExportDate.string(localDay), text)
            XCTAssertEqual(ExportDate.day(from: text), localDay, text)
        }
        for bad in ["2026-02-29", "2026-13-01", "2026-1-01", "26-01-01", "2026-01-01T00:00", "", "２０２６-01-01"] {
            XCTAssertNil(ExportDate.day(from: bad), bad)
        }
    }

    // MARK: - Sexual activity "No" (step 25c)

    /// A "No" is `{"happened": false, "tags": []}` in JSON and "no" in CSV, and
    /// both read back as a No. A yes keeps the form it had before "No" existed.
    func testANoForSexualActivityRoundTripsInJSONAndCSV() throws {
        let bundle = ExportBundle(days: [
            day(2026, 11, 1): DayEntry(sexualActivity: .no),
            day(2026, 11, 2): DayEntry(sexualActivity: SexualActivity(tags: ["a"])),
            day(2026, 11, 3): DayEntry(sexualActivity: SexualActivity()),
        ])

        let json = try ExportCodec.encodeJSON(bundle)
        XCTAssertEqual(try ExportCodec.decodeJSON(json), bundle)
        let values = try XCTUnwrap(try jsonObject(json)["trackerValues"] as? [[String: Any]])
        let byDate = Dictionary(uniqueKeysWithValues: values.compactMap { value -> (String, [String: Any])? in
            guard let date = value["date"] as? String, let body = value["value"] as? [String: Any] else { return nil }
            return (date, body)
        })
        XCTAssertEqual(byDate["2026-11-01"]?["happened"] as? Bool, false)
        XCTAssertEqual(byDate["2026-11-01"]?["tags"] as? [String], [])
        XCTAssertNil(byDate["2026-11-02"]?["happened"], "a yes is written as before")
        XCTAssertEqual(byDate["2026-11-02"]?["tags"] as? [String], ["a"])
        XCTAssertNil(byDate["2026-11-03"]?["happened"])

        let csv = ExportCodec.encodeCSV(bundle)
        let lines = csv.components(separatedBy: "\r\n")
        XCTAssertEqual(lines[2], "day,2026-11-01" + commas(13) + "no" + commas(10))
        XCTAssertEqual(lines[3], "day,2026-11-02" + commas(13) + "yes,,a" + commas(8))
        XCTAssertEqual(lines[4], "day,2026-11-03" + commas(13) + "yes" + commas(10))
        XCTAssertEqual(try ExportCodec.decodeCSV(csv), bundle)
    }

    // MARK: - The trackers added at step 25e

    /// Every new tracker, discharge as a list and the sexual activity choices
    /// round-trip in both formats, the pregnancy test included: the export is
    /// the user's own file.
    func testTheNewTrackersRoundTripInJSONAndCSV() throws {
        let bundle = ExportBundle(days: [
            day(2026, 11, 1): DayEntry(symptoms: [.brainFog, .acne], physicalActivity: [.restDay],
                                       discharge: [.unusualSmell, .clumpy], digestion: [.lossOfAppetite, .nausea],
                                       sexualActivity: SexualActivity(choices: [.toys, .touch, .anal, .oral]),
                                       pregnancyTest: .positive),
            day(2026, 11, 2): DayEntry(discharge: [.noDischarge], pregnancyTest: .negative),
        ], trackers: TrackerSettings(enabled: Set(BuiltinTracker.allCases)))
        XCTAssertEqual(try ExportCodec.decodeJSON(try ExportCodec.encodeJSON(bundle)), bundle)
        let csv = ExportCodec.encodeCSV(bundle)
        XCTAssertEqual(try ExportCodec.decodeCSV(csv), bundle)
        let lines = csv.components(separatedBy: "\r\n")
        XCTAssertEqual(lines[2], "day,2026-11-01,,,,,acne;brainFog,,,,restDay,clumpy;unusualSmell,nausea;lossOfAppetite,,"
            + "yes,oral;anal;touch;toys,,positive" + commas(7))
        XCTAssertEqual(lines[3], "day,2026-11-02" + commas(10) + "none" + commas(6) + "negative" + commas(7))
        XCTAssertEqual(Array(lines[4...17]), BuiltinTracker.allCases.map { "tracker" + commas(23) + "\($0.rawValue),yes" })
    }

    /// A JSON "No" with tags is refused: a No has none.
    func testAJSONNoWithTagsIsRefused() throws {
        let bundle = ExportBundle(days: [day(2026, 11, 2): DayEntry(sexualActivity: SexualActivity(tags: ["a"]))])
        var object = try jsonObject(try ExportCodec.encodeJSON(bundle))
        var values = try XCTUnwrap(object["trackerValues"] as? [[String: Any]])
        let index = try XCTUnwrap(values.firstIndex { $0["tracker"] as? String == "sexualActivity" })
        var body = try XCTUnwrap(values[index]["value"] as? [String: Any])
        body["happened"] = false
        values[index]["value"] = body
        object["trackerValues"] = values
        let edited = try JSONSerialization.data(withJSONObject: object)
        XCTAssertThrowsError(try ExportCodec.decodeJSON(edited))

        body["tags"] = [String]()
        values[index]["value"] = body
        object["trackerValues"] = values
        let no = try ExportCodec.decodeJSON(try JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(no.days[day(2026, 11, 2)]?.sexualActivity, .no)
    }

    // MARK: - CSV

    func testCSVHasAHeaderAndOneRowPerDayWithAColumnPerTracker() {
        let bundle = ExportBundle(days: [
            day(2026, 11, 1): DayEntry(
                bleed: Bleed(flow: .medium), pain: .mild, symptoms: [.headache, .cramps], mood: [.low, .calm],
                energy: .okay, sleep: .good, physicalActivity: [.running], discharge: [.creamy, .sticky],
                digestion: [.gas], sexDrive: .high, sexualActivity: SexualActivity(choices: [.toys, .solo], tags: ["b", "a"]),
                pregnancyTest: .negative,
                medicationsTaken: [MedicationItem(id: uuid(2), name: "Pill"), MedicationItem(id: uuid(1), name: "Ibuprofen")],
                notes: [Note(id: uuid(10), text: "Tired"), Note(id: uuid(11), text: "Better", shareable: true)]
            ),
            day(2026, 10, 30): DayEntry(bleed: Bleed(origin: .onboarding)),
            day(2026, 11, 2): DayEntry(),
        ])
        let lines = ExportCodec.encodeCSV(bundle).components(separatedBy: "\r\n")

        XCTAssertEqual(lines[0], "record,date,bleed,flow,bleedOrigin,pain,symptoms,mood,energy,sleep,physicalActivity,"
            + "discharge,digestion,sexDrive,sexualActivity,sexualActivityChoices,sexualActivityTags,pregnancyTest,"
            + "medication,notes,noteShareable,medicationIds,noteIds,key,value")
        XCTAssertEqual(lines[0], CSVColumn.allCases.map(\.rawValue).joined(separator: ","))
        XCTAssertEqual(lines[1], "version" + commas(24) + "2")
        XCTAssertEqual(lines[2], "day,2026-10-30,yes,,onboarding" + commas(20))
        XCTAssertEqual(lines[3], "day,2026-11-01,yes,medium,user,mild,cramps;headache,calm;low,okay,good,running,"
            + "sticky;creamy,gas,high,yes,solo;toys,a;b,negative,"
            + "Ibuprofen;Pill,Tired;Better,no;yes,\(uuid(1).uuidString);\(uuid(2).uuidString),"
            + "\(uuid(10).uuidString);\(uuid(11).uuidString),,")
        XCTAssertEqual(lines[4], "day,2026-11-02" + commas(23))
        XCTAssertEqual(lines[5], "tracker" + commas(23) + "flow,yes")
        XCTAssertEqual(lines.last, "", "the last record ends with CRLF")
    }

    func testCSVListsTrackersMedicationsPausesSettingsAndCircle() {
        var reminders = ReminderSettings()
        reminders.dailyLog.customText = "Check in"
        let bundle = ExportBundle(
            trackers: TrackerSettings(enabled: [.pain]),
            medications: [MedicationItem(id: uuid(1), name: "Iron")],
            pauses: [PauseSpan(from: day(2026, 1, 1), to: day(2026, 2, 1)), PauseSpan(from: day(2026, 6, 1))],
            settings: ExportSettings(periodWord: "", name: "Zoë", typicalCycleLength: 28, reminders: reminders),
            circle: [ExportCircleMember(label: "Sam", categories: [.notes, .cycleAndPrediction])]
        )
        let gap = commas(23)
        let lines = Array(ExportCodec.encodeCSV(bundle).components(separatedBy: "\r\n").dropFirst(2))

        XCTAssertEqual(lines, BuiltinTracker.allCases.map { "tracker\(gap)\($0.rawValue),\($0 == .pain ? "yes" : "no")" } + [
            "medication\(gap)\(uuid(1).uuidString),Iron",
            "pause\(gap)2026-01-01,2026-02-01",
            "pause\(gap)2026-06-01,",
            "setting\(gap)periodWord,",
            "setting\(gap)name,Zoë",
            "setting\(gap)typicalCycleLength,28",
            "setting\(gap)appLockEnabled,no",
            "setting\(gap)biometricsEnabled,no",
            "setting\(gap)reminders.notificationsEnabled,no",
            "setting\(gap)reminders.daysAhead,2",
            "setting\(gap)reminders.expectedSoon.isOn,no",
            "setting\(gap)reminders.expectedSoon.time,09:00",
            "setting\(gap)reminders.dailyLog.isOn,no",
            "setting\(gap)reminders.dailyLog.time,20:00",
            "setting\(gap)reminders.dailyLog.customText,Check in",
            "setting\(gap)reminders.medication.isOn,no",
            "setting\(gap)reminders.medication.time,09:00",
            "circle\(gap)Sam,cycleAndPrediction;notes",
            "",
        ])
    }

    func testCSVQuotesCommasQuotesAndLineBreaks() {
        XCTAssertEqual(ExportCodec.csvField("plain text"), "plain text")
        XCTAssertEqual(ExportCodec.csvField(""), "")
        XCTAssertEqual(ExportCodec.csvField("café 🩸 生理"), "café 🩸 生理")
        XCTAssertEqual(ExportCodec.csvField("a,b"), "\"a,b\"")
        XCTAssertEqual(ExportCodec.csvField("say \"hi\""), "\"say \"\"hi\"\"\"")
        XCTAssertEqual(scalars(ExportCodec.csvField("one\ntwo")), scalars("\"one\ntwo\""))
        XCTAssertEqual(scalars(ExportCodec.csvField("one\r\ntwo")), scalars("\"one\r\ntwo\""))
        XCTAssertEqual(scalars(ExportCodec.csvField("one\rtwo")), scalars("\"one\rtwo\""))
        // A quote followed by a combining mark is one Character, but it is still a quote.
        XCTAssertEqual(scalars(ExportCodec.csvField("\"\u{301}")), scalars("\"\"\"\u{301}\""))

        // In a whole export, a note with all three is one quoted field.
        let note = Note(id: uuid(1), text: "Cramps, \"bad\"\r\nnext line")
        let csv = ExportCodec.encodeCSV(ExportBundle(days: [day(2026, 11, 1): DayEntry(notes: [note])]))
        let expected = CSVColumn.allCases.map(\.rawValue).joined(separator: ",") + "\r\n"
            + "version" + commas(24) + "2\r\n"
            + "day,2026-11-01" + commas(18) + "\"Cramps, \"\"bad\"\"\r\nnext line\",no,," + uuid(1).uuidString + ",,\r\n"
            + "tracker"
        XCTAssertTrue(scalars(csv).starts(with: scalars(expected)), csv)
    }

    func testCSVListCellsEscapeSeparatorsAndMarkEmptyItems() {
        XCTAssertEqual(ExportCodec.csvList([]), "")
        XCTAssertEqual(ExportCodec.csvList(["calm", "low"]), "calm;low")
        XCTAssertEqual(ExportCodec.csvList([""]), "\\e")
        XCTAssertEqual(ExportCodec.csvList(["a;b", "back\\slash", "", "\\e"]), "a\\;b;back\\\\slash;\\e;\\\\e")
    }

    // MARK: - Both formats

    func testEmptyBundle() throws {
        let empty = ExportBundle()
        let json = try ExportCodec.encodeJSON(empty)
        XCTAssertEqual(try ExportCodec.decodeJSON(json), empty)
        let object = try jsonObject(json)
        for key in ["days", "trackerValues", "medications", "notes", "pauses", "circle"] {
            XCTAssertEqual((object[key] as? [Any])?.count, 0, key)
        }

        let lines = ExportCodec.encodeCSV(empty).components(separatedBy: "\r\n")
        // Header, version, 14 tracker rows, 10 settings that always have a value, final CRLF.
        XCTAssertEqual(lines.count, 1 + 1 + BuiltinTracker.allCases.count + 10 + 1)
        XCTAssertFalse(lines.contains { $0.hasPrefix("day,") })
    }

    func testOutputIsDeterministic() throws {
        let bundle = richBundle()
        let rebuilt = rebuiltInAnotherOrder(bundle)
        XCTAssertEqual(rebuilt, bundle)
        XCTAssertEqual(try ExportCodec.encodeJSON(rebuilt), try ExportCodec.encodeJSON(bundle))
        XCTAssertEqual(scalars(ExportCodec.encodeCSV(rebuilt)), scalars(ExportCodec.encodeCSV(bundle)))
    }

    // MARK: - Fixtures

    private func day(_ year: Int, _ month: Int, _ dayOfMonth: Int) -> LocalDay {
        LocalDayCalendar.day(year: year, month: month, day: dayOfMonth)
    }

    private func uuid(_ n: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!
    }

    private func commas(_ count: Int) -> String { String(repeating: ",", count: count) }

    private func scalars(_ text: String) -> [Unicode.Scalar] { Array(text.unicodeScalars) }

    private func scalars(_ note: Note) -> [Unicode.Scalar] { scalars(note.text) }

    /// Every field set, with commas, quotes, CR, LF, non-ASCII text and emoji in free text.
    private func richBundle() -> ExportBundle {
        let ibuprofen = MedicationItem(id: uuid(1), name: "Ibuprofen, 200 mg")
        let pill = MedicationItem(id: uuid(2), name: "The \"pill\"")
        let iron = MedicationItem(id: uuid(3), name: "Iron 💊")
        var reminders = ReminderSettings(notificationsEnabled: true, daysAhead: 3)
        reminders.expectedSoon.isOn = true
        reminders.dailyLog = ReminderConfig(isOn: true, time: TimeOfDay(hour: 21, minute: 15),
                                            customText: "Check in,\n\"quick\" 🌙")
        return ExportBundle(
            days: [
                day(2026, 11, 1): DayEntry(
                    bleed: Bleed(flow: .heavy), pain: .strong, symptoms: [.noSymptoms, .cramps],
                    mood: [.low, .irritable], energy: .low, sleep: .poor,
                    physicalActivity: [.yogaOrStretching, .running], discharge: [.noDischarge],
                    digestion: [.allNormal, .gas], sexDrive: .low,
                    sexualActivity: SexualActivity(choices: [.noOrgasm, .partnered], tags: ["after, \"late\"", "🌶️", ""]),
                    pregnancyTest: .unclear,
                    medicationsTaken: [pill, ibuprofen],
                    notes: [
                        Note(id: uuid(10), text: "Cramps, \"bad\" ones\nwent to bed early"),
                        Note(id: uuid(11), text: "Très fatiguée — 生理痛 🩸\r\nline two; done", shareable: true),
                    ]
                ),
                day(2026, 11, 2): DayEntry(bleed: Bleed()),
                day(2026, 11, 3): DayEntry(),
                day(1999, 12, 31): DayEntry(bleed: Bleed(flow: .spotting, origin: .onboarding)),
                day(2026, 11, 5): DayEntry(sexualActivity: SexualActivity(), notes: [Note(id: uuid(12), text: "")]),
            ],
            trackers: TrackerSettings(enabled: [.flow, .pain, .sexualActivity, .notes]),
            medications: [iron, ibuprofen, pill],
            pauses: [PauseSpan(from: day(2025, 1, 1), to: day(2025, 3, 1)), PauseSpan(from: day(2026, 12, 1))],
            settings: ExportSettings(periodWord: "aunt Flo", name: "Zoë", pronouns: "they/them", themeId: "lagoon",
                                     typicalCycleLength: 29, reminders: reminders,
                                     appLockEnabled: true, biometricsEnabled: true),
            circle: [
                ExportCircleMember(label: "Sam, my \"person\" 💜", categories: [.notes, .bleedDays]),
                ExportCircleMember(label: "Robin"),
            ]
        )
    }

    /// The same content with every dictionary and set built in reverse order and with a
    /// different capacity, so their iteration order differs from the original's.
    private func rebuiltInAnotherOrder(_ bundle: ExportBundle) -> ExportBundle {
        func reshuffled<T: Hashable>(_ set: Set<T>) -> Set<T> {
            var copy = Set<T>(minimumCapacity: 64)
            for element in Array(set).reversed() { copy.insert(element) }
            return copy
        }
        var days: [LocalDay: DayEntry] = Dictionary(minimumCapacity: 64)
        for (localDay, entry) in Array(bundle.days).reversed() {
            var copy = entry
            copy.symptoms = reshuffled(entry.symptoms)
            copy.mood = reshuffled(entry.mood)
            copy.physicalActivity = reshuffled(entry.physicalActivity)
            copy.discharge = reshuffled(entry.discharge)
            copy.digestion = reshuffled(entry.digestion)
            copy.medicationsTaken = reshuffled(entry.medicationsTaken)
            copy.sexualActivity = entry.sexualActivity.map { activity in
                activity.happened
                    ? SexualActivity(choices: reshuffled(activity.choices), tags: reshuffled(activity.tags))
                    : activity
            }
            days[localDay] = copy
        }
        var rebuilt = bundle
        rebuilt.days = days
        rebuilt.trackers = TrackerSettings(enabled: reshuffled(bundle.trackers.enabled))
        rebuilt.circle = bundle.circle.map { ExportCircleMember(label: $0.label, categories: reshuffled($0.categories)) }
        return rebuilt
    }

    private func jsonObject(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func assertDecodeFails(_ json: String, with expected: ExportCodecError,
                                   file: StaticString = #filePath, line: UInt = #line) {
        assertDecodeFails(Data(json.utf8), with: expected, file: file, line: line)
    }

    private func assertDecodeFails(_ data: Data, with expected: ExportCodecError,
                                   file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try ExportCodec.decodeJSON(data), file: file, line: line) { error in
            XCTAssertEqual(error as? ExportCodecError, expected, file: file, line: line)
        }
    }
}

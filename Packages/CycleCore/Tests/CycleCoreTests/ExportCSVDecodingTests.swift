// Unit tests for CSV decoding in ExportCodec (task 11.1; Req 9.6). The round-trip
// property test (design Property 32) is task 11.2.
import Foundation
import XCTest
@testable import CycleCore

final class ExportCSVDecodingTests: XCTestCase {
    // MARK: - Round trips

    func testRichBundleRoundTripsEveryField() throws {
        let bundle = richBundle()
        let csv = ExportCodec.encodeCSV(bundle)
        let decoded = try ExportCodec.decodeCSV(csv)
        XCTAssertEqual(decoded, bundle)
        XCTAssertEqual(scalars(ExportCodec.encodeCSV(decoded)), scalars(csv))

        // String equality ignores normalisation, so also compare the exact scalars of the
        // free text: CRLF and LF in notes, emoji with a variation selector, accents, CJK.
        assertSameText(decoded, bundle)
        let note = try XCTUnwrap(decoded.days[day(2026, 11, 1)]?.notes.last)
        XCTAssertTrue(note.text.unicodeScalars.contains("\r"), "CRLF inside a note is kept")
        XCTAssertEqual(decoded.days[day(1999, 12, 31)]?.bleed, Bleed(flow: .spotting, origin: .onboarding))
    }

    func testEdgeValuesRoundTrip() throws {
        let bundle = edgeBundle()
        let csv = ExportCodec.encodeCSV(bundle)
        let decoded = try ExportCodec.decodeCSV(csv)
        XCTAssertEqual(decoded, bundle)
        XCTAssertEqual(scalars(ExportCodec.encodeCSV(decoded)), scalars(csv))
        assertSameText(decoded, bundle)

        // nil and "" stay apart: a setting that is not set has no row.
        XCTAssertEqual(decoded.settings.periodWord, "")
        XCTAssertNil(decoded.settings.name)
        XCTAssertEqual(decoded.settings.reminders.expectedSoon.customText, "")
        XCTAssertNil(decoded.settings.reminders.dailyLog.customText)
    }

    func testEmptyBundleRoundTrips() throws {
        let empty = ExportBundle()
        XCTAssertEqual(try ExportCodec.decodeCSV(ExportCodec.encodeCSV(empty)), empty)
    }

    func testDataOverloadReadsUTF8() throws {
        let bundle = richBundle()
        XCTAssertEqual(try ExportCodec.decodeCSV(Data(ExportCodec.encodeCSV(bundle).utf8)), bundle)
        XCTAssertEqual(try ExportCodec.decodeCSV(Data([0xEF, 0xBB, 0xBF]) + Data(ExportCodec.encodeCSV(bundle).utf8)),
                       bundle)
        XCTAssertThrowsError(try ExportCodec.decodeCSV(Data([0x72, 0x65, 0xFF, 0xFE, 0x0A]))) { error in
            guard case .malformed = error as? ExportCodecError else { return XCTFail("got \(error)") }
        }
    }

    // MARK: - Files saved again by a spreadsheet

    func testAcceptsAByteOrderMark() throws {
        let bundle = richBundle()
        let decoded = try ExportCodec.decodeCSV("\u{FEFF}" + ExportCodec.encodeCSV(bundle))
        XCTAssertEqual(decoded, bundle)
        assertSameText(decoded, bundle)
    }

    func testAcceptsLFOnlyRecordEndings() throws {
        let bundle = richBundle()
        let csv = ExportCodec.encodeCSV(bundle)
        let lf = lfOnly(csv)
        XCTAssertLessThan(lf.unicodeScalars.count, csv.unicodeScalars.count)
        XCTAssertTrue(lf.unicodeScalars.contains("\r"), "the CRLF inside a quoted note is not a record ending")

        let decoded = try ExportCodec.decodeCSV(lf)
        XCTAssertEqual(decoded, bundle)
        assertSameText(decoded, bundle)

        // Both kinds of ending in one file.
        var mixed = emptyLines()
        let last = mixed.removeLast()
        XCTAssertEqual(try ExportCodec.decodeCSV(mixed.joined(separator: "\n") + "\r\n" + last + "\n"), ExportBundle())
    }

    func testAcceptsAMissingFinalLineEnding() throws {
        let bundle = richBundle()
        let csv = ExportCodec.encodeCSV(bundle)
        XCTAssertTrue(csv.hasSuffix("\r\n"))
        XCTAssertEqual(try ExportCodec.decodeCSV(droppingLastScalars(2, of: csv)), bundle)
        XCTAssertEqual(try ExportCodec.decodeCSV(droppingLastScalars(1, of: lfOnly(csv))), bundle)

        // The last field of the last record is empty: "...,pause_to" with no line ending.
        let open = ExportBundle(pauses: [PauseSpan(from: day(2026, 6, 1))])
        var lines = emptyLines()
        lines.append(row("pause", [.key: "2026-06-01", .value: ""]))
        XCTAssertEqual(try ExportCodec.decodeCSV(lines.joined(separator: "\r\n")), open)
    }

    func testMissingTrackerRowMeansSwitchedOff() throws {
        // As in decodeJSON, a tracker with no record is off.
        let lines = emptyLines().filter { !$0.hasPrefix("tracker" + commas(23) + "pain,") }
        let decoded = try ExportCodec.decodeCSV(csv(lines))
        XCTAssertEqual(decoded.trackers, TrackerSettings(enabled: TrackerSettings.defaultEnabled.subtracting([.pain])))
    }

    func testRowsAfterTheVersionRowMayComeInAnyOrder() throws {
        let bundle = richBundle()
        var lines = ExportCodec.encodeCSV(bundle).components(separatedBy: "\r\n")
        // Swapping two settings rows and two day rows changes nothing. The rows swapped
        // hold no CRLF, so splitting on CRLF leaves each of them whole.
        let settingRows = lines.indices.filter { lines[$0].hasPrefix("setting,") }
        lines.swapAt(settingRows[0], settingRows[1])
        let first = try XCTUnwrap(lines.firstIndex { $0.hasPrefix("day,1999-12-31,") })
        let second = try XCTUnwrap(lines.firstIndex { $0.hasPrefix("day,2026-11-02,") })
        lines.swapAt(first, second)
        XCTAssertEqual(try ExportCodec.decodeCSV(lines.joined(separator: "\r\n")), bundle)
        XCTAssertNotEqual(lines.joined(separator: "\r\n"), ExportCodec.encodeCSV(bundle))
    }

    // MARK: - Version

    func testReadsTheVersionBeforeAnythingElse() {
        // A newer file with other columns, and broken syntax further on, still gets this error.
        assertFails("record,value,extra\r\nversion,3,x\r\nsomething,\"else", with: .unsupportedVersion(3))
        assertFails(withVersion("3") + "day,\"never closed", with: .unsupportedVersion(3))
        assertFails(withVersion("0"), with: .unsupportedVersion(0))
        // Version 1, from before step 25e, with its 20 columns: the app has no import.
        assertFails("record,date,value\r\nversion,,1\r\n", with: .unsupportedVersion(1))

        var lines = ExportCodec.encodeCSV(richBundle()).components(separatedBy: "\r\n")
        lines[1] = "version" + commas(24) + "3"
        assertFails(lines.joined(separator: "\r\n"), with: .unsupportedVersion(3))
    }

    func testRejectsAMissingVersion() {
        let lines = emptyLines()
        assertFails("", with: .missingVersion)
        assertFails("\u{FEFF}", with: .missingVersion)
        assertFails(csv([lines[0]]), with: .missingVersion)
        // The version row must come straight after the header.
        assertFails(csv([lines[0]] + lines.dropFirst(2)), with: .missingVersion)
        assertFails(csv([lines[0], lines[2], lines[1]] + lines.dropFirst(3)), with: .missingVersion)
        assertFails(withVersion(""), with: .missingVersion)
        assertFails("some notes\r\nfrom another app\r\n", with: .missingVersion)

        assertFails(withVersion("one"), with: .invalidValue(row: 2, column: "value", value: "one"))
    }

    // MARK: - Broken syntax

    func testRejectsAnUnterminatedQuote() {
        assertFails(withRows([dayRow([.notes: "\"Cramps, bad"])]), with: .unterminatedQuote(row: 3))
        assertFails(csv(emptyLines()) + "\"", with: .unterminatedQuote(row: 27))
    }

    func testRejectsAStrayQuote() {
        assertFails(withRows([dayRow([.notes: "say \"hi\""])]), with: .strayQuote(row: 3))
        assertFails(withRows([dayRow([.notes: "\"hi\" there"])]), with: .strayQuote(row: 3))
        assertFails(withRows([dayRow([.notes: "\"hi\"\"\"x"])]), with: .strayQuote(row: 3))
        assertFails(withRows([dayRow([.value: "x\""])]), with: .strayQuote(row: 3))
    }

    func testRejectsACarriageReturnWithoutALineFeedOutsideQuotes() {
        for text in [withRows([dayRow([.notes: "one\rtwo"])]), withRows([dayRow([.notes: "\"one\"\rtwo"])])] {
            XCTAssertThrowsError(try ExportCodec.decodeCSV(text)) { error in
                guard case .malformed(let detail) = error as? ExportCodecError else { return XCTFail("got \(error)") }
                XCTAssertTrue(detail.contains("Row 3"), detail)
            }
        }
    }

    func testRejectsTheWrongNumberOfColumns() {
        assertFails(withRows(["day,2026-11-01" + commas(22)]), with: .wrongColumnCount(row: 3, count: 24))
        assertFails(withRows([dayRow() + ","]), with: .wrongColumnCount(row: 3, count: 26))
        assertFails(withRows([""]), with: .wrongColumnCount(row: 3, count: 1))
        assertFails(csv(emptyLines()) + "\r\n", with: .wrongColumnCount(row: 27, count: 1))

        var lines = emptyLines()
        lines[1] = "version" + commas(24) + "2,"
        assertFails(csv(lines), with: .wrongColumnCount(row: 2, count: 26))
    }

    func testRejectsAnotherHeader() {
        var lines = emptyLines()
        lines[0] = lines[0].replacingOccurrences(of: ",notes,", with: ",Notes,")
        assertFails(csv(lines), with: .invalidHeader)
        lines[0] = CSVColumn.allCases.dropLast().map(\.rawValue).joined(separator: ",") + ",value,extra"
        assertFails(csv(lines), with: .invalidHeader)
    }

    func testRejectsUnknownRecordKinds() {
        assertFails(withRows([row("note", [.key: "x"])]), with: .unknownRecord(row: 3, kind: "note"))
        assertFails(withRows([row("Day")]), with: .unknownRecord(row: 3, kind: "Day"))
        assertFails(withRows([commas(24)]), with: .unknownRecord(row: 3, kind: ""))
    }

    func testRejectsASecondVersionRow() {
        let lines = emptyLines()
        XCTAssertThrowsError(try ExportCodec.decodeCSV(csv(lines + [lines[1]]))) { error in
            guard case .malformed(let detail) = error as? ExportCodecError else { return XCTFail("got \(error)") }
            XCTAssertTrue(detail.contains("Row 27"), detail)
        }
    }

    // MARK: - Lists

    func testListCellsDecodeWhatCsvListWrites() {
        let lists: [[String]] = [[], [""], ["", ""], ["calm"], ["calm", "low"], ["a;b", "back\\slash", "", "\\e"],
                                 [";"], ["\\"], ["\\\\;;"], ["é", "生理", "🌶️"]]
        for items in lists {
            XCTAssertEqual(ExportCodec.csvListItems(ExportCodec.csvList(items)), items)
        }
        for bad in ["\\", "a\\", "\\x", "\\E", "a\\e", "\\ea", "\\e\\e", ";", "a;", ";a", "a;;b"] {
            XCTAssertNil(ExportCodec.csvListItems(bad), bad)
        }
    }

    func testRejectsBadListEscapes() {
        assertFails(withRows([dayRow([.mood: "calm\\x"])]), with: .invalidList(row: 3, column: "mood"))
        assertFails(withRows([dayRow([.mood: "calm\\"])]), with: .invalidList(row: 3, column: "mood"))
        assertFails(withRows([dayRow([.mood: "calm;;low"])]), with: .invalidList(row: 3, column: "mood"))
        assertFails(withRows([dayRow([.sexualActivity: "yes", .sexualActivityTags: "a\\e"])]),
                    with: .invalidList(row: 3, column: "sexualActivityTags"))
        assertFails(withRows([dayRow([.notes: "x;", .noteShareable: "no", .noteIds: uuid(1).uuidString])]),
                    with: .invalidList(row: 3, column: "notes"))
        assertFails(withRows([row("circle", [.key: "Sam", .value: "notes;"])]), with: .invalidList(row: 3, column: "value"))
    }

    func testRejectsParallelListsOfDifferentLengths() {
        let medication = ["medication", "medicationIds"]
        let notes = ["notes", "noteShareable", "noteIds"]
        assertFails(withRows([dayRow([.medication: "A;B", .medicationIds: uuid(1).uuidString])]),
                    with: .mismatchedLists(row: 3, columns: medication))
        assertFails(withRows([dayRow([.medicationIds: uuid(1).uuidString])]),
                    with: .mismatchedLists(row: 3, columns: medication))
        // One empty name is "\e", so it is one item, not none.
        assertFails(withRows([dayRow([.medication: "\\e"])]), with: .mismatchedLists(row: 3, columns: medication))
        assertFails(withRows([dayRow([.notes: "x;y", .noteShareable: "no;no", .noteIds: uuid(1).uuidString])]),
                    with: .mismatchedLists(row: 3, columns: notes))
        assertFails(withRows([dayRow([.notes: "x", .noteIds: uuid(1).uuidString])]),
                    with: .mismatchedLists(row: 3, columns: notes))
    }

    // MARK: - Values

    func testRejectsInvalidDayValues() {
        let cases: [([CSVColumn: String], ExportCodecError)] = [
            ([.bleed: "no"], .invalidValue(row: 3, column: "bleed", value: "no")),
            ([.bleed: "yes"], .invalidValue(row: 3, column: "bleedOrigin", value: "")),
            ([.bleed: "yes", .bleedOrigin: "user", .flow: "gushing"], .invalidValue(row: 3, column: "flow", value: "gushing")),
            ([.flow: "light"], .invalidValue(row: 3, column: "flow", value: "light")),
            ([.bleedOrigin: "user"], .invalidValue(row: 3, column: "bleedOrigin", value: "user")),
            ([.pain: "agony"], .invalidValue(row: 3, column: "pain", value: "agony")),
            ([.mood: "calm;angry"], .invalidValue(row: 3, column: "mood", value: "angry")),
            ([.mood: "\\e"], .invalidValue(row: 3, column: "mood", value: "")),
            ([.energy: "Low"], .invalidValue(row: 3, column: "energy", value: "Low")),
            ([.sleep: " good"], .invalidValue(row: 3, column: "sleep", value: " good")),
            ([.discharge: "noDischarge"], .invalidValue(row: 3, column: "discharge", value: "noDischarge")),
            ([.discharge: "creamy;milky"], .invalidValue(row: 3, column: "discharge", value: "milky")),
            ([.symptoms: "cramps;sneezing"], .invalidValue(row: 3, column: "symptoms", value: "sneezing")),
            ([.physicalActivity: "Walking"], .invalidValue(row: 3, column: "physicalActivity", value: "Walking")),
            ([.digestion: "\\e"], .invalidValue(row: 3, column: "digestion", value: "")),
            ([.pregnancyTest: "yes"], .invalidValue(row: 3, column: "pregnancyTest", value: "yes")),
            ([.sexDrive: "none"], .invalidValue(row: 3, column: "sexDrive", value: "none")),
            ([.sexualActivity: "maybe"], .invalidValue(row: 3, column: "sexualActivity", value: "maybe")),
            ([.sexualActivity: "No"], .invalidValue(row: 3, column: "sexualActivity", value: "No")),
            ([.sexualActivityTags: "a"], .invalidValue(row: 3, column: "sexualActivityTags", value: "a")),
            ([.sexualActivityChoices: "solo"], .invalidValue(row: 3, column: "sexualActivityChoices", value: "solo")),
            ([.sexualActivity: "yes", .sexualActivityChoices: "kissing"],
             .invalidValue(row: 3, column: "sexualActivityChoices", value: "kissing")),
            // A "No" has no choices and no tags.
            ([.sexualActivity: "no", .sexualActivityTags: "a"],
             .invalidValue(row: 3, column: "sexualActivityTags", value: "a")),
            ([.sexualActivity: "no", .sexualActivityChoices: "solo"],
             .invalidValue(row: 3, column: "sexualActivityChoices", value: "solo")),
            ([.medication: "A", .medicationIds: "not-a-uuid"], .invalidValue(row: 3, column: "medicationIds", value: "not-a-uuid")),
            ([.notes: "x", .noteShareable: "maybe", .noteIds: uuid(1).uuidString],
             .invalidValue(row: 3, column: "noteShareable", value: "maybe")),
            ([.notes: "x", .noteShareable: "no", .noteIds: "\\e"], .invalidValue(row: 3, column: "noteIds", value: "")),
            ([.key: "x"], .invalidValue(row: 3, column: "key", value: "x")),
            ([.value: "1"], .invalidValue(row: 3, column: "value", value: "1")),
        ]
        for (cells, expected) in cases {
            assertFails(withRows([dayRow(cells)]), with: expected)
        }
        assertFails(withRows([dayRow([.date: "2026-02-30"])]), with: .invalidDate("2026-02-30"))
        assertFails(withRows([dayRow([.date: ""])]), with: .invalidDate(""))
    }

    func testRejectsInvalidKeyValueRows() {
        let cases: [(String, ExportCodecError)] = [
            (row("tracker", [.date: "2026-11-01", .key: "pain", .value: "yes"]),
             .invalidValue(row: 3, column: "date", value: "2026-11-01")),
            (row("medication", [.notes: "x", .key: uuid(1).uuidString, .value: "Iron"]),
             .invalidValue(row: 3, column: "notes", value: "x")),
            (row("tracker", [.key: "colour", .value: "yes"]), .invalidValue(row: 3, column: "key", value: "colour")),
            (row("tracker", [.key: "pain", .value: "on"]), .invalidValue(row: 3, column: "value", value: "on")),
            (row("medication", [.key: "42", .value: "Iron"]), .invalidValue(row: 3, column: "key", value: "42")),
            (row("pause", [.key: "2026-02-30", .value: ""]), .invalidDate("2026-02-30")),
            (row("pause", [.key: "2026-01-01", .value: "soon"]), .invalidDate("soon")),
            (row("circle", [.key: "Sam", .value: "notes;everything"]),
             .invalidValue(row: 3, column: "value", value: "everything")),
        ]
        for (line, expected) in cases {
            assertFails(withRows([line]), with: expected)
        }
    }

    func testRejectsInvalidSettingValues() {
        func replacing(_ name: String, with value: String) -> String {
            csv(emptyLines().map { $0.hasPrefix("setting" + commas(23) + name + ",") ? setting(name, value) : $0 })
        }
        assertFails(replacing("appLockEnabled", with: "true"), with: .invalidValue(row: 17, column: "value", value: "true"))
        assertFails(replacing("reminders.daysAhead", with: "two"), with: .invalidValue(row: 20, column: "value", value: "two"))
        for time in ["9:00", "24:00", "12:60", "12:5", "1200", "12:00:00", "", "１２:００"] {
            assertFails(replacing("reminders.dailyLog.time", with: time),
                        with: .invalidValue(row: 24, column: "value", value: time))
        }
        assertFails(withRows([setting("typicalCycleLength", "twenty")]),
                    with: .invalidValue(row: 3, column: "value", value: "twenty"))
    }

    func testReminderTimesAreTwoDigitHoursAndMinutes() {
        XCTAssertEqual(ExportCodec.csvTimeOfDay("00:00"), TimeOfDay(hour: 0, minute: 0))
        XCTAssertEqual(ExportCodec.csvTimeOfDay("09:05"), TimeOfDay(hour: 9, minute: 5))
        XCTAssertEqual(ExportCodec.csvTimeOfDay("23:59"), TimeOfDay(hour: 23, minute: 59))
        for bad in ["9:00", "24:00", "-1:00", "+1:00", "12:60", "", ":", "12:00:00", "١٢:٠٠"] {
            XCTAssertNil(ExportCodec.csvTimeOfDay(bad), bad)
        }
    }

    // MARK: - Duplicates and missing rows

    func testRejectsDuplicates() {
        assertFails(withRows([dayRow(), dayRow([.pain: "mild"])]), with: .duplicateDay("2026-11-01"))
        assertFails(withRows([row("tracker", [.key: "pain", .value: "no"])]), with: .duplicateTracker(.pain))
        assertFails(withRows([setting("appLockEnabled", "yes")]), with: .duplicateSetting("appLockEnabled"))
        assertFails(withRows([setting("name", "Zoë"), setting("name", "Zoe")]), with: .duplicateSetting("name"))
    }

    func testRejectsUnknownSettings() {
        for name in ["colour", "Name", "reminders", "reminders.weekly.isOn", "reminders.dailyLog.volume",
                     "reminders.dailyLog", "reminders.dailyLog.isOn.extra", ""] {
            assertFails(withRows([setting(name, "yes")]), with: .unknownSetting(name))
        }
    }

    func testRejectsAMissingSettingThatAlwaysHasAValue() {
        let required = ["appLockEnabled", "biometricsEnabled", "reminders.notificationsEnabled", "reminders.daysAhead",
                        "reminders.expectedSoon.isOn", "reminders.expectedSoon.time", "reminders.dailyLog.isOn",
                        "reminders.dailyLog.time", "reminders.medication.isOn", "reminders.medication.time"]
        for name in required {
            let lines = emptyLines().filter { !$0.hasPrefix("setting" + commas(23) + name + ",") }
            XCTAssertEqual(lines.count, emptyLines().count - 1, name)
            assertFails(csv(lines), with: .missingSetting(name))
        }
    }

    // MARK: - Reader

    func testReaderSplitsRecordsOnScalars() throws {
        var reader = CSVReader("a,\"b,c\",\"d\"\"e\"\r\n\"multi\r\nline\nend\",\"\"\n,\r\n\"\"\"\u{301}\",last")
        XCTAssertEqual(try reader.next(), ["a", "b,c", "d\"e"])
        XCTAssertEqual(reader.row, 1)
        let second = try XCTUnwrap(reader.next())
        XCTAssertEqual(second.map(scalars), [scalars("multi\r\nline\nend"), []])
        XCTAssertEqual(try reader.next(), ["", ""])
        let fourth = try XCTUnwrap(reader.next())
        XCTAssertEqual(fourth.map(scalars), [scalars("\"\u{301}"), scalars("last")])
        XCTAssertEqual(reader.row, 4)
        XCTAssertNil(try reader.next())

        var bom = CSVReader("\u{FEFF}\u{FEFF}x\n")
        XCTAssertEqual(try bom.next()?.map(scalars), [scalars("\u{FEFF}x")], "only the first byte order mark is dropped")
        XCTAssertNil(try bom.next())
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

    private func droppingLastScalars(_ count: Int, of text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.dropLast(count)))
    }

    /// One CSV line with `record` and the given cells, written as they are (no quoting).
    private func row(_ record: String, _ cells: [CSVColumn: String] = [:]) -> String {
        CSVColumn.allCases.map { $0 == .record ? record : cells[$0] ?? "" }.joined(separator: ",")
    }

    /// A day row for 2026-11-01 unless `cells` has another date.
    private func dayRow(_ cells: [CSVColumn: String] = [:]) -> String {
        var cells = cells
        if cells[.date] == nil { cells[.date] = "2026-11-01" }
        return row("day", cells)
    }

    private func setting(_ name: String, _ value: String) -> String {
        row("setting", [.key: name, .value: value])
    }

    /// The lines of an empty export, without the final empty one: header, version, 14
    /// tracker rows, then 10 settings rows (rows 17 to 26). None has a quoted field.
    private func emptyLines() -> [String] {
        Array(ExportCodec.encodeCSV(ExportBundle()).components(separatedBy: "\r\n").dropLast())
    }

    private func csv(_ lines: [String]) -> String {
        lines.joined(separator: "\r\n") + "\r\n"
    }

    /// An empty export with `rows` straight after the version row, so the first is row 3.
    private func withRows(_ rows: [String]) -> String {
        let lines = emptyLines()
        return csv(Array(lines.prefix(2)) + rows + lines.dropFirst(2))
    }

    /// An empty export's header and a version row with `version` in `value`.
    private func withVersion(_ version: String) -> String {
        csv([emptyLines()[0], "version" + commas(24) + version])
    }

    /// `csv` with every CRLF outside quotes turned into LF. Toggling on each quote gives
    /// the right state for RFC 4180 text, since a doubled quote toggles twice.
    private func lfOnly(_ csv: String) -> String {
        let input = Array(csv.unicodeScalars)
        var output = String.UnicodeScalarView()
        var inQuotes = false
        for (index, scalar) in input.enumerated() {
            if scalar == "\"" { inQuotes.toggle() }
            if !inQuotes, scalar == "\r", index + 1 < input.count, input[index + 1] == "\n" { continue }
            output.append(scalar)
        }
        return String(output)
    }

    /// Compares every free-text field scalar by scalar, which `==` on String does not.
    private func assertSameText(_ decoded: ExportBundle, _ original: ExportBundle,
                                file: StaticString = #filePath, line: UInt = #line) {
        func texts(_ bundle: ExportBundle) -> [[Unicode.Scalar]] {
            var all: [String] = []
            for (_, entry) in bundle.days.sorted(by: { $0.key < $1.key }) {
                all += entry.notes.map(\.text)
                all += (entry.sexualActivity?.tags ?? []).sorted { scalars($0).lexicographicallyPrecedes(scalars($1)) }
                all += entry.medicationsTaken.map(\.name).sorted { scalars($0).lexicographicallyPrecedes(scalars($1)) }
            }
            all += bundle.medications.map(\.name)
            all += bundle.circle.map(\.label)
            let settings = bundle.settings
            all += [settings.periodWord, settings.name, settings.pronouns, settings.themeId].map { $0 ?? "<nil>" }
            all += ReminderKind.allCases.map { settings.reminders[$0].customText ?? "<nil>" }
            return all.map(scalars)
        }
        XCTAssertEqual(texts(decoded), texts(original), file: file, line: line)
    }

    private func assertFails(_ text: String, with expected: ExportCodecError,
                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try ExportCodec.decodeCSV(text), file: file, line: line) { error in
            XCTAssertEqual(error as? ExportCodecError, expected, file: file, line: line)
        }
    }

    /// The rich bundle from ExportCodecTests: every field set, with commas, quotes, CR,
    /// LF, accents, CJK and emoji with variation selectors in free text, and a day
    /// before 2000.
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

    /// Values at the edges of what each field can hold: list separators and escapes in
    /// names and tags, a quote followed by a combining mark, a lone CR, byte order marks
    /// inside text, "" next to nil, extreme integers and years, a pause that ends before
    /// it starts, repeated items and ids, and no trackers switched on.
    private func edgeBundle() -> ExportBundle {
        let unnamed = MedicationItem(id: uuid(1), name: "")
        let escapes = MedicationItem(id: uuid(2), name: "semi;colon \\ back\\slash \\e")
        let formula = MedicationItem(id: uuid(3), name: "=SUM(A1)")
        let sameName = MedicationItem(id: uuid(4), name: "=SUM(A1)")
        var reminders = ReminderSettings(notificationsEnabled: false, daysAhead: -7)
        reminders.expectedSoon.customText = ""
        reminders.dailyLog.time = TimeOfDay(hour: 23, minute: 59)
        reminders.medication = ReminderConfig(isOn: true, time: TimeOfDay(hour: 0, minute: 0),
                                              customText: "\u{FEFF}starts with a byte order mark")
        return ExportBundle(
            days: [
                day(1, 1, 1): DayEntry(medicationsTaken: [unnamed, escapes, formula, sameName]),
                day(-1, 12, 31): DayEntry(bleed: Bleed(flow: .light)),
                day(10_000, 1, 1): DayEntry(symptoms: Set(Symptom.allCases), mood: Set(Mood.allCases),
                                            physicalActivity: Set(PhysicalActivity.allCases),
                                            discharge: Set(Discharge.allCases), digestion: Set(Digestion.allCases),
                                            sexualActivity: SexualActivity(choices: Set(SexualActivityChoice.allCases),
                                                                           tags: [";", "\\", "\\e", "", "a;b\\c", "+1"]),
                                            pregnancyTest: .positive),
                day(2026, 11, 1): DayEntry(notes: [
                    Note(id: uuid(10), text: "\"\u{301}"),
                    Note(id: uuid(10), text: "lone\rCR, \"quotes\",\n LF and \r\n CRLF"),
                    Note(id: uuid(11), text: "\\e", shareable: true),
                    Note(id: uuid(12), text: ";", shareable: true),
                    Note(id: uuid(13), text: "\u{FEFF}"),
                ]),
            ],
            trackers: TrackerSettings(enabled: []),
            medications: [unnamed, unnamed, escapes, formula, sameName],
            pauses: [PauseSpan(from: day(2026, 5, 1), to: day(2026, 4, 1)), PauseSpan(from: day(1999, 1, 1))],
            settings: ExportSettings(periodWord: "", name: nil, pronouns: "", themeId: nil, typicalCycleLength: Int.min,
                                     reminders: reminders, appLockEnabled: false, biometricsEnabled: true),
            circle: [
                ExportCircleMember(label: ""),
                ExportCircleMember(label: ""),
                ExportCircleMember(label: "\u{FEFF}Sam", categories: Set(ShareCategory.allCases)),
            ]
        )
    }
}

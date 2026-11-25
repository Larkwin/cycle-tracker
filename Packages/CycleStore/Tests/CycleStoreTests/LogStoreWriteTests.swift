// Write paths of GRDBLogStore (task 6.1; Req 2.8, 3.3, 3.6, 3.7).
@testable import CycleStore
import CycleCore
import Foundation
import GRDB
import XCTest

final class LogStoreWriteTests: XCTestCase {
    /// Every write method commits exactly one transaction (Req 2.8).
    func testEveryWriteIsOneTransaction() async throws {
        let test = try TestStore(self)
        let store = test.store
        let counter = CommitCounter(test.writer)

        func expectOneCommit<T>(_ name: String, _ write: () async throws -> T) async throws -> T {
            let before = counter.commits
            let result = try await write()
            XCTAssertEqual(counter.commits - before, 1, "\(name) should commit once")
            return result
        }

        try await expectOneCommit("setBleed") { try await store.setBleed(day0, flow: .heavy) }
        try await expectOneCommit("setOnboardingBleedStart") { try await store.setOnboardingBleedStart(day0 - 40) }
        // Deletes the old seed and inserts the new one in the same transaction.
        try await expectOneCommit("setOnboardingBleedStart again") { try await store.setOnboardingBleedStart(day0 - 41) }
        try await expectOneCommit("setTracker") { try await store.setTracker(.pain, day: day0, value: .pain(.mild)) }
        try await expectOneCommit("setTracker nil") { try await store.setTracker(.pain, day: day0, value: nil) }
        try await expectOneCommit("setTrackerEnabled") { try await store.setTrackerEnabled(.mood, enabled: false) }
        let first = try await expectOneCommit("addMedication") { try await store.addMedication(named: "Patch") }
        let second = try await store.addMedication(named: "Pill")
        try await expectOneCommit("setTracker medication") {
            try await store.setTracker(.medication, day: day0, value: .medication([first.id, second.id]))
        }
        try await expectOneCommit("renameMedication") { try await store.renameMedication(first.id, to: "Gel") }
        try await expectOneCommit("setMedicationTaken") { try await store.setMedicationTaken(first.id, day: day0 - 1, taken: true) }
        try await expectOneCommit("setMedicationTaken off") { try await store.setMedicationTaken(first.id, day: day0 - 1, taken: false) }
        let note = try await expectOneCommit("addNote") { try await store.addNote(day: day0, text: "a") }
        try await expectOneCommit("setNoteText") { try await store.setNoteText(note.id, text: "b") }
        try await expectOneCommit("setNoteShareable") { try await store.setNoteShareable(note.id, shareable: true) }
        try await expectOneCommit("deleteNote") { try await store.deleteNote(note.id) }
        try await expectOneCommit("startPause") { try await store.startPause(on: day0) }
        try await expectOneCommit("endPause") { try await store.endPause(on: day0 + 3) }
        try await expectOneCommit("updateSettings") { try await store.updateSettings { $0.name = "Sam" } }
        try await expectOneCommit("clearBleed") { try await store.clearBleed(day0) }
        let member = try await expectOneCommit("addCircleMember") {
            try await store.addCircleMember(label: "Sam", categories: [])
        }
        try await expectOneCommit("setCircleCategories") { try await store.setCircleCategories([.notes], for: member.id) }
        try await expectOneCommit("setCircleMemberState") {
            try await store.setCircleMemberState(.bound, grantID: "g1", grantBindMac: Data(count: 32), for: member.id)
        }
        try await expectOneCommit("removeCircleMember") { try await store.removeCircleMember(member.id) }
    }

    /// The Circle writes (task 8.8): a person starts invited with no grant and
    /// the switches they were added with, at the end of the list; the grant
    /// and its `bindMac` go in with the status, together.
    func testCircleWrites() async throws {
        let store = try TestStore(self).store
        let sam = try await store.addCircleMember(label: "Sam", categories: [])
        let alex = try await store.addCircleMember(label: " Alex ✨", categories: [.bleedDays, .notes])
        XCTAssertEqual(sam, CircleMember(id: sam.id, label: "Sam", status: .invited))
        var circle = try await store.snapshot().circle
        XCTAssertEqual(circle, [sam, alex], "in the order added, the label as typed")
        XCTAssertEqual(circle[1].categories, [.bleedDays, .notes])

        try await store.setCircleCategories(Set(ShareCategory.allCases), for: sam.id)
        let mac = Data(repeating: 9, count: 32)
        try await store.setCircleMemberState(.bound, grantID: "G-1", grantBindMac: mac, for: sam.id)
        circle = try await store.snapshot().circle
        XCTAssertEqual(circle[0], CircleMember(id: sam.id, label: "Sam", grantID: "G-1", grantBindMac: mac,
                                               categories: Set(ShareCategory.allCases), status: .bound))
        try await store.setCircleMemberState(.active, grantID: "G-1", grantBindMac: mac, for: sam.id)
        circle = try await store.snapshot().circle
        XCTAssertEqual(circle[0].status, .active)

        // Back to invited clears the grant.
        try await store.setCircleMemberState(.invited, grantID: nil, grantBindMac: nil, for: sam.id)
        circle = try await store.snapshot().circle
        XCTAssertNil(circle[0].grantID)
        XCTAssertNil(circle[0].grantBindMac)

        try await store.removeCircleMember(sam.id)
        try await store.removeCircleMember(sam.id)
        circle = try await store.snapshot().circle
        XCTAssertEqual(circle.map(\.id), [alex.id], "removing twice is not an error")
    }

    func testCircleWritesRefuseBlankLabelsMissingPeopleAndGrantsThatDoNotFitTheStatus() async throws {
        let test = try TestStore(self)
        let store = test.store
        await assertThrows(LogStoreError.blankLabel) { _ = try await store.addCircleMember(label: " \n", categories: []) }
        let missing = UUID()
        await assertThrows(LogStoreError.circleMemberNotFound(missing)) {
            try await store.setCircleCategories([.notes], for: missing)
        }
        await assertThrows(LogStoreError.circleMemberNotFound(missing)) {
            try await store.setCircleMemberState(.invited, grantID: nil, grantBindMac: nil, for: missing)
        }
        let sam = try await store.addCircleMember(label: "Sam", categories: [])
        let before = try await store.snapshot()
        let counter = CommitCounter(test.writer)
        let mac = Data(repeating: 1, count: 32)
        for (status, grant, bindMac) in [
            (.bound, nil, nil), (.active, nil, nil), (.invited, "g", nil), (.invited, nil, mac),
        ] as [(CircleMember.Status, GrantID?, Data?)] {
            await assertThrows(LogStoreError.invalidGrantState(status)) {
                try await store.setCircleMemberState(status, grantID: grant, grantBindMac: bindMac, for: sam.id)
            }
        }
        // A bindMac of the wrong length is refused by the schema.
        do {
            try await store.setCircleMemberState(.bound, grantID: "g", grantBindMac: Data(count: 8), for: sam.id)
            XCTFail("expected the schema to refuse it")
        } catch is DatabaseError {}
        let after = try await store.snapshot()
        XCTAssertEqual(after, before)
        XCTAssertEqual(counter.commits, 0)
    }

    /// A Circle change reaches `observe()` like any other write, which is how
    /// the outbox learns of it.
    func testCircleChangesArePublished() async throws {
        let store = try TestStore(self).store
        var values = store.observe().makeAsyncIterator()
        let first = await values.next()
        XCTAssertEqual(first?.circle, [])
        let sam = try await store.addCircleMember(label: "Sam", categories: [])
        var latest = await values.next()
        XCTAssertEqual(latest?.circle.map(\.id), [sam.id])
        try await store.setCircleCategories([.moodAndEnergy], for: sam.id)
        latest = await values.next()
        XCTAssertEqual(latest?.circle.first?.categories, [.moodAndEnergy])
    }

    /// A write that fails part-way rolls back whole, so no partial state is
    /// ever stored or published (design.md, error handling).
    func testAFailedWriteChangesNothing() async throws {
        let test = try TestStore(self)
        let store = test.store
        let patch = try await store.addMedication(named: "Patch")
        let pill = try await store.addMedication(named: "Pill")
        try await store.setTracker(.medication, day: day0, value: .medication([patch.id]))
        let before = try await store.snapshot()
        let counter = CommitCounter(test.writer)

        // The write first clears the day's items, then fails on the unknown id.
        let unknown = UUID()
        do {
            try await store.setTracker(.medication, day: day0, value: .medication([pill.id, unknown]))
            XCTFail("expected medicationNotFound")
        } catch let error as LogStoreError {
            XCTAssertEqual(error, .medicationNotFound(unknown))
        }

        struct Refused: Error {}
        do {
            try await store.updateSettings { settings in
                settings.name = "Not saved"
                throw Refused()
            }
            XCTFail("expected the closure's error")
        } catch is Refused {}

        let after = try await store.snapshot()
        XCTAssertEqual(after, before)
        XCTAssertEqual(after.days[day0]?.medicationsTaken, [patch])
        XCTAssertEqual(counter.commits, 0)
    }

    /// Switching a tracker off hides it and keeps its data (Req 3.3).
    func testTurningATrackerOffKeepsItsData() async throws {
        let test = try TestStore(self)
        let store = test.store
        try await store.setTracker(.pain, day: day0, value: .pain(.strong))
        try await store.setTracker(.sexualActivity, day: day0, value: .sexualActivity(SexualActivity(tags: ["x"])))
        let recorded = try await store.snapshot().days

        try await store.setTrackerEnabled(.pain, enabled: false)
        let off = try await store.snapshot()
        XCTAssertFalse(off.trackers.isEnabled(.pain))
        XCTAssertEqual(off.days, recorded)

        try await store.setTrackerEnabled(.pain, enabled: true)
        try await store.setTrackerEnabled(.sexualActivity, enabled: true)
        let on = try await store.snapshot()
        XCTAssertTrue(on.trackers.isEnabled(.pain))
        XCTAssertTrue(on.trackers.isEnabled(.sexualActivity))
        XCTAssertEqual(on.days, recorded)
    }

    func testBleedWrites() async throws {
        let store = try TestStore(self).store
        try await store.setBleed(day0, flow: nil)
        try await store.setBleed(day0 + 1, flow: .spotting)
        try await store.setTracker(.pain, day: day0 + 1, value: .pain(.mild))
        var log = try await store.snapshot()
        XCTAssertEqual(log.days[day0], DayEntry(bleed: Bleed(flow: nil, origin: .user)))
        XCTAssertEqual(log.days[day0 + 1], DayEntry(bleed: Bleed(flow: .spotting, origin: .user), pain: .mild))

        // Clearing the bleed keeps the day's other values (Req 2.4), and a day
        // with nothing left disappears.
        try await store.clearBleed(day0)
        try await store.clearBleed(day0 + 1)
        log = try await store.snapshot()
        XCTAssertNil(log.days[day0])
        XCTAssertEqual(log.days[day0 + 1], DayEntry(pain: .mild))
    }

    func testOnboardingSeedIsReplacedAndNeverOverridesAUserBleed() async throws {
        let store = try TestStore(self).store
        try await store.setBleed(day0, flow: .light)
        try await store.setOnboardingBleedStart(day0 - 20)
        var log = try await store.snapshot()
        XCTAssertEqual(log.days[day0 - 20]?.bleed, Bleed(flow: nil, origin: .onboarding))

        try await store.setOnboardingBleedStart(day0)
        log = try await store.snapshot()
        XCTAssertNil(log.days[day0 - 20])
        XCTAssertEqual(log.days[day0]?.bleed, Bleed(flow: .light, origin: .user))

        // Logging a bleed on the seed day makes it the user's.
        try await store.setOnboardingBleedStart(day0 - 25)
        try await store.setBleed(day0 - 25, flow: nil)
        try await store.setOnboardingBleedStart(nil)
        log = try await store.snapshot()
        XCTAssertEqual(log.days[day0 - 25]?.bleed, Bleed(flow: nil, origin: .user))
        XCTAssertFalse(log.days.values.contains { $0.bleed?.origin == .onboarding })
    }

    func testTrackerValuesSaveAndClear() async throws {
        let store = try TestStore(self).store
        try await store.setTracker(.mood, day: day0, value: .mood([.calm, .anxious]))
        try await store.setTracker(.sexualActivity, day: day0, value: .sexualActivity(SexualActivity(tags: ["b", "a, \"q\""])))
        try await store.setTracker(.sexDrive, day: day0, value: .sexDrive(.high))
        var entry = try await store.snapshot().days[day0]
        XCTAssertEqual(entry?.mood, [.calm, .anxious])
        XCTAssertEqual(entry?.sexualActivity, SexualActivity(tags: ["b", "a, \"q\""]))
        XCTAssertEqual(entry?.sexDrive, .high)

        try await store.setTracker(.mood, day: day0, value: .mood([]))
        try await store.setTracker(.sexualActivity, day: day0, value: nil)
        entry = try await store.snapshot().days[day0]
        XCTAssertEqual(entry, DayEntry(sexDrive: .high))
    }

    /// "No" for sexual activity (step 25c) is stored as
    /// `{"happened":false,"tags":[]}`; a yes keeps the form it had before, so
    /// no migration is needed. A No with tags is unreadable.
    func testANoForSexualActivityIsStoredAndReadBack() async throws {
        let test = try TestStore(self)
        let store = test.store
        try await store.setTracker(.sexualActivity, day: day0, value: .sexualActivity(.no))
        try await store.setTracker(.sexualActivity, day: day0 + 1, value: .sexualActivity(SexualActivity(tags: ["a"])))
        let days = try await store.snapshot().days
        XCTAssertEqual(days[day0]?.sexualActivity, .no)
        XCTAssertEqual(days[day0]?.sexualActivity?.happened, false)
        XCTAssertEqual(days[day0 + 1]?.sexualActivity, SexualActivity(tags: ["a"]))

        let stored = try await test.writer.read { db in
            try String.fetchAll(db, sql: "SELECT value FROM tracker_value ORDER BY day")
        }
        XCTAssertEqual(stored, [#"{"happened":false,"tags":[]}"#, #"{"tags":["a"]}"#])

        try await test.writer.write { db in
            try db.execute(sql: #"UPDATE tracker_value SET value = '{"happened":false,"tags":["x"]}' WHERE value = '{"tags":["a"]}'"#)
        }
        await assertThrows(LogStoreError.unreadableValue("tracker_value.value (sexualActivity)")) {
            _ = try await store.snapshot()
        }
    }

    func testSetTrackerRejectsFlowNotesAndMismatchedValues() async throws {
        let store = try TestStore(self).store
        await assertThrows(LogStoreError.trackerHasOwnWrite(.flow)) {
            try await store.setTracker(.flow, day: day0, value: nil)
        }
        await assertThrows(LogStoreError.trackerHasOwnWrite(.notes)) {
            try await store.setTracker(.notes, day: day0, value: nil)
        }
        await assertThrows(LogStoreError.valueDoesNotMatchTracker(expected: .pain, got: .energy)) {
            try await store.setTracker(.pain, day: day0, value: .energy(.low))
        }
        let log = try await store.snapshot()
        XCTAssertEqual(log, .empty)
    }

    /// Any item can be added by name and marked as taken (Req 3.6).
    func testMedicationItems() async throws {
        let store = try TestStore(self).store
        let names = ["Testosterone gel", "Combined pill", "Ölmedizin 💊", "  IUD  "]
        var items: [MedicationItem] = []
        for name in names {
            items.append(try await store.addMedication(named: name))
        }
        await assertThrows(LogStoreError.blankMedicationName) { _ = try await store.addMedication(named: " \n ") }

        try await store.setMedicationTaken(items[2].id, day: day0, taken: true)
        try await store.setMedicationTaken(items[0].id, day: day0, taken: true)
        try await store.renameMedication(items[0].id, to: "T gel")
        var log = try await store.snapshot()
        XCTAssertEqual(log.medications.map(\.name), ["T gel", "Combined pill", "Ölmedizin 💊", "  IUD  "])
        XCTAssertEqual(log.medications.map(\.id), items.map(\.id))
        XCTAssertEqual(log.days[day0]?.medicationsTaken,
                       [MedicationItem(id: items[0].id, name: "T gel"), items[2]])

        try await store.setTracker(.medication, day: day0, value: nil)
        log = try await store.snapshot()
        XCTAssertNil(log.days[day0])
        XCTAssertEqual(log.medications.count, names.count)

        let unknown = UUID()
        await assertThrows(LogStoreError.medicationNotFound(unknown)) {
            try await store.setMedicationTaken(unknown, day: day0, taken: true)
        }
        await assertThrows(LogStoreError.medicationNotFound(unknown)) {
            try await store.renameMedication(unknown, to: "x")
        }
    }

    func testNotesKeepTheirOrderAndArePrivateByDefault() async throws {
        let store = try TestStore(self).store
        let first = try await store.addNote(day: day0, text: "first, with \"quotes\"\nand a newline")
        let earlierDay = try await store.addNote(day: day0 - 1, text: "earlier day", shareable: true)
        let second = try await store.addNote(day: day0, text: "")
        XCTAssertFalse(first.shareable)

        try await store.setNoteShareable(second.id, shareable: true)
        try await store.setNoteText(second.id, text: "second\u{0}part")
        var log = try await store.snapshot()
        XCTAssertEqual(log.days[day0]?.notes, [first, Note(id: second.id, text: "second\u{0}part", shareable: true)])
        XCTAssertEqual(log.days[day0 - 1]?.notes, [earlierDay])

        try await store.deleteNote(first.id)
        try await store.deleteNote(first.id)
        log = try await store.snapshot()
        XCTAssertEqual(log.days[day0]?.notes.map(\.id), [second.id])

        await assertThrows(LogStoreError.noteNotFound(first.id)) { try await store.setNoteText(first.id, text: "x") }
        await assertThrows(LogStoreError.noteNotFound(first.id)) {
            try await store.setNoteShareable(first.id, shareable: false)
        }
    }

    func testPauses() async throws {
        let store = try TestStore(self).store
        try await store.startPause(on: day0 + 50)
        await assertThrows(LogStoreError.pauseAlreadyOpen) { try await store.startPause(on: day0 + 51) }
        var log = try await store.snapshot()
        XCTAssertEqual(log.pauses, [PauseSpan(from: day0 + 50)])

        try await store.endPause(on: day0 + 60)
        await assertThrows(LogStoreError.noOpenPause) { try await store.endPause(on: day0 + 61) }
        try await store.startPause(on: day0)
        log = try await store.snapshot()
        XCTAssertEqual(log.pauses, [PauseSpan(from: day0), PauseSpan(from: day0 + 50, to: day0 + 60)])
    }

    /// `updateSettings` writes only the columns `StoredSettings` holds. A
    /// stop all sharing stored as unconfirmed (`stop_all_pending_since`) must
    /// survive it, or the next approve would no longer wait for it.
    func testUpdatingSettingsKeepsAPendingStopAll() async throws {
        let test = try TestStore(self)
        let pending = Date(timeIntervalSince1970: 1_800_000_000)
        try await test.writer.write { db in
            try db.execute(sql: "UPDATE settings SET stop_all_pending_since = ? WHERE id = 1", arguments: [pending])
        }
        try await test.store.updateSettings { $0.themeId = "lagoon" }
        let stored = try await test.writer.read { db in
            try Date.fetchOne(db, sql: "SELECT stop_all_pending_since FROM settings WHERE id = 1")
        }
        XCTAssertEqual(stored, pending)
        let log = try await test.store.snapshot()
        XCTAssertEqual(log.settings.themeId, "lagoon")
    }

    func testSettingsSaveEveryField() async throws {
        let store = try TestStore(self).store
        var reminders = ReminderSettings(notificationsEnabled: true, daysAhead: 4)
        reminders.dailyLog = ReminderConfig(isOn: true, time: TimeOfDay(hour: 21, minute: 30), customText: "✨")
        let settings = StoredSettings(
            periodWord: "moon time", name: "Ash", pronouns: "they/them", themeId: "costumeShuffle",
            costumeLastPick: "costumeVampire",
            typicalCycleLength: 31, reminders: reminders, offerState: .consumed, appLockEnabled: true,
            biometricsEnabled: true, onboardingCompletedDay: day0, appMode: .viewerOnly)
        try await store.updateSettings { $0 = settings }
        var log = try await store.snapshot()
        XCTAssertEqual(log.settings, settings)
        XCTAssertEqual(log.cycleSettings, CycleSettings(typicalCycleLength: 31))

        try await store.updateSettings { $0.name = nil }
        log = try await store.snapshot()
        XCTAssertNil(log.settings.name)
        XCTAssertEqual(log.settings.pronouns, "they/them")
        XCTAssertEqual(log.settings.costumeLastPick, "costumeVampire", "an unrelated change keeps the pick")

        try await store.updateSettings { $0.costumeLastPick = nil }
        log = try await store.snapshot()
        XCTAssertNil(log.settings.costumeLastPick)
    }

    private func assertThrows<E: Error & Equatable>(_ expected: E, file: StaticString = #filePath, line: UInt = #line,
                                                   _ body: () async throws -> Void) async {
        do {
            try await body()
            XCTFail("expected \(expected)", file: file, line: line)
        } catch let error as E {
            XCTAssertEqual(error, expected, file: file, line: line)
        } catch {
            XCTFail("unexpected error \(error)", file: file, line: line)
        }
    }
}

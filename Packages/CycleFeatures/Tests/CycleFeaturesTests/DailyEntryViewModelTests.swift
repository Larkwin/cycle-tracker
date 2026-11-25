// DailyEntryViewModel against a real encrypted GRDBLogStore (task 8.5;
// design.md, "UI > Screens > Daily entry"; Req 2.3 to 2.5, 3.1 to 3.3, 3.5 to
// 3.8, 8.7, 11.8).
import CycleCore
import CycleFeatures
import CycleStore
import Foundation
import XCTest

@MainActor
final class DailyEntryViewModelTests: XCTestCase {
    /// Wednesday 11 November 2026.
    private let today = LocalDayCalendar.day(year: 2026, month: 11, day: 11)
    private let london = TimeZone(identifier: "Europe/London")!

    @MainActor
    private struct Harness {
        let store: GRDBLogStore
        let gated: EntryGatedLogStore
        let timer: ManualTimer
        let model: DailyEntryViewModel

        var content: DailyEntryContent {
            get throws { try XCTUnwrap(model.content) }
        }

        /// The day's entry as stored.
        func stored() async throws -> DayEntry? {
            try await store.snapshot().days[model.day]
        }
    }

    /// A running daily entry for `day` (nil for today), writing through a
    /// gated store, once its first content has arrived.
    private func open(_ store: GRDBLogStore, day: LocalDay? = nil) async throws -> Harness {
        let gated = EntryGatedLogStore(store)
        let clock = TestClock(day: today, hour: 9, timeZone: london)
        let timer = ManualTimer()
        let model = DailyEntryViewModel(store: gated, day: day, clock: clock.dayClock,
                                        sleep: { try await timer.sleep(for: $0) })
        let run = Task { await model.run() }
        addTeardownBlock {
            gated.release()
            run.cancel()
            timer.fire()
        }
        try await waitUntil("the first content") { model.content != nil }
        return Harness(store: store, gated: gated, timer: timer, model: model)
    }

    /// Waits until the model shows exactly what the store holds now.
    private func settle(_ h: Harness, file: StaticString = #filePath, line: UInt = #line) async throws {
        let log = try await h.store.snapshot()
        let expected = DailyEntryContent(day: h.model.day, today: today, log: log).entry
        try await waitUntil("the entry to match the store", file: file, line: line) {
            h.model.content?.entry == expected
        }
    }

    // MARK: Cards (Req 3.1, 3.2, 3.3, 3.8)

    func testOnlyTrackersThatAreOnAreShownWithTheBleedCardFirst() async throws {
        let h = try await open(try makeEncryptedStore(self))
        let content = try h.content
        XCTAssertEqual(content.cards, [.bleed, .pain, .symptoms, .mood, .energy, .sleep, .discharge, .medication, .notes])
        XCTAssertTrue(content.showsFlowLevels)
        XCTAssertTrue(content.sexualTrackersOff)
        XCTAssertTrue(content.isToday)
        XCTAssertTrue(content.canEdit)
        XCTAssertEqual(content.lexicon.word, "bleed")

        try await h.store.setTrackerEnabled(.energy, enabled: false)
        try await h.store.setTrackerEnabled(.notes, enabled: false)
        try await waitUntil("energy and notes to go") {
            h.model.content?.cards.contains(.energy) == false && h.model.content?.cards.contains(.notes) == false
        }
        XCTAssertEqual(try h.content.cards, [.bleed, .pain, .symptoms, .mood, .sleep, .discharge, .medication])
        XCTAssertEqual(try h.content.notes, [])
    }

    /// With every tracker on, the cards follow Req 3.1's order.
    func testEveryTrackerOnShowsTheCardsInTheOrderOfReq31() async throws {
        let store = try makeEncryptedStore(self)
        for tracker in BuiltinTracker.allCases { try await store.setTrackerEnabled(tracker, enabled: true) }
        let h = try await open(store)
        try await waitUntil("every card") { h.model.content?.cards.count == DailyEntryCard.allCases.count }
        XCTAssertEqual(try h.content.cards, [
            .bleed, .pain, .symptoms, .mood, .energy, .sleep, .physicalActivity, .discharge, .digestion,
            .sexDrive, .sexualActivity, .pregnancyTest, .medication, .notes,
        ])
        XCTAssertEqual(DailyEntryCard.allCases.map(\.tracker), BuiltinTracker.allCases,
                       "the same order as the trackers, the bleed card in flow's place")
    }

    func testValuesOfASwitchedOffTrackerAreHiddenButKept() async throws {
        let store = try makeEncryptedStore(self)
        try await store.setTracker(.pain, day: today, value: .pain(.moderate))
        try await store.setTracker(.mood, day: today, value: .mood([.calm]))
        let item = try await store.addMedication(named: "Iron tablet")
        try await store.setMedicationTaken(item.id, day: today, taken: true)
        try await store.setBleed(today, flow: .heavy)
        let h = try await open(store)
        XCTAssertEqual(try h.content.entry.pain, .moderate)
        XCTAssertEqual(try h.content.flow, .heavy)

        try await store.setTrackerEnabled(.pain, enabled: false)
        try await store.setTrackerEnabled(.medication, enabled: false)
        try await store.setTrackerEnabled(.flow, enabled: false)
        try await waitUntil("pain, medication and the flow levels to go") {
            h.model.content?.cards.contains(.pain) == false && h.model.content?.showsFlowLevels == false
        }
        let hidden = try h.content
        XCTAssertNil(hidden.entry.pain)
        XCTAssertEqual(hidden.entry.medicationsTaken, [])
        XCTAssertEqual(hidden.medications, [])
        XCTAssertEqual(hidden.entry.mood, [.calm])
        // The bleed card stays for the bleed day itself; only the level hides.
        XCTAssertEqual(hidden.cards.first, .bleed)
        XCTAssertFalse(hidden.showsFlowLevels)
        XCTAssertTrue(hidden.isBleedDay)
        XCTAssertNil(hidden.flow)

        // A hidden tracker cannot be changed from here.
        let writes = h.gated.calls.count
        await h.model.togglePain(.mild)
        await h.model.toggleFlow(.light)
        await h.model.setMedicationTaken(item.id, taken: false)
        XCTAssertEqual(h.gated.calls.count, writes)

        // The data is still stored, and shows again when switched back on.
        let stored = try await h.stored()
        XCTAssertEqual(stored?.pain, .moderate)
        XCTAssertEqual(stored?.bleed?.flow, .heavy)
        XCTAssertEqual(stored?.medicationsTaken, [item])
        try await store.setTrackerEnabled(.pain, enabled: true)
        try await store.setTrackerEnabled(.flow, enabled: true)
        try await waitUntil("pain and the flow level to return") {
            h.model.content?.entry.pain == .moderate && h.model.content?.flow == .heavy
        }
        XCTAssertEqual(try h.content.flow, .heavy)
    }

    // MARK: Save on tap, tap again to clear (Req 3.7)

    func testEachSingleChoiceTrackerSavesOnTapAndClearsOnTheSecondTap() async throws {
        let h = try await open(try makeEncryptedStore(self))

        await h.model.togglePain(.mild)
        XCTAssertEqual(try h.content.entry.pain, .mild)
        var stored = try await h.stored()
        XCTAssertEqual(stored?.pain, .mild)
        XCTAssertEqual(h.model.savedCounts[.pain], 1)
        await h.model.togglePain(.strong)
        XCTAssertEqual(try h.content.entry.pain, .strong)
        await h.model.togglePain(.strong)
        XCTAssertNil(try h.content.entry.pain)
        stored = try await h.stored()
        XCTAssertNil(stored?.pain)
        XCTAssertEqual(h.model.savedCounts[.pain], 3)

        await h.model.toggleEnergy(.okay)
        await h.model.toggleSleep(.good)
        stored = try await h.stored()
        XCTAssertEqual(stored?.energy, .okay)
        XCTAssertEqual(stored?.sleep, .good)
        XCTAssertEqual(try h.content.entry.energy, .okay)
        XCTAssertEqual(try h.content.entry.sleep, .good)
        XCTAssertEqual(h.model.savedCounts[.energy], 1)
        XCTAssertEqual(h.model.savedCounts[.sleep], 1)

        await h.model.toggleEnergy(.okay)
        await h.model.toggleSleep(.good)
        try await settle(h)
        XCTAssertNil(try h.content.entry.energy)
        XCTAssertNil(try h.content.entry.sleep)
        let cleared = try await h.stored()
        XCTAssertNil(cleared)
        XCTAssertFalse(h.model.saveFailed)
    }

    /// The pregnancy test (off by default) takes one of Positive, Negative or
    /// Unclear, and a second tap clears it.
    func testThePregnancyTestTakesOneChoice() async throws {
        let store = try makeEncryptedStore(self)
        let h = try await open(store)
        XCTAssertFalse(try h.content.cards.contains(.pregnancyTest), "off by default")
        await h.model.togglePregnancyTest(.positive)
        XCTAssertEqual(h.gated.calls, [], "a hidden tracker can't be changed")

        try await store.setTrackerEnabled(.pregnancyTest, enabled: true)
        try await waitUntil("the card") { h.model.content?.cards.contains(.pregnancyTest) == true }
        await h.model.togglePregnancyTest(.negative)
        XCTAssertEqual(try h.content.entry.pregnancyTest, .negative)
        await h.model.togglePregnancyTest(.unclear)
        var stored = try await h.stored()
        XCTAssertEqual(stored?.pregnancyTest, .unclear)
        await h.model.togglePregnancyTest(.unclear)
        stored = try await h.stored()
        XCTAssertNil(stored)
        XCTAssertEqual(h.model.savedCounts[.pregnancyTest], 3)
    }

    /// Symptoms, physical activity, discharge, and digestion and stool each
    /// take several choices; the stand-alone choice clears the others, and any
    /// other choice clears it (Req 3.9).
    func testSeveralChoicesWithTheStandAloneChoices() async throws {
        let store = try makeEncryptedStore(self)
        try await store.setTrackerEnabled(.physicalActivity, enabled: true)
        try await store.setTrackerEnabled(.digestion, enabled: true)
        let h = try await open(store)
        try await waitUntil("the cards") { h.model.content?.cards.contains(.digestion) == true }

        await h.model.toggleSymptom(.cramps)
        await h.model.toggleSymptom(.headache)
        XCTAssertEqual(try h.content.entry.symptoms, [.cramps, .headache])
        await h.model.toggleSymptom(.noSymptoms)
        XCTAssertEqual(try h.content.entry.symptoms, [.noSymptoms])
        await h.model.toggleSymptom(.acne)
        XCTAssertEqual(try h.content.entry.symptoms, [.acne])

        await h.model.togglePhysicalActivity(.walking)
        await h.model.togglePhysicalActivity(.yogaOrStretching)
        await h.model.togglePhysicalActivity(.restDay)
        XCTAssertEqual(try h.content.entry.physicalActivity, [.restDay])
        await h.model.togglePhysicalActivity(.restDay)
        XCTAssertEqual(try h.content.entry.physicalActivity, [])

        await h.model.toggleDischarge(.creamy)
        await h.model.toggleDischarge(.stretchy)
        XCTAssertEqual(try h.content.entry.discharge, [.creamy, .stretchy])
        await h.model.toggleDischarge(.noDischarge)
        XCTAssertEqual(try h.content.entry.discharge, [.noDischarge])
        await h.model.toggleDischarge(.unusualColour)
        XCTAssertEqual(try h.content.entry.discharge, [.unusualColour])

        await h.model.toggleDigestion(.allNormal)
        await h.model.toggleDigestion(.bloating)
        await h.model.toggleDigestion(.gas)
        XCTAssertEqual(try h.content.entry.digestion, [.bloating, .gas])

        let stored = try await h.stored()
        XCTAssertEqual(stored, DayEntry(symptoms: [.acne], discharge: [.unusualColour], digestion: [.bloating, .gas]))
        XCTAssertEqual(h.model.savedCounts[.symptoms], 4)
        XCTAssertEqual(h.model.savedCounts[.physicalActivity], 4)
        XCTAssertEqual(h.model.savedCounts[.discharge], 4)
        XCTAssertEqual(h.model.savedCounts[.digestion], 3)

        // Removing the last choice clears the tracker.
        await h.model.toggleSymptom(.acne)
        await h.model.toggleDischarge(.unusualColour)
        await h.model.toggleDigestion(.bloating)
        await h.model.toggleDigestion(.gas)
        try await settle(h)
        let cleared = try await h.stored()
        XCTAssertNil(cleared)
    }

    /// Switched off, digestion and physical activity hide their values and keep them.
    func testTheNewTrackersHideTheirValuesWhenOffAndKeepThem() async throws {
        let store = try makeEncryptedStore(self)
        try await store.setTracker(.digestion, day: today, value: .digestion([.nausea]))
        try await store.setTracker(.physicalActivity, day: today, value: .physicalActivity([.running]))
        try await store.setTracker(.symptoms, day: today, value: .symptoms([.fatigue]))
        let h = try await open(store)
        let content = try h.content
        XCTAssertEqual(content.entry.digestion, [], "digestion starts off")
        XCTAssertEqual(content.entry.physicalActivity, [], "physical activity starts off")
        XCTAssertEqual(content.entry.symptoms, [.fatigue], "symptoms starts on")
        try await store.setTrackerEnabled(.digestion, enabled: true)
        try await waitUntil("digestion to show") { h.model.content?.entry.digestion == [.nausea] }
        let stored = try await h.stored()
        XCTAssertEqual(stored?.physicalActivity, [.running])
    }

    func testMoodIsPickAny() async throws {
        let h = try await open(try makeEncryptedStore(self))
        // The moods added at step 25e stack like the others: no mood stands alone.
        for mood in [Mood.confident, .stressed, .moodSwings, .unmotivated] { await h.model.toggleMood(mood) }
        XCTAssertEqual(try h.content.entry.mood, [.confident, .stressed, .moodSwings, .unmotivated])
        for mood in [Mood.confident, .stressed, .moodSwings, .unmotivated] { await h.model.toggleMood(mood) }
        await h.model.toggleMood(.calm)
        await h.model.toggleMood(.anxious)
        XCTAssertEqual(try h.content.entry.mood, [.calm, .anxious])
        var stored = try await h.stored()
        XCTAssertEqual(stored?.mood, [.calm, .anxious])

        await h.model.toggleMood(.calm)
        XCTAssertEqual(try h.content.entry.mood, [.anxious])
        await h.model.toggleMood(.anxious)
        XCTAssertEqual(try h.content.entry.mood, [])
        stored = try await h.stored()
        XCTAssertNil(stored)
        XCTAssertEqual(h.model.savedCounts[.mood], 12)
    }

    /// The screen shows a tap before its write finishes (Req 11.8), and two
    /// quick taps on one option end as the second one says.
    func testATapShowsAtOnceAndQuickTapsEndAsTheLastOneSays() async throws {
        let h = try await open(try makeEncryptedStore(self))
        h.gated.hold("setTracker")
        let first = Task { await h.model.togglePain(.mild) }
        try await waitUntil("the write to be held") { h.gated.heldCount == 1 }
        XCTAssertEqual(try h.content.entry.pain, .mild)
        let unwritten = try await h.stored()
        XCTAssertNil(unwritten)

        // A second tap on the same option clears it, still before any write.
        let second = Task { await h.model.togglePain(.mild) }
        try await waitUntil("the second tap to show") { h.model.content?.entry.pain == nil }
        h.gated.release()
        await first.value
        await second.value
        try await settle(h)
        XCTAssertNil(try h.content.entry.pain)
        let stored = try await h.stored()
        XCTAssertNil(stored)
        XCTAssertEqual(h.gated.calls, ["setTracker", "setTracker"])
    }

    // MARK: Bleed and flow (Req 2.3, 2.4)

    func testAFlowLevelMakesABleedDayAndTappingItAgainKeepsTheDay() async throws {
        let store = try makeEncryptedStore(self)
        try await store.setTracker(.sleep, day: today - 3, value: .sleep(.poor))
        let h = try await open(store, day: today - 3)
        XCTAssertFalse(try h.content.isBleedDay)
        XCTAssertFalse(try h.content.isToday)

        await h.model.toggleFlow(.medium)
        XCTAssertEqual(try h.content.entry.bleed, Bleed(flow: .medium, origin: .user))
        var stored = try await h.stored()
        XCTAssertEqual(stored?.bleed, Bleed(flow: .medium, origin: .user))
        XCTAssertEqual(h.model.savedCounts[.bleed], 1)

        await h.model.toggleFlow(.medium)
        XCTAssertEqual(try h.content.entry.bleed, Bleed(flow: nil, origin: .user))
        stored = try await h.stored()
        XCTAssertEqual(stored?.bleed, Bleed(flow: nil, origin: .user))

        // Turning the switch off removes the bleed day and keeps the rest.
        await h.model.setBleedDay(false)
        XCTAssertFalse(try h.content.isBleedDay)
        stored = try await h.stored()
        XCTAssertNil(stored?.bleed)
        XCTAssertEqual(stored?.sleep, .poor)

        await h.model.setBleedDay(true)
        XCTAssertEqual(try h.content.entry.bleed, Bleed(flow: nil, origin: .user))
        stored = try await h.stored()
        XCTAssertEqual(stored?.bleed, Bleed(flow: nil, origin: .user))
        XCTAssertEqual(h.model.savedCounts[.bleed], 4)

        // Switching it on again changes nothing.
        let writes = h.gated.calls.count
        await h.model.setBleedDay(true)
        XCTAssertEqual(h.gated.calls.count, writes)
    }

    func testTheBleedSwitchWorksWithFlowSwitchedOff() async throws {
        let store = try makeEncryptedStore(self)
        try await store.setTrackerEnabled(.flow, enabled: false)
        let h = try await open(store, day: today - 1)
        XCTAssertEqual(try h.content.cards.first, .bleed)
        XCTAssertFalse(try h.content.showsFlowLevels)

        await h.model.setBleedDay(true)
        var stored = try await h.stored()
        XCTAssertEqual(stored?.bleed, Bleed(flow: nil, origin: .user))
        await h.model.setBleedDay(false)
        stored = try await h.stored()
        XCTAssertNil(stored)
    }

    // MARK: Future days (Req 2.5)

    func testAFutureDayIsRejectedBeforeAnyWrite() async throws {
        let store = try makeEncryptedStore(self)
        try await store.setTrackerEnabled(.sexDrive, enabled: true)
        try await store.setTrackerEnabled(.sexualActivity, enabled: true)
        let item = try await store.addMedication(named: "Iron tablet")
        let h = try await open(store, day: today + 1)
        XCTAssertFalse(h.model.canEdit)
        XCTAssertFalse(try h.content.canEdit)
        let writes = h.gated.calls.count

        await h.model.toggleFlow(.light)
        await h.model.setBleedDay(true)
        await h.model.togglePain(.mild)
        await h.model.toggleMood(.calm)
        await h.model.toggleEnergy(.low)
        await h.model.toggleSleep(.poor)
        await h.model.toggleDischarge(.other)
        await h.model.toggleSexDrive(.high)
        await h.model.toggleSexualActivity()
        let tagAdded = await h.model.addActivityTag("tag")
        await h.model.setMedicationTaken(item.id, taken: true)
        let added = await h.model.addMedication(named: "Gel")
        let note = h.model.addNote()
        await h.model.flushNotes()

        XCTAssertFalse(tagAdded)
        XCTAssertNil(added)
        XCTAssertNil(note)
        XCTAssertEqual(h.gated.calls.count, writes)
        let stored = try await store.snapshot()
        XCTAssertNil(stored.days[today + 1])
        XCTAssertEqual(stored.medications, [item])
    }

    // MARK: Medication and hormones (Req 3.6)

    func testMedicationItemsAreAddedByAnyNameAndMarkedTaken() async throws {
        let h = try await open(try makeEncryptedStore(self))
        XCTAssertEqual(try h.content.medications, [])

        let blank = await h.model.addMedication(named: "   ")
        XCTAssertNil(blank)
        XCTAssertEqual(h.gated.calls, [])
        XCTAssertFalse(h.model.saveFailed)

        let added = await h.model.addMedication(named: "  Testosterone gel ")
        let gel = try XCTUnwrap(added)
        XCTAssertEqual(gel.name, "Testosterone gel")
        XCTAssertEqual(try h.content.medications, [gel])
        XCTAssertFalse(try h.content.isTaken(gel.id))
        XCTAssertEqual(h.model.savedCounts[.medication], 1)
        let addedPill = await h.model.addMedication(named: "Contraceptive pill")
        let pill = try XCTUnwrap(addedPill)
        XCTAssertEqual(try h.content.medications, [gel, pill])

        await h.model.setMedicationTaken(gel.id, taken: true)
        XCTAssertTrue(try h.content.isTaken(gel.id))
        XCTAssertFalse(try h.content.isTaken(pill.id))
        var stored = try await h.stored()
        XCTAssertEqual(stored?.medicationsTaken, [gel])

        await h.model.setMedicationTaken(gel.id, taken: false)
        XCTAssertFalse(try h.content.isTaken(gel.id))
        stored = try await h.stored()
        XCTAssertNil(stored)
        XCTAssertEqual(h.model.savedCounts[.medication], 4)
        let medications = try await h.store.snapshot().medications
        XCTAssertEqual(medications, [gel, pill])
    }

    // MARK: Notes (Req 8.7)

    func testANoteIsAddedEditedSharedAndDeleted() async throws {
        let h = try await open(try makeEncryptedStore(self))
        let empty = try XCTUnwrap(try h.content.notes.first)
        XCTAssertEqual(try h.content.notes.count, 1)
        XCTAssertEqual(empty.text, "")
        XCTAssertFalse(empty.shareable)
        XCTAssertFalse(empty.isSaved)
        XCTAssertFalse(try h.content.canAddNote)

        // Typing shows at once and saves after the pause.
        h.model.editNote(empty.id, text: "Slept badly")
        XCTAssertEqual(try h.content.notes.first?.text, "Slept badly")
        try await waitUntil("the save timer to start") { h.timer.waitingCount == 1 }
        XCTAssertEqual(h.timer.requested, [DailyEntryViewModel.defaultNoteSaveDelay])
        var stored = try await h.stored()
        XCTAssertNil(stored)
        h.timer.fire()
        try await waitUntil("the note to be stored") { h.model.content?.notes.first?.isSaved == true }
        stored = try await h.stored()
        let note = try XCTUnwrap(stored?.notes.first)
        XCTAssertEqual(note.text, "Slept badly")
        XCTAssertFalse(note.shareable, "a new note is private")
        XCTAssertEqual(try h.content.notes.first?.id, empty.id, "the field keeps its id")
        XCTAssertTrue(try h.content.canAddNote)

        // Share this note.
        await h.model.setNoteShareable(empty.id, shareable: true)
        XCTAssertEqual(try h.content.notes.first?.shareable, true)
        stored = try await h.stored()
        XCTAssertEqual(stored?.notes.first?.shareable, true)

        // More typing saves into the same note.
        h.model.editNote(empty.id, text: "Slept badly, better by noon")
        try await waitUntil("the save timer to start") { h.timer.waitingCount == 1 }
        h.timer.fire()
        try await waitUntil("the text to be stored") {
            h.model.savedCounts[.notes] == 3
        }
        stored = try await h.stored()
        XCTAssertEqual(stored?.notes, [Note(id: note.id, text: "Slept badly, better by noon", shareable: true)])

        // A second note.
        let second = try XCTUnwrap(h.model.addNote())
        XCTAssertEqual(try h.content.notes.map(\.id), [empty.id, second])
        XCTAssertFalse(try h.content.canAddNote)
        XCTAssertEqual(h.model.addNote(), second, "only one empty field at a time")
        h.model.editNote(second, text: "Walked to work")
        await h.model.flushNotes()
        stored = try await h.stored()
        XCTAssertEqual(stored?.notes.map(\.text), ["Slept badly, better by noon", "Walked to work"])
        XCTAssertEqual(stored?.notes.map(\.shareable), [true, false])

        // Deleting both leaves one empty field.
        await h.model.deleteNote(empty.id)
        await h.model.deleteNote(second)
        try await settle(h)
        stored = try await h.stored()
        XCTAssertNil(stored)
        let fields = try h.content.notes
        XCTAssertEqual(fields.count, 1)
        XCTAssertEqual(fields.first?.text, "")
        XCTAssertEqual(fields.first?.isSaved, false)
    }

    func testAnEmptyFieldTakesItsShareSwitchAndClearingTextDeletesTheNote() async throws {
        let h = try await open(try makeEncryptedStore(self), day: today - 2)
        let field = try XCTUnwrap(try h.content.notes.first)

        // The switch on an empty field writes nothing yet.
        await h.model.setNoteShareable(field.id, shareable: true)
        XCTAssertEqual(h.gated.calls, [])
        XCTAssertEqual(try h.content.notes.first?.shareable, true)

        h.model.editNote(field.id, text: "For the group")
        await h.model.flushNotes()
        var stored = try await h.stored()
        XCTAssertEqual(stored?.notes.map(\.text), ["For the group"])
        XCTAssertEqual(stored?.notes.first?.shareable, true)

        // Clearing the text deletes the stored note; the field and switch stay.
        h.model.editNote(field.id, text: "  ")
        await h.model.flushNotes()
        stored = try await h.stored()
        XCTAssertNil(stored)
        try await settle(h)
        XCTAssertEqual(try h.content.notes, [EntryNote(id: field.id, text: "  ", shareable: true, isSaved: false)])

        h.model.editNote(field.id, text: "Back again")
        await h.model.flushNotes()
        stored = try await h.stored()
        XCTAssertEqual(stored?.notes.map(\.text), ["Back again"])
        XCTAssertEqual(stored?.notes.first?.shareable, true)
        try await settle(h)
        XCTAssertEqual(try h.content.notes.map(\.id), [field.id])
    }

    func testStoredNotesAreShownInOrder() async throws {
        let store = try makeEncryptedStore(self)
        let first = try await store.addNote(day: today, text: "One", shareable: true)
        let second = try await store.addNote(day: today, text: "Two")
        _ = try await store.addNote(day: today - 1, text: "Another day")
        let h = try await open(store)
        XCTAssertEqual(try h.content.notes, [EntryNote(saved: first), EntryNote(saved: second)])
        XCTAssertTrue(try h.content.canAddNote)
    }

    // MARK: Sex drive and sexual activity (Req 3.5, 3.8)

    func testSexDriveAndSexualActivityAreOffByDefaultAndShownOnceSwitchedOn() async throws {
        let store = try makeEncryptedStore(self)
        try await store.setTracker(.sexualActivity, day: today - 5, value: .sexualActivity(SexualActivity(tags: ["relaxed"])))
        let h = try await open(store)
        XCTAssertFalse(try h.content.cards.contains(.sexDrive))
        XCTAssertFalse(try h.content.cards.contains(.sexualActivity))
        XCTAssertEqual(try h.content.activityTags, [])
        await h.model.toggleSexDrive(.high)
        await h.model.toggleSexualActivity()
        XCTAssertEqual(h.gated.calls, [])

        try await store.setTrackerEnabled(.sexDrive, enabled: true)
        try await store.setTrackerEnabled(.sexualActivity, enabled: true)
        try await waitUntil("both cards") { h.model.content?.cards.contains(.sexualActivity) == true }
        let content = try h.content
        XCTAssertEqual(content.cards, [.bleed, .pain, .symptoms, .mood, .energy, .sleep, .discharge, .sexDrive,
                                       .sexualActivity, .medication, .notes])
        XCTAssertFalse(content.sexualTrackersOff)
        XCTAssertEqual(content.activityTags, ["relaxed"], "tags from other days are offered")

        await h.model.toggleSexDrive(.high)
        XCTAssertEqual(try h.content.entry.sexDrive, .high)
        await h.model.toggleSexDrive(.high)
        XCTAssertNil(try h.content.entry.sexDrive)
        await h.model.toggleSexDrive(.low)

        // Yes, then tags.
        await h.model.toggleSexualActivity()
        XCTAssertEqual(try h.content.entry.sexualActivity, SexualActivity())
        let blankAccepted = await h.model.addActivityTag("  ")
        XCTAssertFalse(blankAccepted)
        await h.model.addActivityTag(" Relaxed ")
        await h.model.addActivityTag("morning")
        XCTAssertEqual(try h.content.entry.sexualActivity?.tags, ["relaxed", "morning"], "an existing tag keeps its spelling")
        XCTAssertEqual(try h.content.activityTags, ["morning", "relaxed"])
        var stored = try await h.stored()
        XCTAssertEqual(stored?.sexualActivity, SexualActivity(tags: ["relaxed", "morning"]))
        XCTAssertEqual(stored?.sexDrive, .low)

        // Step 25e: typing a built-in choice's name, in any letter case, picks
        // that choice and makes no tag; typing it again changes nothing.
        let choiceAccepted = await h.model.addActivityTag(" SOLO ")
        XCTAssertTrue(choiceAccepted)
        await h.model.addActivityTag("solo")
        XCTAssertEqual(try h.content.entry.sexualActivity?.choices, [.solo])
        XCTAssertEqual(try h.content.entry.sexualActivity?.tags, ["relaxed", "morning"])
        XCTAssertEqual(try h.content.activityTags, ["morning", "relaxed"])
        await h.model.toggleActivityChoice(.solo)

        // Removing every tag keeps the yes; tapping Yes again clears it all.
        await h.model.toggleActivityTag("relaxed")
        await h.model.toggleActivityTag("morning")
        XCTAssertEqual(try h.content.entry.sexualActivity, SexualActivity())
        await h.model.toggleSexualActivity()
        XCTAssertNil(try h.content.entry.sexualActivity)
        stored = try await h.stored()
        XCTAssertNil(stored?.sexualActivity)

        // Tapping an offered tag records the yes with it.
        await h.model.toggleActivityTag("relaxed")
        stored = try await h.stored()
        XCTAssertEqual(stored?.sexualActivity, SexualActivity(tags: ["relaxed"]))
    }

    /// "No" beside "Yes" (step 25c): it records that it didn't happen, and
    /// tapping the chosen answer clears it. Yes after No, No after a yes with
    /// tags, and a tag on a No each switch the answer.
    /// The built-in choices (step 25e) sit beside the tags and are picked
    /// together. A choice records the yes, also after "No"; "No" removes the
    /// choices with the tags; "Yes" tapped again clears everything (Req 3.5).
    func testTheBuiltInChoicesArePickedTogetherAndBelongToAYes() async throws {
        let store = try makeEncryptedStore(self)
        try await store.setTrackerEnabled(.sexualActivity, enabled: true)
        let h = try await open(store)

        await h.model.toggleActivityChoice(.solo)
        await h.model.toggleActivityChoice(.orgasm)
        await h.model.addActivityTag("morning")
        var stored = try await h.stored()
        XCTAssertEqual(stored?.sexualActivity, SexualActivity(choices: [.solo, .orgasm], tags: ["morning"]))
        await h.model.toggleActivityChoice(.solo)
        XCTAssertEqual(try h.content.entry.sexualActivity, SexualActivity(choices: [.orgasm], tags: ["morning"]))
        // Orgasm and No orgasm are not stand-alone: they can be picked together.
        await h.model.toggleActivityChoice(.noOrgasm)
        XCTAssertEqual(try h.content.entry.sexualActivity?.choices, [.orgasm, .noOrgasm])

        await h.model.toggleNoSexualActivity()
        stored = try await h.stored()
        XCTAssertEqual(stored?.sexualActivity, .no)
        await h.model.toggleActivityChoice(.partnered)
        stored = try await h.stored()
        XCTAssertEqual(stored?.sexualActivity, SexualActivity(choices: [.partnered]))
        // Removing the last choice keeps the yes; tapping Yes clears it all.
        await h.model.toggleActivityChoice(.partnered)
        XCTAssertEqual(try h.content.entry.sexualActivity, SexualActivity())
        await h.model.toggleSexualActivity()
        stored = try await h.stored()
        XCTAssertNil(stored?.sexualActivity)
    }

    func testNoRecordsThatItDidNotHappenAndTappingTheChosenAnswerClearsIt() async throws {
        let store = try makeEncryptedStore(self)
        try await store.setTrackerEnabled(.sexualActivity, enabled: true)
        let h = try await open(store)

        await h.model.toggleNoSexualActivity()
        XCTAssertEqual(try h.content.entry.sexualActivity, .no)
        XCTAssertEqual(try h.content.entry.sexualActivity?.happened, false)
        var stored = try await h.stored()
        XCTAssertEqual(stored?.sexualActivity, .no)
        await h.model.toggleNoSexualActivity()
        XCTAssertNil(try h.content.entry.sexualActivity)
        stored = try await h.stored()
        XCTAssertNil(stored?.sexualActivity, "a day with only a cleared No has nothing logged")

        // No, then Yes: a yes with no tags.
        await h.model.toggleNoSexualActivity()
        await h.model.toggleSexualActivity()
        stored = try await h.stored()
        XCTAssertEqual(stored?.sexualActivity, SexualActivity())
        XCTAssertEqual(stored?.sexualActivity?.happened, true)

        // A yes with tags, then No: the tags go.
        await h.model.addActivityTag("morning")
        await h.model.toggleNoSexualActivity()
        stored = try await h.stored()
        XCTAssertEqual(stored?.sexualActivity, .no)
        XCTAssertEqual(stored?.sexualActivity?.tags, [])
        try await waitUntil("no day has the tag any more") { h.model.content?.activityTags == [] }

        // A tag on a No records the yes with it, typed or offered.
        await h.model.addActivityTag("evening")
        stored = try await h.stored()
        XCTAssertEqual(stored?.sexualActivity, SexualActivity(tags: ["evening"]))
        await h.model.toggleNoSexualActivity()
        await h.model.toggleActivityTag("evening")
        stored = try await h.stored()
        XCTAssertEqual(stored?.sexualActivity, SexualActivity(tags: ["evening"]))
    }

    // MARK: Failed writes

    func testAFailedWriteRollsBackTheValueAndSetsTheFailure() async throws {
        let store = try makeEncryptedStore(self)
        try await store.setTracker(.sleep, day: today, value: .sleep(.okay))
        let h = try await open(store)

        h.gated.failNext("setTracker")
        await h.model.toggleSleep(.good)
        XCTAssertEqual(try h.content.entry.sleep, .okay)
        XCTAssertEqual(h.model.failedCard, .sleep)
        XCTAssertEqual(try h.content.failedCard, .sleep)
        XCTAssertTrue(try h.content.saveFailed)
        XCTAssertNil(h.model.savedCounts[.sleep])

        // The next tap clears the failure.
        await h.model.toggleSleep(.good)
        XCTAssertEqual(try h.content.entry.sleep, .good)
        XCTAssertNil(h.model.failedCard)

        h.gated.failNext("setBleed")
        await h.model.toggleFlow(.light)
        XCTAssertFalse(try h.content.isBleedDay)
        XCTAssertEqual(h.model.failedCard, .bleed)

        let item = try await store.addMedication(named: "Iron tablet")
        try await waitUntil("the item") { h.model.content?.medications == [item] }
        h.gated.failNext("setMedicationTaken")
        await h.model.setMedicationTaken(item.id, taken: true)
        XCTAssertFalse(try h.content.isTaken(item.id))
        XCTAssertEqual(h.model.failedCard, .medication)

        h.gated.failNext("addMedication")
        let added = await h.model.addMedication(named: "Gel")
        XCTAssertNil(added)
        XCTAssertEqual(h.model.failedCard, .medication)
        XCTAssertEqual(try h.content.medications, [item])
    }

    func testAFailedShareSwitchOrDeleteOnANoteIsUndone() async throws {
        let store = try makeEncryptedStore(self)
        let note = try await store.addNote(day: today, text: "Private")
        let h = try await open(store)

        h.gated.failNext("setNoteShareable")
        await h.model.setNoteShareable(note.id, shareable: true)
        XCTAssertEqual(try h.content.notes.first?.shareable, false)
        XCTAssertEqual(h.model.failedCard, .notes)

        h.gated.failNext("deleteNote")
        await h.model.deleteNote(note.id)
        XCTAssertEqual(try h.content.notes, [EntryNote(saved: note)])
        XCTAssertEqual(h.model.failedCard, .notes)
        let stored = try await h.stored()
        XCTAssertEqual(stored?.notes, [note])

        // A failed text save keeps the typing and tries again on close.
        h.gated.failNext("setNoteText")
        h.model.editNote(note.id, text: "Private, edited")
        await h.model.flushNotes()
        XCTAssertEqual(h.model.failedCard, .notes)
        XCTAssertEqual(try h.content.notes.first?.text, "Private, edited")
        await h.model.flushNotes()
        let retried = try await h.stored()
        XCTAssertEqual(retried?.notes.first?.text, "Private, edited")
    }
}

/// Passes every call to a real store. A test can hold back calls to a named
/// write until `release()`, or make the next call to one fail.
private final class EntryGatedLogStore: LogStore, @unchecked Sendable {
    struct InjectedFailure: Error {}

    let base: any LogStore
    private let lock = NSLock()
    private var held: Set<String> = []
    private var failing: Set<String> = []
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var names: [String] = []

    init(_ base: any LogStore) {
        self.base = base
    }

    /// Writes called so far, in order.
    var calls: [String] { lock.withLock { names } }
    /// Calls waiting for `release()`.
    var heldCount: Int { lock.withLock { waiting.count } }

    func hold(_ name: String) {
        lock.withLock { _ = held.insert(name) }
    }

    func failNext(_ name: String) {
        lock.withLock { _ = failing.insert(name) }
    }

    func release() {
        let resumed = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            held.removeAll()
            defer { waiting.removeAll() }
            return waiting
        }
        for continuation in resumed { continuation.resume() }
    }

    private func pass(_ name: String) async throws {
        let fail = lock.withLock { () -> Bool in
            names.append(name)
            return failing.remove(name) != nil
        }
        if fail { throw InjectedFailure() }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let wait = lock.withLock { () -> Bool in
                guard held.contains(name) else { return false }
                waiting.append(continuation)
                return true
            }
            if !wait { continuation.resume() }
        }
    }

    func setBleed(_ day: LocalDay, flow: FlowLevel?) async throws {
        try await pass("setBleed")
        try await base.setBleed(day, flow: flow)
    }

    func clearBleed(_ day: LocalDay) async throws {
        try await pass("clearBleed")
        try await base.clearBleed(day)
    }

    func setTracker(_ id: TrackerID, day: LocalDay, value: TrackerValue?) async throws {
        try await pass("setTracker")
        try await base.setTracker(id, day: day, value: value)
    }

    func observe() -> AsyncStream<RawLog> { base.observe() }

    func setOnboardingBleedStart(_ day: LocalDay?) async throws {
        try await pass("setOnboardingBleedStart")
        try await base.setOnboardingBleedStart(day)
    }

    func restoreBleed(_ day: LocalDay, to bleed: Bleed?) async throws {
        try await pass("restoreBleed")
        try await base.restoreBleed(day, to: bleed)
    }

    func setTrackerEnabled(_ id: TrackerID, enabled: Bool) async throws {
        try await pass("setTrackerEnabled")
        try await base.setTrackerEnabled(id, enabled: enabled)
    }

    func addMedication(named name: String) async throws -> MedicationItem {
        try await pass("addMedication")
        return try await base.addMedication(named: name)
    }

    func renameMedication(_ id: UUID, to name: String) async throws {
        try await pass("renameMedication")
        try await base.renameMedication(id, to: name)
    }

    func setMedicationTaken(_ id: UUID, day: LocalDay, taken: Bool) async throws {
        try await pass("setMedicationTaken")
        try await base.setMedicationTaken(id, day: day, taken: taken)
    }

    func addNote(day: LocalDay, text: String, shareable: Bool) async throws -> Note {
        try await pass("addNote")
        return try await base.addNote(day: day, text: text, shareable: shareable)
    }

    func setNoteText(_ id: UUID, text: String) async throws {
        try await pass("setNoteText")
        try await base.setNoteText(id, text: text)
    }

    func setNoteShareable(_ id: UUID, shareable: Bool) async throws {
        try await pass("setNoteShareable")
        try await base.setNoteShareable(id, shareable: shareable)
    }

    func deleteNote(_ id: UUID) async throws {
        try await pass("deleteNote")
        try await base.deleteNote(id)
    }

    func startPause(on day: LocalDay) async throws {
        try await pass("startPause")
        try await base.startPause(on: day)
    }

    func endPause(on day: LocalDay) async throws {
        try await pass("endPause")
        try await base.endPause(on: day)
    }

    func updateSettings(_ change: @escaping @Sendable (inout StoredSettings) throws -> Void) async throws {
        try await pass("updateSettings")
        try await base.updateSettings(change)
    }

    func addCircleMember(label: String, categories: Set<ShareCategory>) async throws -> CircleMember {
        try await pass("addCircleMember")
        return try await base.addCircleMember(label: label, categories: categories)
    }

    func setCircleCategories(_ categories: Set<ShareCategory>, for member: UUID) async throws {
        try await pass("setCircleCategories")
        try await base.setCircleCategories(categories, for: member)
    }

    func setCircleMemberState(_ status: CircleMember.Status, grantID: GrantID?, grantBindMac: Data?,
                              for member: UUID) async throws {
        try await pass("setCircleMemberState")
        try await base.setCircleMemberState(status, grantID: grantID, grantBindMac: grantBindMac, for: member)
    }

    func removeCircleMember(_ member: UUID) async throws {
        try await pass("removeCircleMember")
        try await base.removeCircleMember(member)
    }

    func snapshot() async throws -> RawLog { try await base.snapshot() }
}

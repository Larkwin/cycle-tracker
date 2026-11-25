// Example tests for `project`, `ViewerSnapshot` and the category mapping
// (task 4.1; Req 8.1, 8.5, 8.6, 8.7, 8.10). The property tests for the same
// rules are tasks 4.2, 4.3 and 4.6.

@testable import CycleCore
import CryptoKit
import Foundation
import XCTest

// MARK: - Fixtures

private let today: LocalDay = 1_000
private let allCategories = Set(ShareCategory.allCases)
private let allTrackers = TrackerSettings(enabled: Set(BuiltinTracker.allCases))
private let owner = OwnerDisplay(name: "Alex", pronouns: "they/them", lexicon: Lexicon(periodWord: "visitor"))

private func uuid(_ n: Int) -> UUID {
    UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!
}

private let iron = MedicationItem(id: uuid(1), name: "Iron tablet")
private let gel = MedicationItem(id: uuid(2), name: "Testosterone gel")

/// Data for every built-in tracker inside the window. Today is day 11 of a cycle
/// that started on day 990.
private let richDays: [LocalDay: DayEntry] = [
    990: DayEntry(bleed: Bleed(flow: .heavy)),
    991: DayEntry(bleed: Bleed(flow: .medium), pain: .moderate, symptoms: [.fatigue, .cramps]),
    992: DayEntry(bleed: Bleed()),
    996: DayEntry(mood: [.low, .calm], energy: .low, sleep: .poor, physicalActivity: [.yogaOrStretching, .walking]),
    997: DayEntry(discharge: [.stretchy, .creamy], digestion: [.bloating], sexDrive: .high,
                  sexualActivity: SexualActivity(choices: [.orgasm, .solo], tags: ["relaxed", "morning"])),
    998: DayEntry(pregnancyTest: .negative, medicationsTaken: [gel, iron], notes: [
        Note(id: uuid(10), text: "Felt fine", shareable: true),
        Note(id: uuid(11), text: "Private thought"),
    ]),
    1_000: DayEntry(energy: .high, sexualActivity: SexualActivity()),
]

/// What `derive` would give for `richDays` with a prediction in place. Built by
/// hand so these tests do not depend on the prediction algorithm.
private let richState = CycleState(
    cycles: [Cycle(start: 990, length: nil, bleedLength: 3, isValid: false)],
    currentCycleDay: 11,
    prediction: .estimate(range: 1_016...1_018, early: true, irregular: false),
    marks: [:],
    stats: nil
)

private let emptyState = CycleState(
    cycles: [], currentCycleDay: nil, prediction: .none(reason: .noUserBleedYet), marks: [:], stats: nil
)

private func projected(
    _ days: [LocalDay: DayEntry] = richDays,
    state: CycleState = richState,
    grant: Set<ShareCategory> = allCategories,
    trackers: TrackerSettings = allTrackers,
    seq: UInt64 = 0
) -> ViewerSnapshot {
    project(state: state, days: days, owner: owner, grant: ShareGrantSettings(categories: grant),
            trackers: trackers, today: today, seq: seq)
}

/// The encoding `ShareCrypto` seals: JSON with sorted keys.
private func encoded<T: Encodable>(_ value: T) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return try encoder.encode(value)
}

/// Every subset of the seven categories.
private let everyGrant: [Set<ShareCategory>] = (0..<(1 << ShareCategory.allCases.count)).map { mask in
    Set(ShareCategory.allCases.enumerated().filter { mask & (1 << $0.offset) != 0 }.map(\.element))
}

/// `days` with every value of `tracker` cleared.
private func removing(_ tracker: BuiltinTracker, from days: [LocalDay: DayEntry]) -> [LocalDay: DayEntry] {
    days.mapValues { entry in
        var entry = entry
        switch tracker {
        case .flow: entry.bleed?.flow = nil
        case .pain: entry.pain = nil
        case .symptoms: entry.symptoms = []
        case .mood: entry.mood = []
        case .energy: entry.energy = nil
        case .sleep: entry.sleep = nil
        case .physicalActivity: entry.physicalActivity = []
        case .discharge: entry.discharge = []
        case .digestion: entry.digestion = []
        case .sexDrive: entry.sexDrive = nil
        case .sexualActivity: entry.sexualActivity = nil
        case .pregnancyTest: entry.pregnancyTest = nil
        case .medication: entry.medicationsTaken = []
        case .notes: entry.notes = []
        }
        return entry
    }
}

final class ProjectionTests: XCTestCase {
    // MARK: All seven slots (Req 8.5, 8.10)

    func testEverySlotIsPresentForEveryGrant() {
        for grant in everyGrant {
            let logs: [([LocalDay: DayEntry], CycleState)] = [(richDays, richState), ([:], emptyState)]
            for (days, state) in logs {
                let snapshot = projected(days, state: state, grant: grant)
                XCTAssertEqual(Set(snapshot.slots.keys), allCategories, "grant \(grant)")
                for category in allCategories.subtracting(grant) {
                    XCTAssertEqual(snapshot[category], .empty, "\(category) is withheld in grant \(grant)")
                }
            }
        }
    }

    func testSlotsEncodeAsAnObjectKeyedByCategory() throws {
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded(projected())) as? [String: Any])
        let slots = try XCTUnwrap(object["slots"] as? [String: Any])
        XCTAssertEqual(Set(slots.keys), Set(ShareCategory.allCases.map(\.rawValue)))
    }

    func testDecodingFillsMissingSlotsAndNormalisesEmptyOnes() throws {
        let json = #"{"schema":1,"seq":3,"owner":{"periodWord":"bleed"},"slots":{"bleedDays":{"bleedDays":{"days":[]}}}}"#
        let snapshot = try JSONDecoder().decode(ViewerSnapshot.self, from: Data(json.utf8))
        XCTAssertEqual(snapshot, ViewerSnapshot(schema: 1, seq: 3, owner: OwnerDisplay()))
        XCTAssertEqual(Set(snapshot.slots.keys), allCategories)
        XCTAssertTrue(snapshot.slots.values.allSatisfy { $0 == .empty })
    }

    // MARK: Nothing by default (Req 8.1, 8.6)

    func testADefaultGrantProjectsNothing() {
        XCTAssertEqual(ShareGrantSettings().categories, [])
        let snapshot = project(state: richState, days: richDays, owner: owner, grant: ShareGrantSettings(),
                               trackers: allTrackers, today: today)
        XCTAssertEqual(snapshot, ViewerSnapshot(owner: owner))
        XCTAssertTrue(snapshot.slots.values.allSatisfy { $0 == .empty })
    }

    // MARK: Category mapping

    func testEachCategoryCarriesItsMappedData() {
        let snapshot = projected(seq: 5)
        XCTAssertEqual(snapshot.schema, ViewerSnapshot.currentSchema)
        XCTAssertEqual(snapshot.seq, 5)
        XCTAssertEqual(snapshot.owner.periodWord, "visitor")

        XCTAssertEqual(snapshot[.cycleAndPrediction], .cycleAndPrediction(cycle: SharedCycle(
            currentCycleDay: 11, phase: .after, predictedRange: 1_016...1_018
        )))
        XCTAssertEqual(snapshot[.bleedDays], .bleedDays(days: [
            SharedBleedDay(day: 990, flow: .heavy),
            SharedBleedDay(day: 991, flow: .medium),
            SharedBleedDay(day: 992, flow: nil),
        ]))
        // Several choices go in option order.
        XCTAssertEqual(snapshot[.moodAndEnergy], .moodAndEnergy(days: [
            SharedMoodAndEnergyDay(day: 996, mood: [.calm, .low], energy: .low, sleep: .poor,
                                   physicalActivity: [.walking, .yogaOrStretching]),
            SharedMoodAndEnergyDay(day: 1_000, energy: .high),
        ]))
        XCTAssertEqual(snapshot[.painAndSymptoms], .painAndSymptoms(days: [
            SharedPainAndSymptomsDay(day: 991, pain: .moderate, symptoms: [.cramps, .fatigue]),
            SharedPainAndSymptomsDay(day: 997, discharge: [.creamy, .stretchy], digestion: [.bloating]),
        ]))
        XCTAssertEqual(snapshot[.sexualActivityAndSexDrive], .sexualActivityAndSexDrive(days: [
            SharedSexualActivityDay(day: 997, sexDrive: .high,
                                    sexualActivity: SharedSexualActivity(choices: [.solo, .orgasm],
                                                                         tags: ["morning", "relaxed"])),
            SharedSexualActivityDay(day: 1_000, sexualActivity: SharedSexualActivity()),
        ]))
        XCTAssertEqual(snapshot[.medicationAndHormones], .medicationAndHormones(days: [
            SharedMedicationDay(day: 998, taken: ["Iron tablet", "Testosterone gel"]),
        ]))
        XCTAssertEqual(snapshot[.notes], .notes(notes: [SharedNote(day: 998, text: "Felt fine")]))
    }

    func testTrackersMapToTheDesignCategories() {
        // The pregnancy test is in no category (Req 7.5, 8.5).
        let expected: [BuiltinTracker: ShareCategory] = [
            .flow: .bleedDays,
            .mood: .moodAndEnergy, .energy: .moodAndEnergy, .sleep: .moodAndEnergy, .physicalActivity: .moodAndEnergy,
            .pain: .painAndSymptoms, .symptoms: .painAndSymptoms, .discharge: .painAndSymptoms,
            .digestion: .painAndSymptoms,
            .sexDrive: .sexualActivityAndSexDrive, .sexualActivity: .sexualActivityAndSexDrive,
            .medication: .medicationAndHormones,
            .notes: .notes,
        ]
        for tracker in BuiltinTracker.allCases {
            XCTAssertEqual(tracker.shareCategory, expected[tracker], "\(tracker)")
        }
        XCTAssertNil(BuiltinTracker.pregnancyTest.shareCategory)
    }

    // MARK: The pregnancy test is never shared (Req 7.5, 8.5)

    /// With every category and every tracker on, a day's pregnancy test result
    /// changes nothing in the projection or its encoding: the copy has no field
    /// for it.
    func testThePregnancyTestIsNeverProjected() throws {
        for result in PregnancyTestResult.allCases {
            var days = richDays
            days[999] = DayEntry(pregnancyTest: result)
            days[1_000]?.pregnancyTest = result
            let shared = projected(days)
            XCTAssertEqual(shared, projected(removing(.pregnancyTest, from: days)), "\(result)")
            let json = String(decoding: try encoded(shared), as: UTF8.self).lowercased()
            XCTAssertFalse(json.contains("pregnan"), "\(result)")
            XCTAssertFalse(json.contains(result.rawValue), "\(result): \(json)")
        }
        // Not even as a day with something on it.
        let onlyATest = projected([999: DayEntry(pregnancyTest: .positive)], state: emptyState)
        XCTAssertEqual(onlyATest, ViewerSnapshot(owner: owner))
    }

    // MARK: Schema 2, and schema 1 still read

    /// Schema 2 since step 25e. A Viewer opens a copy at either schema; a
    /// schema 1 copy lacks the new fields, which read as empty, and its single
    /// discharge value reads as a one-item list.
    func testASchema1CopyStillOpensWithTheNewFieldsEmpty() throws {
        XCTAssertEqual(ViewerSnapshot.currentSchema, 2)
        XCTAssertEqual(ViewerSnapshot.readableSchemas, [2, 1])
        let key = ShareCrypto.makeGrantKey()
        let grantId = uuid(100)
        let old = #"""
        {"owner":{"periodWord":"bleed"},"schema":1,"seq":4,"slots":{\#
        "moodAndEnergy":{"moodAndEnergy":{"days":[{"day":996,"energy":"low","mood":["calm"]}]}},\#
        "painAndSymptoms":{"painAndSymptoms":{"days":[{"day":997,"discharge":"creamy","pain":"mild"}]}},\#
        "sexualActivityAndSexDrive":{"sexualActivityAndSexDrive":{"days":[{"day":998,"sexualActivity":{"tags":["x"]}}]}}}}
        """#
        let blob = try ShareCrypto.seal(Data(old.utf8), schemaVersion: 1, grantKey: key, grantId: grantId)
        let opened = try ShareCrypto.open(blob, grantKey: key, grantId: grantId)
        XCTAssertEqual(opened.schema, 1)
        XCTAssertEqual(opened.seq, 4)
        XCTAssertEqual(opened[.moodAndEnergy], .moodAndEnergy(days: [
            SharedMoodAndEnergyDay(day: 996, mood: [.calm], energy: .low),
        ]))
        XCTAssertEqual(opened[.painAndSymptoms], .painAndSymptoms(days: [
            SharedPainAndSymptomsDay(day: 997, pain: .mild, discharge: [.creamy]),
        ]))
        XCTAssertEqual(opened[.sexualActivityAndSexDrive], .sexualActivityAndSexDrive(days: [
            SharedSexualActivityDay(day: 998, sexualActivity: SharedSexualActivity(tags: ["x"])),
        ]))

        // Sealed as schema 1 but claiming 2 inside: refused.
        let mismatched = old.replacingOccurrences(of: #""schema":1"#, with: #""schema":2"#)
        let wrong = try ShareCrypto.seal(Data(mismatched.utf8), schemaVersion: 1, grantKey: key, grantId: grantId)
        XCTAssertThrowsError(try ShareCrypto.open(wrong, grantKey: key, grantId: grantId))

        // A current copy round-trips with every new field.
        let current = projected()
        XCTAssertEqual(current.schema, 2)
        let sealed = try ShareCrypto.seal(current, grantKey: key, grantId: grantId)
        XCTAssertEqual(try ShareCrypto.open(sealed, grantKey: key, grantId: grantId), current)
    }

    /// A schema 2 day that lacks a list field decodes with it empty.
    func testADayThatLacksTheNewFieldsDecodes() throws {
        let decoder = JSONDecoder()
        XCTAssertEqual(try decoder.decode(SharedPainAndSymptomsDay.self, from: Data(#"{"day":5}"#.utf8)),
                       SharedPainAndSymptomsDay(day: 5))
        XCTAssertEqual(try decoder.decode(SharedPainAndSymptomsDay.self,
                                          from: Data(#"{"day":5,"discharge":["none"]}"#.utf8)),
                       SharedPainAndSymptomsDay(day: 5, discharge: [.noDischarge]))
        XCTAssertEqual(try decoder.decode(SharedMoodAndEnergyDay.self, from: Data(#"{"day":5}"#.utf8)),
                       SharedMoodAndEnergyDay(day: 5))
        XCTAssertEqual(try decoder.decode(SharedSexualActivity.self, from: Data("{}".utf8)), SharedSexualActivity())
        // An option this version doesn't know is refused, as before.
        XCTAssertThrowsError(try decoder.decode(SharedPainAndSymptomsDay.self,
                                                from: Data(#"{"day":5,"symptoms":["sneezing"]}"#.utf8)))
        // Every field is written, the new lists included.
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded(SharedPainAndSymptomsDay(day: 5)))
            as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["day", "symptoms", "discharge", "digestion"])
    }

    // MARK: Notes (Req 8.7)

    func testOnlyNotesMarkedShareableAreProjected() {
        let days: [LocalDay: DayEntry] = [
            995: DayEntry(notes: [Note(id: uuid(30), text: "private by default")]),
            996: DayEntry(notes: [
                Note(id: uuid(31), text: "first", shareable: true),
                Note(id: uuid(32), text: "kept back", shareable: false),
                Note(id: uuid(33), text: "second", shareable: true),
            ]),
        ]
        XCTAssertEqual(projected(days, grant: [.notes])[.notes], .notes(notes: [
            SharedNote(day: 996, text: "first"),
            SharedNote(day: 996, text: "second"),
        ]))

        let onlyPrivate = [995: days[995]!]
        XCTAssertEqual(projected(onlyPrivate, grant: [.notes])[.notes], .empty)
    }

    // MARK: Trackers that are off (Req 3.3, 3.8)

    func testATrackerThatIsOffContributesNothingEvenWithItsCategoryOn() {
        let everything = projected()
        // The pregnancy test contributes nothing even when on (see below).
        for tracker in BuiltinTracker.allCases where tracker != .pregnancyTest {
            let without = TrackerSettings(enabled: allTrackers.enabled.subtracting([tracker]))
            let withData = projected(richDays, trackers: without)
            XCTAssertNotEqual(withData, everything, "the fixture has no \(tracker) data")
            XCTAssertEqual(withData, projected(removing(tracker, from: richDays), trackers: without), "\(tracker)")
        }
    }

    func testFlowOffSharesBleedDaysWithoutFlowLevels() {
        let noFlow = TrackerSettings(enabled: allTrackers.enabled.subtracting([.flow]))
        XCTAssertEqual(projected(trackers: noFlow)[.bleedDays], .bleedDays(days: [990, 991, 992].map {
            SharedBleedDay(day: $0)
        }))
    }

    func testSexualTrackersAreOffByDefaultSoNothingIsProjected() {
        XCTAssertFalse(TrackerSettings().isEnabled(.sexDrive))
        XCTAssertFalse(TrackerSettings().isEnabled(.sexualActivity))
        XCTAssertEqual(projected(trackers: TrackerSettings())[.sexualActivityAndSexDrive], .empty)
    }

    /// Req 3.8: sex drive, sexual activity, digestion and stool, physical
    /// activity and the pregnancy test start off; symptoms and the rest start on.
    func testTheDefaultTrackers() {
        let off: Set<BuiltinTracker> = [.sexDrive, .sexualActivity, .digestion, .physicalActivity, .pregnancyTest]
        XCTAssertEqual(TrackerSettings().enabled, allTrackers.enabled.subtracting(off))
        XCTAssertTrue(TrackerSettings().isEnabled(.symptoms))
        // So by default a Viewer gets symptoms but no digestion or physical activity.
        let byDefault = projected(trackers: TrackerSettings())
        XCTAssertEqual(byDefault[.moodAndEnergy], .moodAndEnergy(days: [
            SharedMoodAndEnergyDay(day: 996, mood: [.calm, .low], energy: .low, sleep: .poor),
            SharedMoodAndEnergyDay(day: 1_000, energy: .high),
        ]))
        XCTAssertEqual(byDefault[.painAndSymptoms], .painAndSymptoms(days: [
            SharedPainAndSymptomsDay(day: 991, pain: .moderate, symptoms: [.cramps, .fatigue]),
            SharedPainAndSymptomsDay(day: 997, discharge: [.creamy, .stretchy]),
        ]))
    }

    /// The tracker order of Req 3.1, which the daily entry, Settings and the
    /// export follow.
    func testTrackersAreDeclaredInTheDisplayOrder() {
        XCTAssertEqual(BuiltinTracker.allCases, [
            .flow, .pain, .symptoms, .mood, .energy, .sleep, .physicalActivity, .discharge, .digestion,
            .sexDrive, .sexualActivity, .pregnancyTest, .medication, .notes,
        ])
        XCTAssertEqual(Mood.allCases, [.calm, .happy, .confident, .sensitive, .low, .irritable, .anxious, .stressed,
                                       .moodSwings, .unmotivated])
    }

    /// A "No" (step 25c) is not shared: the Viewer's copy has no way to say
    /// it didn't happen, so the day looks as if nothing were logged. The
    /// day's sex drive still goes.
    func testANoForSexualActivityIsNotShared() throws {
        let days: [LocalDay: DayEntry] = [
            996: DayEntry(sexualActivity: .no),
            997: DayEntry(sexDrive: .low, sexualActivity: .no),
            998: DayEntry(sexualActivity: SexualActivity(tags: ["solo"])),
        ]
        let shared = projected(days, grant: [.sexualActivityAndSexDrive])[.sexualActivityAndSexDrive]
        XCTAssertEqual(shared, .sexualActivityAndSexDrive(days: [
            SharedSexualActivityDay(day: 997, sexDrive: .low),
            SharedSexualActivityDay(day: 998, sexualActivity: SharedSexualActivity(tags: ["solo"])),
        ]))

        let onlyNo = projected([996: DayEntry(sexualActivity: .no)], grant: [.sexualActivityAndSexDrive])
        let nothing = projected([:], state: emptyState, grant: [.sexualActivityAndSexDrive])
        XCTAssertEqual(onlyNo[.sexualActivityAndSexDrive], .empty)
        XCTAssertEqual(try encoded(onlyNo[.sexualActivityAndSexDrive]), try encoded(nothing[.sexualActivityAndSexDrive]))
    }

    // MARK: Withheld looks the same as empty (Req 8.10)

    func testAWithheldSlotEncodesExactlyLikeAnEmptySlot() throws {
        for category in ShareCategory.allCases {
            let withheld = projected(grant: allCategories.subtracting([category]))[category]
            let nothingLogged = projected([:], state: emptyState, grant: [category])[category]
            XCTAssertEqual(withheld, .empty, "\(category)")
            XCTAssertEqual(try encoded(withheld), try encoded(nothingLogged), "\(category)")
        }
    }

    func testAllWithheldEncodesLikeAllOnWithNothingInTheWindow() throws {
        let allWithheld = projected(grant: [])
        // The same log moved 200 days back, out of the window, with no current prediction.
        let oldLog = Dictionary(uniqueKeysWithValues: richDays.map { ($0.key - 200, $0.value) })
        let nothingInWindow = projected(oldLog, state: emptyState, grant: allCategories)
        XCTAssertEqual(try encoded(allWithheld), try encoded(nothingInWindow))
        XCTAssertEqual(try encoded(allWithheld), try encoded(projected([:], state: emptyState)))
    }

    // MARK: 90-day window (design assumption 3)

    func testTheWindowIsTheLast90DaysIncludingToday() {
        func entry(_ text: String) -> DayEntry {
            DayEntry(bleed: Bleed(flow: .light), notes: [Note(id: uuid(text.count), text: text, shareable: true)])
        }
        let days: [LocalDay: DayEntry] = [
            today - 90: entry("too old"),
            today - 89: entry("oldest"),
            today: entry("today"),
            today + 1: entry("tomorrow"),
        ]
        let snapshot = projected(days, state: emptyState, grant: [.bleedDays, .notes])
        XCTAssertEqual(snapshot[.bleedDays], .bleedDays(days: [
            SharedBleedDay(day: today - 89, flow: .light),
            SharedBleedDay(day: today, flow: .light),
        ]))
        XCTAssertEqual(snapshot[.notes], .notes(notes: [
            SharedNote(day: today - 89, text: "oldest"),
            SharedNote(day: today, text: "today"),
        ]))
    }

    // MARK: Cycle phase and prediction

    func testPhaseFollowsTodayAndThePredictedRange() {
        func cycle(_ prediction: PredictionState, cycleDay: Int? = 11,
                   days: [LocalDay: DayEntry] = [:]) -> CategoryPayload {
            let state = CycleState(cycles: [], currentCycleDay: cycleDay, prediction: prediction, marks: [:], stats: nil)
            return projected(days, state: state, grant: [.cycleAndPrediction])[.cycleAndPrediction]
        }
        func shared(_ phase: CyclePhase?, _ range: ClosedRange<LocalDay>?, day: Int? = 11) -> CategoryPayload {
            .cycleAndPrediction(cycle: SharedCycle(currentCycleDay: day, phase: phase, predictedRange: range))
        }
        func estimate(_ range: ClosedRange<LocalDay>) -> PredictionState {
            .estimate(range: range, early: false, irregular: false)
        }

        let far = (today + 8)...(today + 10)
        let near = (today + 7)...(today + 9)
        let inside = (today - 1)...(today + 1)
        let passed = (today - 10)...(today - 8)

        XCTAssertEqual(cycle(estimate(far), cycleDay: 1, days: [today: DayEntry(bleed: Bleed())]),
                       shared(.bleeding, far, day: 1))
        XCTAssertEqual(cycle(estimate(far)), shared(.after, far))
        XCTAssertEqual(cycle(estimate(near)), shared(.beforeNext, near))
        XCTAssertEqual(cycle(estimate(inside)), shared(.beforeNext, inside))
        XCTAssertEqual(cycle(.later(range: passed, recentLengths: 26...30)), shared(.beforeNext, passed))
        XCTAssertEqual(cycle(.none(reason: .paused), cycleDay: 40), shared(.after, nil, day: 40))
        XCTAssertEqual(cycle(.none(reason: .noUserBleedYet), cycleDay: nil), .empty)
    }

    // MARK: Sealing (Property 22 shape, Req 8.8, 9.2)

    func testASealedSnapshotOpensToTheSameValue() throws {
        let key = ShareCrypto.makeGrantKey()
        let grantId = uuid(100)
        let snapshot = projected(seq: 7)

        let blob = try ShareCrypto.seal(snapshot, grantKey: key, grantId: grantId)
        let opened: ViewerSnapshot = try ShareCrypto.open(blob, grantKey: key, grantId: grantId)
        XCTAssertEqual(opened, snapshot)

        XCTAssertThrowsError(try ShareCrypto.open(blob, grantKey: key, grantId: uuid(101))) {
            XCTAssertEqual($0 as? ShareCryptoError, .openFailed)
        }
    }

    func testOpenRefusesAnotherSchemaAndSealRefusesAnInvalidOne() throws {
        let key = ShareCrypto.makeGrantKey()
        let grantId = uuid(100)
        var future = projected()
        future.schema = ViewerSnapshot.currentSchema + 1
        let blob = try ShareCrypto.seal(future, grantKey: key, grantId: grantId)
        XCTAssertThrowsError(try ShareCrypto.open(blob, grantKey: key, grantId: grantId)) {
            XCTAssertEqual($0 as? ShareCryptoError, .openFailed)
        }

        var negative = projected()
        negative.schema = -1
        XCTAssertThrowsError(try ShareCrypto.seal(negative, grantKey: key, grantId: grantId)) {
            XCTAssertEqual($0 as? ViewerSnapshotError, .invalidSchema)
        }
    }

    func testAnAllOffSnapshotSealsToTheSameSizeAsAnEmptyLog() throws {
        let key = ShareCrypto.makeGrantKey()
        let grantId = uuid(100)
        let allOff = try ShareCrypto.seal(projected(grant: []), grantKey: key, grantId: grantId)
        let emptyLog = try ShareCrypto.seal(projected([:], state: emptyState), grantKey: key, grantId: grantId)
        XCTAssertEqual(allOff.count, emptyLog.count)
        XCTAssertEqual(allOff.count, ShareCrypto.snapshotBucketSize + ShareCrypto.sealOverheadByteCount)
    }

    // MARK: Supporting types

    func testOwnerDisplayUsesTheResolvedWord() {
        XCTAssertEqual(OwnerDisplay().periodWord, "bleed")
        XCTAssertEqual(OwnerDisplay(lexicon: Lexicon(periodWord: "  visitor ")).periodWord, "visitor")
        XCTAssertEqual(OwnerDisplay(lexicon: Lexicon(periodWord: "Cycle")).periodWord, "bleed")
    }

    func testAnEmptyPayloadIsStoredAsEmpty() {
        let snapshot = ViewerSnapshot(owner: owner, slots: [
            .notes: .notes(notes: []),
            .cycleAndPrediction: .cycleAndPrediction(cycle: SharedCycle()),
        ])
        XCTAssertEqual(snapshot, ViewerSnapshot(owner: owner))
    }

    func testHasNonBleedEntryIgnoresTheBleedAndFlow() {
        XCTAssertFalse(DayEntry().hasNonBleedEntry)
        XCTAssertFalse(DayEntry(bleed: Bleed(flow: .heavy)).hasNonBleedEntry)

        let singles: [DayEntry] = [
            DayEntry(pain: .noPain),
            DayEntry(symptoms: [.noSymptoms]),
            DayEntry(mood: [.happy]),
            DayEntry(energy: .okay),
            DayEntry(sleep: .good),
            DayEntry(physicalActivity: [.restDay]),
            DayEntry(discharge: [.noDischarge]),
            DayEntry(digestion: [.allNormal]),
            DayEntry(sexDrive: .low),
            // The owner's own calendar marks it; it is never shared.
            DayEntry(pregnancyTest: .unclear),
            DayEntry(sexualActivity: SexualActivity()),
            // A "No" is an entry too: the calendar marks the day.
            DayEntry(sexualActivity: .no),
            DayEntry(medicationsTaken: [iron]),
            DayEntry(notes: [Note(id: uuid(40), text: "x")]),
        ]
        for entry in singles {
            XCTAssertTrue(entry.hasNonBleedEntry, "\(entry)")
        }
    }
}

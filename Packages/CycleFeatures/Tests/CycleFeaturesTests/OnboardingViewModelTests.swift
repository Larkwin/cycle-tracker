// OnboardingViewModel against a real encrypted GRDBLogStore (task 8.3;
// design.md, "UI > Screens" Welcome, Your word, Your cycle and About you,
// design assumption 6; Req 1.1, 1.4 to 1.11).
import CycleCore
import CycleFeatures
import CycleStore
import Foundation
import XCTest

@MainActor
final class OnboardingViewModelTests: XCTestCase {
    /// 11 November 2026.
    private let today = LocalDayCalendar.day(year: 2026, month: 11, day: 11)
    private let london = TimeZone(identifier: "Europe/London")!

    private func clock() -> DayClock {
        TestClock(day: today, hour: 9, timeZone: london).dayClock
    }

    private func makeModel(_ store: any LogStore) -> OnboardingViewModel {
        OnboardingViewModel(store: store, clock: clock())
    }

    /// The seed bleed days in the store, with their bleeds.
    private func seeds(_ log: RawLog) -> [LocalDay: Bleed] {
        log.days.compactMapValues { $0.bleed }.filter { $0.value.origin == .onboarding }
    }

    // MARK: Steps and navigation (Req 1.1)

    func testTheFlowHasFourScreensAndThreeNumberedSteps() {
        XCTAssertEqual(OnboardingStep.allCases, [.welcome, .word, .cycle, .about])
        XCTAssertEqual(OnboardingStep.questionCount, 3)
        XCTAssertEqual(OnboardingStep.allCases.map(\.number), [nil, 1, 2, 3])
        XCTAssertEqual(OnboardingStep.allCases.filter(\.isSkippable), [.word, .cycle, .about])
    }

    func testContinueAndBackMoveOneStepAndKeepAnswers() throws {
        let model = makeModel(try makeEncryptedStore(self))
        XCTAssertEqual(model.step, .welcome)
        model.goBack()
        XCTAssertEqual(model.step, .welcome)

        model.start()
        XCTAssertEqual(model.step, .word)
        model.word = WordSelection(choice: .period)
        XCTAssertTrue(model.continueFromWord())
        XCTAssertEqual(model.step, .cycle)
        model.setTypicalLength(31)
        model.continueFromCycle()
        XCTAssertEqual(model.step, .about)

        model.goBack()
        XCTAssertEqual(model.step, .cycle)
        model.goBack()
        XCTAssertEqual(model.step, .word)
        XCTAssertEqual(model.word.choice, .period)
        XCTAssertEqual(model.typicalLength, 31)
        model.goBack()
        XCTAssertEqual(model.step, .welcome)
    }

    func testNeedsOnboardingUntilFinished() async throws {
        let store = try makeEncryptedStore(self)
        XCTAssertTrue(OnboardingViewModel.needsOnboarding(settings: StoredSettings()))
        let before = try await store.snapshot()
        XCTAssertTrue(OnboardingViewModel.needsOnboarding(settings: before.settings))

        let model = makeModel(store)
        model.start()
        model.skip()
        model.skip()
        try await model.skipAndFinish()

        let after = try await store.snapshot()
        XCTAssertFalse(OnboardingViewModel.needsOnboarding(settings: after.settings))
        XCTAssertEqual(after.settings.onboardingCompletedDay, today)
        XCTAssertEqual(after.settings.appMode, .tracker)
        XCTAssertTrue(model.isFinished)
    }

    // MARK: Nothing written before the end (Req 1.6)

    func testNothingIsWrittenUntilFinishThenTwoWrites() async throws {
        let store = RecordingLogStore(try makeEncryptedStore(self))
        let model = makeModel(store)
        model.start()
        model.word = WordSelection(choice: .own, ownWord: "visitor")
        XCTAssertTrue(model.continueFromWord())
        XCTAssertTrue(model.setLastStart(today - 22))
        model.lengthenCycle()
        model.continueFromCycle()
        model.editName("Sam")
        model.editPronouns("they/them")
        model.goBack()
        model.continueFromCycle()
        XCTAssertEqual(store.writes, [], "nothing is written before Finish")
        let untouched = try await store.snapshot()
        XCTAssertEqual(untouched, .empty)

        try await model.finish()
        XCTAssertEqual(store.writes, ["setOnboardingBleedStart", "updateSettings"])

        // A second tap does nothing.
        try await model.finish()
        try await model.skipAndFinish()
        XCTAssertEqual(store.writes, ["setOnboardingBleedStart", "updateSettings"])
    }

    func testSkippingEverythingWritesOnlyTheCompletionDay() async throws {
        let store = RecordingLogStore(try makeEncryptedStore(self))
        let model = makeModel(store)
        model.start()
        model.skip()
        model.skip()
        XCTAssertEqual(store.writes, [])
        try await model.skipAndFinish()

        let log = try await store.snapshot()
        XCTAssertEqual(log.settings, StoredSettings(onboardingCompletedDay: today))
        XCTAssertEqual(log.days, [:])
        XCTAssertEqual(Lexicon(periodWord: log.settings.periodWord).word, "bleed")
    }

    // MARK: Answering every step (Req 1.4, 1.7, 1.8)

    func testAnsweringEveryStepStoresEachAnswer() async throws {
        let store = try makeEncryptedStore(self)
        let model = makeModel(store)
        let lastStart = LocalDayCalendar.day(year: 2026, month: 10, day: 20)
        model.start()
        model.word = WordSelection(choice: .period)
        model.continueFromWord()
        XCTAssertTrue(model.setLastStart(lastStart))
        model.setTypicalLength(30)
        model.continueFromCycle()
        model.editName("  Morgan ")
        model.editPronouns("they/them")
        try await model.finish()

        let log = try await store.snapshot()
        XCTAssertEqual(log.settings.periodWord, "period")
        XCTAssertEqual(log.settings.typicalCycleLength, 30)
        XCTAssertEqual(log.settings.name, "Morgan")
        XCTAssertEqual(log.settings.pronouns, "they/them")
        XCTAssertEqual(log.settings.onboardingCompletedDay, today)
        XCTAssertEqual(seeds(log), [lastStart: Bleed(origin: .onboarding)])
        XCTAssertEqual(log.days.count, 1)
    }

    func testPronounsAndNamesAreFreeTextAndBlankIsNil() async throws {
        let store = try makeEncryptedStore(self)
        let model = makeModel(store)
        model.start()
        model.continueFromWord()
        model.continueFromCycle()
        model.editName("   ")
        model.editPronouns("xe / xem, or any")
        try await model.finish()

        let log = try await store.snapshot()
        XCTAssertNil(log.settings.name)
        XCTAssertEqual(log.settings.pronouns, "xe / xem, or any")
    }

    /// At most 40 characters each in "About you"; the field stops taking
    /// input there, and spaces at either end are trimmed (step 25c).
    func testTheNameAndPronounsStopAtFortyCharacters() async throws {
        let store = try makeEncryptedStore(self)
        let model = makeModel(store)
        let forty = String(repeating: "n", count: 40)
        model.start()
        model.continueFromWord()
        model.continueFromCycle()
        model.editName(forty + "more")
        XCTAssertEqual(model.name, forty)
        model.editPronouns(" they/them" + String(repeating: "x", count: 40))
        XCTAssertEqual(model.pronouns.count, 40)
        model.editPronouns("  they/them ")
        XCTAssertEqual(model.pronouns, "  they/them ")
        try await model.finish()

        let log = try await store.snapshot()
        XCTAssertEqual(log.settings.name, forty)
        XCTAssertEqual(log.settings.pronouns, "they/them")
    }

    // MARK: Skipping one step keeps defaults for that step only

    func testSkippingTheWordStepKeepsOtherAnswers() async throws {
        let store = try makeEncryptedStore(self)
        let model = makeModel(store)
        model.start()
        model.word = WordSelection(choice: .own, ownWord: "visitor")
        model.skip()
        XCTAssertEqual(model.step, .cycle)
        XCTAssertTrue(model.setLastStart(today - 10))
        model.continueFromCycle()
        model.editName("Sam")
        try await model.finish()

        let log = try await store.snapshot()
        XCTAssertNil(log.settings.periodWord, "Skip keeps the default word (Req 1.9)")
        XCTAssertEqual(Lexicon(periodWord: log.settings.periodWord).word, "bleed")
        XCTAssertEqual(log.settings.typicalCycleLength, 28)
        XCTAssertEqual(Set(seeds(log).keys), [today - 10])
        XCTAssertEqual(log.settings.name, "Sam")
    }

    func testSkippingTheCycleStepKeepsOtherAnswers() async throws {
        let store = try makeEncryptedStore(self)
        let model = makeModel(store)
        model.start()
        model.word = WordSelection(choice: .period)
        model.continueFromWord()
        XCTAssertTrue(model.setLastStart(today - 10))
        model.setTypicalLength(33)
        model.skip()
        XCTAssertEqual(model.step, .about)
        model.editPronouns("she/they")
        try await model.finish()

        let log = try await store.snapshot()
        XCTAssertEqual(log.settings.periodWord, "period")
        XCTAssertNil(log.settings.typicalCycleLength)
        XCTAssertEqual(seeds(log), [:])
        XCTAssertEqual(log.settings.pronouns, "she/they")
    }

    func testSkippingAboutYouKeepsOtherAnswers() async throws {
        let store = try makeEncryptedStore(self)
        let model = makeModel(store)
        model.start()
        model.word = WordSelection(choice: .own, ownWord: "moon")
        model.continueFromWord()
        model.setTypicalLength(26)
        model.continueFromCycle()
        model.editName("Sam")
        model.editPronouns("they/them")
        try await model.skipAndFinish()

        let log = try await store.snapshot()
        XCTAssertEqual(log.settings.periodWord, "moon")
        XCTAssertEqual(log.settings.typicalCycleLength, 26)
        XCTAssertNil(log.settings.name)
        XCTAssertNil(log.settings.pronouns)
        XCTAssertEqual(log.settings.onboardingCompletedDay, today)
    }

    func testContinueAfterGoingBackUndoesASkip() async throws {
        let store = try makeEncryptedStore(self)
        let model = makeModel(store)
        model.start()
        model.word = WordSelection(choice: .period)
        model.skip()
        model.goBack()
        model.continueFromWord()
        model.skip()
        try await model.finish()

        let log = try await store.snapshot()
        XCTAssertEqual(log.settings.periodWord, "period")
        XCTAssertNil(log.settings.typicalCycleLength)
    }

    // MARK: The word (Req 1.8, 1.9, 1.11)

    func testBleedIsPreselectedAndChoosingItStoresBleed() async throws {
        let store = try makeEncryptedStore(self)
        let model = makeModel(store)
        XCTAssertEqual(model.word.choice, .bleed)
        XCTAssertEqual(model.word.lexicon.word, "bleed")
        model.start()
        XCTAssertTrue(model.continueFromWord())
        model.skip()
        try await model.skipAndFinish()

        let log = try await store.snapshot()
        XCTAssertEqual(log.settings.periodWord, "bleed")
        XCTAssertEqual(Lexicon(periodWord: log.settings.periodWord), Lexicon(periodWord: "bleed"))
        XCTAssertEqual(Lexicon(periodWord: log.settings.periodWord).word, Lexicon().word)
    }

    func testReservedWordsAreRefusedInAnyLetterCaseWithNothingWritten() async throws {
        let store = RecordingLogStore(try makeEncryptedStore(self))
        let model = makeModel(store)
        model.start()
        let refused = ["Cycle", "CYCLE", " cycle ", "cycle\n", "Sex   Drive", "today", "Insights", "notes"]
        for (index, typed) in refused.enumerated() {
            model.word = WordSelection(choice: .own, ownWord: typed)
            let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
            XCTAssertEqual(model.word.outcome, .reserved(trimmed), typed)
            XCTAssertEqual(model.word.lexicon.word, "bleed", "the example keeps the default for \(typed)")
            XCTAssertFalse(model.continueFromWord(), typed)
            XCTAssertEqual(model.step, .word, typed)
            XCTAssertEqual(model.wordRefusals, index + 1)
        }
        XCTAssertEqual(store.writes, [])

        // Finishing cannot store a refused word either.
        do {
            try await model.finish()
            XCTFail("finish should refuse a reserved word")
        } catch let error as OnboardingError {
            XCTAssertEqual(error, .reservedWord("notes"))
        }
        XCTAssertEqual(store.writes, [])

        // A phrase that only contains a reserved word is accepted.
        model.word.ownWord = "my cycle"
        XCTAssertTrue(model.continueFromWord())
        XCTAssertEqual(model.step, .cycle)
    }

    func testTheOfferedChoicesAreNotRefused() {
        for choice in WordChoice.allCases where choice != .own {
            XCTAssertFalse(WordSelection(choice: choice).outcome.isRefused, "\(choice)")
        }
        XCTAssertEqual(WordSelection(choice: .own, ownWord: "Period").outcome, .word("Period"))
    }

    func testOwnWordIsStoredTrimmedAndTheExampleFollowsTyping() async throws {
        let store = try makeEncryptedStore(self)
        let model = makeModel(store)
        model.start()
        model.word.choice = .own
        XCTAssertEqual(model.word.outcome, .notChosen)
        XCTAssertEqual(model.word.lexicon.word, "bleed")
        for (typed, shown) in [("v", "v"), ("vis", "vis"), ("  aunt Flo  ", "aunt Flo")] {
            model.word.ownWord = typed
            XCTAssertEqual(model.word.lexicon.word, shown)
        }
        XCTAssertEqual(render(.wordExample, lexicon: model.word.lexicon), "How it reads: Next aunt Flo in 16–18 days")
        XCTAssertTrue(model.continueFromWord())
        model.skip()
        try await model.skipAndFinish()

        let log = try await store.snapshot()
        XCTAssertEqual(log.settings.periodWord, "aunt Flo")
    }

    func testAnEmptyOwnWordIsNotAChoice() async throws {
        let store = try makeEncryptedStore(self)
        let model = makeModel(store)
        model.start()
        model.word = WordSelection(choice: .own, ownWord: "   ")
        XCTAssertEqual(model.word.outcome, .notChosen)
        XCTAssertTrue(model.continueFromWord())
        model.skip()
        try await model.skipAndFinish()

        let log = try await store.snapshot()
        XCTAssertNil(log.settings.periodWord)
    }

    /// The same word picker as Settings: "Your own word", then "Bleed", one
    /// tap each, sticks on the first tap, even when the own-word field writes
    /// its text again as it closes (step 25c).
    func testOwnWordThenBleedSticksOnTheFirstTap() async throws {
        let store = try makeEncryptedStore(self)
        let model = makeModel(store)
        model.start()
        model.chooseWord(.own)
        XCTAssertEqual(model.word.choice, .own)
        model.chooseWord(.bleed)
        model.editOwnWord("")
        XCTAssertEqual(model.word, WordSelection(choice: .bleed))

        model.chooseWord(.own)
        model.editOwnWord("moon")
        model.chooseWord(.bleed)
        model.editOwnWord("moon")
        XCTAssertEqual(model.word, WordSelection(choice: .bleed, ownWord: "moon"))
        model.continueFromWord()
        model.continueFromCycle()
        try await model.finish()

        let log = try await store.snapshot()
        XCTAssertEqual(log.settings.periodWord, "bleed")
    }

    func testOtherChoicesKeepTheTypedWord() {
        var selection = WordSelection(choice: .own, ownWord: "moon")
        selection.choice = .period
        XCTAssertEqual(selection.outcome, .word("period"))
        selection.choice = .own
        XCTAssertEqual(selection.outcome, .word("moon"))
    }

    func testASelectionShowsAStoredWord() {
        XCTAssertEqual(WordSelection(periodWord: nil), WordSelection(choice: .bleed))
        XCTAssertEqual(WordSelection(periodWord: "bleed"), WordSelection(choice: .bleed))
        XCTAssertEqual(WordSelection(periodWord: "period"), WordSelection(choice: .period))
        XCTAssertEqual(WordSelection(periodWord: "Period"), WordSelection(choice: .own, ownWord: "Period"))
        XCTAssertEqual(WordSelection(periodWord: "visitor"), WordSelection(choice: .own, ownWord: "visitor"))
    }

    // MARK: The cycle (Req 1.4)

    func testALastStartAfterTodayIsRefused() async throws {
        let store = try makeEncryptedStore(self)
        let model = makeModel(store)
        XCTAssertEqual(model.today, today)
        XCTAssertFalse(model.setLastStart(today + 1))
        XCTAssertNil(model.lastStart)
        XCTAssertTrue(model.setLastStart(today))
        XCTAssertFalse(model.setLastStart(today + 30))
        XCTAssertEqual(model.lastStart, today)
        XCTAssertTrue(model.setLastStart(today - 400))
        XCTAssertEqual(model.lastStart, today - 400)
    }

    func testPickingADateTurnsNotSureOff() throws {
        let model = makeModel(try makeEncryptedStore(self))
        model.lastStartNotSure = true
        XCTAssertTrue(model.setLastStart(today - 3))
        XCTAssertFalse(model.lastStartNotSure)
    }

    func testTheLengthStartsAt28AndStaysWithin10To90() throws {
        let model = makeModel(try makeEncryptedStore(self))
        XCTAssertEqual(model.typicalLength, 28)
        XCTAssertEqual(OnboardingViewModel.lengthRange, 10...90)
        model.setTypicalLength(5)
        XCTAssertEqual(model.typicalLength, 10)
        XCTAssertFalse(model.canShorten)
        model.shortenCycle()
        XCTAssertEqual(model.typicalLength, 10)
        model.lengthenCycle()
        XCTAssertEqual(model.typicalLength, 11)
        model.setTypicalLength(200)
        XCTAssertEqual(model.typicalLength, 90)
        XCTAssertFalse(model.canLengthen)
        model.lengthenCycle()
        XCTAssertEqual(model.typicalLength, 90)
        XCTAssertTrue(model.canShorten)
    }

    func testNotSureStoresNilForEachQuestion() async throws {
        let store = try makeEncryptedStore(self)
        let model = makeModel(store)
        model.start()
        model.continueFromWord()
        XCTAssertTrue(model.setLastStart(today - 5))
        model.setTypicalLength(35)
        model.lastStartNotSure = true
        model.lengthNotSure = true
        XCTAssertEqual(model.lastStart, today - 5, "the date stays, dimmed")
        model.continueFromCycle()
        try await model.skipAndFinish()

        let log = try await store.snapshot()
        XCTAssertNil(log.settings.typicalCycleLength)
        XCTAssertEqual(seeds(log), [:])
        XCTAssertEqual(log.settings.onboardingCompletedDay, today)
    }

    func testOnlyOneQuestionAnswered() async throws {
        let store = try makeEncryptedStore(self)
        let model = makeModel(store)
        model.start()
        model.continueFromWord()
        model.lastStartNotSure = true
        model.setTypicalLength(24)
        model.continueFromCycle()
        try await model.finish()

        let log = try await store.snapshot()
        XCTAssertEqual(log.settings.typicalCycleLength, 24)
        XCTAssertEqual(seeds(log), [:])
    }

    // MARK: The seed and Today (Req 1.5, 1.10, design assumption 6)

    func testTheSeedGivesTodayTheNoPredictionStateWithTheAnswers() async throws {
        let store = try makeEncryptedStore(self)
        let model = makeModel(store)
        let lastStart = LocalDayCalendar.day(year: 2026, month: 10, day: 20)
        model.start()
        model.word = WordSelection(choice: .own, ownWord: "visitor")
        model.continueFromWord()
        model.setLastStart(lastStart)
        model.continueFromCycle()
        try await model.skipAndFinish()

        let log = try await store.snapshot()
        XCTAssertEqual(log.days[lastStart]?.bleed, Bleed(origin: .onboarding))
        let state = LogState(log: log, today: today)
        XCTAssertEqual(state.cycle.prediction, .none(reason: .noUserBleedYet), "the seed alone never predicts (Req 1.10)")

        let content = try await todayContent(store)
        XCTAssertEqual(content.state, .noPrediction(seed: OnboardingSeed(lastStart: lastStart, typicalLength: 28)))
        XCTAssertNil(content.chips)
        XCTAssertFalse(content.isTodayLogged)
        XCTAssertEqual(content.lexicon.word, "visitor")
    }

    func testSkippingTheCycleQuestionsGivesTodayNoPredictionAndNoSeed() async throws {
        let store = try makeEncryptedStore(self)
        let model = makeModel(store)
        model.start()
        model.skip()
        model.skip()
        try await model.skipAndFinish()

        let content = try await todayContent(store)
        XCTAssertEqual(content.state, .noPrediction(seed: nil), "Req 1.5")
        XCTAssertNil(content.chips)
        XCTAssertEqual(content.lexicon.word, "bleed")
    }

    func testTheSeedNeverReplacesABleedTheUserLogged() async throws {
        let store = try makeEncryptedStore(self)
        try await store.setBleed(today - 3, flow: .light)
        let model = makeModel(store)
        model.start()
        model.continueFromWord()
        model.setLastStart(today - 3)
        model.continueFromCycle()
        try await model.finish()

        let log = try await store.snapshot()
        XCTAssertEqual(log.days[today - 3]?.bleed, Bleed(flow: .light, origin: .user))
    }

    // MARK: A failed write

    func testAFailedWriteLeavesOnboardingUnfinishedAndCanBeRetried() async throws {
        let base = try makeEncryptedStore(self)
        let store = FailingSettingsStore(base)
        let model = makeModel(store)
        model.start()
        model.word = WordSelection(choice: .period)
        model.continueFromWord()
        model.setLastStart(today - 12)
        model.continueFromCycle()

        store.failSettings = true
        do {
            try await model.finish()
            XCTFail("the write should fail")
        } catch is FailingSettingsStore.InjectedFailure {}
        XCTAssertTrue(model.saveFailed)
        XCTAssertFalse(model.isFinished)
        XCTAssertFalse(model.isFinishing)
        let halfway = try await base.snapshot()
        XCTAssertTrue(OnboardingViewModel.needsOnboarding(settings: halfway.settings), "not shown as finished")

        // The user changes an answer and tries again: the earlier seed goes.
        store.failSettings = false
        model.goBack()
        model.lastStartNotSure = true
        model.continueFromCycle()
        try await model.finish()
        XCTAssertFalse(model.saveFailed)
        XCTAssertTrue(model.isFinished)

        let log = try await base.snapshot()
        XCTAssertEqual(seeds(log), [:])
        XCTAssertEqual(log.settings.periodWord, "period")
        XCTAssertEqual(log.settings.onboardingCompletedDay, today)
    }

    // MARK: - Helpers

    /// What Today shows for the store's data, from a running TodayViewModel.
    private func todayContent(_ store: any LogStore) async throws -> TodayContent {
        let today = TodayViewModel(store: store, clock: clock(), sleep: { _ in })
        let run = Task { await today.run() }
        defer { run.cancel() }
        let log = try await store.snapshot()
        try await waitUntil("Today to show the store's data") {
            today.log.state?.log == log && today.content != nil
        }
        return try XCTUnwrap(today.content)
    }
}

/// Passes every call to a real store, except that `updateSettings` throws
/// while `failSettings` is true, before anything is written.
private final class FailingSettingsStore: LogStore, @unchecked Sendable {
    struct InjectedFailure: Error {}

    private let base: any LogStore
    private let lock = NSLock()
    private var failing = false

    init(_ base: any LogStore) {
        self.base = base
    }

    var failSettings: Bool {
        get { lock.withLock { failing } }
        set { lock.withLock { failing = newValue } }
    }

    func updateSettings(_ change: @escaping @Sendable (inout StoredSettings) throws -> Void) async throws {
        if failSettings { throw InjectedFailure() }
        try await base.updateSettings(change)
    }

    func setBleed(_ day: LocalDay, flow: FlowLevel?) async throws { try await base.setBleed(day, flow: flow) }
    func clearBleed(_ day: LocalDay) async throws { try await base.clearBleed(day) }
    func setTracker(_ id: TrackerID, day: LocalDay, value: TrackerValue?) async throws {
        try await base.setTracker(id, day: day, value: value)
    }
    func observe() -> AsyncStream<RawLog> { base.observe() }
    func setOnboardingBleedStart(_ day: LocalDay?) async throws { try await base.setOnboardingBleedStart(day) }
    func restoreBleed(_ day: LocalDay, to bleed: Bleed?) async throws { try await base.restoreBleed(day, to: bleed) }
    func setTrackerEnabled(_ id: TrackerID, enabled: Bool) async throws {
        try await base.setTrackerEnabled(id, enabled: enabled)
    }
    func addMedication(named name: String) async throws -> MedicationItem { try await base.addMedication(named: name) }
    func renameMedication(_ id: UUID, to name: String) async throws { try await base.renameMedication(id, to: name) }
    func setMedicationTaken(_ id: UUID, day: LocalDay, taken: Bool) async throws {
        try await base.setMedicationTaken(id, day: day, taken: taken)
    }
    func addNote(day: LocalDay, text: String, shareable: Bool) async throws -> Note {
        try await base.addNote(day: day, text: text, shareable: shareable)
    }
    func setNoteText(_ id: UUID, text: String) async throws { try await base.setNoteText(id, text: text) }
    func setNoteShareable(_ id: UUID, shareable: Bool) async throws {
        try await base.setNoteShareable(id, shareable: shareable)
    }
    func deleteNote(_ id: UUID) async throws { try await base.deleteNote(id) }
    func startPause(on day: LocalDay) async throws { try await base.startPause(on: day) }
    func endPause(on day: LocalDay) async throws { try await base.endPause(on: day) }
    func addCircleMember(label: String, categories: Set<ShareCategory>) async throws -> CircleMember {
        try await base.addCircleMember(label: label, categories: categories)
    }
    func setCircleCategories(_ categories: Set<ShareCategory>, for member: UUID) async throws {
        try await base.setCircleCategories(categories, for: member)
    }
    func setCircleMemberState(_ status: CircleMember.Status, grantID: GrantID?, grantBindMac: Data?,
                              for member: UUID) async throws {
        try await base.setCircleMemberState(status, grantID: grantID, grantBindMac: grantBindMac, for: member)
    }
    func removeCircleMember(_ member: UUID) async throws { try await base.removeCircleMember(member) }
    func snapshot() async throws -> RawLog { try await base.snapshot() }
}

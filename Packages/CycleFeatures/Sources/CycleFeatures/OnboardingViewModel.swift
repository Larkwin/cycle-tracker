import CycleCore
import CycleStore
import Foundation
import Observation

// OnboardingViewModel: the four first-run screens, Welcome, Your word, Your
// cycle and About you (design.md, "UI > Screens" and "Navigation map", design
// assumption 6; Req 1.1 to 1.11).
//
// - Nothing is written until the last step: Finish, or Skip on About you.
//   Until then every answer lives in this object only, so leaving the app
//   half way through leaves the store as it was and onboarding runs again.
// - No account is created and nothing is sent anywhere (Req 1.6). The only
//   writes go to the local `LogStore`.
// - Every step after Welcome can be skipped (Req 1.4, 1.8). Skip keeps the
//   defaults for that step only: the word stays unset ("bleed", Req 1.9), the
//   cycle answers stay unset, and the name and pronouns stay empty.
// - "Bleed" is preselected, so Continue without touching anything gives the
//   same word as Skip. The two differ only in what is stored: choosing Bleed
//   stores "bleed", skipping stores nil, as `StoredSettings.periodWord`
//   documents ("the word as the user typed or chose it; nil when skipped").
//   Both read as "bleed" everywhere, and Settings shows Bleed selected for both.
// - Finishing writes in two transactions, because `LogStore` has no write
//   that covers a seed day and settings together:
//   1. `setOnboardingBleedStart` sets or removes the seed bleed day
//      (`origin = onboarding`, design assumption 6). It replaces any earlier
//      seed and never overwrites a bleed the user logged.
//   2. `updateSettings` writes the word, typical length, name, pronouns and
//      `onboardingCompletedDay` together. `onboardingCompletedDay` is what
//      marks onboarding as done (`needsOnboarding(settings:)`), so it is
//      written last.
//   If step 1 fails nothing is written. If step 2 fails the seed may be
//   stored, but onboarding is still unfinished: the app shows it again, and
//   the next Finish replaces or removes that seed. A half-written onboarding
//   is never shown as finished.
// - The seed never produces a prediction by itself (Req 1.5, 1.10): Today
//   shows its no-prediction state with what onboarding answered until the
//   user logs a bleed.

/// The onboarding screens, in order (Req 1.1: at most four before Today).
public enum OnboardingStep: Int, CaseIterable, Comparable, Hashable, Sendable {
    case welcome
    case word
    case cycle
    case about

    /// How many steps carry a "Step N of 3" indicator: every step after Welcome.
    public static let questionCount = 3

    /// The step's number in "Step N of 3", or nil for Welcome.
    public var number: Int? { self == .welcome ? nil : rawValue }

    /// Every step after Welcome can be skipped.
    public var isSkippable: Bool { self != .welcome }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

// MARK: - The word choice

/// The choices on the word screen and in Settings (Req 1.8).
public enum WordChoice: String, CaseIterable, Hashable, Sendable {
    case period
    case bleed
    /// "Your own word", typed in a text field.
    case own

    /// The word a fixed choice stores. nil for `.own`, whose word is typed.
    public var fixedWord: String? {
        switch self {
        case .period: "period"
        case .bleed: Lexicon.defaultWord
        case .own: nil
        }
    }
}

/// What a word selection would store.
public enum WordOutcome: Hashable, Sendable {
    /// Store this word: a fixed choice, or a typed word with surrounding
    /// whitespace removed.
    case word(String)
    /// "Your own word" with nothing typed. Treated as no choice, so the
    /// default "bleed" stays (Req 1.9).
    case notChosen
    /// A typed word the app's fixed labels already use, such as "cycle", in
    /// any letter case (Req 1.11). The value is the word as typed, trimmed,
    /// for the explanation.
    case reserved(String)

    /// The value for `StoredSettings.periodWord`. nil for `.notChosen`, and
    /// for `.reserved`, which must be refused before anything is stored.
    public var periodWord: String? {
        if case .word(let word) = self { return word }
        return nil
    }

    public var isRefused: Bool {
        if case .reserved = self { return true }
        return false
    }
}

/// The state of a word picker: which choice is selected and what is typed
/// for "Your own word". The text stays when another choice is selected, so
/// switching back keeps it. Onboarding and Settings both use it.
public struct WordSelection: Hashable, Sendable {
    public var choice: WordChoice
    /// The text field's content, as typed.
    public var ownWord: String

    /// Onboarding's starting point: "Bleed" selected, matching Skip.
    public init(choice: WordChoice = .bleed, ownWord: String = "") {
        self.choice = choice
        self.ownWord = ownWord
    }

    /// The selection that shows a stored word, for Settings: nil and "bleed"
    /// select Bleed, "period" selects Period, any other word fills "Your own
    /// word".
    public init(periodWord: String?) {
        switch periodWord {
        case nil, WordChoice.bleed.fixedWord: self.init(choice: .bleed)
        case WordChoice.period.fixedWord: self.init(choice: .period)
        case let word?: self.init(choice: .own, ownWord: word)
        }
    }

    /// The typed word with surrounding whitespace and newlines removed.
    public var trimmedOwnWord: String {
        ownWord.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var outcome: WordOutcome {
        if let word = choice.fixedWord { return .word(word) }
        let typed = trimmedOwnWord
        if typed.isEmpty { return .notChosen }
        if isReserved(typed) { return .reserved(typed) }
        return .word(typed)
    }

    /// The lexicon for the live example ("How it reads: Next {bleed} in 16–18
    /// days"). A refused or empty word reads as the default.
    public var lexicon: Lexicon { Lexicon(periodWord: outcome.periodWord) }
}

/// The owner's name and pronouns (Req 1.7), as onboarding's "About you" and
/// Settings' "You" take them: at most 40 characters each, like the Viewer's
/// display name (`ViewerDisplayName`). The fields stop taking input there, and
/// spaces at either end are trimmed when the text is stored. A Viewer sees
/// both on the owner's card, as "Sam · they/them".
public enum OwnerDisplayText {
    public static let maximumCharacters = 40

    /// The longest start of `typed` that fits.
    public static func limited(_ typed: String) -> String {
        String(typed.prefix(maximumCharacters))
    }
}

// MARK: - Answers

/// What finishing onboarding writes. nil fields are skipped or "I'm not sure".
public struct OnboardingAnswers: Hashable, Sendable {
    /// `StoredSettings.periodWord`. nil keeps the default "bleed" (Req 1.9).
    public var periodWord: String?
    /// The seed bleed day (Req 1.4, design assumption 6).
    public var lastStart: LocalDay?
    /// Days, in `OnboardingViewModel.lengthRange` (Req 1.4).
    public var typicalCycleLength: Int?
    /// Free text (Req 1.7).
    public var name: String?
    /// Free text (Req 1.7).
    public var pronouns: String?

    public init(periodWord: String? = nil, lastStart: LocalDay? = nil, typicalCycleLength: Int? = nil,
                name: String? = nil, pronouns: String? = nil) {
        self.periodWord = periodWord
        self.lastStart = lastStart
        self.typicalCycleLength = typicalCycleLength
        self.name = name
        self.pronouns = pronouns
    }
}

public enum OnboardingError: Error, Equatable, Sendable {
    /// The word step was continued with a reserved word (Req 1.11). Nothing
    /// was written.
    case reservedWord(String)
}

// MARK: - The view model

/// The onboarding flow's answers, navigation and the final write.
@MainActor
@Observable
public final class OnboardingViewModel {
    /// The stepper's range, matching the glossary's full cycle (10 to 90 days).
    public static let lengthRange: ClosedRange<Int> = Cycle.validLengths
    /// The stepper's starting value.
    public static let defaultLength = 28

    /// True until onboarding has finished on this device. The app root shows
    /// onboarding while this holds (task 10.1).
    public nonisolated static func needsOnboarding(settings: StoredSettings) -> Bool {
        settings.onboardingCompletedDay == nil
    }

    /// The screen to show.
    public private(set) var step: OnboardingStep = .welcome

    // Your word (Req 1.8, 1.9, 1.11)
    /// The word picker's state. "Bleed" is preselected.
    public var word = WordSelection()
    /// How many times Continue was refused for a reserved word, so the screen
    /// can repeat its feedback on each refusal.
    public private(set) var wordRefusals = 0

    // Your cycle (Req 1.4)
    /// The last start chosen in the date picker, today or earlier. nil until
    /// one is chosen; an unchosen date stores nothing.
    public private(set) var lastStart: LocalDay?
    /// "I'm not sure" for the last start. The chosen date stays, dimmed, so
    /// turning the toggle off again brings it back.
    public var lastStartNotSure = false
    /// The stepper's value, always in `lengthRange`.
    public private(set) var typicalLength = OnboardingViewModel.defaultLength
    /// "I'm not sure" for the typical length.
    public var lengthNotSure = false

    // About you (Req 1.2, 1.7). At most `OwnerDisplayText.maximumCharacters`
    // each; change them with `editName(_:)` and `editPronouns(_:)`.
    public private(set) var name = ""
    public private(set) var pronouns = ""

    /// Steps left with Skip. Continue on a step takes it out again.
    public private(set) var skipped: Set<OnboardingStep> = []
    /// True while the final write runs. Finish and Skip do nothing meanwhile.
    public private(set) var isFinishing = false
    /// True once the answers are stored.
    public private(set) var isFinished = false
    /// The last attempt to finish failed. Cleared by the next attempt.
    public private(set) var saveFailed = false

    private let store: any LogStore
    private let clock: DayClock

    /// - Parameter clock: where "today" comes from, for the date picker's
    ///   limit and `onboardingCompletedDay`.
    public init(store: any LogStore, clock: DayClock = .system) {
        self.store = store
        self.clock = clock
    }

    /// The user's local day now. The date picker allows this day and earlier.
    public var today: LocalDay { clock.today() }

    // MARK: Navigation

    /// "Get started" on Welcome.
    public func start() {
        if step == .welcome { step = .word }
    }

    /// The back button. Answers are kept.
    public func goBack() {
        guard let previous = OnboardingStep(rawValue: step.rawValue - 1) else { return }
        step = previous
    }

    /// A tap on one of the word picker's choices. It changes only the choice,
    /// so the typed word stays for when "Your own word" is chosen again.
    public func chooseWord(_ choice: WordChoice) {
        if word.choice != choice { word.choice = choice }
    }

    /// Typing in the "Your own word" field. It changes only the typed word,
    /// never the choice, so a late write from a field that is closing can't
    /// move the selection back to "Your own word" (step 25c).
    public func editOwnWord(_ text: String) {
        if word.ownWord != text { word.ownWord = text }
    }

    /// "Continue" on the word screen. Refuses a reserved word in any letter
    /// case (Req 1.11): returns false, stays on the screen and counts the
    /// refusal. "Your own word" with nothing typed counts as no choice.
    @discardableResult
    public func continueFromWord() -> Bool {
        guard step == .word else { return false }
        if word.outcome.isRefused {
            wordRefusals += 1
            return false
        }
        advance(answered: .word)
        return true
    }

    /// "Continue" on the cycle screen.
    public func continueFromCycle() {
        guard step == .cycle else { return }
        advance(answered: .cycle)
    }

    /// "Skip" on the word or cycle screen: that step keeps its defaults and
    /// the flow moves on (Req 1.4, 1.8). On About you, use `skipAndFinish()`.
    public func skip() {
        guard step == .word || step == .cycle else { return }
        skipped.insert(step)
        step = OnboardingStep(rawValue: step.rawValue + 1) ?? step
    }

    private func advance(answered current: OnboardingStep) {
        skipped.remove(current)
        step = OnboardingStep(rawValue: current.rawValue + 1) ?? current
    }

    // MARK: Your cycle

    /// Sets the last start from the date picker, which turns "I'm not sure"
    /// off. Refuses a day after today and returns false, changing nothing.
    @discardableResult
    public func setLastStart(_ day: LocalDay) -> Bool {
        guard day <= today else { return false }
        lastStart = day
        lastStartNotSure = false
        return true
    }

    /// Sets the stepper, clamped to `lengthRange`.
    public func setTypicalLength(_ days: Int) {
        typicalLength = min(max(days, Self.lengthRange.lowerBound), Self.lengthRange.upperBound)
    }

    /// The stepper's + button.
    public func lengthenCycle() { setTypicalLength(typicalLength + 1) }

    /// The stepper's − button.
    public func shortenCycle() { setTypicalLength(typicalLength - 1) }

    public var canLengthen: Bool { typicalLength < Self.lengthRange.upperBound }
    public var canShorten: Bool { typicalLength > Self.lengthRange.lowerBound }

    // MARK: Answers

    /// What finishing would write now.
    public var answers: OnboardingAnswers {
        let cycleSkipped = skipped.contains(.cycle)
        let aboutSkipped = skipped.contains(.about)
        return OnboardingAnswers(
            periodWord: skipped.contains(.word) ? nil : word.outcome.periodWord,
            lastStart: cycleSkipped || lastStartNotSure ? nil : lastStart,
            typicalCycleLength: cycleSkipped || lengthNotSure ? nil : typicalLength,
            name: aboutSkipped ? nil : Self.freeText(name),
            pronouns: aboutSkipped ? nil : Self.freeText(pronouns)
        )
    }

    /// Free text with surrounding whitespace removed, or nil when nothing is left.
    private static func freeText(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    // MARK: About you

    /// The name field changed. Text past `OwnerDisplayText.maximumCharacters`
    /// is not taken; spaces at either end are trimmed when it is stored.
    public func editName(_ typed: String) {
        // Set even when the limited text is unchanged, so a field that showed
        // one character too many shows the limited text again.
        name = OwnerDisplayText.limited(typed)
    }

    /// The pronouns field changed, with the same limit as the name.
    public func editPronouns(_ typed: String) {
        pronouns = OwnerDisplayText.limited(typed)
    }

    // MARK: Finishing

    /// "Finish" on About you: stores every answer and marks onboarding done.
    /// Throws if a write fails, with `saveFailed` set; onboarding then stays
    /// unfinished and Finish can be tried again.
    public func finish() async throws {
        skipped.remove(.about)
        try await complete()
    }

    /// "Skip" on About you: no name or pronouns, then the same as Finish.
    public func skipAndFinish() async throws {
        skipped.insert(.about)
        try await complete()
    }

    private func complete() async throws {
        guard !isFinishing, !isFinished else { return }
        if !skipped.contains(.word), case .reserved(let typed) = word.outcome {
            throw OnboardingError.reservedWord(typed)
        }
        isFinishing = true
        saveFailed = false
        defer { isFinishing = false }

        let today = self.today
        var current = self.answers
        // The picker allows today and earlier, but the clock or time zone can
        // change before Finish. A seed is never after the day it is stored.
        current.lastStart = current.lastStart.map { min($0, today) }
        let answers = current
        do {
            try await store.setOnboardingBleedStart(answers.lastStart)
            try await store.updateSettings { settings in
                settings.periodWord = answers.periodWord
                settings.typicalCycleLength = answers.typicalCycleLength
                settings.name = answers.name
                settings.pronouns = answers.pronouns
                settings.appMode = .tracker
                settings.onboardingCompletedDay = today
            }
        } catch {
            saveFailed = true
            throw error
        }
        isFinished = true
    }
}

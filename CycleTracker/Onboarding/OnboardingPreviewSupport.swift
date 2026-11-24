#if DEBUG
import CycleCore
import CycleFeatures
import CycleStore
import CycleTheme
import SwiftUI

/// Onboarding at each step, on a real encrypted store in a temporary folder,
/// with "today" fixed at Wednesday 11 November 2026 in London, for previews
/// and render tests. Nothing is written until a preview taps Finish or Skip.
enum OnboardingPreviewFixture {
    /// Wednesday 11 November 2026.
    static let today = LocalDayCalendar.day(year: 2026, month: 11, day: 11)
    static let timeZone = TimeZone(identifier: "Europe/London")!

    enum Scenario: String, CaseIterable {
        case welcome
        case word
        case wordOwn = "word-own"
        case wordReserved = "word-reserved"
        case cycle
        case cycleAnswered = "cycle-answered"
        case cycleNotSure = "cycle-not-sure"
        case about
        case aboutFilled = "about-filled"
    }

    /// A clock at 9:00 on `today` in London.
    static var clock: DayClock {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = LocalDayCalendar.components(of: today)
        let now = calendar.date(from: DateComponents(year: parts.year, month: parts.month, day: parts.day, hour: 9))!
        return DayClock(now: { now }, timeZone: { timeZone })
    }

    /// A new store in a temporary folder, or nil if it cannot be opened.
    static func makeStore() -> GRDBLogStore? {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("onboarding-preview-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let bootstrap = StoreBootstrap(databaseURL: folder.appendingPathComponent("db/log.sqlite"),
                                       secrets: InMemorySecretStore(), marker: InMemoryInstallMarker())
        guard let database = try? bootstrap.open().database else { return nil }
        return GRDBLogStore(database: database)
    }

    /// A view model on `store` that has reached `scenario`.
    @MainActor
    static func model(_ scenario: Scenario, store: any LogStore) -> OnboardingViewModel {
        let model = OnboardingViewModel(store: store, clock: clock)
        guard scenario != .welcome else { return model }
        model.start()
        switch scenario {
        case .welcome, .word:
            return model
        case .wordOwn:
            model.word = WordSelection(choice: .own, ownWord: "visitor")
            return model
        case .wordReserved:
            model.word = WordSelection(choice: .own, ownWord: "Cycle")
            model.continueFromWord()
            return model
        case .cycle, .cycleAnswered, .cycleNotSure, .about, .aboutFilled:
            break
        }
        if scenario == .cycleAnswered || scenario == .aboutFilled {
            model.word = WordSelection(choice: .period)
        }
        model.continueFromWord()
        switch scenario {
        case .cycleAnswered:
            model.setLastStart(LocalDayCalendar.day(year: 2026, month: 10, day: 20))
            model.setTypicalLength(30)
        case .cycleNotSure:
            model.setLastStart(LocalDayCalendar.day(year: 2026, month: 10, day: 20))
            model.lastStartNotSure = true
            model.lengthNotSure = true
        case .about, .aboutFilled:
            model.continueFromCycle()
            if scenario == .aboutFilled {
                model.editName("Morgan")
                model.editPronouns("they/them")
            }
        default:
            break
        }
        return model
    }
}

/// The theme and a British date format, as the app root will show onboarding.
struct OnboardingPreviewChrome: ViewModifier {
    var theme: Theme = .default

    func body(content: Content) -> some View {
        content
            .environment(\.locale, Locale(identifier: "en_GB"))
            .environment(\.timeZone, OnboardingPreviewFixture.timeZone)
            .cycleTheme(theme)
    }
}

/// The whole flow at one scenario on a temporary store. Tapping through works;
/// Finish writes to the temporary store and prints nothing.
struct OnboardingFlowPreview: View {
    var scenario: OnboardingPreviewFixture.Scenario = .welcome
    @State private var model: OnboardingViewModel?

    var body: some View {
        Group {
            if let model {
                OnboardingFlow(model: model, onFinished: {})
            } else {
                Color.clear
            }
        }
        .task {
            guard model == nil, let store = OnboardingPreviewFixture.makeStore() else { return }
            model = OnboardingPreviewFixture.model(scenario, store: store)
        }
    }
}

#Preview("Flow from Welcome") {
    OnboardingFlowPreview().modifier(OnboardingPreviewChrome())
}

#Preview("Your word, reserved word") {
    OnboardingFlowPreview(scenario: .wordReserved).modifier(OnboardingPreviewChrome())
}

#Preview("Your cycle, answered") {
    OnboardingFlowPreview(scenario: .cycleAnswered).modifier(OnboardingPreviewChrome())
}

#Preview("Your cycle, not sure") {
    OnboardingFlowPreview(scenario: .cycleNotSure).modifier(OnboardingPreviewChrome())
}

#Preview("About you") {
    OnboardingFlowPreview(scenario: .aboutFilled).modifier(OnboardingPreviewChrome())
}

#Preview("Your word, Lagoon, dark") {
    OnboardingFlowPreview(scenario: .wordOwn)
        .modifier(OnboardingPreviewChrome(theme: .lagoon))
        .preferredColorScheme(.dark)
}

#Preview("Privacy summary") {
    PrivacySummaryView {}.modifier(OnboardingPreviewChrome())
}

#Preview("Date sheet") {
    OnboardingDateSheet(title: render(.cycleLastStartQuestion, lexicon: Lexicon()),
                        doneTitle: render(.commonDone, lexicon: Lexicon()),
                        initial: Date(), latest: Date()) { _ in }
        .modifier(OnboardingPreviewChrome())
}
#endif

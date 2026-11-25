#if DEBUG
import CycleCore
import CycleFeatures
import CycleStore
import CycleTheme
import SwiftUI

/// Today in each of its states, with the design's sample data (day 11 of a
/// cycle, the last bleed 1 to 5 November), for previews and render tests.
enum TodayPreviewFixture {
    /// Wednesday 11 November 2026.
    static let today = LocalDayCalendar.day(year: 2026, month: 11, day: 11)

    static func content(_ state: TodayState,
                        chips: TodayChips? = TodayChips(cycleDay: 11, lastBleed: (today - 10)...(today - 6)),
                        todayBleed: Bleed? = nil, undo: UndoKind? = nil, savedCount: Int = 0,
                        lexicon: Lexicon = Lexicon()) -> TodayContent {
        TodayContent(today: today, lexicon: lexicon, state: state, chips: chips, todayBleed: todayBleed,
                     undo: undo, savedCount: savedCount)
    }

    private static func estimate(_ range: ClosedRange<LocalDay>, early: Bool = false, irregular: Bool = false,
                                 lengths: [Int], undo: UndoKind? = nil) -> TodayContent {
        content(.estimate(TodayEstimate(range: range,
                                        daysAway: (range.lowerBound - today)...(range.upperBound - today),
                                        early: early, irregular: irregular, recentLengths: lengths)),
                undo: undo)
    }

    static let noPrediction = content(.noPrediction(seed: nil), chips: nil)
    static let noPredictionSeeded = content(
        .noPrediction(seed: OnboardingSeed(lastStart: LocalDayCalendar.day(year: 2026, month: 10, day: 20),
                                           typicalLength: 28)),
        chips: nil)
    static let estimate = estimate((today + 16)...(today + 18), lengths: [26, 28, 27])
    static let early = estimate((today + 14)...(today + 22), early: true, lengths: [28])
    static let irregular = estimate((today + 10)...(today + 25), irregular: true, lengths: [21, 36, 30, 28])
    static let earlyIrregular = estimate((today + 10)...(today + 25), early: true, irregular: true, lengths: [22, 35])
    static let justLogged = content(.logged(TodayLogged(cycleDay: 1, nextRange: (today + 26)...(today + 28))),
                                    chips: TodayChips(cycleDay: 1, lastBleed: today...today),
                                    todayBleed: Bleed(origin: .user), undo: .logged)
    /// Just after "Tap again to remove": today is no longer a bleed day,
    /// with the undo message for the removal.
    static let justRemoved = estimate((today + 16)...(today + 18), lengths: [26, 28, 27], undo: .removed)
    static let loggedWithFlow = content(.logged(TodayLogged(cycleDay: 1, nextRange: (today + 26)...(today + 28))),
                                        chips: TodayChips(cycleDay: 1, lastBleed: today...today),
                                        todayBleed: Bleed(flow: .medium, origin: .user), savedCount: 1)
    private static let laterChips = TodayChips(cycleDay: 43, lastBleed: (today - 42)...(today - 38))
    static let later = content(.later(TodayLater(range: (today - 9)...(today - 5), recentLengths: 26...41, cycleDay: 43)),
                               chips: laterChips)
    static let paused = content(.paused)
    static let pauseOffer = content(.pauseOffer(daysSinceBleed: 92),
                                    chips: TodayChips(cycleDay: 96, lastBleed: (today - 95)...(today - 92)))
    /// A user's own word, to show it flows through every label.
    static let estimateWithOwnWord = content(
        .estimate(TodayEstimate(range: (today + 16)...(today + 18), daysAway: 16...18, early: false, irregular: false,
                                recentLengths: [26, 28, 27])),
        lexicon: Lexicon(periodWord: "visitor"))

    /// Every state, named for files and preview titles.
    static let all: [(name: String, content: TodayContent)] = [
        ("no-prediction", noPrediction),
        ("no-prediction-seeded", noPredictionSeeded),
        ("estimate", estimate),
        ("early", early),
        ("irregular", irregular),
        ("early-irregular", earlyIrregular),
        ("just-logged", justLogged),
        ("just-removed", justRemoved),
        ("logged-with-flow", loggedWithFlow),
        ("later", later),
        ("paused", paused),
        ("pause-offer", pauseOffer),
        ("own-word", estimateWithOwnWord),
    ]
}

/// The theme, a British date format and the floating tab bar, as the app
/// root will show Today.
struct TodayPreviewChrome: ViewModifier {
    var theme: Theme = .default

    func body(content: Content) -> some View {
        content
            .floatingTabBar(selection: .constant(.today))
            .todayDressing(isShown: true)
            .environment(\.locale, Locale(identifier: "en_GB"))
            .cycleTheme(theme)
    }
}

/// Today on a real encrypted store in a temporary folder, with three full
/// cycles of 28 days and today as day 11, so the buttons can be tried in the
/// canvas.
struct TodayLivePreview: View {
    @State private var model: TodayViewModel?

    var body: some View {
        Group {
            if let model {
                TodayScreen(model: model, onOpenSettings: {}, onFillInToday: {})
            } else {
                Color.clear
            }
        }
        .task { model = await Self.makeModel() }
    }

    static func makeModel() async -> TodayViewModel? {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("today-preview-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let bootstrap = StoreBootstrap(databaseURL: folder.appendingPathComponent("db/log.sqlite"),
                                       secrets: InMemorySecretStore(), marker: InMemoryInstallMarker())
        guard let database = try? bootstrap.open().database else { return nil }
        let store = GRDBLogStore(database: database)
        let today = DayClock.system.today()
        for start in [today - 94, today - 66, today - 38, today - 10] {
            for day in start..<(start + 5) {
                try? await store.setBleed(day, flow: .medium)
            }
        }
        return TodayViewModel(store: store)
    }
}

#Preview("Live store") {
    TodayLivePreview().modifier(TodayPreviewChrome())
}

#Preview("Estimate") {
    TodayView(content: TodayPreviewFixture.estimate).modifier(TodayPreviewChrome())
}

#Preview("No prediction, onboarding answered") {
    TodayView(content: TodayPreviewFixture.noPredictionSeeded).modifier(TodayPreviewChrome())
}

#Preview("Early and irregular") {
    TodayView(content: TodayPreviewFixture.earlyIrregular).modifier(TodayPreviewChrome())
}

#Preview("Just logged") {
    TodayView(content: TodayPreviewFixture.justLogged).modifier(TodayPreviewChrome())
}

#Preview("Later than usual") {
    TodayView(content: TodayPreviewFixture.later).modifier(TodayPreviewChrome())
}

#Preview("More reasons") {
    MoreReasonsSheet(lexicon: Lexicon()) {}.modifier(TodayPreviewChrome())
}

#Preview("Paused") {
    TodayView(content: TodayPreviewFixture.paused).modifier(TodayPreviewChrome())
}

#Preview("Pause offer") {
    TodayView(content: TodayPreviewFixture.pauseOffer).modifier(TodayPreviewChrome())
}

#Preview("Lagoon, dark") {
    TodayView(content: TodayPreviewFixture.early)
        .modifier(TodayPreviewChrome(theme: .lagoon))
        .preferredColorScheme(.dark)
}
#endif

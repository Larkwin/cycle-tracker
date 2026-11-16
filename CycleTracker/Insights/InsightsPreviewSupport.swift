#if DEBUG
import CycleCore
import CycleFeatures
import CycleStore
import CycleTheme
import SwiftUI

/// Insights in each of its states, for previews and render tests. Each one is
/// derived from a raw log through `LogState`, as the app does, so the
/// fixtures go through the real cycle rules.
enum InsightsPreviewFixture {
    /// Wednesday 11 November 2026.
    static let today = LocalDayCalendar.day(year: 2026, month: 11, day: 11)

    /// A log with full cycles of `lengths` days, oldest first, and a cycle in
    /// progress since 10 days ago. Each cycle starts with a bleed of
    /// `bleeds[i]` days, 5 when not given.
    static func log(lengths: [Int], bleeds: [Int] = [], word: String? = nil,
                    pauses: [PauseSpan] = []) -> RawLog {
        var starts = [today - 10]
        for length in lengths.reversed() { starts.insert(starts[0] - length, at: 0) }
        var days: [LocalDay: DayEntry] = [:]
        for (index, start) in starts.enumerated() {
            let bleed = index < bleeds.count ? bleeds[index] : 5
            for day in start..<(start + bleed) {
                days[day] = DayEntry(bleed: Bleed(flow: .medium, origin: .user))
            }
        }
        return RawLog(days: days, pauses: pauses, settings: StoredSettings(periodWord: word))
    }

    static func content(_ log: RawLog) -> InsightsContent {
        InsightsContent(state: LogState(log: log, today: today))
    }

    static let nothingLogged = content(.empty)
    static let oneCycle = content(log(lengths: [28]))
    static let twoCycles = content(log(lengths: [27, 30]))
    static let threeCycles = content(log(lengths: [26, 28, 31], bleeds: [4, 5, 6]))
    static let manyCycles = content(log(lengths: [29, 27, 33, 26, 28, 31, 24, 30, 28, 35],
                                        bleeds: [5, 4, 6, 5, 5, 7, 4, 5, 6, 5]))
    static let sameLength = content(log(lengths: [28, 28, 28], bleeds: [1, 1, 1]))
    /// A 95-day cycle and a paused one stay in history but are not counted.
    static let someLeftOut = content(log(lengths: [95, 28, 30, 29, 27],
                                         pauses: [PauseSpan(from: today - 90, to: today - 80)]))
    static let ownWord = content(log(lengths: [26, 28, 31], bleeds: [4, 5, 6], word: "visitor"))
    static let ownWordNotYet = content(log(lengths: [28], word: "visitor"))

    /// Every state, named for files and preview titles. nil is the moment
    /// before the store's first value.
    static let all: [(name: String, content: InsightsContent?)] = [
        ("loading", nil),
        ("not-yet-3", nothingLogged),
        ("not-yet-2", oneCycle),
        ("not-yet-1", twoCycles),
        ("ready-3", threeCycles),
        ("ready-many", manyCycles),
        ("ready-same-length", sameLength),
        ("ready-some-left-out", someLeftOut),
        ("own-word", ownWord),
        ("own-word-not-yet", ownWordNotYet),
    ]
}

/// The theme, a British locale and the floating tab bar with Insights
/// selected, as the app root will show the screen.
struct InsightsPreviewChrome: ViewModifier {
    var theme: Theme = .default

    func body(content: Content) -> some View {
        content
            .floatingTabBar(selection: .constant(.insights))
            .environment(\.locale, Locale(identifier: "en_GB"))
            .cycleTheme(theme)
    }
}

/// Insights on a real encrypted store in a temporary folder with three full
/// cycles, through a view model that owns its `LogViewModel`.
struct InsightsLivePreview: View {
    @State private var model: InsightsViewModel?

    var body: some View {
        Group {
            if let model {
                InsightsScreen(model: model)
            } else {
                Color.clear
            }
        }
        .task { model = await Self.makeModel() }
    }

    static func makeModel() async -> InsightsViewModel? {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("insights-preview-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let bootstrap = StoreBootstrap(databaseURL: folder.appendingPathComponent("db/log.sqlite"),
                                       secrets: InMemorySecretStore(), marker: InMemoryInstallMarker())
        guard let database = try? bootstrap.open().database else { return nil }
        let store = GRDBLogStore(database: database)
        let today = DayClock.system.today()
        for (start, bleed) in [(today - 94, 4), (today - 66, 5), (today - 38, 6), (today - 10, 5)] {
            for day in start..<(start + bleed) {
                try? await store.setBleed(day, flow: .medium)
            }
        }
        return InsightsViewModel(store: store)
    }
}

#Preview("Live store") {
    InsightsLivePreview().modifier(InsightsPreviewChrome())
}

#Preview("Not yet, 2 more") {
    InsightsView(content: InsightsPreviewFixture.oneCycle).modifier(InsightsPreviewChrome())
}

#Preview("Not yet, 1 more") {
    InsightsView(content: InsightsPreviewFixture.twoCycles).modifier(InsightsPreviewChrome())
}

#Preview("Three cycles") {
    InsightsView(content: InsightsPreviewFixture.threeCycles).modifier(InsightsPreviewChrome())
}

#Preview("Many cycles") {
    InsightsView(content: InsightsPreviewFixture.manyCycles).modifier(InsightsPreviewChrome())
}

#Preview("Own word, dark") {
    InsightsView(content: InsightsPreviewFixture.ownWord)
        .modifier(InsightsPreviewChrome())
        .preferredColorScheme(.dark)
}

#Preview("Large text") {
    InsightsView(content: InsightsPreviewFixture.threeCycles)
        .modifier(InsightsPreviewChrome())
        .environment(\.dynamicTypeSize, .accessibility3)
}
#endif

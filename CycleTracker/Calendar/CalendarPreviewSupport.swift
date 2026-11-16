#if DEBUG
import CycleCore
import CycleFeatures
import CycleStore
import CycleTheme
import SwiftUI

/// The Calendar with the design's sample data (today Wednesday 11 November
/// 2026, the current cycle from 1 November, past cycles of 26 and 28 days),
/// for previews and render tests.
enum CalendarPreviewFixture {
    static let today = day(2026, 11, 11)

    static func day(_ year: Int, _ month: Int, _ day: Int) -> LocalDay {
        LocalDayCalendar.day(year: year, month: month, day: day)
    }

    /// A Gregorian calendar with British dates, starting the week on
    /// `firstWeekday` (1 is Sunday, as in the mockup; 2 is Monday).
    static func calendar(firstWeekday: Int = 1) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_GB")
        calendar.firstWeekday = firstWeekday
        return calendar
    }

    /// Bleeds of `length` days from each start, and a value on each of
    /// `otherEntries`.
    static func log(bleeds: [(start: LocalDay, length: Int)], otherEntries: [LocalDay] = [],
                    pauses: [PauseSpan] = [], word: String? = nil) -> RawLog {
        var days: [LocalDay: DayEntry] = [:]
        for bleed in bleeds {
            for day in bleed.start..<(bleed.start + bleed.length) {
                days[day] = DayEntry(bleed: Bleed(flow: .medium))
            }
        }
        for day in otherEntries {
            var entry = days[day] ?? DayEntry()
            entry.mood = [.calm]
            days[day] = entry
        }
        return RawLog(days: days, pauses: pauses, settings: StoredSettings(periodWord: word))
    }

    /// Cycles of 28, 26 and 28 days, then the current one from 1 November.
    /// November shows every mark and today: logged 1 to 5, predicted 26 to
    /// 30, other entries on 3, 7, 9 and today.
    static func sampleLog(word: String? = nil) -> RawLog {
        log(bleeds: [(day(2026, 8, 11), 5), (day(2026, 9, 8), 4), (day(2026, 10, 4), 5), (day(2026, 11, 1), 5)],
            otherEntries: [day(2026, 10, 20), day(2026, 11, 3), day(2026, 11, 7), day(2026, 11, 9), today],
            word: word)
    }

    /// Two full cycles, so the early estimate runs into December.
    static let earlyLog = log(bleeds: [(day(2026, 9, 8), 4), (day(2026, 10, 4), 5), (day(2026, 11, 1), 5)],
                              otherEntries: [day(2026, 11, 2), day(2026, 11, 10)])

    /// About four years of cycles, with one of 95 days, one of 8 days and one
    /// overlapping a pause, which predictions and insights leave out.
    static let longHistoryLog: RawLog = {
        let lengths = [27, 29, 26, 31, 28, 8, 30, 27, 95, 29, 28, 33, 26, 28, 30, 27, 29, 28, 31, 26,
                       28, 29, 27, 30, 28, 26, 29, 31, 28, 27, 30, 28, 29, 26, 28, 30, 27, 29, 28, 30]
        var starts = [day(2026, 11, 1)]
        for length in lengths.reversed() { starts.insert(starts[0] - length, at: 0) }
        let paused = starts[starts.count - 8]
        return log(bleeds: starts.enumerated().map { ($0.element, 3 + $0.offset % 4) },
                   otherEntries: [today, today - 2],
                   pauses: [PauseSpan(from: paused + 10, to: paused + 14)])
    }()

    static func content(_ log: RawLog, month: CalendarMonth? = nil, firstWeekday: Int = 1,
                        today: LocalDay = CalendarPreviewFixture.today) -> CalendarContent {
        CalendarContent(state: LogState(log: log, today: today), month: month,
                        calendar: calendar(firstWeekday: firstWeekday))
    }

    static let sample = content(sampleLog())
    static let sampleMondayFirst = content(sampleLog(), firstWeekday: 2)
    static let ownWord = content(sampleLog(word: "visitor"))
    static let predictedDecember = content(earlyLog, month: CalendarMonth(year: 2026, month: 12))
    static let longHistory = content(longHistoryLog)
    static let empty = content(.empty)

    /// Every fixture, named for files and preview titles.
    static let all: [(name: String, content: CalendarContent)] = [
        ("sample", sample),
        ("monday-first", sampleMondayFirst),
        ("own-word", ownWord),
        ("predicted-december", predictedDecember),
        ("long-history", longHistory),
        ("empty", empty),
    ]
}

/// The theme and the floating tab bar, as the app root will show the Calendar.
struct CalendarPreviewChrome: ViewModifier {
    var theme: Theme = .default

    func body(content: Content) -> some View {
        content
            .floatingTabBar(selection: .constant(.calendar))
            .environment(\.locale, Locale(identifier: "en_GB"))
            .cycleTheme(theme)
    }
}

/// The Calendar on a real encrypted store in a temporary folder, with four
/// cycles and today as day 11, so the buttons can be tried in the canvas.
struct CalendarLivePreview: View {
    @State private var model: CalendarViewModel?

    var body: some View {
        Group {
            if let model {
                CalendarScreen(model: model, onOpenDay: { _ in })
            } else {
                Color.clear
            }
        }
        .task { model = await Self.makeModel() }
    }

    static func makeModel() async -> CalendarViewModel? {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("calendar-preview-\(UUID().uuidString)", isDirectory: true)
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
        try? await store.setTracker(.pain, day: today - 2, value: .pain(.mild))
        return CalendarViewModel(store: store)
    }
}

#Preview("Sample") {
    CalendarView(content: CalendarPreviewFixture.sample).modifier(CalendarPreviewChrome())
}

#Preview("Predicted, December") {
    CalendarView(content: CalendarPreviewFixture.predictedDecember).modifier(CalendarPreviewChrome())
}

#Preview("Long history") {
    CalendarView(content: CalendarPreviewFixture.longHistory).modifier(CalendarPreviewChrome())
}

#Preview("Accessibility text size") {
    CalendarView(content: CalendarPreviewFixture.sample)
        .modifier(CalendarPreviewChrome())
        .environment(\.dynamicTypeSize, .accessibility3)
}

#Preview("Dark") {
    CalendarView(content: CalendarPreviewFixture.sample)
        .modifier(CalendarPreviewChrome())
        .preferredColorScheme(.dark)
}

#Preview("Live store") {
    CalendarLivePreview().modifier(CalendarPreviewChrome())
}
#endif

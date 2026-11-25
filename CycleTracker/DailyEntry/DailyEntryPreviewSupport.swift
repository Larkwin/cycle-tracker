#if DEBUG
import CycleCore
import CycleFeatures
import CycleStore
import CycleTheme
import SwiftUI

/// The daily entry with the design's sample data (Wednesday 11 November,
/// "Testosterone gel" and "Iron tablet"), for previews and render tests.
enum DailyEntryPreviewFixture {
    /// Wednesday 11 November 2026.
    static let today = LocalDayCalendar.day(year: 2026, month: 11, day: 11)
    static let gel = MedicationItem(id: UUID(uuidString: "6B1D2A8E-0C3F-4E0A-9C61-1F7C9E2B0A01")!, name: "Testosterone gel")
    static let iron = MedicationItem(id: UUID(uuidString: "6B1D2A8E-0C3F-4E0A-9C61-1F7C9E2B0A02")!, name: "Iron tablet")
    static let noteID = UUID(uuidString: "6B1D2A8E-0C3F-4E0A-9C61-1F7C9E2B0A10")!
    static let emptyNoteID = UUID(uuidString: "6B1D2A8E-0C3F-4E0A-9C61-1F7C9E2B0A11")!

    static func content(day: LocalDay = today, trackers: TrackerSettings = TrackerSettings(), entry: DayEntry = DayEntry(),
                        notes: [EntryNote]? = nil, otherDays: [LocalDay: DayEntry] = [:],
                        medications: [MedicationItem] = [gel, iron], failedCard: DailyEntryCard? = nil,
                        word: String? = nil) -> DailyEntryContent {
        var days = otherDays
        if entry != DayEntry() { days[day] = entry }
        let log = RawLog(days: days, trackers: trackers, medications: medications,
                         settings: StoredSettings(periodWord: word))
        let fields = notes ?? [EntryNote(id: emptyNoteID, text: "", isSaved: false)]
        return DailyEntryContent(day: day, today: today, log: log, notes: fields, failedCard: failedCard)
    }

    /// Default trackers, nothing logged yet.
    static let empty = content()

    /// Default trackers, a typical day filled in.
    static let filled = content(
        entry: DayEntry(bleed: Bleed(flow: .medium), pain: .mild, symptoms: [.cramps], mood: [.calm, .happy],
                        energy: .okay, sleep: .good, discharge: [.creamy], medicationsTaken: [gel]),
        notes: [EntryNote(id: noteID, text: "Slept well. Cramps eased after lunch.", isSaved: true)])

    /// Every built-in tracker on, with several choices on the cards that take
    /// them and a built-in sexual activity choice beside a tag.
    static let allOn = content(
        trackers: TrackerSettings(enabled: Set(BuiltinTracker.allCases)),
        entry: DayEntry(bleed: Bleed(flow: .light), symptoms: [.cramps, .fatigue], mood: [.sensitive, .stressed],
                        energy: .low, physicalActivity: [.walking, .yogaOrStretching], discharge: [.creamy, .stretchy],
                        digestion: [.bloating], sexDrive: .high,
                        sexualActivity: SexualActivity(choices: [.solo, .orgasm], tags: ["relaxed"]),
                        pregnancyTest: .negative, medicationsTaken: [gel, iron]),
        notes: [EntryNote(id: noteID, text: "Shared with the group chat", shareable: true, isSaved: true)],
        otherDays: [today - 6: DayEntry(sexualActivity: SexualActivity(tags: ["morning", "relaxed"]))])

    /// Every tracker on, with "No" for sexual activity: it didn't happen. The
    /// stand-alone choices are chosen on the cards that have one.
    static let allOnNo = content(
        trackers: TrackerSettings(enabled: Set(BuiltinTracker.allCases)),
        entry: DayEntry(symptoms: [.noSymptoms], physicalActivity: [.restDay], discharge: [.noDischarge],
                        digestion: [.allNormal], sexDrive: .low, sexualActivity: .no),
        otherDays: [today - 6: DayEntry(sexualActivity: SexualActivity(tags: ["morning", "relaxed"]))])

    /// A past day from the Calendar, with the user's own word.
    static let pastDay = content(
        day: LocalDayCalendar.day(year: 2026, month: 11, day: 2),
        entry: DayEntry(bleed: Bleed(flow: .heavy), pain: .strong, mood: [.low, .irritable], sleep: .poor),
        word: "visitor")

    /// Flow switched off: the bleed card keeps only its switch.
    static let flowOff = content(
        trackers: TrackerSettings(enabled: TrackerSettings.defaultEnabled.subtracting([.flow, .discharge])),
        entry: DayEntry(bleed: Bleed(flow: .heavy)),
        medications: [])

    /// A write that did not save.
    static let failed = content(entry: DayEntry(pain: .moderate), failedCard: .pain)

    /// Every fixture, named for files and preview titles.
    static let all: [(name: String, content: DailyEntryContent)] = [
        ("empty", empty),
        ("filled", filled),
        ("all-on", allOn),
        ("all-on-no", allOnNo),
        ("past-day", pastDay),
        ("flow-off", flowOff),
        ("failed", failed),
    ]
}

/// The theme and a British date format, as the app root will show it.
struct DailyEntryPreviewChrome: ViewModifier {
    var theme: Theme = .default

    func body(content: Content) -> some View {
        content
            .environment(\.locale, Locale(identifier: "en_GB"))
            .cycleTheme(theme)
    }
}

/// The daily entry on a real encrypted store in a temporary folder, with
/// two medication items and every tracker on, so the controls can be tried
/// in the canvas.
struct DailyEntryLivePreview: View {
    var allTrackers = true
    @State private var model: DailyEntryViewModel?

    var body: some View {
        Group {
            if let model {
                DailyEntryScreen(model: model, onBack: {}, onManageTrackers: {})
            } else {
                Color.clear
            }
        }
        .task { model = await Self.makeModel(allTrackers: allTrackers) }
    }

    static func makeModel(allTrackers: Bool = true, day: LocalDay? = nil) async -> DailyEntryViewModel? {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("entry-preview-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let bootstrap = StoreBootstrap(databaseURL: folder.appendingPathComponent("db/log.sqlite"),
                                       secrets: InMemorySecretStore(), marker: InMemoryInstallMarker())
        guard let database = try? bootstrap.open().database else { return nil }
        let store = GRDBLogStore(database: database)
        _ = try? await store.addMedication(named: "Testosterone gel")
        _ = try? await store.addMedication(named: "Iron tablet")
        if allTrackers {
            for tracker in BuiltinTracker.allCases where !tracker.isOnByDefault {
                try? await store.setTrackerEnabled(tracker, enabled: true)
            }
        }
        return DailyEntryViewModel(store: store, day: day)
    }
}

#Preview("Live store") {
    DailyEntryLivePreview().modifier(DailyEntryPreviewChrome())
}

#Preview("Filled") {
    DailyEntryView(day: DailyEntryPreviewFixture.today, content: DailyEntryPreviewFixture.filled)
        .modifier(DailyEntryPreviewChrome())
}

#Preview("All trackers on") {
    DailyEntryView(day: DailyEntryPreviewFixture.today, content: DailyEntryPreviewFixture.allOn)
        .modifier(DailyEntryPreviewChrome())
}

#Preview("Past day from the Calendar") {
    DailyEntryView(day: DailyEntryPreviewFixture.pastDay.day, content: DailyEntryPreviewFixture.pastDay,
                   backTitle: .tabCalendar)
        .modifier(DailyEntryPreviewChrome())
}

#Preview("Dark, large text") {
    DailyEntryView(day: DailyEntryPreviewFixture.today, content: DailyEntryPreviewFixture.filled)
        .modifier(DailyEntryPreviewChrome())
        .preferredColorScheme(.dark)
        .environment(\.dynamicTypeSize, .accessibility2)
}
#endif

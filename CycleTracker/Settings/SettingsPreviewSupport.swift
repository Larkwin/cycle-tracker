#if DEBUG
import CycleCore
import CycleFeatures
import CycleStore
import CycleTheme
import SwiftUI

/// Settings in known states, for previews and render tests.
enum SettingsPreviewFixture {
    /// Wednesday 11 November 2026.
    static let today = LocalDayCalendar.day(year: 2026, month: 11, day: 11)

    static func content(word: String? = nil, name: String = "Morgan", pronouns: String = "they/them",
                        themeId: String? = nil, costumeLastPick: String? = nil,
                        trackers: TrackerSettings = TrackerSettings(),
                        reminders: ReminderSettings = ReminderSettings(),
                        reminderNotice: ReminderPermissionNotice? = nil, isPaused: Bool = false,
                        appLock: SettingsAppLock = SettingsAppLock(isEnabled: true, isBiometricsEnabled: true,
                                                                   biometry: .faceID),
                        mode: SettingsMode = .tracker, export: SettingsExportState = .idle,
                        selection: WordSelection? = nil, failedSection: SettingsSection? = nil) -> SettingsContent {
        let selection = selection ?? WordSelection(periodWord: word)
        return SettingsContent(
            mode: mode, today: today, lexicon: Lexicon(periodWord: word), word: selection,
            wordRefused: selection.outcome.isRefused, name: name, pronouns: pronouns, themeId: themeId,
            costumeLastPick: costumeLastPick, trackers: trackers, reminders: reminders,
            reminderTexts: Dictionary(uniqueKeysWithValues: ReminderKind.allCases.map {
                ($0, reminders[$0].customText ?? "")
            }),
            reminderNotice: reminderNotice, isPaused: isPaused, appLock: appLock, export: export,
            failedSection: failedSection)
    }

    /// The main page as most people see it.
    static let main = content()
    /// Costume with Shuffle, which picked the Coffin.
    static let costumeShuffle = content(themeId: ThemeSelection.costumeShuffleValue,
                                        costumeLastPick: ThemeID.costumeVampire.rawValue)
    /// Costume with the Shower chosen.
    static let costumeShower = content(themeId: ThemeID.costumeSlasher.rawValue,
                                       costumeLastPick: ThemeID.costumeVampire.rawValue)

    /// "Turn on reminders" was declined at the iOS prompt.
    static let remindersDeclined = content(reminderNotice: .declined)

    /// Reminders on: "expected soon" with its own text while paused, the
    /// daily log at its default time, medication off.
    static let remindersOn: SettingsContent = {
        var reminders = ReminderSettings(notificationsEnabled: true, daysAhead: 3)
        reminders.expectedSoon.isOn = true
        reminders.expectedSoon.customText = "Pack the usual"
        reminders.dailyLog.isOn = true
        return content(reminders: reminders, isPaused: true)
    }()

    /// Stored on, but notifications are off for the app in iOS Settings.
    static let remindersOffInIOS: SettingsContent = {
        var reminders = ReminderSettings(notificationsEnabled: true)
        reminders.dailyLog.isOn = true
        return content(reminders: reminders, reminderNotice: .offInSystemSettings)
    }()

    /// Paused, no app lock, a typed word, a non-default theme.
    static let pausedOwnWord = content(word: "visitor", themeId: ThemeID.lagoon.rawValue, isPaused: true,
                                       appLock: SettingsAppLock(isEnabled: false, isBiometricsEnabled: false,
                                                                biometry: .faceID))

    /// The word page with a reserved word typed.
    static let reservedWord = content(selection: WordSelection(choice: .own, ownWord: "cycle"))

    /// Viewer-only mode: no tracker-only sections and no export.
    static let viewerOnly = content(mode: .viewerOnly)

    static let exportFailed = content(export: .failed)
}

/// The theme and a British locale, as the app root will show Settings.
struct SettingsPreviewChrome: ViewModifier {
    var theme: Theme = .default

    func body(content: Content) -> some View {
        content
            .environment(\.locale, Locale(identifier: "en_GB"))
            .cycleTheme(theme)
    }
}

/// Settings' navigation stack with fixture content, opened at `page`, the
/// way `SettingsScreen` lays it out.
struct SettingsPreviewHost: View {
    let content: SettingsContent
    var page: SettingsPage?
    @State private var path: [SettingsPage] = []

    init(content: SettingsContent, page: SettingsPage? = nil) {
        self.content = content
        self.page = page
        _path = State(initialValue: page.map { [$0] } ?? [])
    }

    var body: some View {
        NavigationStack(path: $path) {
            SettingsView(content: content, actions: SettingsActions(open: { path.append($0) }))
                .navigationTitle(render(.navSettings, lexicon: content.lexicon))
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: SettingsPage.self) { page in
                    switch page {
                    case .word: SettingsWordPage(content: content)
                    case .trackers: SettingsTrackersPage(content: content)
                    case .reminders: SettingsRemindersPage(content: content)
                    case .privacySummary: PrivacySummaryView()
                    }
                }
        }
    }
}

/// The delete confirmation, at its first step or at the passcode.
struct SettingsDeleteConfirmPreview: View {
    var needsPasscode = true
    var atPasscode = false
    @State private var model: SettingsDeleteConfirmModel?

    var body: some View {
        Group {
            if let model {
                SettingsDeleteConfirmView(model: model, onCancel: {}, onStarted: {})
            } else {
                Color.clear
            }
        }
        .task {
            let model = SettingsDeleteConfirmModel(needsPasscode: needsPasscode) { _ in .passcodeNeeded }
            if atPasscode { model.deleteTapped() }
            self.model = model
        }
    }
}

/// Settings on a real encrypted store in a temporary folder, with an
/// in-memory lock and notification center, so the controls can be tried in
/// the canvas. Delete everything does nothing here.
struct SettingsLivePreview: View {
    var initialPage: SettingsPage?
    @State private var model: SettingsViewModel?

    var body: some View {
        Group {
            if let model {
                SettingsScreen(model: model, initialPage: initialPage, onClose: {})
            } else {
                Color.clear
            }
        }
        .task { model = await Self.makeModel() }
    }

    static func makeModel(center: InMemoryUserNotificationCenter = InMemoryUserNotificationCenter()) async
        -> SettingsViewModel? {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("settings-preview-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let bootstrap = StoreBootstrap(databaseURL: folder.appendingPathComponent("db/log.sqlite"),
                                       secrets: InMemorySecretStore(), marker: InMemoryInstallMarker())
        guard let database = try? bootstrap.open().database else { return nil }
        let store = GRDBLogStore(database: database)
        try? await store.updateSettings {
            $0.name = "Morgan"
            $0.pronouns = "they/them"
        }
        let lock = AppLock(secrets: InMemorySecretStore(),
                           biometrics: StubBiometricAuthenticator(result: .success(enrollment: Data([1]))),
                           clock: ManualLockClock(), hasher: PasscodeHasher(iterations: 1_000))
        let scheduler = ReminderScheduler(store: store, center: center)
        return SettingsViewModel(store: store, appLock: lock, scheduler: scheduler,
                                 deleter: DeleteEverythingAction {},
                                 exportWriter: TemporaryExportFileWriter(
                                     directory: folder.appendingPathComponent("Export", isDirectory: true)))
    }
}

#Preview("Live store") {
    SettingsLivePreview().modifier(SettingsPreviewChrome())
}

#Preview("Main") {
    SettingsPreviewHost(content: SettingsPreviewFixture.main).modifier(SettingsPreviewChrome())
}

#Preview("Paused, own word, Lagoon") {
    SettingsPreviewHost(content: SettingsPreviewFixture.pausedOwnWord)
        .modifier(SettingsPreviewChrome(theme: .lagoon))
}

#Preview("Reminders declined") {
    SettingsPreviewHost(content: SettingsPreviewFixture.remindersDeclined, page: .reminders)
        .modifier(SettingsPreviewChrome())
}

#Preview("Reminders on") {
    SettingsPreviewHost(content: SettingsPreviewFixture.remindersOn, page: .reminders)
        .modifier(SettingsPreviewChrome())
}

#Preview("Trackers") {
    SettingsPreviewHost(content: SettingsPreviewFixture.main, page: .trackers).modifier(SettingsPreviewChrome())
}

#Preview("Word, reserved") {
    SettingsPreviewHost(content: SettingsPreviewFixture.reservedWord, page: .word).modifier(SettingsPreviewChrome())
}

#Preview("Viewer only") {
    SettingsPreviewHost(content: SettingsPreviewFixture.viewerOnly).modifier(SettingsPreviewChrome())
}

#Preview("Delete confirmation") {
    SettingsDeleteConfirmPreview().modifier(SettingsPreviewChrome())
}

#Preview("Delete: awaiting server") {
    SettingsDeleteProgressView(stage: .awaitingServer).modifier(SettingsPreviewChrome())
}

#Preview("Delete: erased, dark") {
    SettingsDeleteProgressView(stage: .erased)
        .modifier(SettingsPreviewChrome())
        .preferredColorScheme(.dark)
}
#endif

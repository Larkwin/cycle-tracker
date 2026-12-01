#if DEBUG
import CycleCore
import CycleFeatures
import CycleStore
import CycleTheme
import Foundation
import os

/// DEBUG-only launch arguments for trying the app in the simulator (task 10.1).
/// None of this is in a Release build.
///
/// - `-SampleHistory <scenario>`: seeds `SampleHistory` into an empty store at
///   launch, before anything reads it. Scenarios: regular, early, irregular,
///   later, paused, offer (see SampleHistory.swift in CycleFeatures). The
///   shared schemes "CycleTracker (Sample: …)" pass it.
///   It seeds only a store with no days and no finished onboarding, so a
///   relaunch never seeds twice. To switch scenario or start over, delete the
///   app from the simulator (or use Settings > Delete everything), then run
///   the scheme again.
/// - `-StartTab today|calendar|insights|circle`: the tab the app opens on.
/// - `-StartUpSequence test`: a costume with no start-up animation yet plays
///   the small test sequence (StartUpTestSequence.swift), so the player can
///   be tried through the real launch: once per launch, tap to skip, lock and
///   unlock.
/// - `-StartUpFrame <n>`: a start-up animation that plays holds drawing n, for
///   screenshots, and never finishes by itself (a tap still skips it).
/// - `-StartUpPreview`: opens the start-up preview in place of the app: a
///   sequence and theme picker and a frame slider over a sample Today.
/// - `-Theme <id>`: stores that theme choice at launch, for trying a costume
///   before its picker exists: a theme id such as `costumeVampire`, or
///   `costumeShuffle`. The launch picks Shuffle's variant before this runs,
///   so choosing Shuffle here also stores a pick, and this launch shows a
///   costume. It writes through the `LogStore`, so it does not reach
///   viewer-only mode, which has none.
/// - `-OpenScreen settings|trackers|entry|calendarDay|logToday|deleteEverything`:
///   once the tabs first show, opens Settings, Settings' trackers page, today's
///   daily entry, yesterday's entry from the Calendar, or taps "Log bleed
///   today" (which writes, and shows the undo toast). `deleteEverything` opens
///   Settings and, a moment later, confirms delete everything through its view
///   model as the confirmation screen would (only without an app passcode), so
///   it ERASES the data. For checking screens without tapping.
///
/// - `-UITestReset`: before anything else runs, deletes the app's Application
///   Support and Caches folders and its stored defaults, so this launch is a
///   first launch after install. `StoreBootstrap`'s first-launch cleanup then
///   deletes the Keychain items an earlier launch left (docs/security-model.md,
///   "First launch after an install"), exactly as for a reinstall. The UI tests
///   (CycleTrackerUITests) pass it so every test starts from a new install.
///   Combine it with `-SampleHistory` to start from a seeded store instead.
///
/// - `-ViewerReminderInSeconds <n>` (step 25f): every Viewer reminder fires n
///   seconds after it is planned, instead of on its day, so a reminder about
///   someone who shares with you can be seen arriving. Send the app to the
///   background to see it; the app shows no notification while it is open.
///   Unlike the others, it is remembered until `-ViewerReminderInSeconds 0`,
///   so it still holds when the app is opened again from the Home Screen or
///   from a notification, and the check can be repeated.
///
/// They are read from the launch arguments' user defaults domain, so they last
/// only for that launch.
enum DebugLaunchOptions {
    enum OpenScreen: String {
        case settings, trackers, entry, calendarDay, logToday, deleteEverything
    }

    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "CycleTracker",
                                       category: "SampleHistory")

    static var sampleScenarioName: String? {
        UserDefaults.standard.string(forKey: "SampleHistory")
    }

    static var viewerReminderTestDelay: TimeInterval? {
        let defaults = UserDefaults.standard
        let remembered = "ViewerReminderInSecondsRemembered"
        if defaults.volatileDomain(forName: UserDefaults.argumentDomain)["ViewerReminderInSeconds"] != nil {
            let seconds = defaults.double(forKey: "ViewerReminderInSeconds")
            defaults.set(seconds > 0 ? seconds : nil, forKey: remembered)
        }
        let seconds = defaults.double(forKey: remembered)
        return seconds > 0 ? seconds : nil
    }

    /// The `-Theme` choice, when it names a theme or Shuffle.
    static var themeSelection: ThemeSelection? {
        ThemeSelection(storedValue: UserDefaults.standard.string(forKey: "Theme"))
    }

    /// Whether `-OpenScreen` asked for a screen over Today, read without
    /// taking it.
    static var hasOpenScreenRequest: Bool {
        UserDefaults.standard.string(forKey: "OpenScreen") != nil
    }

    /// The `-StartUpFrame` drawing.
    static var startUpFrame: Int? {
        UserDefaults.standard.object(forKey: "StartUpFrame") != nil
            ? UserDefaults.standard.integer(forKey: "StartUpFrame") : nil
    }

    static var showsStartUpPreview: Bool {
        UserDefaults.standard.bool(forKey: "StartUpPreview")
    }

    /// The `-StartUpSequence test` stand-in for a costume with no animation.
    static func startUpStandIn(for theme: Theme) -> StartUp? {
        guard UserDefaults.standard.string(forKey: "StartUpSequence") == "test" else { return nil }
        return StartUp(StartUpTestSequence(variant: CostumeVariant(themeID: theme.id)))
    }

    static var startTab: AppTab? {
        UserDefaults.standard.string(forKey: "StartTab").flatMap(AppTab.init(rawValue:))
    }

    /// The `-OpenScreen` request, handed out once per process so that
    /// unlocking again does not reopen it.
    @MainActor
    static func takeOpenScreen() -> OpenScreen? {
        guard !openScreenTaken else { return nil }
        openScreenTaken = true
        return UserDefaults.standard.string(forKey: "OpenScreen").flatMap(OpenScreen.init(rawValue:))
    }

    @MainActor private static var openScreenTaken = false

    /// `-UITestReset`: makes this launch a first launch after install, by
    /// deleting what an install keeps in its container. Keychain items survive
    /// a reinstall, so they are left for `FirstLaunchCleanup`, which deletes
    /// them because the install marker and the database are gone. Call it
    /// before the composition is made.
    static func resetForUITestsIfAsked() {
        guard UserDefaults.standard.bool(forKey: "UITestReset") else { return }
        let files = FileManager.default
        for directory in [FileManager.SearchPathDirectory.applicationSupportDirectory, .cachesDirectory] {
            guard let url = files.urls(for: directory, in: .userDomainMask).first,
                  let contents = try? files.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
            else { continue }
            for item in contents {
                do {
                    try files.removeItem(at: item)
                } catch {
                    logger.error("-UITestReset: couldn't delete \(item.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
                }
            }
        }
        if let domain = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: domain)
        }
        logger.notice("-UITestReset: this launch starts as a new install")
    }

    /// True when this process is the host of the app's unit tests. The app then
    /// does not launch its composition, so tests never touch the real
    /// Keychain items, database or pending notifications.
    static var isHostingUnitTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    /// `AppEnvironment.prepareStore`: seeds the requested sample and stores
    /// the requested theme, or does nothing.
    @MainActor
    static func prepareStore(_ store: any LogStore) async {
        await seedSample(store)
        await storeTheme(store)
    }

    @MainActor
    private static func storeTheme(_ store: any LogStore) async {
        guard let selection = themeSelection else {
            if let name = UserDefaults.standard.string(forKey: "Theme") {
                logger.error("-Theme: unknown theme \(name, privacy: .public)")
            }
            return
        }
        do {
            try await store.updateSettings { settings in
                settings.themeId = selection.storedValue
                if selection == .costumeShuffle {
                    settings.costumeLastPick = CostumeShuffle.pick(excludingStored: settings.costumeLastPick)
                }
            }
        } catch {
            logger.error("-Theme: not stored: \(String(describing: error), privacy: .public)")
        }
    }

    @MainActor
    private static func seedSample(_ store: any LogStore) async {
        guard let name = sampleScenarioName else { return }
        guard let scenario = SampleHistory.Scenario(rawValue: name) else {
            let known = SampleHistory.Scenario.allCases.map(\.rawValue).joined(separator: ", ")
            logger.error("Sample history: unknown scenario \(name, privacy: .public). Use one of: \(known, privacy: .public)")
            return
        }
        do {
            switch try await SampleHistory.seed(scenario, into: store, today: DayClock.system.today()) {
            case .seeded(let days):
                logger.notice("Sample history: seeded \(scenario.rawValue, privacy: .public) (\(days) days)")
            case .refusedNotEmpty:
                logger.notice("""
                    Sample history: the store already has data, so \(scenario.rawValue, privacy: .public) was \
                    not seeded. Delete the app from the simulator to start over.
                    """)
            }
        } catch {
            logger.error("Sample history: seeding \(scenario.rawValue, privacy: .public) stopped: \(String(describing: error), privacy: .public)")
        }
    }
}
#endif

#if DEBUG
import CycleCore
import CycleFeatures
import CycleStore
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
/// - `-OpenScreen settings|trackers|entry|calendarDay|logToday|deleteEverything`:
///   once the tabs first show, opens Settings, Settings' trackers page, today's
///   daily entry, yesterday's entry from the Calendar, or taps "Log bleed
///   today" (which writes, and shows the undo toast). `deleteEverything` opens
///   Settings and, a moment later, confirms delete everything through its view
///   model as the confirmation screen would (only without an app passcode), so
///   it ERASES the data. For checking screens without tapping.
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

    /// True when this process is the host of the app's unit tests. The app then
    /// does not launch its composition, so tests never touch the real
    /// Keychain items, database or pending notifications.
    static var isHostingUnitTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    /// `AppEnvironment.prepareStore`: seeds the requested sample, or does nothing.
    @MainActor
    static func prepareStore(_ store: any LogStore) async {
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

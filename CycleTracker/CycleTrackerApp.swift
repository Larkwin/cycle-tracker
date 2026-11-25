import CycleFeatures
import CycleTheme
import SwiftUI
import UserNotifications

@main
struct CycleTrackerApp: App {
    /// The sharing sync background task (BackgroundShareSync.swift). It is
    /// registered here, before launch ends, as `BGTaskScheduler` requires; each
    /// session the composition opens sets its participants.
    private let backgroundSync = BackgroundShareSync(availability: SystemProtectedDataAvailability())

    init() {
        backgroundSync.register()
        // Taps on a Viewer reminder open "Shared with me" (step 25f).
        UNUserNotificationCenter.current().delegate = NotificationTaps.shared
    }

    var body: some Scene {
        WindowGroup {
            // `Theme.default` covers launch, the lock screen, the shield and the
            // delete progress screen; the tabs apply the stored theme over it
            // (TrackerRootView). Light and dark follow the device (Req 11.6),
            // so no colour scheme is set.
            ContentView(backgroundSync: backgroundSync)
                .cycleTheme(.default)
        }
    }
}

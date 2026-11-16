import CycleTheme
import SwiftUI

@main
struct CycleTrackerApp: App {
    // 10.1 sharing: make `BackgroundShareSync(availability:
    // SystemProtectedDataAvailability())` here and call `register()` in an
    // `init()`, before launch ends, then hand it to the composition so the
    // session can set its `uploads` and `viewer` (BackgroundShareSync.swift).

    var body: some Scene {
        WindowGroup {
            // `Theme.default` covers launch, the lock screen, the shield and the
            // delete progress screen; the tabs apply the stored theme over it
            // (TrackerRootView). Light and dark follow the device (Req 11.6),
            // so no colour scheme is set.
            ContentView()
                .cycleTheme(.default)
        }
    }
}

import CycleFeatures
import SwiftUI

/// The app's root view: owns the `AppComposition` and launches it once
/// (task 10.1). `AppRootView` shows what each phase needs.
///
/// In DEBUG builds the launch arguments `-SampleHistory <scenario>` and
/// `-StartTab <tab>` are honoured (App/SampleHistoryLaunch.swift), and the app
/// does not launch at all while it hosts the unit tests.
struct ContentView: View {
    @State private var composition: AppComposition
    private let startTab: AppTab

    init(backgroundSync: BackgroundShareSync) {
        #if DEBUG
        DebugLaunchOptions.resetForUITestsIfAsked()
        _composition = State(initialValue: AppComposition(
            environment: .live(costumeShuffler: .live, prepareStore: DebugLaunchOptions.prepareStore,
                               backgroundSync: backgroundSync,
                               viewerReminderTestDelay: DebugLaunchOptions.viewerReminderTestDelay)))
        startTab = DebugLaunchOptions.startTab ?? .today
        #else
        _composition = State(initialValue: AppComposition(
            environment: .live(costumeShuffler: .live, backgroundSync: backgroundSync)))
        startTab = .today
        #endif
    }

    var body: some View {
        #if DEBUG
        if DebugLaunchOptions.showsStartUpPreview && !DebugLaunchOptions.isHostingUnitTests {
            StartUpPreviewScreen()
        } else {
            root
        }
        #else
        root
        #endif
    }

    private var root: some View {
        AppRootView(composition: composition, startTab: startTab)
            .task {
                #if DEBUG
                if DebugLaunchOptions.isHostingUnitTests { return }
                #endif
                await composition.launch()
            }
    }
}

import CycleStore
import Foundation
#if canImport(BackgroundTasks) && os(iOS)
import BackgroundTasks
#endif
#if canImport(UIKit) && os(iOS)
import UIKit
#endif

// Sharing sync in the background, and how the app wires sharing sync together
// (task 6.8; design.md, "Revocation and offline Viewers": "a background
// refresh task", and the `SyncClient` and `Outbox` bullet in "LogStore and view
// models"; Req 8.9, 12.2).
//
// How the app wires it (task 10.1)
// ================================
//
// `CycleTrackerApp` registers the task, and `SharingSession` (made by
// `AppComposition` for each open session) builds and runs the rest, as
// below. docs/sharing-lifecycle.md has every trigger and timer.
//
// At launch, in `App.init()`, before the app finishes launching:
//
//     let backgroundSync = BackgroundShareSync(availability: SystemProtectedDataAvailability())
//     backgroundSync.register()          // BGTaskScheduler; must happen before launch ends
//
// Do not also use SwiftUI's `.backgroundTask(.appRefresh(...))` for the same
// identifier: registering it twice is an error. The Info.plist keys it needs
// are already in `Config/CycleTracker-Info.plist` (merged into the generated
// Info.plist through `INFOPLIST_FILE`): `BGTaskSchedulerPermittedIdentifiers`
// holds `$(PRODUCT_BUNDLE_IDENTIFIER).share-sync`, the value of
// `BackgroundShareSync.taskIdentifier()`, and `UIBackgroundModes` holds `fetch`.
// The first version has no push, so there is no `remote-notification` mode.
//
// Then, once delete everything has resumed (`DeleteExecutor.resume()` returned
// `.intact`) and the database is open, which needs protected data:
//
// `SharingSession.make(_:database:store:clock:notifications:)` builds the
// services for each open session, on the app's one `KeychainSecretStore` and
// one path monitor (`SharingEnvironment.makePathMonitor`):
//   - Both modes: `ViewerStore`, `SyncClient` (which implements
//     `SnapshotUploading`, `SnapshotFetching` and `AccountDeleting`),
//     `ViewerSyncEngine` and `ViewerReminderScheduler`. A tracker can also be
//     someone's Viewer (Req 8.13).
//   - Tracker mode and onboarding (a `LogStore` exists): also the `Outbox` and
//     the `ShareUploadCoordinator`, with or without an account. Without one
//     they find nothing to send.
//   - Viewer-only mode (no `LogStore`, Req 8.12): no outbox and no uploads
//     coordinator.
//   - `SharingSession.start()` sets `backgroundSync.uploads`, `.viewer` and
//     `.viewerReminders`; `SharingSession.stop()` clears them.
//
// Triggers, as wired:
//   - `SharingSession.start()` runs `uploads.run()`, `viewerReminders.run()` and
//     the work at app open (`sendPendingStopAll()`, then `pollOpenInvites()`)
//     for as long as the session is open. They hold no screen state, so they
//     stay alive while the app lock is shut (UnlockedScope.swift); uploads
//     find nothing to flush while the phone is locked.
//   - `AppComposition.sceneBecameActive()`: `uploads.refresh()` and
//     `viewerReminders.refresh()`. `AppComposition.sceneEnteredBackground()`:
//     `BackgroundShareSync.schedule()`.
//   - "Shared with me" (task 8.9): `SharedWithMeViewModel` is made from the
//     unlocked scope's models, because its cards hold another person's data,
//     with the session's path monitor and Viewer reminders. Its screen runs it
//     with `.task(id:)` on the scene phase, so polling stops in the background
//     and every return to the foreground starts with the checking state
//     (Req 12.4).
//   - After approving a person (task 8.8): `CircleViewModel` calls
//     `uploads.flushNow()` through `SharingSession.flushUploads()`.
//   - Delete everything: `AppComposition.deleteEverything()` stops all of the
//     above before confirming.

/// What one background run does, in either mode. The launch handler is
/// registered at launch, before the services exist, so the participants are
/// set later and may be nil.
@MainActor
public final class BackgroundShareSync {
    /// The last part of the task identifier; the whole identifier is the
    /// bundle identifier followed by `.share-sync`.
    public nonisolated static let taskIdentifierSuffix = "share-sync"

    /// The earliest a scheduled run may start, counted from scheduling. iOS
    /// decides the actual time and may run it much later, or not at all.
    public nonisolated static let earliestInterval: TimeInterval = 15 * 60

    /// The identifier in `BGTaskSchedulerPermittedIdentifiers`.
    public nonisolated static func taskIdentifier(bundleIdentifier: String? = Bundle.main.bundleIdentifier) -> String {
        "\(bundleIdentifier ?? "CycleTracker").\(taskIdentifierSuffix)"
    }

    /// The owner's uploads, in tracker mode with an account.
    public var uploads: ShareUploadCoordinator?
    /// The Viewer's connections, in either mode.
    public var viewer: ViewerSyncEngine?
    /// The Viewer's reminders (step 25f). Planned again after the check, and
    /// awaited, so a revocation the check found removes its reminder before
    /// the run ends.
    public var viewerReminders: ViewerReminderScheduler?

    private let availability: any ProtectedDataAvailability

    public init(availability: any ProtectedDataAvailability) {
        self.availability = availability
    }

    /// Flushes the outbox and checks every connection, at the same time.
    /// Returns true when both finished with nothing left to retry.
    ///
    /// While protected data is unavailable (the phone is locked) it does
    /// nothing and returns false: no grant key can be read, and a process
    /// launched in the background while locked has no open database.
    public func perform() async -> Bool {
        guard await availability.isAvailable() else { return false }
        let uploads = self.uploads
        let viewer = self.viewer
        async let uploaded = Self.upload(uploads)
        async let checked = Self.check(viewer)
        let results = await (uploaded, checked)
        await viewerReminders?.replan()
        return results.0 && results.1
    }

    private static func upload(_ uploads: ShareUploadCoordinator?) async -> Bool {
        guard let uploads else { return true }
        return await uploads.performBackgroundSync()
    }

    private nonisolated static func check(_ viewer: ViewerSyncEngine?) async -> Bool {
        guard let viewer else { return true }
        return await viewer.syncAll().failed.isEmpty
    }
}

#if canImport(BackgroundTasks) && os(iOS)
extension BackgroundShareSync {
    /// Registers the launch handler for `identifier`. Call it once, from
    /// `App.init()`, before the app finishes launching. Returns false when iOS
    /// refuses, for example because the identifier is not in the Info.plist.
    ///
    /// Each run schedules the next one, then runs `perform()`. When iOS ends
    /// the run early, the work is cancelled; the outbox keeps its jobs.
    @discardableResult
    public func register(identifier: String = BackgroundShareSync.taskIdentifier()) -> Bool {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { [weak self] task in
            let running = RunningTask(task)
            let work = Task { @MainActor [weak self] () -> Bool in
                try? BackgroundShareSync.schedule(identifier: identifier)
                guard let self else { return false }
                return await self.perform()
            }
            task.expirationHandler = { work.cancel() }
            Task {
                let success = await work.value
                running.complete(success: success)
            }
        }
    }

    /// Asks iOS for the next run, no earlier than `interval` from now. Call it
    /// when the app moves to the background. Replaces a pending request.
    /// Throws when iOS refuses, as it always does in the simulator.
    public nonisolated static func schedule(identifier: String = taskIdentifier(),
                                            earliestIn interval: TimeInterval = earliestInterval) throws {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: interval)
        try BGTaskScheduler.shared.submit(request)
    }
}

/// The system task, handed to the task that completes it. `BGTask` is
/// documented as safe to complete from any thread.
private final class RunningTask: @unchecked Sendable {
    private let task: BGTask

    init(_ task: BGTask) {
        self.task = task
    }

    func complete(success: Bool) {
        task.setTaskCompleted(success: success)
    }
}
#endif

#if canImport(UIKit) && os(iOS)
/// `UIApplication.isProtectedDataAvailable`: false while the phone is locked
/// with a passcode, when `WhenUnlocked` Keychain items cannot be read.
public struct SystemProtectedDataAvailability: ProtectedDataAvailability {
    public init() {}

    public func isAvailable() async -> Bool {
        await MainActor.run { UIApplication.shared.isProtectedDataAvailable }
    }
}
#endif

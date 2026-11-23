import Foundation
import GRDB

// The app mode, read and saved without a `LogStore` (task 10.1; design.md,
// "Viewer-only mode"). Viewer-only mode never makes a `LogStore`, so the app
// composition reads the mode straight from `settings` at launch, and saves
// `.viewerOnly` the same way once the first connection is added.

/// What the launch needs from `settings` to choose the app's mode.
public struct AppModeRecord: Hashable, Sendable {
    /// `settings.app_mode`. `.tracker` until something saves `.viewerOnly`.
    public let appMode: AppMode
    /// `settings.onboarding_completed_day` is set: owner onboarding finished.
    public let onboardingFinished: Bool

    public init(appMode: AppMode, onboardingFinished: Bool) {
        self.appMode = appMode
        self.onboardingFinished = onboardingFinished
    }

    /// False on a phone with nothing else on it: owner onboarding never
    /// finished, and no connection was added, so `.viewerOnly` was never
    /// saved (docs/end-of-cycle-checks.md, "A phone with nothing else on
    /// it"). A fresh install opened from an invite link is in this state
    /// until its first connection.
    public var isSaved: Bool { onboardingFinished || appMode == .viewerOnly }
}

extension AppDatabase {
    /// Reads `settings.app_mode` and whether onboarding finished.
    public func appModeRecord() throws -> AppModeRecord {
        try writer.read { db in
            guard let row = try Row.fetchOne(db, sql: """
                SELECT app_mode, onboarding_completed_day FROM settings WHERE id = 1
                """) else { return AppModeRecord(appMode: .tracker, onboardingFinished: false) }
            let text = try row.decode(String.self, forColumn: "app_mode")
            guard let mode = AppMode(rawValue: text) else { throw LogStoreError.unreadableValue("settings.app_mode") }
            return AppModeRecord(appMode: mode,
                                 onboardingFinished: try row.decode(Int64?.self, forColumn: "onboarding_completed_day") != nil)
        }
    }

    /// Saves `mode` as `settings.app_mode`, changing nothing else.
    public func saveAppMode(_ mode: AppMode) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE settings SET app_mode = ? WHERE id = 1", arguments: [mode.rawValue])
        }
    }
}

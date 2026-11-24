import Foundation
import GRDB

// The `settings` row on its own, for viewer-only mode (task 8.9; design.md,
// "Viewer-only mode"). That mode has no `LogStore` (Req 8.12), but its
// Settings still has a theme to read and store. This reads and writes the
// `settings` row only, never the log's tables, the same way `AppModeRecord`
// reads the app mode.

/// The stored settings, without a `LogStore`. Each update is one transaction.
public final class SettingsRecordStore: Sendable {
    public let database: AppDatabase

    public init(database: AppDatabase) {
        self.database = database
    }

    /// The settings as stored now.
    public func snapshot() async throws -> StoredSettings {
        try await database.writer.read { db in try LogReader.fetchSettings(db) }
    }

    /// The settings as stored now, read on the calling thread: for the first
    /// frame of a screen, before `observe()` has answered.
    public func current() throws -> StoredSettings {
        try database.writer.read { db in try LogReader.fetchSettings(db) }
    }

    /// The current settings at once, then again after each committed change.
    /// The stream finishes if a read fails, for example once the database is
    /// closed.
    public func observe() -> AsyncStream<StoredSettings> {
        let observation = ValueObservation.tracking { db in try LogReader.fetchSettings(db) }
        let writer = database.writer
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let cancellable = observation.start(
                in: writer,
                scheduling: .task,
                onError: { _ in continuation.finish() },
                onChange: { continuation.yield($0) }
            )
            continuation.onTermination = { _ in cancellable.cancel() }
        }
    }

    /// Reads the settings, applies `change` and writes the result, in one
    /// transaction. If `change` throws, nothing is written.
    public func update(_ change: @escaping @Sendable (inout StoredSettings) throws -> Void) async throws {
        try await database.writer.write { db in
            var settings = try LogReader.fetchSettings(db)
            try change(&settings)
            try LogReader.writeSettings(settings, db)
        }
    }
}

import Foundation
import GRDB

/// The app's one SQLCipher database: an open, migrated connection pool.
///
/// `LogStore` is built on it. In viewer-only mode the app may open the
/// database without a `LogStore` (design.md, "Viewer-only mode").
/// Open it through `StoreBootstrap`, which finds or creates the key.
public final class AppDatabase: Sendable {
    let writer: DatabasePool
    public let url: URL

    /// Opens the database at `url` with `key`, creating the file when it does
    /// not exist, and brings the schema up to date.
    ///
    /// Throws `DatabaseError` with `resultCode == .SQLITE_NOTADB` when the file
    /// exists but `key` does not open it (see `isKeyRejected`).
    public init(url: URL, key: DatabaseKey) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        var configuration = Configuration()
        configuration.label = "CycleStore"
        let passphrase = key.sqlCipherPassphrase
        // Runs on every connection the pool opens, the writer and each reader.
        configuration.prepareDatabase { db in
            try db.usePassphrase(passphrase)
        }
        let pool = try DatabasePool(path: url.path, configuration: configuration)
        try Schema.migrator.migrate(pool)
        writer = pool
        self.url = url
    }

    /// Closes every connection. Using the database afterwards throws.
    public func close() throws {
        try writer.close()
    }

    /// True when `error` means the file is not a database for this key: the
    /// key is wrong or missing, or the file is not a SQLCipher database.
    public static func isKeyRejected(_ error: any Error) -> Bool {
        (error as? DatabaseError)?.resultCode == .SQLITE_NOTADB
    }

    /// The database file and the files SQLite keeps next to it.
    public static func files(at url: URL) -> [URL] {
        ["", "-wal", "-shm", "-journal"].map { URL(fileURLWithPath: url.path + $0) }
    }

    /// True when the database file exists.
    public static func exists(at url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    /// Deletes the database file and its companion files. Close every
    /// connection to it first.
    public static func removeFiles(at url: URL) throws {
        for file in files(at: url) where FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.removeItem(at: file)
        }
    }
}

/// Where the app keeps its files.
public enum StoreLocation {
    /// `Application Support/CycleStore/log.sqlite`.
    public static func defaultDatabaseURL() throws -> URL {
        try applicationSupport()
            .appendingPathComponent("CycleStore", isDirectory: true)
            .appendingPathComponent("log.sqlite")
    }

    /// `Application Support/install-marker`. Kept outside the database folder
    /// so that deleting the database never deletes the marker.
    public static func defaultInstallMarkerURL() throws -> URL {
        try applicationSupport().appendingPathComponent("install-marker")
    }

    private static func applicationSupport() throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                    appropriateFor: nil, create: true)
    }
}

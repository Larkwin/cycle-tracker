import CycleCore
import Foundation

// The `delete_intent` record of delete everything (design.md, "Delete
// everything" and "Data Models"; Req 9.7, 9.10).
//
// It is the `DeleteSaga` in its persisted form, `{"hasAccount":…,"phase":…}`,
// in a small JSON file outside the main database. The database cannot hold it:
// confirming destroys the database key, and cleanup deletes the database files.
//
// While the file exists a delete is in progress, and the app must not open the
// log store. `DeleteExecutor.resume()` reads it at launch before anything else.
//
// The phases the file can hold:
// - `localErased`: written on confirmation, before the database key is destroyed.
// - `awaitingServer`: local cleanup is done; `DELETE /account` has not succeeded.
// - `erased`: the service confirmed, but the remaining secrets and this file
//   may not be removed yet. A relaunch then only finishes the removal and does
//   not call the service again without the identity key.
// The file is deleted when the saga reaches `erased` on the device.

/// Where the `delete_intent` record is kept.
public protocol DeleteIntentStore: Sendable {
    /// The saga as last saved, or nil when there is no record. Throws
    /// `DecodingError` when the record exists but cannot be decoded, and other
    /// errors when it cannot be read.
    func load() throws -> DeleteSaga?

    /// Replaces the record. After a crash the record is either the old one or
    /// the new one, never a mix.
    func save(_ saga: DeleteSaga) throws

    /// Deletes the record. Deleting a record that does not exist is not an error.
    func remove() throws
}

/// The `delete_intent` record as a JSON file.
///
/// The app keeps it at `Application Support/delete-intent.json`
/// (`StoreLocation.defaultDeleteIntentURL()`), next to `install-marker` and
/// outside the `CycleStore` folder that holds the database.
///
/// - Writes are atomic: the data goes to a temporary file that is then renamed
///   over the record.
/// - File protection is `completeUntilFirstUserAuthentication`, the iOS default
///   class. The record holds only a phase and a flag, nothing secret, and it
///   must be readable whenever the app can run, including a background launch
///   while the device is locked, so that no launch misses a delete in progress.
/// - The file is excluded from backups. Restored onto another phone, a record in
///   `awaitingServer` could never finish, because the identity key is
///   `ThisDeviceOnly` and is not restored with it.
public struct DeleteIntentFile: DeleteIntentStore {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public func load() throws -> DeleteSaga? {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
        return try JSONDecoder().decode(DeleteSaga.self, from: data)
    }

    public func save(_ saga: DeleteSaga) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(saga)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        // Best effort. The record is already written, so a failure here must
        // not be reported as a failed save.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var fileURL = url
        try? fileURL.setResourceValues(values)
    }

    public func remove() throws {
        do {
            try FileManager.default.removeItem(at: url)
        } catch let error as CocoaError where error.code == .fileNoSuchFile {
            return
        }
    }
}

extension StoreLocation {
    /// `Application Support/delete-intent.json`.
    public static func defaultDeleteIntentURL() throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                    appropriateFor: nil, create: true)
            .appendingPathComponent("delete-intent.json")
    }

    /// The folders whose contents delete everything removes as caches: the
    /// app's `Library/Caches` and `tmp`, where export files are written.
    ///
    /// Empty on macOS, where these folders are shared with other programs.
    /// The macOS build exists only to run `swift test`.
    public static func defaultCacheDirectories() -> [URL] {
        #if os(iOS)
        var directories = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)
        directories.append(FileManager.default.temporaryDirectory)
        return directories
        #else
        return []
        #endif
    }
}

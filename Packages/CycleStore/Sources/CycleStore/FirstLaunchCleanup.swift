import Foundation

// First launch after install (design.md, error handling: "Keychain items present
// but no database (app reinstalled)").
//
// iOS keeps Keychain items when the app is deleted, but deletes the app's
// container. So a marker file in the container, checked against the Keychain,
// tells a fresh install apart from a normal launch:
//
// - Marker present: a normal launch. Nothing happens.
// - Marker absent and no database file: the first launch after install. Every
//   item in the `SecretStore` is left over from an earlier install, so all of
//   them are deleted, and then the marker is written.
// - Marker absent but the database file is there: not a fresh install, because
//   a reinstall would have removed the file too. The marker is written and the
//   secrets are kept, so a lost marker can never destroy a working database key.
//
// The app runs this before anything reads a secret, in tracker and viewer-only
// mode alike. Delete everything (task 6.10) must not remove the marker, or the
// next launch would delete the identity key it still needs for the server step.

/// Records that the app has launched since it was installed. It must live in
/// the app's container, so that deleting the app deletes it.
public protocol InstallMarker: Sendable {
    func exists() throws -> Bool
    func create() throws
}

/// An empty file as the install marker.
public struct FileInstallMarker: InstallMarker {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public func exists() throws -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    public func create() throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data().write(to: url, options: .atomic)
    }
}

/// An install marker in memory, for tests. A new instance is a fresh install.
public final class InMemoryInstallMarker: InstallMarker, @unchecked Sendable {
    private let lock = NSLock()
    private var present: Bool

    public init(present: Bool = false) {
        self.present = present
    }

    public func exists() throws -> Bool {
        lock.withLock { present }
    }

    public func create() throws {
        lock.withLock { present = true }
    }
}

/// Deletes secrets left in the Keychain by an earlier install of the app.
public struct FirstLaunchCleanup: Sendable {
    public enum Outcome: Equatable, Sendable {
        /// The marker was there: a normal launch.
        case notFirstLaunch
        /// First launch after install: every secret was deleted.
        case removedLeftoverSecrets
        /// The marker was missing but app data was there, so the secrets were
        /// kept and the marker was written.
        case keptSecretsForExistingData
    }

    public let secrets: any SecretStore
    public let marker: any InstallMarker
    /// Files whose presence shows this is not a fresh install: the database.
    public let dataFiles: [URL]

    public init(secrets: any SecretStore, marker: any InstallMarker, dataFiles: [URL]) {
        self.secrets = secrets
        self.marker = marker
        self.dataFiles = dataFiles
    }

    /// Runs the check. Safe to call more than once: only the first call after
    /// install deletes anything.
    @discardableResult
    public func run() throws -> Outcome {
        if try marker.exists() { return .notFirstLaunch }
        if dataFiles.contains(where: { FileManager.default.fileExists(atPath: $0.path) }) {
            try marker.create()
            return .keptSecretsForExistingData
        }
        // Delete before writing the marker. A crash in between only repeats the
        // deletion on the next launch, before any new secret exists.
        try secrets.removeAll()
        try marker.create()
        return .removedLeftoverSecrets
    }
}

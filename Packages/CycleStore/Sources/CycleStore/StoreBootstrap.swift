import Foundation

/// Opens the app database at launch, finding or creating its key.
///
/// Steps, in order:
///
/// 1. `FirstLaunchCleanup`: on the first launch after install, delete the
///    secrets an earlier install left in the Keychain.
/// 2. Read the key from `SecretAccount.databaseKey`. A read that fails (for
///    example while the device is locked) throws and changes nothing. Only a
///    missing item counts as "no key".
/// 3. Open the database:
///    - key and file: open it. If SQLCipher rejects the key, start fresh.
///    - key, no file: create the database with that key.
///    - no key, no file: make a key, store it, then create the database.
///    - no key, but a file: the file can never be read (for example it was
///      restored from a backup, and the `ThisDeviceOnly` key was not). Start
///      fresh (design.md, error handling; the privacy summary says data cannot
///      be recovered, Req 9.9).
///
/// Starting fresh deletes the database files, stores a new key and creates an
/// empty database. A crash at any point leaves a state the next launch
/// handles.
public struct StoreBootstrap: Sendable {
    public enum Outcome: Equatable, Sendable {
        /// Opened the existing database with its key.
        case opened
        /// There was no database file, so a new one was created.
        case created
        /// The file could not be read, so it was deleted and replaced by an
        /// empty database.
        case startedFresh(FreshStartReason)
    }

    public enum FreshStartReason: Equatable, Sendable {
        /// No key was stored, or the stored item is not a 32-byte key.
        case keyMissing
        /// SQLCipher rejected the stored key.
        case keyRejected
    }

    public struct Result: Sendable {
        public let database: AppDatabase
        public let outcome: Outcome
        public let cleanup: FirstLaunchCleanup.Outcome
    }

    public let databaseURL: URL
    public let secrets: any SecretStore
    public let marker: any InstallMarker

    public init(databaseURL: URL, secrets: any SecretStore, marker: any InstallMarker) {
        self.databaseURL = databaseURL
        self.secrets = secrets
        self.marker = marker
    }

    /// The app's real locations, with secrets in the Keychain.
    public static func live() throws -> StoreBootstrap {
        StoreBootstrap(databaseURL: try StoreLocation.defaultDatabaseURL(),
                       secrets: KeychainSecretStore(),
                       marker: FileInstallMarker(url: try StoreLocation.defaultInstallMarkerURL()))
    }

    public func open() throws -> Result {
        let cleanup = try FirstLaunchCleanup(secrets: secrets, marker: marker,
                                             dataFiles: AppDatabase.files(at: databaseURL)).run()
        let storedKey = try secrets.data(for: SecretAccount.databaseKey).flatMap(DatabaseKey.init(bytes:))
        let fileExists = AppDatabase.exists(at: databaseURL)

        switch (storedKey, fileExists) {
        case (nil, false):
            return Result(database: try createWithNewKey(), outcome: .created, cleanup: cleanup)
        case (nil, true):
            return Result(database: try startFresh(), outcome: .startedFresh(.keyMissing), cleanup: cleanup)
        case (let key?, false):
            return Result(database: try AppDatabase(url: databaseURL, key: key), outcome: .created, cleanup: cleanup)
        case (let key?, true):
            do {
                return Result(database: try AppDatabase(url: databaseURL, key: key), outcome: .opened, cleanup: cleanup)
            } catch where AppDatabase.isKeyRejected(error) {
                return Result(database: try startFresh(), outcome: .startedFresh(.keyRejected), cleanup: cleanup)
            }
        }
    }

    private func startFresh() throws -> AppDatabase {
        try AppDatabase.removeFiles(at: databaseURL)
        return try createWithNewKey()
    }

    /// Stores the key before the database exists, so a database file never
    /// exists without the key that was used to create it.
    private func createWithNewKey() throws -> AppDatabase {
        let key = try DatabaseKey.random()
        try secrets.setData(key.bytes, for: SecretAccount.databaseKey)
        return try AppDatabase(url: databaseURL, key: key)
    }
}

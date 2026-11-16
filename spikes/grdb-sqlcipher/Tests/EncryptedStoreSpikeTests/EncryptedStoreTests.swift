import EncryptedStoreSpike
import Foundation
import GRDB
import Testing

/// Spike checks for task 1.2: GRDB opens a SQLCipher database through SPM,
/// and the file cannot be read with the wrong key or with no key.
@Suite("GRDB + SQLCipher spike")
final class EncryptedStoreTests {
    private let directory: URL
    private let marker = "spike-plaintext-marker-7f3a"

    private var path: String { directory.appendingPathComponent("log.sqlite").path }

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("grdb-sqlcipher-spike-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func createStore(key: DatabaseKey) throws {
        let pool = try EncryptedStore.open(at: path, key: key)
        try pool.write { db in
            try db.execute(sql: "CREATE TABLE day_entry (day TEXT PRIMARY KEY, note TEXT NOT NULL)")
            try db.execute(
                sql: "INSERT INTO day_entry (day, note) VALUES (?, ?)",
                arguments: ["2026-11-13", marker])
        }
        try pool.close()
    }

    private func readNote(key: DatabaseKey?) throws -> String? {
        let pool = try EncryptedStore.open(at: path, key: key)
        defer { try? pool.close() }
        return try pool.read { db in
            try String.fetchOne(db, sql: "SELECT note FROM day_entry WHERE day = ?", arguments: ["2026-11-13"])
        }
    }

    @Test("GRDB is linked against SQLCipher")
    func linksSQLCipher() throws {
        let pool = try EncryptedStore.open(at: path, key: .random())
        defer { try? pool.close() }
        let (cipherVersion, sqliteVersion) = try pool.read { db in
            (try db.cipherVersion, try String.fetchOne(db, sql: "SELECT sqlite_version()") ?? "")
        }
        print("SPIKE cipher_version=\(cipherVersion) sqlite_version=\(sqliteVersion)")
        #expect(!cipherVersion.isEmpty)
    }

    @Test("A row written with a key reads back with the same key")
    func roundTripsWithTheSameKey() throws {
        let key = DatabaseKey.random()
        try createStore(key: key)
        #expect(try readNote(key: key) == marker)
    }

    @Test("The file on disk is not plain SQLite and holds no plaintext")
    func fileIsEncryptedOnDisk() throws {
        try createStore(key: .random())

        let header = try Data(contentsOf: URL(fileURLWithPath: path)).prefix(16)
        #expect(header != Data("SQLite format 3\0".utf8))

        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(files.contains("log.sqlite"))
        for file in files {
            let contents = try Data(contentsOf: directory.appendingPathComponent(file))
            #expect(contents.range(of: Data(marker.utf8)) == nil, "plaintext found in \(file)")
        }
    }

    @Test("Opening with the wrong key fails with SQLITE_NOTADB")
    func wrongKeyCannotOpen() throws {
        try createStore(key: .random())
        let error = #expect(throws: DatabaseError.self) {
            try self.readNote(key: .random())
        }
        print("SPIKE wrong key error: \(String(describing: error))")
        #expect(error?.resultCode == .SQLITE_NOTADB)
    }

    @Test("Opening with no key (key destroyed) fails with SQLITE_NOTADB")
    func missingKeyCannotOpen() throws {
        try createStore(key: .random())
        let error = #expect(throws: DatabaseError.self) {
            try self.readNote(key: nil)
        }
        print("SPIKE no key error: \(String(describing: error))")
        #expect(error?.resultCode == .SQLITE_NOTADB)
    }
}

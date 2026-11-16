// The database file is encrypted with SQLCipher (task 6.1; Req 9.1).
@testable import CycleStore
import CycleCore
import Foundation
import GRDB
import XCTest

final class EncryptionTests: XCTestCase {
    func testGRDBIsLinkedAgainstSQLCipher() throws {
        let test = try TestStore(self)
        let version = try test.writer.read { db in try db.cipherVersion }
        XCTAssertFalse(version.isEmpty)
    }

    func testNoPlaintextReachesAnyFile() async throws {
        let test = try TestStore(self)
        let store = test.store
        let marker = "plaintext-marker-6f1c"
        let item = try await store.addMedication(named: "\(marker)-medication")
        try await store.setMedicationTaken(item.id, day: day0, taken: true)
        _ = try await store.addNote(day: day0, text: "\(marker)-note")
        try await store.setTracker(.sexualActivity, day: day0, value: .sexualActivity(SexualActivity(tags: ["\(marker)-tag"])))
        try await store.updateSettings {
            $0.name = "\(marker)-name"
            $0.pronouns = "\(marker)-pronouns"
            $0.periodWord = "\(marker)-word"
        }
        let saved = try await store.snapshot()
        XCTAssertEqual(saved.settings.name, "\(marker)-name")

        // Check the WAL while it still holds the writes, then again after the
        // checkpoint that closing performs.
        try assertEncrypted(test.directory, marker: marker)
        try test.store.database.close()
        try assertEncrypted(test.directory, marker: marker)
    }

    private func assertEncrypted(_ directory: TemporaryDirectory, marker: String,
                                 file: StaticString = #filePath, line: UInt = #line) throws {
        let files = try directory.allFiles()
        XCTAssertTrue(files.contains { $0.lastPathComponent == "log.sqlite" }, file: file, line: line)
        let header = try Data(contentsOf: directory.databaseURL).prefix(16)
        XCTAssertNotEqual(header, Data("SQLite format 3\0".utf8), file: file, line: line)
        for url in files {
            let contents = try Data(contentsOf: url)
            XCTAssertNil(contents.range(of: Data(marker.utf8)), "plaintext in \(url.lastPathComponent)",
                         file: file, line: line)
        }
    }
}

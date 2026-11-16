// Migration v2: the hidden "later than usual" range (task 8.4; design.md,
// prediction algorithm: "dismissible per range"; Req 4.5, 7.6).
@testable import CycleStore
import CycleCore
import Foundation
import GRDB
import XCTest

final class HiddenLaterRangeTests: XCTestCase {
    func testANewDatabaseHidesNothing() async throws {
        let test = try TestStore(self)
        let settings = try await test.store.snapshot().settings
        XCTAssertNil(settings.hiddenLaterRange)
    }

    func testTheHiddenRangeRoundTripsAndSurvivesReopening() async throws {
        let directory = try TemporaryDirectory(for: self)
        let bootstrap = StoreBootstrap(databaseURL: directory.databaseURL, secrets: InMemorySecretStore(),
                                       marker: InMemoryInstallMarker())
        let range = (day0 + 20)...(day0 + 28)

        let first = try bootstrap.open()
        let store = GRDBLogStore(database: first.database)
        try await store.updateSettings { $0.hiddenLaterRange = range }
        // Other settings writes keep it.
        try await store.updateSettings { $0.offerState = .consumed }
        let written = try await store.snapshot().settings
        XCTAssertEqual(written.hiddenLaterRange, range)
        try first.database.close()

        let second = try bootstrap.open()
        XCTAssertEqual(second.outcome, .opened)
        let reopened = GRDBLogStore(database: second.database)
        let read = try await reopened.snapshot().settings
        XCTAssertEqual(read.hiddenLaterRange, range)
        XCTAssertEqual(read.offerState, .consumed)

        // A single-day range and clearing it again.
        try await reopened.updateSettings { $0.hiddenLaterRange = day0...day0 }
        let single = try await reopened.snapshot().settings.hiddenLaterRange
        XCTAssertEqual(single, day0...day0)
        try await reopened.updateSettings { $0.hiddenLaterRange = nil }
        let cleared = try await reopened.snapshot().settings.hiddenLaterRange
        XCTAssertNil(cleared)
    }

    /// A database made by an earlier version gains the columns, keeps every
    /// setting, and hides nothing.
    func testV2MigratesAV1DatabaseAndKeepsItsSettings() throws {
        let queue = try DatabaseQueue()
        try Schema.migrator.migrate(queue, upTo: "v1")
        try queue.write { db in
            try db.execute(sql: """
                UPDATE settings SET period_word = 'moon', offer_state = 'consumed', onboarding_completed_day = ?
                WHERE id = 1
                """, arguments: [day0])
            XCTAssertFalse(try db.columns(in: "settings").map(\.name).contains("later_hidden_from"))
        }

        try Schema.migrator.migrate(queue, upTo: "v2")
        try queue.read { db in
            XCTAssertEqual(try Schema.migrator.appliedMigrations(db), ["v1", "v2"])
            let columns = try db.columns(in: "settings").map(\.name)
            XCTAssertTrue(columns.contains("later_hidden_from"))
            XCTAssertTrue(columns.contains("later_hidden_to"))
            let settings = try LogReader.fetchSettings(db)
            XCTAssertEqual(settings.periodWord, "moon")
            XCTAssertEqual(settings.offerState, .consumed)
            XCTAssertEqual(settings.onboardingCompletedDay, day0)
            XCTAssertNil(settings.hiddenLaterRange)
        }
    }

    /// The CHECK keeps the two columns a well-formed range.
    func testTheSchemaRefusesHalfARangeOrABackwardsRange() throws {
        let queue = try DatabaseQueue()
        try Schema.migrator.migrate(queue)
        let refused: [(LocalDay?, LocalDay?)] = [(day0, nil), (nil, day0), (day0 + 1, day0)]
        for (from, to) in refused {
            XCTAssertThrowsError(try queue.write { db in
                try db.execute(sql: "UPDATE settings SET later_hidden_from = ?, later_hidden_to = ? WHERE id = 1",
                               arguments: [from, to])
            }, "accepted \(String(describing: from))...\(String(describing: to))")
        }
        try queue.write { db in
            try db.execute(sql: "UPDATE settings SET later_hidden_from = ?, later_hidden_to = ? WHERE id = 1",
                           arguments: [day0, day0 + 3])
        }
        let settings = try queue.read { db in try LogReader.fetchSettings(db) }
        XCTAssertEqual(settings.hiddenLaterRange, day0...(day0 + 3))
    }
}

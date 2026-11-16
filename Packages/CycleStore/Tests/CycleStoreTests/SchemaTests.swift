// Schema creation and migration from an empty database (task 6.1).
@testable import CycleStore
import CycleCore
import Foundation
import GRDB
import XCTest

final class SchemaTests: XCTestCase {
    func testMigratesAnEmptyDatabaseToTheDesignSchema() throws {
        let test = try TestStore(self)
        try test.writer.read { db in
            XCTAssertEqual(try Schema.migrator.appliedMigrations(db), ["v1", "v2", "v3"])
            XCTAssertTrue(try Schema.migrator.hasCompletedMigrations(db))
            for table in Schema.tables {
                XCTAssertTrue(try db.tableExists(table), "missing table \(table)")
            }
            // delete_intent lives outside the main database (task 6.10).
            XCTAssertFalse(try db.tableExists("delete_intent"))
            // Every table is STRICT, so a wrong type cannot be stored.
            let tables = try String.fetchAll(db, sql: "SELECT name FROM sqlite_schema WHERE type = 'table' AND sql LIKE '%STRICT'")
            XCTAssertEqual(Set(tables), Set(Schema.tables))
        }
    }

    func testANewDatabaseHoldsTheDefaults() async throws {
        let test = try TestStore(self)
        let log = try await test.store.snapshot()
        XCTAssertEqual(log, RawLog.empty)
        // Sex drive and sexual activity start off (Req 3.8).
        XCTAssertEqual(log.trackers, TrackerSettings())
        XCTAssertFalse(log.trackers.isEnabled(.sexDrive))
        XCTAssertFalse(log.trackers.isEnabled(.sexualActivity))
        let rows = try await test.writer.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM tracker_def") }
        XCTAssertEqual(rows, BuiltinTracker.allCases.count)
    }

    func testReopeningRunsNoMigrationTwiceAndKeepsData() async throws {
        let directory = try TemporaryDirectory(for: self)
        let secrets = InMemorySecretStore()
        let marker = InMemoryInstallMarker()
        let bootstrap = StoreBootstrap(databaseURL: directory.databaseURL, secrets: secrets, marker: marker)

        let first = try bootstrap.open()
        try await GRDBLogStore(database: first.database).setBleed(day0, flow: .light)
        try first.database.close()

        let second = try bootstrap.open()
        XCTAssertEqual(second.outcome, .opened)
        let log = try await GRDBLogStore(database: second.database).snapshot()
        XCTAssertEqual(log.days[day0]?.bleed, Bleed(flow: .light, origin: .user))
        let migrations = try await second.database.writer.read { db in try Schema.migrator.appliedMigrations(db) }
        XCTAssertEqual(migrations, ["v1", "v2", "v3"])
    }

    /// The CHECK lists in the migration are literal. This fails if CycleCore
    /// gains a case the schema does not accept.
    func testEveryCycleCoreOptionFitsTheSchema() async throws {
        let test = try TestStore(self)
        let store = test.store
        for (offset, flow) in FlowLevel.allCases.enumerated() {
            try await store.setBleed(day0 + offset, flow: flow)
        }
        try await store.setOnboardingBleedStart(day0 - 30)
        for (offset, level) in PainLevel.allCases.enumerated() {
            try await store.setTracker(.pain, day: day0 + offset, value: .pain(level))
        }
        for (offset, level) in EnergyLevel.allCases.enumerated() {
            try await store.setTracker(.energy, day: day0 + offset, value: .energy(level))
        }
        for (offset, quality) in SleepQuality.allCases.enumerated() {
            try await store.setTracker(.sleep, day: day0 + offset, value: .sleep(quality))
        }
        for (offset, discharge) in Discharge.allCases.enumerated() {
            try await store.setTracker(.discharge, day: day0 + offset, value: .discharge(discharge))
        }
        for (offset, level) in SexDriveLevel.allCases.enumerated() {
            try await store.setTracker(.sexDrive, day: day0 + offset, value: .sexDrive(level))
        }
        try await store.setTracker(.mood, day: day0, value: .mood(Set(Mood.allCases)))
        for tracker in BuiltinTracker.allCases {
            try await store.setTrackerEnabled(tracker, enabled: !tracker.isOnByDefault)
        }
        for state in OfferState.allCases {
            try await store.updateSettings { $0.offerState = state }
        }
        for mode in AppMode.allCases {
            try await store.updateSettings { $0.appMode = mode }
        }

        let log = try await store.snapshot()
        XCTAssertEqual(FlowLevel.allCases.enumerated().map { log.days[day0 + $0.offset]?.bleed?.flow },
                       FlowLevel.allCases)
        XCTAssertEqual(log.days[day0 - 30]?.bleed, Bleed(flow: nil, origin: .onboarding))
        XCTAssertEqual(PainLevel.allCases.enumerated().map { log.days[day0 + $0.offset]?.pain }, PainLevel.allCases)
        XCTAssertEqual(EnergyLevel.allCases.enumerated().map { log.days[day0 + $0.offset]?.energy }, EnergyLevel.allCases)
        XCTAssertEqual(SleepQuality.allCases.enumerated().map { log.days[day0 + $0.offset]?.sleep }, SleepQuality.allCases)
        XCTAssertEqual(Discharge.allCases.enumerated().map { log.days[day0 + $0.offset]?.discharge }, Discharge.allCases)
        XCTAssertEqual(SexDriveLevel.allCases.enumerated().map { log.days[day0 + $0.offset]?.sexDrive },
                       SexDriveLevel.allCases)
        XCTAssertEqual(log.days[day0]?.mood, Set(Mood.allCases))
        XCTAssertEqual(log.trackers.enabled, Set(BuiltinTracker.allCases.filter { !$0.isOnByDefault }))
        XCTAssertEqual(log.settings.offerState, OfferState.allCases.last)
        XCTAssertEqual(log.settings.appMode, AppMode.allCases.last)
    }

    func testCircleMembersLoadInTheOrderTheyWereAdded() async throws {
        let test = try TestStore(self)
        let ids = [UUID(), UUID(), UUID()]
        let categories: [Set<ShareCategory>] = [[], Set(ShareCategory.allCases), [.bleedDays, .notes]]
        try await test.writer.write { db in
            // Inserted out of id order; `position` decides the order.
            for (index, id) in ids.enumerated().reversed() {
                try db.execute(sql: """
                    INSERT INTO circle_member (id, label, grant_id, categories, status, position) VALUES (?, ?, ?, ?, ?, ?)
                    """, arguments: [id.uuidString, "Person \(index)", (index == 0 ? nil : "g\(index)") as String?,
                                     CategoryBits.encode(categories[index]),
                                     CircleMember.Status.allCases[index].rawValue, index + 1])
            }
        }
        let circle = try await test.store.snapshot().circle
        XCTAssertEqual(circle, [
            CircleMember(id: ids[0], label: "Person 0", grantID: nil, categories: [], status: .invited),
            CircleMember(id: ids[1], label: "Person 1", grantID: "g1", categories: Set(ShareCategory.allCases), status: .bound),
            CircleMember(id: ids[2], label: "Person 2", grantID: "g2", categories: [.bleedDays, .notes], status: .active),
        ])
    }

    func testCategoryBitsAreFixedAndRejectUnknownBits() throws {
        XCTAssertEqual(ShareCategory.allCases.map(CategoryBits.bit), [1, 2, 4, 8, 16, 32, 64])
        XCTAssertEqual(try CategoryBits.decode(CategoryBits.encode([.moodAndEnergy, .notes])), [.moodAndEnergy, .notes])
        XCTAssertThrowsError(try CategoryBits.decode(1 << 7))
    }
}

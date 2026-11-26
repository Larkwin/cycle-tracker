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
            XCTAssertEqual(try Schema.migrator.appliedMigrations(db), ["v1", "v2", "v3", "v4", "v5", "v6", "v7", "v8", "v9", "v10"])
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
        // Sex drive, sexual activity, digestion and stool, physical activity and
        // the pregnancy test start off; symptoms starts on (Req 3.8).
        XCTAssertEqual(log.trackers, TrackerSettings())
        for tracker: BuiltinTracker in [.sexDrive, .sexualActivity, .digestion, .physicalActivity, .pregnancyTest] {
            XCTAssertFalse(log.trackers.isEnabled(tracker), "\(tracker)")
        }
        XCTAssertTrue(log.trackers.isEnabled(.symptoms))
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
        XCTAssertEqual(migrations, ["v1", "v2", "v3", "v4", "v5", "v6", "v7", "v8", "v9", "v10"])
    }

    /// v9 adds the trackers of step 25e with their defaults (Req 3.8): symptoms
    /// on, physical activity, digestion and stool, and the pregnancy test off.
    /// A store written before it still reads: its switches stay, and a single
    /// stored discharge value loads as a one-item selection.
    func testV9AddsTheNewTrackersAndAStoreWrittenBeforeItStillReads() throws {
        let queue = try DatabaseQueue()
        try Schema.migrator.migrate(queue, upTo: "v8")
        try queue.write { db in
            XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM tracker_def"), 10)
            // Written in the old format: discharge as one bare value, mood and
            // sexual activity as before, sex drive switched on, energy off.
            try db.execute(sql: "UPDATE tracker_def SET enabled = 1 WHERE id = 'sexDrive'")
            try db.execute(sql: "UPDATE tracker_def SET enabled = 0 WHERE id = 'energy'")
            try db.execute(sql: """
                INSERT INTO tracker_value (tracker_id, day, value) VALUES
                    ('discharge', 100, 'creamy'),
                    ('discharge', 101, 'none'),
                    ('mood', 100, '["calm","sensitive"]'),
                    ('sexualActivity', 100, '{"tags":["solo"]}'),
                    ('sexualActivity', 101, '{"happened":false,"tags":[]}'),
                    ('pain', 101, 'mild')
                """)
        }
        try Schema.migrator.migrate(queue)

        try queue.read { db in
            let rows = try Row.fetchAll(db, sql: "SELECT id, builtin_kind, enabled FROM tracker_def ORDER BY id")
            XCTAssertEqual(rows.count, BuiltinTracker.allCases.count)
            let enabled = Dictionary(uniqueKeysWithValues: rows.map { ($0["id"] as String, $0["enabled"] as Int) })
            XCTAssertEqual(enabled["symptoms"], 1)
            XCTAssertEqual(enabled["physicalActivity"], 0)
            XCTAssertEqual(enabled["digestion"], 0)
            XCTAssertEqual(enabled["pregnancyTest"], 0)
            XCTAssertTrue(rows.allSatisfy { ($0["id"] as String) == ($0["builtin_kind"] as String) })

            let log = try LogReader.fetch(db)
            XCTAssertEqual(log.days[100], DayEntry(mood: [.calm, .sensitive], discharge: [.creamy],
                                                   sexualActivity: SexualActivity(tags: ["solo"])))
            XCTAssertEqual(log.days[101], DayEntry(pain: .mild, discharge: [.noDischarge], sexualActivity: .no))
            var expected = TrackerSettings()
            expected.enabled.insert(.sexDrive)
            expected.enabled.remove(.energy)
            XCTAssertEqual(log.trackers, expected, "earlier switches stay, and the new trackers get their defaults")
        }
    }

    /// A tracker value written now: several choices are a JSON array in option
    /// order, and a stored bare discharge value is replaced by an array on the
    /// next save.
    func testSeveralChoicesAreStoredAsArraysInOptionOrder() async throws {
        let test = try TestStore(self)
        let store = test.store
        try await store.setTracker(.discharge, day: day0, value: .discharge([.unusualSmell, .creamy]))
        try await store.setTracker(.symptoms, day: day0, value: .symptoms([.noSymptoms]))
        try await store.setTracker(.physicalActivity, day: day0, value: .physicalActivity([.swimming, .walking]))
        try await store.setTracker(.digestion, day: day0, value: .digestion([.heartburn]))
        try await store.setTracker(.pregnancyTest, day: day0, value: .pregnancyTest(.unclear))
        try await store.setTracker(.sexualActivity, day: day0,
                                   value: .sexualActivity(SexualActivity(choices: [.toys, .partnered], tags: ["b"])))
        let stored = try await test.writer.read { db in
            try Row.fetchAll(db, sql: "SELECT tracker_id, value FROM tracker_value ORDER BY tracker_id")
                .map { ($0["tracker_id"] as String, $0["value"] as String) }
        }
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: stored), [
            "discharge": #"["creamy","unusualSmell"]"#,
            "symptoms": #"["noSymptoms"]"#,
            "physicalActivity": #"["walking","swimming"]"#,
            "digestion": #"["heartburn"]"#,
            "pregnancyTest": "unclear",
            "sexualActivity": #"{"choices":["partnered","toys"],"tags":["b"]}"#,
        ])
        let entry = try await store.snapshot().days[day0]
        XCTAssertEqual(entry, DayEntry(symptoms: [.noSymptoms], physicalActivity: [.walking, .swimming],
                                       discharge: [.creamy, .unusualSmell], digestion: [.heartburn],
                                       sexualActivity: SexualActivity(choices: [.partnered, .toys], tags: ["b"]),
                                       pregnancyTest: .unclear))

        // An empty set clears the tracker, as for mood.
        try await store.setTracker(.discharge, day: day0, value: .discharge([]))
        let cleared = try await store.snapshot().days[day0]?.discharge
        XCTAssertEqual(cleared, [])
        // A sexual activity "No" with choices, or a discharge option no version
        // knows, is unreadable.
        try await test.writer.write { db in
            try db.execute(sql: #"UPDATE tracker_value SET value = '["creamy","milky"]' WHERE tracker_id = 'digestion'"#)
        }
        do {
            _ = try await store.snapshot()
            XCTFail("an unknown option was read")
        } catch let error as LogStoreError {
            XCTAssertEqual(error, .unreadableValue("tracker_value.value (digestion)"))
        }
        try await test.writer.write { db in
            try db.execute(sql: #"UPDATE tracker_value SET value = '["gas"]' WHERE tracker_id = 'digestion'"#)
            try db.execute(sql: """
                UPDATE tracker_value SET value = '{"choices":["solo"],"happened":false,"tags":[]}'
                WHERE tracker_id = 'sexualActivity'
                """)
        }
        do {
            _ = try await store.snapshot()
            XCTFail("a No with choices was read")
        } catch let error as LogStoreError {
            XCTAssertEqual(error, .unreadableValue("tracker_value.value (sexualActivity)"))
        }
    }

    /// v4 replaces the v1 `invite_local`, which held the token, a code hash
    /// and the expiry, with one that holds no secrets and no expiry.
    func testV4ChangesInviteLocalToIdRoleAndMember() throws {
        let queue = try DatabaseQueue()
        try Schema.migrator.migrate(queue, upTo: "v3")
        try queue.write { db in
            XCTAssertEqual(try db.columns(in: "invite_local").map(\.name), ["invite_id", "token", "code_hash", "expires_at"])
            try db.execute(sql: "INSERT INTO invite_local VALUES ('old', x'00', x'00', '2026-11-30')")
        }

        try Schema.migrator.migrate(queue, upTo: "v4")
        try queue.write { db in
            XCTAssertEqual(try Schema.migrator.appliedMigrations(db), ["v1", "v2", "v3", "v4"])
            XCTAssertEqual(try db.columns(in: "invite_local").map(\.name), ["invite_id", "role", "member_id"])
            XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM invite_local"), 0, "old rows are not kept")

            let owner = UUID().uuidString, recipient = UUID().uuidString, member = UUID().uuidString
            try db.execute(sql: "INSERT INTO invite_local VALUES (?, 'owner', ?)", arguments: [owner, member])
            try db.execute(sql: "INSERT INTO invite_local VALUES (?, 'recipient', NULL)", arguments: [recipient])
            // The owner's rows name a member and the recipient's never do; no other role exists.
            for (id, role, memberID) in [
                (UUID().uuidString, "owner", nil), (UUID().uuidString, "recipient", member),
                (UUID().uuidString, "viewer", nil), (owner, "owner", member),
            ] as [(String, String, String?)] {
                XCTAssertThrowsError(
                    try db.execute(sql: "INSERT INTO invite_local VALUES (?, ?, ?)", arguments: [id, role, memberID]),
                    "\(role) with member \(memberID ?? "none")"
                )
            }
            // STRICT: a blob is not an id.
            XCTAssertThrowsError(try db.execute(sql: "INSERT INTO invite_local VALUES (x'00', 'recipient', NULL)"))
        }
    }

    /// v6 adds `invite_local.redeem_accepted`: 0 on existing rows, and 1 only
    /// on a recipient's row.
    func testV6AddsRedeemAcceptedForRecipientsOnly() throws {
        let queue = try DatabaseQueue()
        try Schema.migrator.migrate(queue, upTo: "v5")
        let owner = UUID().uuidString, recipient = UUID().uuidString
        try queue.write { db in
            try db.execute(sql: "INSERT INTO invite_local VALUES (?, 'owner', ?)", arguments: [owner, UUID().uuidString])
            try db.execute(sql: "INSERT INTO invite_local VALUES (?, 'recipient', NULL)", arguments: [recipient])
        }
        try Schema.migrator.migrate(queue)
        try queue.write { db in
            XCTAssertEqual(try db.columns(in: "invite_local").map(\.name),
                           ["invite_id", "role", "member_id", "redeem_accepted"])
            XCTAssertEqual(try Int.fetchAll(db, sql: "SELECT redeem_accepted FROM invite_local"), [0, 0])
            try db.execute(sql: "UPDATE invite_local SET redeem_accepted = 1 WHERE invite_id = ?", arguments: [recipient])
            XCTAssertThrowsError(try db.execute(sql: "UPDATE invite_local SET redeem_accepted = 1 WHERE invite_id = ?",
                                                arguments: [owner]), "an owner's row never has an accepted redeem")
            XCTAssertThrowsError(try db.execute(sql: "UPDATE invite_local SET redeem_accepted = 2 WHERE invite_id = ?",
                                                arguments: [recipient]))
        }
    }

    /// v5 adds `settings.stop_all_pending_since`, NULL on the existing row.
    func testV5AddsThePendingStopAllColumnUnset() throws {
        let queue = try DatabaseQueue()
        try Schema.migrator.migrate(queue, upTo: "v4")
        try Schema.migrator.migrate(queue)
        try queue.read { db in
            XCTAssertTrue(try db.columns(in: "settings").map(\.name).contains("stop_all_pending_since"))
            let row = try XCTUnwrap(Row.fetchOne(db, sql: "SELECT stop_all_pending_since FROM settings"))
            XCTAssertTrue(row.hasNull(atIndex: 0))
        }
    }

    /// v8 adds `settings.costume_last_pick`, NULL on the existing row, so a
    /// first Shuffle excludes nothing.
    func testV8AddsTheCostumeLastPickUnset() throws {
        let queue = try DatabaseQueue()
        try Schema.migrator.migrate(queue, upTo: "v7")
        try queue.write { db in try db.execute(sql: "UPDATE settings SET theme_id = 'lagoon'") }
        try Schema.migrator.migrate(queue)
        try queue.read { db in
            XCTAssertTrue(try db.columns(in: "settings").map(\.name).contains("costume_last_pick"))
            let row = try XCTUnwrap(Row.fetchOne(db, sql: "SELECT theme_id, costume_last_pick FROM settings"))
            XCTAssertEqual(row["theme_id"] as String?, "lagoon")
            XCTAssertTrue(row.hasNull(atIndex: 1))
        }
    }

    /// v7 adds `circle_member.grant_bind_mac`: NULL on existing rows, and
    /// only ever a 32-byte `bindMac` next to a grant id.
    func testV7AddsTheGrantsBindMacOnlyWithAGrant() throws {
        let queue = try DatabaseQueue()
        try Schema.migrator.migrate(queue, upTo: "v6")
        let withGrant = UUID().uuidString, invited = UUID().uuidString
        try queue.write { db in
            try db.execute(sql: """
                INSERT INTO circle_member (id, label, grant_id, categories, status, position)
                VALUES (?, 'Sam', 'g1', 0, 'active', 1), (?, 'Alex', NULL, 0, 'invited', 2)
                """, arguments: [withGrant, invited])
        }
        try Schema.migrator.migrate(queue)
        try queue.write { db in
            XCTAssertTrue(try db.columns(in: "circle_member").map(\.name).contains("grant_bind_mac"))
            XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM circle_member WHERE grant_bind_mac IS NULL"), 2)
            let mac = Data(repeating: 7, count: 32)
            try db.execute(sql: "UPDATE circle_member SET grant_bind_mac = ? WHERE id = ?", arguments: [mac, withGrant])
            XCTAssertThrowsError(try db.execute(sql: "UPDATE circle_member SET grant_bind_mac = ? WHERE id = ?",
                                                arguments: [mac, invited]), "no bindMac without a grant id")
            XCTAssertThrowsError(try db.execute(sql: "UPDATE circle_member SET grant_bind_mac = ? WHERE id = ?",
                                                arguments: [Data(repeating: 7, count: 31), withGrant]))
            XCTAssertThrowsError(try db.execute(sql: "UPDATE circle_member SET grant_id = NULL WHERE id = ?",
                                                arguments: [withGrant]), "the grant id stays while its bindMac does")
        }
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
        for (offset, level) in SexDriveLevel.allCases.enumerated() {
            try await store.setTracker(.sexDrive, day: day0 + offset, value: .sexDrive(level))
        }
        for (offset, result) in PregnancyTestResult.allCases.enumerated() {
            try await store.setTracker(.pregnancyTest, day: day0 + offset, value: .pregnancyTest(result))
        }
        try await store.setTracker(.mood, day: day0, value: .mood(Set(Mood.allCases)))
        try await store.setTracker(.symptoms, day: day0, value: .symptoms(Set(Symptom.allCases)))
        try await store.setTracker(.physicalActivity, day: day0, value: .physicalActivity(Set(PhysicalActivity.allCases)))
        try await store.setTracker(.discharge, day: day0, value: .discharge(Set(Discharge.allCases)))
        try await store.setTracker(.digestion, day: day0, value: .digestion(Set(Digestion.allCases)))
        try await store.setTracker(.sexualActivity, day: day0,
                                   value: .sexualActivity(SexualActivity(choices: Set(SexualActivityChoice.allCases))))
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
        XCTAssertEqual(SexDriveLevel.allCases.enumerated().map { log.days[day0 + $0.offset]?.sexDrive },
                       SexDriveLevel.allCases)
        XCTAssertEqual(PregnancyTestResult.allCases.enumerated().map { log.days[day0 + $0.offset]?.pregnancyTest },
                       PregnancyTestResult.allCases)
        XCTAssertEqual(log.days[day0]?.mood, Set(Mood.allCases))
        XCTAssertEqual(log.days[day0]?.symptoms, Set(Symptom.allCases))
        XCTAssertEqual(log.days[day0]?.physicalActivity, Set(PhysicalActivity.allCases))
        XCTAssertEqual(log.days[day0]?.discharge, Set(Discharge.allCases))
        XCTAssertEqual(log.days[day0]?.digestion, Set(Digestion.allCases))
        XCTAssertEqual(log.days[day0]?.sexualActivity?.choices, Set(SexualActivityChoice.allCases))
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

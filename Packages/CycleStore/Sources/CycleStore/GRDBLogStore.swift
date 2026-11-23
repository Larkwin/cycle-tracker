import CycleCore
import Foundation
import GRDB

/// `LogStore` on the app's SQLCipher database.
///
/// Each write method makes exactly one `write` call, and GRDB runs each one
/// in a single transaction that rolls back if the closure throws.
public final class GRDBLogStore: LogStore {
    public let database: AppDatabase
    private let clock: @Sendable () -> Date

    /// - Parameter clock: the time written to `day_entry.updated_at`.
    public init(database: AppDatabase, clock: @escaping @Sendable () -> Date = { Date() }) {
        self.database = database
        self.clock = clock
    }

    private var writer: DatabasePool { database.writer }

    // MARK: Bleeds

    public func setBleed(_ day: LocalDay, flow: FlowLevel?) async throws {
        let now = clock()
        try await writer.write { db in
            try db.execute(sql: """
                INSERT INTO day_entry (day, has_bleed, bleed_flow, origin, updated_at) VALUES (?, 1, ?, 'user', ?)
                ON CONFLICT(day) DO UPDATE SET
                    has_bleed = 1, bleed_flow = excluded.bleed_flow, origin = 'user', updated_at = excluded.updated_at
                """, arguments: [day, flow?.rawValue, now])
        }
    }

    public func clearBleed(_ day: LocalDay) async throws {
        try await writer.write { db in
            try db.execute(sql: "DELETE FROM day_entry WHERE day = ?", arguments: [day])
        }
    }

    public func setOnboardingBleedStart(_ day: LocalDay?) async throws {
        let now = clock()
        try await writer.write { db in
            try db.execute(sql: "DELETE FROM day_entry WHERE origin = 'onboarding'")
            guard let day else { return }
            try db.execute(sql: """
                INSERT INTO day_entry (day, has_bleed, bleed_flow, origin, updated_at) VALUES (?, 1, NULL, 'onboarding', ?)
                ON CONFLICT(day) DO NOTHING
                """, arguments: [day, now])
        }
    }

    public func restoreBleed(_ day: LocalDay, to bleed: Bleed?) async throws {
        let now = clock()
        try await writer.write { db in
            guard let bleed else {
                try db.execute(sql: "DELETE FROM day_entry WHERE day = ?", arguments: [day])
                return
            }
            try db.execute(sql: """
                INSERT INTO day_entry (day, has_bleed, bleed_flow, origin, updated_at) VALUES (?, 1, ?, ?, ?)
                ON CONFLICT(day) DO UPDATE SET
                    has_bleed = 1, bleed_flow = excluded.bleed_flow, origin = excluded.origin,
                    updated_at = excluded.updated_at
                """, arguments: [day, bleed.flow?.rawValue, bleed.origin.rawValue, now])
        }
    }

    // MARK: Trackers

    public func setTracker(_ id: TrackerID, day: LocalDay, value: TrackerValue?) async throws {
        if id == .flow || id == .notes { throw LogStoreError.trackerHasOwnWrite(id) }
        if let value, value.tracker != id {
            throw LogStoreError.valueDoesNotMatchTracker(expected: id, got: value.tracker)
        }
        try await writer.write { db in
            if id == .medication {
                try db.execute(sql: "DELETE FROM medication_taken WHERE day = ?", arguments: [day])
                guard case .medication(let items)? = value else { return }
                for item in items.sorted(by: { $0.uuidString < $1.uuidString }) {
                    try Self.insertTaken(db, item: item, day: day)
                }
                return
            }
            guard let value, let text = try TrackerValueCoding.text(for: value) else {
                try db.execute(sql: "DELETE FROM tracker_value WHERE tracker_id = ? AND day = ?",
                               arguments: [id.rawValue, day])
                return
            }
            try db.execute(sql: """
                INSERT INTO tracker_value (tracker_id, day, value) VALUES (?, ?, ?)
                ON CONFLICT(tracker_id, day) DO UPDATE SET value = excluded.value
                """, arguments: [id.rawValue, day, text])
        }
    }

    public func setTrackerEnabled(_ id: TrackerID, enabled: Bool) async throws {
        try await writer.write { db in
            try db.execute(sql: """
                INSERT INTO tracker_def (id, builtin_kind, enabled) VALUES (?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET enabled = excluded.enabled
                """, arguments: [id.rawValue, id.rawValue, enabled])
        }
    }

    // MARK: Medication

    public func addMedication(named name: String) async throws -> MedicationItem {
        try Self.requireVisibleName(name)
        let item = MedicationItem(id: UUID(), name: name)
        try await writer.write { db in
            try db.execute(sql: """
                INSERT INTO medication_item (id, name, position)
                VALUES (?, ?, (SELECT COALESCE(MAX(position), 0) + 1 FROM medication_item))
                """, arguments: [item.id.uuidString, item.name])
        }
        return item
    }

    public func renameMedication(_ id: UUID, to name: String) async throws {
        try Self.requireVisibleName(name)
        try await writer.write { db in
            try db.execute(sql: "UPDATE medication_item SET name = ? WHERE id = ?", arguments: [name, id.uuidString])
            if db.changesCount == 0 { throw LogStoreError.medicationNotFound(id) }
        }
    }

    public func setMedicationTaken(_ id: UUID, day: LocalDay, taken: Bool) async throws {
        try await writer.write { db in
            if taken {
                try Self.insertTaken(db, item: id, day: day)
            } else {
                try Self.requireMedication(db, id)
                try db.execute(sql: "DELETE FROM medication_taken WHERE item_id = ? AND day = ?",
                               arguments: [id.uuidString, day])
            }
        }
    }

    // MARK: Notes

    public func addNote(day: LocalDay, text: String, shareable: Bool) async throws -> Note {
        let note = Note(id: UUID(), text: text, shareable: shareable)
        try await writer.write { db in
            try db.execute(sql: """
                INSERT INTO note (id, day, text, shareable, position)
                VALUES (?, ?, ?, ?, (SELECT COALESCE(MAX(position), 0) + 1 FROM note))
                """, arguments: [note.id.uuidString, day, note.text, note.shareable])
        }
        return note
    }

    public func setNoteText(_ id: UUID, text: String) async throws {
        try await writer.write { db in
            try db.execute(sql: "UPDATE note SET text = ? WHERE id = ?", arguments: [text, id.uuidString])
            if db.changesCount == 0 { throw LogStoreError.noteNotFound(id) }
        }
    }

    public func setNoteShareable(_ id: UUID, shareable: Bool) async throws {
        try await writer.write { db in
            try db.execute(sql: "UPDATE note SET shareable = ? WHERE id = ?", arguments: [shareable, id.uuidString])
            if db.changesCount == 0 { throw LogStoreError.noteNotFound(id) }
        }
    }

    public func deleteNote(_ id: UUID) async throws {
        try await writer.write { db in
            try db.execute(sql: "DELETE FROM note WHERE id = ?", arguments: [id.uuidString])
        }
    }

    // MARK: Pauses

    public func startPause(on day: LocalDay) async throws {
        try await writer.write { db in
            if try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM pause_span WHERE to_day IS NULL)") == true {
                throw LogStoreError.pauseAlreadyOpen
            }
            try db.execute(sql: "INSERT INTO pause_span (from_day, to_day) VALUES (?, NULL)", arguments: [day])
        }
    }

    public func endPause(on day: LocalDay) async throws {
        try await writer.write { db in
            try db.execute(sql: "UPDATE pause_span SET to_day = ? WHERE to_day IS NULL", arguments: [day])
            if db.changesCount == 0 { throw LogStoreError.noOpenPause }
        }
    }

    // MARK: Settings

    public func updateSettings(_ change: @escaping @Sendable (inout StoredSettings) throws -> Void) async throws {
        try await writer.write { db in
            var settings = try LogReader.fetchSettings(db)
            try change(&settings)
            try LogReader.writeSettings(settings, db)
        }
    }

    // MARK: Circle

    public func addCircleMember(label: String, categories: Set<ShareCategory>) async throws -> CircleMember {
        guard label.contains(where: { !$0.isWhitespace }) else { throw LogStoreError.blankLabel }
        let member = CircleMember(id: UUID(), label: label, categories: categories, status: .invited)
        try await writer.write { db in
            try db.execute(sql: """
                INSERT INTO circle_member (id, label, categories, status, position)
                VALUES (?, ?, ?, 'invited', (SELECT COALESCE(MAX(position), 0) + 1 FROM circle_member))
                """, arguments: [member.id.uuidString, member.label, CategoryBits.encode(categories)])
        }
        return member
    }

    public func setCircleCategories(_ categories: Set<ShareCategory>, for member: UUID) async throws {
        try await writer.write { db in
            try db.execute(sql: "UPDATE circle_member SET categories = ? WHERE id = ?",
                           arguments: [CategoryBits.encode(categories), member.uuidString])
            if db.changesCount == 0 { throw LogStoreError.circleMemberNotFound(member) }
        }
    }

    public func setCircleMemberState(_ status: CircleMember.Status, grantID: GrantID?, grantBindMac: Data?,
                                     for member: UUID) async throws {
        guard (status == .invited) == (grantID == nil), grantBindMac == nil || grantID != nil else {
            throw LogStoreError.invalidGrantState(status)
        }
        try await writer.write { db in
            try db.execute(sql: "UPDATE circle_member SET status = ?, grant_id = ?, grant_bind_mac = ? WHERE id = ?",
                           arguments: [status.rawValue, grantID?.rawValue, grantBindMac, member.uuidString])
            if db.changesCount == 0 { throw LogStoreError.circleMemberNotFound(member) }
        }
    }

    public func removeCircleMember(_ member: UUID) async throws {
        try await writer.write { db in
            try db.execute(sql: "DELETE FROM circle_member WHERE id = ?", arguments: [member.uuidString])
        }
    }

    // MARK: Reading

    public func snapshot() async throws -> RawLog {
        try await writer.read { db in try LogReader.fetch(db) }
    }

    public func observe() -> AsyncStream<RawLog> {
        let observation = ValueObservation.tracking { db in try LogReader.fetch(db) }
        let writer = self.writer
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

    // MARK: Helpers

    private static func requireVisibleName(_ name: String) throws {
        guard name.contains(where: { !$0.isWhitespace }) else { throw LogStoreError.blankMedicationName }
    }

    private static func requireMedication(_ db: Database, _ id: UUID) throws {
        let exists = try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM medication_item WHERE id = ?)",
                                       arguments: [id.uuidString])
        guard exists == true else { throw LogStoreError.medicationNotFound(id) }
    }

    private static func insertTaken(_ db: Database, item: UUID, day: LocalDay) throws {
        try requireMedication(db, item)
        try db.execute(sql: "INSERT OR IGNORE INTO medication_taken (item_id, day) VALUES (?, ?)",
                       arguments: [item.uuidString, day])
    }
}

extension LogStore {
    /// Adds a private note (Req 8.7).
    public func addNote(day: LocalDay, text: String) async throws -> Note {
        try await addNote(day: day, text: text, shareable: false)
    }
}

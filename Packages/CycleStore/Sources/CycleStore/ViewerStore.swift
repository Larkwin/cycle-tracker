import CryptoKit
import CycleCore
import Foundation
import GRDB

// ViewerStore: the Viewer's cached copies of what other people share, one per
// connection in "Shared with me" (task 6.8; design.md, "Viewer-only mode" and
// "Revocation and offline Viewers"; Req 8.9, 8.11, 8.16, 12.3, 12.4).
//
// - It needs only the app database and the `SecretStore`, so it works in
//   viewer-only mode, where no `LogStore` exists (Req 8.12).
// - Read-only toward the owner (Req 8.11): it can store what the service
//   returned and delete it, and nothing else. There is no call here, or
//   anywhere in the client, that writes another person's data.
// - Each connection's state is a `ViewerCache` (CycleCore), fed the events
//   below. After every change the store makes the device match it, then
//   publishes the new list to `updates()`:
//   - `.snapshot(blob)`: open the blob with the connection's grant key
//     (`SnapshotOpener`), apply `syncOK`. A blob that does not open, or whose
//     `seq` the cache refuses as a replay, changes nothing and sends no event
//     (design.md, error handling).
//   - `.notModified`: the held snapshot is confirmed, `syncOK` with it.
//   - `.empty`: apply `syncEmpty`, delete the cached blob and then, because
//     `keepsGrantKey` is false, the grant key. The connection and the owner's
//     last known display stay (Req 8.16).
//   - `markOffline()` and `markNeedsCheck()` change only the cards' freshness.
//     Send `markOffline()` only when the device has no network path; a failed
//     request while a path exists is not "offline" (ViewerCache).
// - Loaded connections start at `.checking`, so nothing cached is shown as
//   current before a sync (Req 12.4).
//
// At rest. `cache_blob` holds the sealed blob exactly as the service returned
// it, not the opened snapshot. So the cached copy has two layers: SQLCipher
// with the database key, and ChaChaPoly with the grant key. When access ends
// the store deletes the blob and the grant key, so even a stale copy of the
// blob left in free database pages cannot be opened again. `owner_display`
// (the owner's last known name, pronouns and word) is kept in plain JSON under
// SQLCipher only, because the empty card still shows it. Opening blobs at load
// costs one Keychain read per connection.
//
// ETags are kept in memory only. The first fetch after a launch downloads the
// blob in full (a few KiB), and later polls can answer 304.
//
// Viewer reminders (step 25f; Req 10.7 to 10.11). Each connection can hold
// the Viewer's "expected soon" reminder settings in `viewer_reminder`. They
// can be set only while the newest copy held has the owner's cycle and
// prediction, and they are forgotten (the row deleted) as soon as a sync
// shows that slot empty or returns the empty result, and with the
// connection. Sharing the category again shows the reminder as off.
//
// Creating connections: `addConnection(grantID:grantKey:)` is for the invite
// flow (task 8.9), once the owner has approved and the wrapped grant key has
// been unwrapped. Do not create a connection before its key exists: an empty
// result is treated as revoked and deletes the key.

/// One connection as "Shared with me" shows it.
public struct ViewerConnection: Hashable, Sendable, Identifiable {
    /// `viewer_connection.connection_id`, made on this device.
    public let id: UUID
    public let grantID: GrantID
    /// What the card shows. Render this, never the cached snapshot itself.
    public var card: ViewerCard { cache.card }
    /// The Viewer's reminder about this owner, nil when none is set (step 25f).
    public let reminder: ViewerReminderConfig?

    let cache: ViewerCache

    /// The owner's shared cycle from the newest copy held, including while the
    /// card is checking. nil when that slot is empty or nothing is held. The
    /// Viewer's reminder is planned from this, and can be set only while it
    /// is there.
    public var sharedCycle: SharedCycle? {
        cache.visible?.snapshot[.cycleAndPrediction].sharedCycle
    }

    init(id: UUID, grantID: GrantID, cache: ViewerCache, reminder: ViewerReminderConfig? = nil) {
        self.id = id
        self.grantID = grantID
        self.cache = cache
        self.reminder = reminder
    }
}

/// What `ViewerStore.apply(_:to:at:)` did.
public enum ViewerApplyOutcome: Hashable, Sendable {
    /// A snapshot was accepted, or the held one confirmed. The card is current.
    case synced
    /// The empty result: the cached snapshot and the grant key are deleted.
    case emptied
    /// No event: the blob did not open, its `seq` was a replay, or a 304
    /// arrived with nothing held. The card keeps what it showed.
    case discarded
    /// No connection has that id.
    case unknownConnection
}

public enum ViewerStoreError: Error, Hashable, Sendable {
    /// There is already a connection for this grant.
    case connectionExists(GrantID)
    /// A stored row cannot be read.
    case unreadableRow(String)
    /// A reminder was set for a connection whose newest copy has no cycle and
    /// prediction (step 25f).
    case noSharedPrediction
}

/// The Viewer's connections and their caches. See the file header.
public actor ViewerStore {
    private struct Entry {
        let id: UUID
        let grantID: GrantID
        let position: Int64
        var cache: ViewerCache
        /// The sealed blob behind `cache`'s snapshot, nil when none is held.
        var blob: Data?
        /// The Viewer's reminder about this owner (step 25f).
        var reminder: ViewerReminderConfig?
    }

    private let database: AppDatabase
    private let secrets: any SecretStore
    private let opener: SnapshotOpener
    private var entries: [Entry]
    private var etags: [UUID: SnapshotETag] = [:]
    private var subscribers: [UUID: AsyncStream<[ViewerConnection]>.Continuation] = [:]

    /// Loads every connection, each at `.checking`.
    ///
    /// Throws when the database or the Keychain cannot be read, for example
    /// while the device is locked. A cached blob that no longer opens is
    /// dropped from memory, and the connection keeps its owner display and
    /// sync time.
    public init(database: AppDatabase, secrets: any SecretStore) throws {
        self.database = database
        self.secrets = secrets
        let opener = SnapshotOpener(secrets: secrets)
        self.opener = opener
        let loaded = try Self.load(database: database, opener: opener)
        entries = loaded
        // A crash between deleting the blob and deleting the key leaves a key
        // that `keepsGrantKey` says should go. Deleting a missing key is harmless.
        for entry in loaded where !entry.cache.keepsGrantKey {
            try? GrantKeys.remove(for: entry.grantID, from: secrets)
        }
    }

    // MARK: Reading

    /// Every connection, in the order the connections were made.
    public var connections: [ViewerConnection] {
        entries.map { ViewerConnection(id: $0.id, grantID: $0.grantID, cache: $0.cache, reminder: $0.reminder) }
    }

    /// The current list at once, then the new list after each change, until
    /// the iterating task is cancelled.
    public func updates() -> AsyncStream<[ViewerConnection]> {
        let (stream, continuation) = AsyncStream.makeStream(of: [ViewerConnection].self,
                                                            bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        subscribers[id] = continuation
        continuation.yield(connections)
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeSubscriber(id) }
        }
        return stream
    }

    /// The ETag of the blob held for `connection`, to send with the next fetch.
    public func etag(for connection: UUID) -> SnapshotETag? {
        etags[connection]
    }

    // MARK: Connections

    /// Adds a connection for `grantID` and stores its grant key. The new card
    /// is at `.checking` with nothing cached.
    ///
    /// Call it only once the owner has approved and the wrapped key has been
    /// unwrapped (see the file header).
    @discardableResult
    public func addConnection(grantID: GrantID, grantKey: SymmetricKey) throws -> UUID {
        guard !entries.contains(where: { $0.grantID == grantID }) else {
            throw ViewerStoreError.connectionExists(grantID)
        }
        _ = try grantID.sealingUUID()
        try GrantKeys.store(grantKey, for: grantID, in: secrets)
        let id = UUID()
        let position = (entries.map(\.position).max() ?? 0) + 1
        do {
            try database.writer.write { db in
                try db.execute(sql: """
                    INSERT INTO viewer_connection (connection_id, grant_id, position) VALUES (?, ?, ?)
                    """, arguments: [id.uuidString, grantID.rawValue, position])
            }
        } catch {
            try? GrantKeys.remove(for: grantID, from: secrets)
            throw error
        }
        entries.append(Entry(id: id, grantID: grantID, position: position, cache: ViewerCache(), blob: nil))
        publish()
        return id
    }

    /// Removes a connection the Viewer no longer wants, with its cache and its
    /// grant key. Removing an unknown connection does nothing.
    public func removeConnection(_ id: UUID) throws {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        let grantID = entries[index].grantID
        try database.writer.write { db in
            try db.execute(sql: "DELETE FROM viewer_reminder WHERE connection_id = ?", arguments: [id.uuidString])
            try db.execute(sql: "DELETE FROM viewer_connection WHERE connection_id = ?", arguments: [id.uuidString])
        }
        entries.remove(at: index)
        etags[id] = nil
        try? GrantKeys.remove(for: grantID, from: secrets)
        publish()
    }

    // MARK: Reminders (step 25f)

    /// Saves the Viewer's reminder about `connection`'s owner.
    ///
    /// - Throws: `ViewerStoreError.noSharedPrediction` when the newest copy
    ///   held has no cycle and prediction, so a reminder can never be set from
    ///   anything else the owner shares; or when the row can't be written.
    public func setReminder(_ config: ViewerReminderConfig, for connection: UUID) throws {
        guard let index = entries.firstIndex(where: { $0.id == connection }) else { return }
        guard entries[index].cache.visible?.snapshot[.cycleAndPrediction].sharedCycle != nil else {
            throw ViewerStoreError.noSharedPrediction
        }
        try database.writer.write { db in
            try db.execute(sql: """
                INSERT INTO viewer_reminder (connection_id, is_on, days_before, hour, minute, custom_text)
                VALUES (?, ?, ?, ?, ?, ?)
                ON CONFLICT(connection_id) DO UPDATE SET
                    is_on = excluded.is_on, days_before = excluded.days_before, hour = excluded.hour,
                    minute = excluded.minute, custom_text = excluded.custom_text
                """, arguments: [connection.uuidString, config.isOn, config.daysBefore, config.time.hour,
                                 config.time.minute, config.customText])
        }
        entries[index].reminder = config
        publish()
    }

    // MARK: Sync results

    /// Every card goes to `.checking` until its next sync: on launch, on
    /// returning to the foreground, and when a network path comes back
    /// (Req 12.4).
    public func markNeedsCheck() {
        applyToAll(.needsCheck)
    }

    /// Every card shows its last data, marked with its last sync time
    /// (Req 12.3). Only for when the device has no network path.
    public func markOffline() {
        applyToAll(.offline)
    }

    /// Applies what the service returned for `connection`, finished at `date`.
    ///
    /// Throws only when the result could not be stored, and then changes
    /// nothing, so the card keeps what it showed.
    @discardableResult
    public func apply(_ outcome: SnapshotFetchOutcome, to connection: UUID, at date: Date) throws -> ViewerApplyOutcome {
        guard let index = entries.firstIndex(where: { $0.id == connection }) else { return .unknownConnection }
        var entry = entries[index]

        switch outcome {
        case .snapshot(let blob, let etag):
            let snapshot: ViewerSnapshot
            do {
                snapshot = try opener.open(blob, for: entry.grantID)
            } catch {
                return .discarded
            }
            entry.cache.apply(.syncOK(snapshot, at: date))
            guard entry.cache.visible?.snapshot == snapshot, entry.cache.lastSyncedAt == date else {
                return .discarded  // an older seq: a replay
            }
            entry.blob = blob
            let forgetsReminder = entry.reminder != nil && snapshot[.cycleAndPrediction].sharedCycle == nil
            if forgetsReminder { entry.reminder = nil }
            try persist(entry, forgettingReminder: forgetsReminder)
            entries[index] = entry
            etags[connection] = etag
            publish()
            return .synced

        case .notModified:
            guard let held = entry.cache.visible?.snapshot, etags[connection] != nil else {
                etags[connection] = nil
                return .discarded
            }
            entry.cache.apply(.syncOK(held, at: date))
            try persist(entry)
            entries[index] = entry
            publish()
            return .synced

        case .empty:
            entry.cache.apply(.syncEmpty(at: date))
            entry.blob = nil
            let forgetsReminder = entry.reminder != nil
            entry.reminder = nil
            // The blob goes first, then the key.
            try persist(entry, forgettingReminder: forgetsReminder)
            entries[index] = entry
            etags[connection] = nil
            if !entry.cache.keepsGrantKey {
                try? GrantKeys.remove(for: entry.grantID, from: secrets)
            }
            publish()
            return .emptied
        }
    }

    // MARK: Private

    private func applyToAll(_ event: SyncEvent) {
        var changed = false
        for index in entries.indices {
            let before = entries[index].cache
            entries[index].cache.apply(event)
            changed = changed || entries[index].cache != before
        }
        if changed { publish() }
    }

    private func persist(_ entry: Entry, forgettingReminder: Bool = false) throws {
        let cache = entry.cache
        let owner = try cache.owner.map { owner -> String in
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            return String(decoding: try encoder.encode(owner), as: UTF8.self)
        }
        try database.writer.write { db in
            try db.execute(sql: """
                UPDATE viewer_connection
                SET owner_display = ?, cache_blob = ?, last_synced_at = ?, last_seq = ?
                WHERE connection_id = ?
                """, arguments: [owner, entry.blob, cache.lastSyncedAt, cache.lastSeq.map { Int64(clamping: $0) },
                                 entry.id.uuidString])
            if forgettingReminder {
                try db.execute(sql: "DELETE FROM viewer_reminder WHERE connection_id = ?",
                               arguments: [entry.id.uuidString])
            }
        }
    }

    private func publish() {
        let list = connections
        for continuation in subscribers.values {
            continuation.yield(list)
        }
    }

    private func removeSubscriber(_ id: UUID) {
        subscribers[id] = nil
    }

    private struct StoredRow {
        let id: UUID
        let grantID: GrantID
        let position: Int64
        let owner: OwnerDisplay?
        let blob: Data?
        let lastSyncedAt: Date?
        let lastSeq: UInt64?
    }

    private static func load(database: AppDatabase, opener: SnapshotOpener) throws -> [Entry] {
        let rows = try database.writer.read { db in
            try Row.fetchAll(db, sql: """
                SELECT connection_id, grant_id, position, owner_display, cache_blob, last_synced_at, last_seq
                FROM viewer_connection ORDER BY position, connection_id
                """).map { row in
                let idText = try row.decode(String.self, forColumn: "connection_id")
                guard let id = UUID(uuidString: idText) else {
                    throw ViewerStoreError.unreadableRow("viewer_connection.connection_id")
                }
                // An owner display that does not decode is treated as unknown.
                let owner = try row.decode(String?.self, forColumn: "owner_display").flatMap {
                    try? JSONDecoder().decode(OwnerDisplay.self, from: Data($0.utf8))
                }
                return StoredRow(
                    id: id,
                    grantID: GrantID(rawValue: try row.decode(String.self, forColumn: "grant_id")),
                    position: try row.decode(Int64.self, forColumn: "position"),
                    owner: owner,
                    blob: try row.decode(Data?.self, forColumn: "cache_blob"),
                    lastSyncedAt: try row.decode(Date?.self, forColumn: "last_synced_at"),
                    lastSeq: try row.decode(Int64?.self, forColumn: "last_seq").map { UInt64(max($0, 0)) }
                )
            }
        }
        let reminders = try database.writer.read { db in
            try Row.fetchAll(db, sql: """
                SELECT connection_id, is_on, days_before, hour, minute, custom_text FROM viewer_reminder
                """).reduce(into: [UUID: ViewerReminderConfig]()) { found, row in
                guard let id = UUID(uuidString: try row.decode(String.self, forColumn: "connection_id")) else { return }
                found[id] = ViewerReminderConfig(
                    isOn: try row.decode(Bool.self, forColumn: "is_on"),
                    daysBefore: try row.decode(Int.self, forColumn: "days_before"),
                    time: TimeOfDay(hour: try row.decode(Int.self, forColumn: "hour"),
                                    minute: try row.decode(Int.self, forColumn: "minute")),
                    customText: try row.decode(String?.self, forColumn: "custom_text"))
            }
        }
        // Blobs are opened outside the database read, because each needs a
        // Keychain read. A Keychain failure is thrown; a blob that does not
        // open is dropped.
        return try rows.map { row in
            var snapshot: ViewerSnapshot?
            if let blob = row.blob {
                do {
                    snapshot = try opener.open(blob, for: row.grantID)
                } catch is SnapshotSealingError {
                    snapshot = nil
                }
            }
            let cache = ViewerCache(owner: row.owner, snapshot: snapshot, lastSyncedAt: row.lastSyncedAt,
                                    lastSeq: row.lastSeq)
                ?? ViewerCache(owner: row.owner, snapshot: nil, lastSyncedAt: row.lastSyncedAt, lastSeq: row.lastSeq)
                ?? ViewerCache()
            return Entry(id: row.id, grantID: row.grantID, position: row.position, cache: cache,
                         blob: cache.visible == nil ? nil : row.blob, reminder: reminders[row.id])
        }
    }
}

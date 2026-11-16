import Foundation

// The Viewer's copy of one connection in "Shared with me" (design.md,
// "Revocation and offline Viewers"; Req 8.9, 8.16, 12.3, 12.4).
//
// This file is the pure reducer. The sync calls, the Keychain and the database
// belong to `ViewerStore`, which feeds sync results in as events and makes the
// device match the outputs below: it deletes the cached blob when `visible` is
// nil and the grant key when `keepsGrantKey` is false. Times come in with the
// events; the cache never reads the clock.
//
// Replay protection. The service refuses a `seq` older than the one it holds,
// and the cache refuses one too, so a service that replays an older blob cannot
// bring back data the owner has since withheld, such as a category switched off.
// The highest accepted `seq` survives a sync-empty result. After one, a snapshot
// is accepted only with a strictly higher `seq`, so replaying the last snapshot
// from before a removal cannot bring the removed data back. A re-share by the
// same owner normally comes on a new grant, which is a new connection with a
// new cache, so this rule does not block it.

/// A snapshot the Viewer's app holds, with the time of the sync that last
/// confirmed it.
public struct CachedSnapshot: Hashable, Sendable {
    public let snapshot: ViewerSnapshot
    /// The Viewer's last successful sync, not the owner's last edit. Always
    /// equal to `ViewerCache.lastSyncedAt`.
    public let syncedAt: Date

    public init(snapshot: ViewerSnapshot, syncedAt: Date) {
        self.snapshot = snapshot
        self.syncedAt = syncedAt
    }
}

/// Something that happens to one connection's cache.
///
/// A blob that fails to open is not a sync result. The store sends no event
/// for it and retries, so the card keeps what it showed before.
public enum SyncEvent: Hashable, Sendable {
    /// The service returned a blob and it opened to `snapshot`. `at` is when
    /// the sync finished.
    case syncOK(ViewerSnapshot, at: Date)
    /// The service returned the empty result, with no blob. A revoked grant,
    /// a removed person and an owner who stopped all sharing all look like
    /// this, by design. It counts as a successful sync.
    case syncEmpty(at: Date)
    /// The device has no network path, so nothing could be learned.
    case offline
    /// The Viewer opened "Shared with me" or the app came back to the
    /// foreground. The cached data must be checked again before it is shown as
    /// current (Req 12.4). Changes nothing but `freshness`.
    case needsCheck
}

/// How far the Viewer can trust what the card shows right now.
public enum ViewerFreshness: CaseIterable, Hashable, Sendable {
    /// No sync has finished since the cache was created or loaded, or since
    /// `needsCheck`. The card shows "Checking for changes…" instead of the
    /// cached data (Req 12.4).
    case checking
    /// The last sync succeeded. The card shows the data as current.
    case current
    /// The device is offline. The card shows the last data received, marked
    /// with `lastSyncedAt` (Req 12.3).
    case offline
}

/// What one card in "Shared with me" shows. It holds only what a Viewer may
/// see, so a removed person's card equals the card of a connection whose owner
/// shares nothing (Req 8.16). The UI renders this, never `ViewerCache.visible`.
public struct ViewerCard: Hashable, Sendable {
    /// The owner's last known name, pronouns and word. nil until the first
    /// snapshot arrives.
    public let owner: OwnerDisplay?
    public let freshness: ViewerFreshness
    /// All seven slots, `.empty` wherever nothing is shared. nil while
    /// `checking`, so older data is never presented as current.
    public let slots: [ShareCategory: CategoryPayload]?
    /// "Last updated": the time of the last successful sync.
    public let lastSyncedAt: Date?
}

/// One connection's cache on the Viewer's device, as a pure value.
///
/// - `syncOK` with an acceptable `seq` caches the snapshot, remembers its
///   owner display and `seq`, and sets `lastSyncedAt`. A `seq` is acceptable
///   when it is higher than `lastSeq`, or equal to it while the snapshot with
///   that `seq` is still held, which is what the regular poll returns. Any
///   other `syncOK` is a replay and changes nothing, not even `freshness`.
/// - `syncEmpty` drops the snapshot and sets `lastSyncedAt`. The connection,
///   the owner display and `lastSeq` stay, and the card shows the same empty
///   view as an owner who shares nothing.
/// - `offline` keeps the snapshot and `lastSyncedAt` (Req 12.3).
/// - `syncOK` and `syncEmpty` set `freshness` to `current`, `offline` sets it
///   to `offline`, and `needsCheck` sets it to `checking`.
///
/// `lastSyncedAt` is the time carried by the last accepted event, even if it
/// is earlier than the one before (the device clock moved back).
///
/// `Codable` gives the persisted form: the owner display, the snapshot,
/// `lastSyncedAt` and `lastSeq`, matching the `viewer_connection` columns.
/// `freshness` is not stored, so a loaded cache starts at `checking`.
public struct ViewerCache: Hashable, Sendable {
    /// The owner's display from the last accepted snapshot. Kept after
    /// `syncEmpty`, so the connection stays listed under that name and word.
    public private(set) var owner: OwnerDisplay?
    /// The time of the last successful sync. `syncEmpty` counts.
    public private(set) var lastSyncedAt: Date?
    /// The highest `seq` accepted so far. Kept after `syncEmpty`.
    public private(set) var lastSeq: UInt64?
    public private(set) var freshness: ViewerFreshness
    private var snapshot: ViewerSnapshot?

    /// A new connection that has not synced yet.
    public init() {
        self.freshness = .checking
    }

    /// A cache restored from storage, at `checking`. Returns nil for a
    /// combination the reducer never produces:
    /// - a snapshot without `lastSyncedAt`, or whose `seq` or owner display
    ///   differs from `lastSeq` or `owner`;
    /// - `lastSeq` without `owner`, or `owner` without `lastSeq`;
    /// - `lastSeq` without `lastSyncedAt`.
    public init?(owner: OwnerDisplay?, snapshot: ViewerSnapshot?, lastSyncedAt: Date?, lastSeq: UInt64?) {
        if let snapshot {
            guard lastSyncedAt != nil, lastSeq == snapshot.seq, owner == snapshot.owner else { return nil }
        }
        guard (lastSeq == nil) == (owner == nil) else { return nil }
        guard lastSeq == nil || lastSyncedAt != nil else { return nil }
        self.owner = owner
        self.snapshot = snapshot
        self.lastSyncedAt = lastSyncedAt
        self.lastSeq = lastSeq
        self.freshness = .checking
    }

    /// Applies `event`. See the type's documentation for the rules.
    public mutating func apply(_ event: SyncEvent) {
        switch event {
        case let .syncOK(snapshot, at):
            guard accepts(seq: snapshot.seq) else { return }
            self.snapshot = snapshot
            owner = snapshot.owner
            lastSeq = snapshot.seq
            lastSyncedAt = at
            freshness = .current
        case let .syncEmpty(at):
            snapshot = nil
            lastSyncedAt = at
            freshness = .current
        case .offline:
            freshness = .offline
        case .needsCheck:
            freshness = .checking
        }
    }

    private func accepts(seq: UInt64) -> Bool {
        guard let lastSeq else { return true }
        return seq > lastSeq || (seq == lastSeq && snapshot != nil)
    }

    // MARK: - Outputs

    /// The cached snapshot: present exactly when the last successful sync
    /// returned one. The store keeps the cached blob only while this is set.
    public var visible: CachedSnapshot? {
        guard let snapshot, let lastSyncedAt else { return nil }
        return CachedSnapshot(snapshot: snapshot, syncedAt: lastSyncedAt)
    }

    /// Whether the device should keep this connection's grant key. False when
    /// the last successful sync returned the empty result; the store then
    /// deletes the key from the Keychain. Deleting a key that is already gone
    /// is harmless, so the store can act on this after every event and after
    /// a relaunch.
    public var keepsGrantKey: Bool {
        snapshot != nil || lastSyncedAt == nil
    }

    /// What the card in "Shared with me" shows.
    public var card: ViewerCard {
        ViewerCard(
            owner: owner,
            freshness: freshness,
            slots: freshness == .checking ? nil : (snapshot?.slots ?? Self.nothingShared),
            lastSyncedAt: lastSyncedAt
        )
    }

    /// The slots of a snapshot that shares nothing.
    private static var nothingShared: [ShareCategory: CategoryPayload] {
        Dictionary(uniqueKeysWithValues: ShareCategory.allCases.map { ($0, CategoryPayload.empty) })
    }
}

extension ViewerCache: Codable {
    private enum CodingKeys: String, CodingKey {
        case owner
        case snapshot
        case lastSyncedAt
        case lastSeq
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard let cache = ViewerCache(
            owner: try container.decodeIfPresent(OwnerDisplay.self, forKey: .owner),
            snapshot: try container.decodeIfPresent(ViewerSnapshot.self, forKey: .snapshot),
            lastSyncedAt: try container.decodeIfPresent(Date.self, forKey: .lastSyncedAt),
            lastSeq: try container.decodeIfPresent(UInt64.self, forKey: .lastSeq)
        ) else {
            throw DecodingError.dataCorrupted(DecodingError.Context(
                codingPath: decoder.codingPath,
                debugDescription: "owner, snapshot, lastSyncedAt and lastSeq do not fit together"
            ))
        }
        self = cache
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(owner, forKey: .owner)
        try container.encodeIfPresent(snapshot, forKey: .snapshot)
        try container.encodeIfPresent(lastSyncedAt, forKey: .lastSyncedAt)
        try container.encodeIfPresent(lastSeq, forKey: .lastSeq)
    }
}

import CycleCore
import Foundation

// The network side of sharing that the outbox and the Viewer's store need
// (task 6.8; design.md, "Sharing Service API" and "Revocation and offline
// Viewers"). `SyncClient` (task 7.3, SyncClient.swift) implements both
// protocols against the Sharing Service in `Services/sharing` (TypeScript on
// AWS Lambda). The wire format is in design.md "Sharing Service API". The
// protocols here describe what each call means, and `SyncClient` maps them
// onto the endpoints. Every request is signed with the identity key; there are
// no sessions and no push.
//
// What `SyncClient` implements:
//
// - `SnapshotUploading.upload(_:)` is `PUT /grants/{id}/snapshot`, sent by the
//   grant's owner with the sealed blob and its `seq`. Return:
//   - `.uploaded` for `204` (stored);
//   - `.staleSeq(current:)` for `409 staleSeq`, when the service refused the
//     `seq` because it holds one at least as high (pass the `seq` it holds;
//     the outbox moves its counter past it and seals again). A `current` equal
//     to the `seq` sent reads as `.uploaded`, because only this phone writes
//     the grant's copies (design.md "Repeated writes");
//   - `.notOwner` for `403 notOwner` (this account is not the grant's owner,
//     Req 8.11);
//   - `.grantGone` for `410 grantGone`: the grant no longer exists, was
//     revoked, or the owner stopped all sharing or is being deleted;
//   - `.tooLarge` for `413 tooLarge`: the blob is over the service's size
//     limit (design.md "Size limit").
//   Throw for everything else: no network, a timeout, a `429`, a `5xx`, a lost
//   response, `401 clockSkew`. The outbox keeps the job and retries with
//   backoff, so a thrown error must never mean "dropped".
//
// - `SnapshotFetching.fetchSnapshot(grant:ifNoneMatch:)` is
//   `GET /grants/{id}/snapshot`, sent by the grant's Viewer. Return:
//   - `.snapshot(blob:etag:)` with the sealed blob exactly as stored, and the
//     response's ETag if it has one;
//   - `.notModified` when `ifNoneMatch` was given and still matches (304);
//   - `.empty` for the empty result. A revoked grant, a removed Viewer, an
//     owner who stopped all sharing or is being deleted, and a grant with no
//     snapshot all return it, and the client must not tell them apart
//     (Req 8.10, 8.16).
//   Throw for everything else. The Viewer's app then sends no sync event, so
//   the card keeps its state, and it tries again on the next poll.
//
// - Grant keys: store the raw 32 bytes with `GrantKeys.store(_:for:in:)`, in
//   the app's one `SecretStore`, under `SecretAccount.grantKey(_:)`. On the
//   owner's side, store the key before the Circle member's status becomes
//   `.active`: the outbox uploads only for active members and drops a job whose
//   key is missing. On the Viewer's side, `ViewerStore.addConnection` stores it.
//
// - Grant ids are UUIDs that the owner's phone makes and sends with approve
//   (design.md "Bodies, ids and expiry"), lower case on the wire. The sealed
//   blob's associated data is the grant id's 16 bytes
//   (`ShareCrypto.seal(_:grantKey:grantId:)`), and `UUID(uuidString:)` accepts
//   either case, so the seam in SnapshotSealing.swift holds.
//
// - Any other path that uploads a snapshot, such as the first snapshot sent
//   with `approve`, must seal it with `SnapshotSealer` and take its `seq` from
//   `Outbox.nextSeq(for:)`, so that every `seq` for a grant comes from one
//   counter.

/// A sealed snapshot ready to upload: the blob `SnapshotSealer` made, the
/// grant it is for, and the `seq` sealed inside it.
public struct SealedSnapshot: Hashable, Sendable {
    public let grantID: GrantID
    /// The same value as the sealed snapshot's `seq`. The service keeps it as
    /// metadata and refuses an older one.
    public let seq: UInt64
    /// `ShareCrypto.seal` output: padded to 4 KiB buckets, authenticated with
    /// the grant id and schema version.
    public let blob: Data

    public init(grantID: GrantID, seq: UInt64, blob: Data) {
        self.grantID = grantID
        self.seq = seq
        self.blob = blob
    }
}

/// What the service answered to an upload. Anything else is a thrown error.
public enum SnapshotUploadOutcome: Hashable, Sendable {
    /// The service stored the snapshot.
    case uploaded
    /// The service holds a `seq` of `current`, at least as high as the one
    /// sent, and refused the upload.
    case staleSeq(current: UInt64)
    /// 403: this account is not the grant's owner (Req 8.11). Not retried.
    case notOwner
    /// The grant is gone: revoked, removed, ended by "stop all sharing", or its
    /// owner is being deleted. Not retried.
    case grantGone
    /// 413: the blob is over the service's size limit. Not retried; the next
    /// change to that person's view tries again. Neither person is told.
    case tooLarge
}

/// Uploads sealed snapshots for the owner. `SyncClient` (task 7.3) implements it.
public protocol SnapshotUploading: Sendable {
    /// `PUT /grants/{id}/snapshot`. Throws for anything retryable.
    func upload(_ snapshot: SealedSnapshot) async throws -> SnapshotUploadOutcome
}

/// The opaque validator the service returns with a snapshot, sent back as
/// `If-None-Match` or its equivalent.
public struct SnapshotETag: RawRepresentable, Hashable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }
}

/// What the service answered to a fetch. Anything else is a thrown error.
public enum SnapshotFetchOutcome: Hashable, Sendable {
    /// A sealed blob, exactly as the owner uploaded it. Its `seq` is read from
    /// inside the blob once it opens, because only that copy is authenticated.
    case snapshot(blob: Data, etag: SnapshotETag?)
    /// The snapshot still matches the ETag sent (304).
    case notModified
    /// The empty result: revoked, removed, sharing stopped, owner being
    /// deleted, or nothing uploaded. These are indistinguishable by design.
    case empty
}

/// Fetches the snapshot of one connection for the Viewer. `SyncClient`
/// (task 7.3) implements it.
public protocol SnapshotFetching: Sendable {
    /// `GET /grants/{id}/snapshot`, conditional on `etag` when given. Throws
    /// for anything that is not one of the outcomes.
    func fetchSnapshot(grant: GrantID, ifNoneMatch etag: SnapshotETag?) async throws -> SnapshotFetchOutcome
}

/// Whether the device's protected data, and with it the Keychain items and the
/// database, can be read now.
///
/// Every secret uses a `WhenUnlockedThisDeviceOnly` class (task 6.1), so while
/// the phone is locked neither the database key nor a grant key can be read.
/// Sharing work therefore runs only while this says yes; the outbox and
/// background sync check it before they start. The app passes
/// `SystemProtectedDataAvailability` (CycleFeatures, iOS); tests pass a fake.
public protocol ProtectedDataAvailability: Sendable {
    func isAvailable() async -> Bool
}

/// Always available: for macOS `swift test` runs and previews.
public struct AlwaysAvailableProtectedData: ProtectedDataAvailability {
    public init() {}

    public func isAvailable() async -> Bool { true }
}

import CryptoKit
import CycleCore
import Foundation

// Sealing and opening Viewer snapshots on the device (task 6.8; design.md,
// "Sharing and encryption").
//
// This file is the only place where the app turns a `ViewerSnapshot` into a
// blob for the service (`SnapshotSealer`, owner side) and a blob back into a
// snapshot (`SnapshotOpener`, Viewer side). The outbox and `ViewerStore` call
// these and never `ShareCrypto` directly.
//
// Snapshots carry no signatures. The Viewer knows a grant key came from the
// owner through the grant key check in design.md "Invite flow": before it
// unwraps or stores the key, the Viewer's phone checks `grantKeyMac`, keyed
// from the secret both phones share from the invite code and token. After
// that, ChaChaPoly refuses any blob not sealed with the grant key, and the
// service never has the key. This holds only while a grant's key never
// changes after approval, which is true in this design. If grant keys are
// ever replaced, owner signatures would be added in `SnapshotSealer.seal` and
// checked in `SnapshotOpener.open`, and a failed check must throw from `open`
// like any other blob that does not open.
//
// Grant ids (settled). `GrantLedger` and `CircleMember` use `GrantID`, a
// string wrapper, while `ShareCrypto` binds a blob to `grantId: UUID`. This
// seam requires the `GrantID` raw value to be a UUID string and throws
// `SnapshotSealingError.grantIDNotUUID` otherwise. The owner's phone makes
// grant ids as random UUIDs (design.md "Bodies, ids and expiry"), so every
// real grant id passes.

/// Why a snapshot could not be sealed or opened for reasons other than the
/// Keychain being unreadable. Errors from the `SecretStore` pass through
/// unchanged, so a caller can tell "locked" from "broken".
public enum SnapshotSealingError: Error, Hashable, Sendable {
    /// The grant id is not a UUID string, so it cannot be bound into the blob.
    case grantIDNotUUID(GrantID)
    /// No grant key is stored for the grant.
    case grantKeyMissing(GrantID)
    /// The stored grant key is not 32 bytes.
    case grantKeyInvalid(GrantID)
    /// `ShareCrypto` refused to seal the snapshot. Its checks make this
    /// impossible for a snapshot `project` built.
    case sealFailed
    /// The blob did not open: wrong key or grant id, changed bytes, bad
    /// padding, or a payload that does not decode. One case on purpose.
    case openFailed
}

extension GrantID {
    /// The UUID that `ShareCrypto` binds into the sealed blob's associated data.
    /// Throws `SnapshotSealingError.grantIDNotUUID` unless the raw value is a
    /// UUID string. Letter case does not matter.
    public func sealingUUID() throws -> UUID {
        guard let uuid = UUID(uuidString: rawValue) else { throw SnapshotSealingError.grantIDNotUUID(self) }
        return uuid
    }
}

/// The grant keys in the app's `SecretStore`: one per grant on the owner's
/// side and one per connection, named by its grant, on the Viewer's side.
/// Each is the key's raw 32 bytes under `SecretAccount.grantKey(_:)`.
public enum GrantKeys {
    public static func store(_ key: SymmetricKey, for grant: GrantID, in secrets: any SecretStore) throws {
        guard key.bitCount == 256 else { throw SnapshotSealingError.grantKeyInvalid(grant) }
        try secrets.setData(key.withUnsafeBytes { Data($0) }, for: SecretAccount.grantKey(grant))
    }

    /// The stored key, or nil when there is none. Throws when the store cannot
    /// be read (for example while the device is locked) and when the stored
    /// item is not 32 bytes.
    public static func load(for grant: GrantID, from secrets: any SecretStore) throws -> SymmetricKey? {
        guard let bytes = try secrets.data(for: SecretAccount.grantKey(grant)) else { return nil }
        guard bytes.count == 32 else { throw SnapshotSealingError.grantKeyInvalid(grant) }
        return SymmetricKey(data: bytes)
    }

    /// Deleting a key that is not there is not an error.
    public static func remove(for grant: GrantID, from secrets: any SecretStore) throws {
        try secrets.removeData(for: SecretAccount.grantKey(grant))
    }
}

/// Seals snapshots for upload, on the owner's side.
public struct SnapshotSealer: Sendable {
    private let secrets: any SecretStore

    public init(secrets: any SecretStore) {
        self.secrets = secrets
    }

    /// Seals `snapshot` under the grant's key, bound to the grant id and the
    /// schema version (`ShareCrypto.seal(_:grantKey:grantId:)`). The snapshot's
    /// `seq` must already be set; it is copied into the result.
    ///
    /// - Throws: `SnapshotSealingError` for a grant id that is not a UUID, a
    ///   missing or malformed key, or a seal that failed, and the
    ///   `SecretStore`'s own error when the key cannot be read (for example
    ///   while the device is locked). Only the latter can succeed on a retry.
    public func seal(_ snapshot: ViewerSnapshot, for grant: GrantID) throws -> SealedSnapshot {
        let uuid = try grant.sealingUUID()
        guard let key = try GrantKeys.load(for: grant, from: secrets) else {
            throw SnapshotSealingError.grantKeyMissing(grant)
        }
        let blob: Data
        do {
            blob = try ShareCrypto.seal(snapshot, grantKey: key, grantId: uuid)
        } catch {
            throw SnapshotSealingError.sealFailed
        }
        return SealedSnapshot(grantID: grant, seq: snapshot.seq, blob: blob)
    }
}

/// Opens fetched or cached blobs, on the Viewer's side.
public struct SnapshotOpener: Sendable {
    private let secrets: any SecretStore

    public init(secrets: any SecretStore) {
        self.secrets = secrets
    }

    /// Opens `blob` with the connection's grant key.
    ///
    /// - Throws: `SnapshotSealingError.openFailed` for a blob that does not
    ///   open, the other `SnapshotSealingError` cases for a bad grant id or key,
    ///   and the `SecretStore`'s own error when the key cannot be read. Every
    ///   one of them means "no sync result": the caller sends no event.
    public func open(_ blob: Data, for grant: GrantID) throws -> ViewerSnapshot {
        let uuid = try grant.sealingUUID()
        guard let key = try GrantKeys.load(for: grant, from: secrets) else {
            throw SnapshotSealingError.grantKeyMissing(grant)
        }
        do {
            return try ShareCrypto.open(blob, grantKey: key, grantId: uuid)
        } catch {
            throw SnapshotSealingError.openFailed
        }
    }
}

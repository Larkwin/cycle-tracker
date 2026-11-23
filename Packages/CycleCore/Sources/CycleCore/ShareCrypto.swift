import CommonCrypto
import CryptoKit
import Foundation

/// Sharing cryptography (design.md, "Sharing and encryption", "Invite flow" and
/// "ShareCrypto"). Pure functions only: key storage lives in the app, not here.
///
/// - Snapshots are sealed with ChaChaPoly under a 256-bit grant key. The
///   associated data is `grantId || schemaVersion`, and the plaintext is padded
///   to the next 4 KiB bucket so the service sees only bucketed sizes (Req 9.2).
/// - Grant keys are wrapped to the Viewer's X25519 key with HPKE (RFC 9180).
/// - Invites are bound to their recipient with a MAC keyed from the code and
///   the token: `k = HKDF(PBKDF2(code, token))`, `mac = HMAC(k, viewerPub || inviteId)`
///   (Req 8.17).
/// - The service never sees the token: both phones derive `redeemKey = HKDF(token)`,
///   and the service checks it against `redeemHash = SHA-256(redeemKey)`.
/// - The Viewer checks that a grant key came from the owner with
///   `grantKeyMac = HMAC(grantKeyMacKey, inviteId || grantId || wrappedKey)`.
///
/// The sealing core works on raw `Data` with an explicit schema version, plus a
/// thin `Codable` layer. `ViewerSnapshot` overloads belong next to that type.
public enum ShareCrypto {
    // MARK: - Constants

    /// Snapshot plaintext is padded to a multiple of this many bytes.
    public static let snapshotBucketSize = 4096

    /// Sealed display names are padded to a multiple of this many bytes, so the
    /// service cannot learn a name's length.
    public static let nameBucketSize = 256

    /// PBKDF2-HMAC-SHA256 iterations for the invite code (design.md, "Residual risk").
    public static let defaultInviteIterations: UInt32 = 600_000

    /// Invite tokens must carry at least 128 bits.
    public static let minimumInviteTokenByteCount = 16

    static let grantKeyByteCount = 32
    static let lengthPrefixByteCount = 4
    /// ChaChaPoly combined box: 12-byte nonce in front, 16-byte tag behind.
    static let sealOverheadByteCount = 12 + 16
    /// X25519 encapsulated key in an HPKE wrap.
    static let encapsulatedKeyByteCount = 32

    private static let grantKeyWrapInfo = Data("CycleCore.ShareCrypto.grantKeyWrap.v1".utf8)
    private static let inviteMACInfo = Data("CycleCore.ShareCrypto.inviteMAC.v1".utf8)
    private static let inviteNameInfo = Data("CycleCore.ShareCrypto.inviteName.v1".utf8)
    private static let grantKeyMACInfo = Data("CycleCore.ShareCrypto.grantKeyMAC.v1".utf8)
    private static let inviteRedeemInfo = Data("CycleCore.ShareCrypto.inviteRedeem.v1".utf8)
    private static let checkCodeLabel = Data("CycleCore.ShareCrypto.checkCode.v1".utf8)

    private static var grantKeyCiphersuite: HPKE.Ciphersuite { .Curve25519_SHA256_ChachaPoly }

    // MARK: - Grant keys

    /// A fresh random 256-bit grant key, one per (owner, viewer) grant.
    public static func makeGrantKey() -> SymmetricKey {
        SymmetricKey(size: .bits256)
    }

    /// Wraps a grant key to the Viewer's X25519 public key with HPKE base mode.
    /// The result is `encapsulatedKey (32) || ciphertext (48)`.
    public static func wrapGrantKey(
        _ grantKey: SymmetricKey,
        to viewer: Curve25519.KeyAgreement.PublicKey
    ) throws -> Data {
        try requireGrantKeySize(grantKey)
        var sender = try HPKE.Sender(recipientKey: viewer, ciphersuite: grantKeyCiphersuite, info: grantKeyWrapInfo)
        let keyBytes = grantKey.withUnsafeBytes { Data($0) }
        let ciphertext = try sender.seal(keyBytes)
        return sender.encapsulatedKey + ciphertext
    }

    /// Opens a wrapped grant key. Any failure (wrong recipient, changed bytes,
    /// wrong length) throws `ShareCryptoError.unwrapFailed`.
    public static func unwrapGrantKey(
        _ wrapped: Data,
        with privateKey: Curve25519.KeyAgreement.PrivateKey
    ) throws -> SymmetricKey {
        let bytes = [UInt8](wrapped)
        guard bytes.count == encapsulatedKeyByteCount + grantKeyByteCount + 16 else {
            throw ShareCryptoError.unwrapFailed
        }
        let encapsulatedKey = Data(bytes[..<encapsulatedKeyByteCount])
        let ciphertext = Data(bytes[encapsulatedKeyByteCount...])
        let keyBytes: Data
        do {
            var recipient = try HPKE.Recipient(
                privateKey: privateKey,
                ciphersuite: grantKeyCiphersuite,
                info: grantKeyWrapInfo,
                encapsulatedKey: encapsulatedKey
            )
            keyBytes = try recipient.open(ciphertext)
        } catch {
            throw ShareCryptoError.unwrapFailed
        }
        guard keyBytes.count == grantKeyByteCount else { throw ShareCryptoError.unwrapFailed }
        return SymmetricKey(data: keyBytes)
    }

    // MARK: - Snapshots

    /// Pads `plaintext` to the next 4 KiB bucket and seals it with ChaChaPoly.
    /// The blob is `nonce (12) || ciphertext (multiple of 4096) || tag (16)`.
    public static func seal(
        _ plaintext: Data,
        schemaVersion: UInt32,
        grantKey: SymmetricKey,
        grantId: UUID
    ) throws -> Data {
        try requireGrantKeySize(grantKey)
        let padded = try pad(plaintext, bucket: snapshotBucketSize)
        let associatedData = snapshotAssociatedData(grantId: grantId, schemaVersion: schemaVersion)
        return try ChaChaPoly.seal(padded, using: grantKey, authenticating: associatedData).combined
    }

    /// Opens a blob from `seal(_:schemaVersion:grantKey:grantId:)`. Fails closed:
    /// a wrong key, grant id or schema version, a changed byte or bad padding all
    /// throw `ShareCryptoError.openFailed`, with no way to tell them apart.
    public static func open(
        _ blob: Data,
        schemaVersion: UInt32,
        grantKey: SymmetricKey,
        grantId: UUID
    ) throws -> Data {
        let associatedData = snapshotAssociatedData(grantId: grantId, schemaVersion: schemaVersion)
        guard grantKey.bitCount == grantKeyByteCount * 8,
              let box = try? ChaChaPoly.SealedBox(combined: blob),
              let padded = try? ChaChaPoly.open(box, using: grantKey, authenticating: associatedData),
              let plaintext = unpad(padded, bucket: snapshotBucketSize)
        else {
            throw ShareCryptoError.openFailed
        }
        return plaintext
    }

    /// Encodes `value` as JSON with sorted keys, so equal values give equal
    /// plaintext, then seals it.
    public static func seal<T: Encodable>(
        encoding value: T,
        schemaVersion: UInt32,
        grantKey: SymmetricKey,
        grantId: UUID
    ) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try seal(encoder.encode(value), schemaVersion: schemaVersion, grantKey: grantKey, grantId: grantId)
    }

    /// Opens and decodes a blob from `seal(encoding:schemaVersion:grantKey:grantId:)`.
    /// A payload that authenticates but does not decode also throws `openFailed`.
    public static func open<T: Decodable>(
        _ type: T.Type,
        from blob: Data,
        schemaVersion: UInt32,
        grantKey: SymmetricKey,
        grantId: UUID
    ) throws -> T {
        let plaintext = try open(blob, schemaVersion: schemaVersion, grantKey: grantKey, grantId: grantId)
        do {
            return try JSONDecoder().decode(type, from: plaintext)
        } catch {
            throw ShareCryptoError.openFailed
        }
    }

    // MARK: - Invites

    /// The form of an invite code that goes into key derivation: whitespace and
    /// hyphens removed, upper case, NFC. "abcd-efgh" and "ABCDEFGH" are the same code.
    public static func normalizedInviteCode(_ code: String) -> String {
        code.filter { !$0.isWhitespace && $0 != "-" }
            .uppercased()
            .precomposedStringWithCanonicalMapping
    }

    /// Stretches the invite code with PBKDF2-HMAC-SHA256 (salt = token), then
    /// derives three independent keys with HKDF-SHA256 (empty salt): one for the
    /// invite MAC (`bindMac`), one for sealing the Viewer's display name, and one
    /// for the grant key MAC.
    ///
    /// At the default 600,000 iterations this takes a noticeable fraction of a
    /// second, so call it off the main thread. Derive once and reuse the keys.
    /// - Parameter iterations: lower only in tests.
    public static func deriveInviteKeys(
        token: Data,
        code: String,
        iterations: UInt32 = defaultInviteIterations
    ) throws -> InviteKeys {
        precondition(iterations > 0, "PBKDF2 needs at least one iteration")
        guard token.count >= minimumInviteTokenByteCount else { throw ShareCryptoError.invalidInviteToken }
        let normalized = normalizedInviteCode(code)
        guard !normalized.isEmpty else { throw ShareCryptoError.invalidInviteCode }

        let stretched = try pbkdf2SHA256(
            password: Data(normalized.utf8),
            salt: token,
            iterations: iterations,
            byteCount: 32
        )
        let inputKey = SymmetricKey(data: stretched)
        return InviteKeys(
            macKey: HKDF<SHA256>.deriveKey(inputKeyMaterial: inputKey, salt: Data(), info: inviteMACInfo, outputByteCount: 32),
            nameKey: HKDF<SHA256>.deriveKey(inputKeyMaterial: inputKey, salt: Data(), info: inviteNameInfo, outputByteCount: 32),
            grantKeyMacKey: HKDF<SHA256>.deriveKey(inputKeyMaterial: inputKey, salt: Data(), info: grantKeyMACInfo, outputByteCount: 32)
        )
    }

    /// The key a redeem sends in place of the token: HKDF-SHA256 over the raw
    /// token (empty salt), 32 bytes. No PBKDF2, because the token already carries
    /// at least 128 random bits. Throws `invalidInviteToken` for a shorter token.
    public static func redeemKey(token: Data) throws -> Data {
        guard token.count >= minimumInviteTokenByteCount else { throw ShareCryptoError.invalidInviteToken }
        let key = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: token),
            salt: Data(),
            info: inviteRedeemInfo,
            outputByteCount: 32
        )
        return key.withUnsafeBytes { Data($0) }
    }

    /// `SHA-256(redeemKey)`, the value `POST /invites` sends so the service can
    /// check a redeem without ever holding the token.
    public static func redeemHash(_ redeemKey: Data) -> Data {
        Data(SHA256.hash(data: redeemKey))
    }

    /// `HMAC-SHA256(grantKeyMacKey, inviteId || grantId || wrappedKey)`, sent by
    /// the owner's phone at approve. `wrappedKey` is the 80-byte output of
    /// `wrapGrantKey`, exactly as sent.
    public static func grantKeyMac(keys: InviteKeys, inviteId: UUID, grantId: UUID, wrappedKey: Data) -> Data {
        let code = HMAC<SHA256>.authenticationCode(
            for: grantKeyMACMessage(inviteId: inviteId, grantId: grantId, wrappedKey: wrappedKey),
            using: keys.grantKeyMacKey
        )
        return Data(code)
    }

    /// Checks `grantKeyMac` on the Viewer's phone, in constant time, before the
    /// grant key is unwrapped or stored.
    public static func verifyGrantKeyMac(
        _ mac: Data,
        keys: InviteKeys,
        inviteId: UUID,
        grantId: UUID,
        wrappedKey: Data
    ) -> Bool {
        HMAC<SHA256>.isValidAuthenticationCode(
            mac,
            authenticating: grantKeyMACMessage(inviteId: inviteId, grantId: grantId, wrappedKey: wrappedKey),
            using: keys.grantKeyMacKey
        )
    }

    /// `HMAC-SHA256(k, viewerPub || inviteId)`. `viewerPub` should be the raw
    /// representation of the Viewer's X25519 public key, the key grant keys are
    /// wrapped to.
    public static func inviteMAC(keys: InviteKeys, viewerPub: Data, inviteId: UUID) -> Data {
        let code = HMAC<SHA256>.authenticationCode(
            for: inviteMACMessage(viewerPub: viewerPub, inviteId: inviteId),
            using: keys.macKey
        )
        return Data(code)
    }

    /// The design's one-call form: derives the keys and returns the MAC.
    public static func inviteMAC(
        token: Data,
        code: String,
        viewerPub: Data,
        inviteId: UUID,
        iterations: UInt32 = defaultInviteIterations
    ) throws -> Data {
        let keys = try deriveInviteKeys(token: token, code: code, iterations: iterations)
        return inviteMAC(keys: keys, viewerPub: viewerPub, inviteId: inviteId)
    }

    /// Checks a redeemed MAC on the owner's device, in constant time
    /// (CryptoKit's `isValidAuthenticationCode` compares without early exit).
    public static func verifyInviteMAC(_ mac: Data, keys: InviteKeys, viewerPub: Data, inviteId: UUID) -> Bool {
        HMAC<SHA256>.isValidAuthenticationCode(
            mac,
            authenticating: inviteMACMessage(viewerPub: viewerPub, inviteId: inviteId),
            using: keys.macKey
        )
    }

    /// Seals the Viewer's chosen display name for the redeem call (`sealedName`).
    /// The name is padded to 256-byte buckets and bound to the invite id.
    public static func sealName(_ name: String, keys: InviteKeys, inviteId: UUID) throws -> Data {
        let padded = try pad(Data(name.utf8), bucket: nameBucketSize)
        return try ChaChaPoly.seal(padded, using: keys.nameKey, authenticating: bytes(of: inviteId)).combined
    }

    /// Opens a `sealedName` on the owner's device. Any failure throws `openFailed`.
    public static func openName(_ blob: Data, keys: InviteKeys, inviteId: UUID) throws -> String {
        guard let box = try? ChaChaPoly.SealedBox(combined: blob),
              let padded = try? ChaChaPoly.open(box, using: keys.nameKey, authenticating: bytes(of: inviteId)),
              let raw = unpad(padded, bucket: nameBucketSize),
              let name = String(data: raw, encoding: .utf8)
        else {
            throw ShareCryptoError.openFailed
        }
        return name
    }

    /// The four-digit check code both phones show before approval: the first
    /// four bytes of `SHA-256(label || viewerPub || inviteId)`, mod 10,000,
    /// zero-padded. It does not depend on the invite code.
    public static func checkCode(viewerPub: Data, inviteId: UUID) -> String {
        var input = checkCodeLabel
        input.append(viewerPub)
        input.append(bytes(of: inviteId))
        let digest = Array(SHA256.hash(data: input))
        let value = UInt32(digest[0]) << 24 | UInt32(digest[1]) << 16 | UInt32(digest[2]) << 8 | UInt32(digest[3])
        let digits = String(value % 10_000)
        return String(repeating: "0", count: 4 - digits.count) + digits
    }

    // MARK: - Internals

    /// `length (4, big-endian) || data || zeros`, rounded up to a multiple of `bucket`.
    static func pad(_ data: Data, bucket: Int) throws -> Data {
        guard data.count <= Int(UInt32.max) else { throw ShareCryptoError.plaintextTooLarge }
        let total = paddedByteCount(forPlaintextByteCount: data.count, bucket: bucket)
        var out = Data(capacity: total)
        out.append(bigEndianBytes(UInt32(data.count)))
        out.append(data)
        out.append(Data(count: total - out.count))
        return out
    }

    /// Accepts only the exact output of `pad`: right bucket multiple, a length
    /// that fits, and all-zero padding.
    static func unpad(_ padded: Data, bucket: Int) -> Data? {
        let bytes = [UInt8](padded)
        guard bytes.count >= lengthPrefixByteCount, bytes.count % bucket == 0 else { return nil }
        let length = Int(UInt32(bytes[0]) << 24 | UInt32(bytes[1]) << 16 | UInt32(bytes[2]) << 8 | UInt32(bytes[3]))
        guard bytes.count == paddedByteCount(forPlaintextByteCount: length, bucket: bucket) else { return nil }
        let end = lengthPrefixByteCount + length
        guard bytes[end...].allSatisfy({ $0 == 0 }) else { return nil }
        return Data(bytes[lengthPrefixByteCount..<end])
    }

    static func paddedByteCount(forPlaintextByteCount count: Int, bucket: Int) -> Int {
        let needed = count + lengthPrefixByteCount
        return (needed + bucket - 1) / bucket * bucket
    }

    static func snapshotAssociatedData(grantId: UUID, schemaVersion: UInt32) -> Data {
        bytes(of: grantId) + bigEndianBytes(schemaVersion)
    }

    static func pbkdf2SHA256(password: Data, salt: Data, iterations: UInt32, byteCount: Int) throws -> Data {
        let passwordBytes = [UInt8](password)
        let saltBytes = [UInt8](salt)
        var derived = [UInt8](repeating: 0, count: byteCount)
        let status = derived.withUnsafeMutableBufferPointer { out in
            passwordBytes.withUnsafeBufferPointer { pw in
                saltBytes.withUnsafeBufferPointer { saltBuffer in
                    pw.withMemoryRebound(to: CChar.self) { pwChars in
                        CCKeyDerivationPBKDF(
                            CCPBKDFAlgorithm(kCCPBKDF2),
                            pwChars.baseAddress, pwChars.count,
                            saltBuffer.baseAddress, saltBuffer.count,
                            CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                            iterations,
                            out.baseAddress, out.count
                        )
                    }
                }
            }
        }
        guard status == Int32(kCCSuccess) else { throw ShareCryptoError.keyDerivationFailed }
        return Data(derived)
    }

    private static func inviteMACMessage(viewerPub: Data, inviteId: UUID) -> Data {
        // inviteId is a fixed 16 bytes at the end, so the split is unambiguous.
        viewerPub + bytes(of: inviteId)
    }

    private static func grantKeyMACMessage(inviteId: UUID, grantId: UUID, wrappedKey: Data) -> Data {
        // Both ids are a fixed 16 bytes in front, so the split is unambiguous.
        bytes(of: inviteId) + bytes(of: grantId) + wrappedKey
    }

    private static func requireGrantKeySize(_ key: SymmetricKey) throws {
        guard key.bitCount == grantKeyByteCount * 8 else { throw ShareCryptoError.invalidGrantKey }
    }

    private static func bytes(of id: UUID) -> Data {
        withUnsafeBytes(of: id.uuid) { Data($0) }
    }

    private static func bigEndianBytes(_ value: UInt32) -> Data {
        withUnsafeBytes(of: value.bigEndian) { Data($0) }
    }
}

/// The three keys derived from an invite code and token: `macKey` for
/// `bindMac`, `nameKey` for `sealedName` and `grantKeyMacKey` for
/// `grantKeyMac`. Only `ShareCrypto.deriveInviteKeys` makes them.
public struct InviteKeys: Sendable {
    let macKey: SymmetricKey
    let nameKey: SymmetricKey
    let grantKeyMacKey: SymmetricKey
}

public enum ShareCryptoError: Error, Equatable, Sendable {
    /// A grant key is not 256 bits.
    case invalidGrantKey
    /// The plaintext does not fit the 4-byte length prefix.
    case plaintextTooLarge
    /// A snapshot or name did not open: wrong key, grant id, schema version or
    /// invite id, a changed byte, or bad padding. One case on purpose.
    case openFailed
    /// A wrapped grant key did not open: wrong recipient, changed bytes or wrong length.
    case unwrapFailed
    /// The invite token is shorter than 128 bits.
    case invalidInviteToken
    /// The invite code is empty after normalization.
    case invalidInviteCode
    /// CommonCrypto rejected the PBKDF2 call.
    case keyDerivationFailed
}

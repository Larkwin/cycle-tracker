@testable import CycleCore
import CryptoKit
import Foundation
import XCTest

/// Unit tests for `ShareCrypto` (tasks 4.4 and 7.4, Req 9.2 and 8.17). The numbered
/// property tests for sealing (Property 23) live in their own file.
final class ShareCryptoTests: XCTestCase {
    private let grantId = UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!
    private let otherGrantId = UUID(uuidString: "0E984725-C51C-4BF4-9960-E1C80E27ABA0")!
    private let schema: UInt32 = 1

    private let token = Data(0..<16)
    private let inviteId = UUID(uuidString: "00112233-4455-6677-8899-AABBCCDDEEFF")!
    private let viewerPub = Data(32..<64)
    /// Keeps PBKDF2 fast in tests. Production uses the 600,000 default.
    private let fastIterations: UInt32 = 1000

    // MARK: - Snapshot sealing

    func testOpenReturnsWhatWasSealed() throws {
        let key = ShareCrypto.makeGrantKey()
        for count in [0, 1, 4092, 4093, 10_000] {
            let plaintext = Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) })
            let blob = try ShareCrypto.seal(plaintext, schemaVersion: schema, grantKey: key, grantId: grantId)
            let opened = try ShareCrypto.open(blob, schemaVersion: schema, grantKey: key, grantId: grantId)
            XCTAssertEqual(opened, plaintext, "plaintext of \(count) bytes")
        }
    }

    func testPaddedSizeIsTheNext4KiBBucket() throws {
        let key = ShareCrypto.makeGrantKey()
        // The 4-byte length prefix is inside the padded plaintext.
        let cases: [(plaintext: Int, padded: Int)] = [
            (0, 4096), (1, 4096), (4092, 4096), (4093, 8192), (8188, 8192), (8189, 12_288),
        ]
        for (count, expected) in cases {
            let blob = try ShareCrypto.seal(Data(count: count), schemaVersion: schema, grantKey: key, grantId: grantId)
            let padded = blob.count - ShareCrypto.sealOverheadByteCount
            XCTAssertEqual(padded, expected, "plaintext of \(count) bytes")
            XCTAssertEqual(padded % ShareCrypto.snapshotBucketSize, 0)
        }
    }

    func testSealingTwiceGivesDifferentBlobs() throws {
        let key = ShareCrypto.makeGrantKey()
        let plaintext = Data("same snapshot".utf8)
        let first = try ShareCrypto.seal(plaintext, schemaVersion: schema, grantKey: key, grantId: grantId)
        let second = try ShareCrypto.seal(plaintext, schemaVersion: schema, grantKey: key, grantId: grantId)
        XCTAssertNotEqual(first, second, "each seal needs a fresh nonce")
    }

    func testOpenFailsWithAWrongKeyGrantIdOrSchema() throws {
        let key = ShareCrypto.makeGrantKey()
        let blob = try ShareCrypto.seal(Data("hello".utf8), schemaVersion: schema, grantKey: key, grantId: grantId)

        assertOpenFails(blob, schemaVersion: schema, key: ShareCrypto.makeGrantKey(), grantId: grantId, "wrong key")
        assertOpenFails(blob, schemaVersion: schema, key: key, grantId: otherGrantId, "wrong grant id")
        assertOpenFails(blob, schemaVersion: schema + 1, key: key, grantId: grantId, "wrong schema")
        assertOpenFails(blob, schemaVersion: schema, key: SymmetricKey(size: .bits128), grantId: grantId, "short key")
    }

    func testOpenFailsWhenAnyByteChangesOrTheBlobIsCut() throws {
        let key = ShareCrypto.makeGrantKey()
        let blob = try ShareCrypto.seal(Data("hello".utf8), schemaVersion: schema, grantKey: key, grantId: grantId)

        // Nonce, start and middle of the ciphertext, and the tag.
        for index in [0, 11, 12, 100, blob.count / 2, blob.count - 16, blob.count - 1] {
            let tampered = flipping(blob, at: index)
            assertOpenFails(tampered, schemaVersion: schema, key: key, grantId: grantId, "byte \(index) flipped")
        }
        assertOpenFails(blob.dropLast(), schemaVersion: schema, key: key, grantId: grantId, "last byte cut")
        assertOpenFails(Data(blob.prefix(20)), schemaVersion: schema, key: key, grantId: grantId, "shorter than nonce + tag")
        assertOpenFails(Data(), schemaVersion: schema, key: key, grantId: grantId, "empty blob")
    }

    func testSealRejectsAKeyThatIsNot256Bits() {
        XCTAssertThrowsError(
            try ShareCrypto.seal(Data(), schemaVersion: schema, grantKey: SymmetricKey(size: .bits128), grantId: grantId)
        ) { XCTAssertEqual($0 as? ShareCryptoError, .invalidGrantKey) }
    }

    func testUnpadAcceptsOnlyCanonicalPadding() throws {
        let bucket = ShareCrypto.snapshotBucketSize
        let padded = try ShareCrypto.pad(Data([1, 2, 3]), bucket: bucket)
        XCTAssertEqual(ShareCrypto.unpad(padded, bucket: bucket), Data([1, 2, 3]))

        var nonZeroPadding = padded
        nonZeroPadding[padded.count - 1] = 1
        XCTAssertNil(ShareCrypto.unpad(nonZeroPadding, bucket: bucket))

        XCTAssertNil(ShareCrypto.unpad(padded + Data(count: bucket), bucket: bucket), "extra bucket")
        XCTAssertNil(ShareCrypto.unpad(padded.dropLast(), bucket: bucket), "not a bucket multiple")

        var lengthTooLarge = padded
        lengthTooLarge[0] = 0xFF
        XCTAssertNil(ShareCrypto.unpad(lengthTooLarge, bucket: bucket))
    }

    func testCodableLayerRoundTripsAndFailsClosedOnTheWrongType() throws {
        struct Sample: Codable, Equatable { var name: String; var days: [Int] }
        struct Other: Codable { var unrelated: Bool }

        let key = ShareCrypto.makeGrantKey()
        let value = Sample(name: "Sam", days: [1, 2, 28])
        let blob = try ShareCrypto.seal(encoding: value, schemaVersion: schema, grantKey: key, grantId: grantId)

        let opened = try ShareCrypto.open(Sample.self, from: blob, schemaVersion: schema, grantKey: key, grantId: grantId)
        XCTAssertEqual(opened, value)
        XCTAssertThrowsError(
            try ShareCrypto.open(Other.self, from: blob, schemaVersion: schema, grantKey: key, grantId: grantId)
        ) { XCTAssertEqual($0 as? ShareCryptoError, .openFailed) }
        XCTAssertThrowsError(
            try ShareCrypto.open(Sample.self, from: blob, schemaVersion: schema, grantKey: key, grantId: otherGrantId)
        ) { XCTAssertEqual($0 as? ShareCryptoError, .openFailed) }
    }

    // MARK: - Grant key wrapping (HPKE)

    func testUnwrapReturnsTheWrappedGrantKey() throws {
        let viewer = Curve25519.KeyAgreement.PrivateKey()
        let grantKey = ShareCrypto.makeGrantKey()

        let wrapped = try ShareCrypto.wrapGrantKey(grantKey, to: viewer.publicKey)
        XCTAssertEqual(wrapped.count, 80, "32-byte encapsulated key + 32-byte key + 16-byte tag")

        let unwrapped = try ShareCrypto.unwrapGrantKey(wrapped, with: viewer)
        XCTAssertEqual(bytes(of: unwrapped), bytes(of: grantKey))

        // The unwrapped key opens what the owner sealed.
        let blob = try ShareCrypto.seal(Data("hi".utf8), schemaVersion: schema, grantKey: grantKey, grantId: grantId)
        XCTAssertEqual(
            try ShareCrypto.open(blob, schemaVersion: schema, grantKey: unwrapped, grantId: grantId),
            Data("hi".utf8)
        )
    }

    func testUnwrapFailsForTheWrongRecipientOrChangedBytes() throws {
        let viewer = Curve25519.KeyAgreement.PrivateKey()
        let wrapped = try ShareCrypto.wrapGrantKey(ShareCrypto.makeGrantKey(), to: viewer.publicKey)

        assertUnwrapFails(wrapped, with: Curve25519.KeyAgreement.PrivateKey(), "wrong recipient")
        for index in [0, 31, 32, 79] {
            assertUnwrapFails(flipping(wrapped, at: index), with: viewer, "byte \(index) flipped")
        }
        assertUnwrapFails(wrapped.dropLast(), with: viewer, "cut")
        assertUnwrapFails(Data(), with: viewer, "empty")
    }

    func testWrapRejectsAKeyThatIsNot256Bits() {
        let viewer = Curve25519.KeyAgreement.PrivateKey()
        XCTAssertThrowsError(try ShareCrypto.wrapGrantKey(SymmetricKey(size: .bits128), to: viewer.publicKey)) {
            XCTAssertEqual($0 as? ShareCryptoError, .invalidGrantKey)
        }
    }

    // MARK: - Invite MAC

    /// RFC 7914 section 11, first PBKDF2-HMAC-SHA256 vector.
    func testPBKDF2MatchesTheRFC7914Vector() throws {
        let derived = try ShareCrypto.pbkdf2SHA256(
            password: Data("passwd".utf8), salt: Data("salt".utf8), iterations: 1, byteCount: 64
        )
        XCTAssertEqual(
            hex(derived),
            "55ac046e56e3089fec1691c22544b605f94185216dde0465e68b9d57c20dacbc"
                + "49ca9cccf179b645991664b39d77ef317c71b845b1e30bd509112041d3a19783"
        )
    }

    /// Pins `HMAC(HKDF(PBKDF2(code, token)), viewerPub || inviteId)` against an
    /// independent Python implementation, so owner and Viewer apps on different
    /// versions keep agreeing.
    func testInviteMACMatchesTheReferenceVector() throws {
        let mac = try ShareCrypto.inviteMAC(
            token: token, code: "ABCD-EFGH", viewerPub: viewerPub, inviteId: inviteId, iterations: fastIterations
        )
        XCTAssertEqual(hex(mac), "eaf2c2de8200afa9c0703760ee64f27395aefc5028682c27f009763300c3cc47")
    }

    func testInviteMACVerifiesOnlyWithTheSameInputs() throws {
        let keys = try ShareCrypto.deriveInviteKeys(token: token, code: "ABCDEFGH", iterations: fastIterations)
        let mac = ShareCrypto.inviteMAC(keys: keys, viewerPub: viewerPub, inviteId: inviteId)
        XCTAssertTrue(ShareCrypto.verifyInviteMAC(mac, keys: keys, viewerPub: viewerPub, inviteId: inviteId))

        let otherToken = flipping(token, at: 0)
        let otherCodeKeys = try ShareCrypto.deriveInviteKeys(token: token, code: "ABCDEFGJ", iterations: fastIterations)
        let otherTokenKeys = try ShareCrypto.deriveInviteKeys(token: otherToken, code: "ABCDEFGH", iterations: fastIterations)
        let otherPub = Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation
        let otherInvite = UUID(uuidString: "00112233-4455-6677-8899-AABBCCDDEEF0")!

        let variants: [(String, Data, Bool)] = [
            ("different code", ShareCrypto.inviteMAC(keys: otherCodeKeys, viewerPub: viewerPub, inviteId: inviteId),
             ShareCrypto.verifyInviteMAC(mac, keys: otherCodeKeys, viewerPub: viewerPub, inviteId: inviteId)),
            ("different token", ShareCrypto.inviteMAC(keys: otherTokenKeys, viewerPub: viewerPub, inviteId: inviteId),
             ShareCrypto.verifyInviteMAC(mac, keys: otherTokenKeys, viewerPub: viewerPub, inviteId: inviteId)),
            ("different viewer key", ShareCrypto.inviteMAC(keys: keys, viewerPub: otherPub, inviteId: inviteId),
             ShareCrypto.verifyInviteMAC(mac, keys: keys, viewerPub: otherPub, inviteId: inviteId)),
            ("different invite id", ShareCrypto.inviteMAC(keys: keys, viewerPub: viewerPub, inviteId: otherInvite),
             ShareCrypto.verifyInviteMAC(mac, keys: keys, viewerPub: viewerPub, inviteId: otherInvite)),
        ]
        for (name, otherMAC, verifies) in variants {
            XCTAssertNotEqual(otherMAC, mac, name)
            XCTAssertFalse(verifies, name)
        }

        XCTAssertFalse(ShareCrypto.verifyInviteMAC(mac.dropLast(), keys: keys, viewerPub: viewerPub, inviteId: inviteId))
        XCTAssertFalse(ShareCrypto.verifyInviteMAC(Data(), keys: keys, viewerPub: viewerPub, inviteId: inviteId))
    }

    func testCodeIgnoresCaseSpacesAndHyphens() throws {
        let typed = try ShareCrypto.deriveInviteKeys(token: token, code: " abcd efgh\n", iterations: fastIterations)
        let shown = try ShareCrypto.deriveInviteKeys(token: token, code: "ABCD-EFGH", iterations: fastIterations)
        let mac = ShareCrypto.inviteMAC(keys: typed, viewerPub: viewerPub, inviteId: inviteId)
        XCTAssertTrue(ShareCrypto.verifyInviteMAC(mac, keys: shown, viewerPub: viewerPub, inviteId: inviteId))
    }

    func testDeriveRejectsAShortTokenOrAnEmptyCode() {
        XCTAssertThrowsError(try ShareCrypto.deriveInviteKeys(token: Data(0..<15), code: "ABCDEFGH", iterations: 1)) {
            XCTAssertEqual($0 as? ShareCryptoError, .invalidInviteToken)
        }
        XCTAssertThrowsError(try ShareCrypto.deriveInviteKeys(token: token, code: " - ", iterations: 1)) {
            XCTAssertEqual($0 as? ShareCryptoError, .invalidInviteCode)
        }
    }

    func testDefaultIterationsIs600000AndIsUsedByDefault() throws {
        XCTAssertEqual(ShareCrypto.defaultInviteIterations, 600_000)
        let byDefault = try ShareCrypto.inviteMAC(token: token, code: "ABCDEFGH", viewerPub: viewerPub, inviteId: inviteId)
        let explicitKeys = try ShareCrypto.deriveInviteKeys(token: token, code: "ABCDEFGH", iterations: 600_000)
        XCTAssertTrue(ShareCrypto.verifyInviteMAC(byDefault, keys: explicitKeys, viewerPub: viewerPub, inviteId: inviteId))
    }

    // MARK: - Sealed display name

    func testSealedNameOpensOnlyWithTheSameCodeTokenAndInvite() throws {
        let keys = try ShareCrypto.deriveInviteKeys(token: token, code: "ABCDEFGH", iterations: fastIterations)
        let name = "Søren 🌙"
        let sealed = try ShareCrypto.sealName(name, keys: keys, inviteId: inviteId)
        XCTAssertEqual(try ShareCrypto.openName(sealed, keys: keys, inviteId: inviteId), name)

        let wrongCode = try ShareCrypto.deriveInviteKeys(token: token, code: "ABCDEFGJ", iterations: fastIterations)
        let otherInvite = UUID(uuidString: "00112233-4455-6677-8899-AABBCCDDEEF0")!
        let cases: [(String, Data, InviteKeys, UUID)] = [
            ("wrong code", sealed, wrongCode, inviteId),
            ("wrong invite", sealed, keys, otherInvite),
            ("tampered", flipping(sealed, at: 20), keys, inviteId),
        ]
        for (label, blob, openKeys, id) in cases {
            XCTAssertThrowsError(try ShareCrypto.openName(blob, keys: openKeys, inviteId: id), label) {
                XCTAssertEqual($0 as? ShareCryptoError, .openFailed)
            }
        }
    }

    func testSealedNamesHideTheirLength() throws {
        let keys = try ShareCrypto.deriveInviteKeys(token: token, code: "ABCDEFGH", iterations: fastIterations)
        let short = try ShareCrypto.sealName("A", keys: keys, inviteId: inviteId)
        let long = try ShareCrypto.sealName(String(repeating: "x", count: 200), keys: keys, inviteId: inviteId)
        XCTAssertEqual(short.count, ShareCrypto.nameBucketSize + ShareCrypto.sealOverheadByteCount)
        XCTAssertEqual(long.count, short.count)
    }

    // MARK: - Redeem key

    /// Pins `HKDF-SHA256(token, salt: empty, info: inviteRedeem.v1)` and its
    /// SHA-256 against an independent Python implementation. The service test
    /// harness derives the same key with Node's `hkdfSync`.
    func testRedeemKeyAndHashMatchTheReferenceVectors() throws {
        let key = try ShareCrypto.redeemKey(token: token)
        XCTAssertEqual(key.count, 32)
        XCTAssertEqual(hex(key), "becdc797463fd572491b1b5d12c93ae9a28e0615b78d28902a9a13df591025ff")
        XCTAssertEqual(
            hex(ShareCrypto.redeemHash(key)),
            "5ea28075c26380e8d63baf66269a80f433517c08baa343de7c2624f2185cdc88"
        )
    }

    func testRedeemKeyIsNotTheTokenAndDependsOnIt() throws {
        let key = try ShareCrypto.redeemKey(token: token)
        XCTAssertNotEqual(key, token)
        XCTAssertNotEqual(try ShareCrypto.redeemKey(token: flipping(token, at: 15)), key)
        XCTAssertNotEqual(ShareCrypto.redeemHash(key), key)
    }

    func testRedeemKeyRejectsAShortToken() throws {
        XCTAssertThrowsError(try ShareCrypto.redeemKey(token: Data(0..<15))) {
            XCTAssertEqual($0 as? ShareCryptoError, .invalidInviteToken)
        }
        XCTAssertThrowsError(try ShareCrypto.redeemKey(token: Data())) {
            XCTAssertEqual($0 as? ShareCryptoError, .invalidInviteToken)
        }
        XCTAssertNoThrow(try ShareCrypto.redeemKey(token: Data(0..<32)), "longer tokens are fine")
    }

    // MARK: - Grant key MAC

    private let grantKeyMacGrantId = UUID(uuidString: "FFEEDDCC-BBAA-9988-7766-554433221100")!
    /// Stands in for the 80-byte output of `wrapGrantKey`.
    private let wrappedKey = Data(64..<144)

    /// Pins `HMAC(HKDF(PBKDF2(code, token), info: grantKeyMAC.v1), inviteId || grantId || wrappedKey)`
    /// against an independent Python implementation.
    func testGrantKeyMacMatchesTheReferenceVector() throws {
        XCTAssertEqual(wrappedKey.count, 80)
        let keys = try ShareCrypto.deriveInviteKeys(token: token, code: "ABCD-EFGH", iterations: fastIterations)
        let mac = ShareCrypto.grantKeyMac(keys: keys, inviteId: inviteId, grantId: grantKeyMacGrantId, wrappedKey: wrappedKey)
        XCTAssertEqual(hex(mac), "3a94ad2eb1eb11923b60ee2ec33122f6e6b20ed30cb1c4783ebbcfb9a5373c32")
    }

    func testGrantKeyMacUsesItsOwnKey() throws {
        let keys = try ShareCrypto.deriveInviteKeys(token: token, code: "ABCDEFGH", iterations: fastIterations)
        let message = withUnsafeBytes(of: inviteId.uuid) { Data($0) }
            + withUnsafeBytes(of: grantKeyMacGrantId.uuid) { Data($0) }
            + wrappedKey
        let mac = ShareCrypto.grantKeyMac(keys: keys, inviteId: inviteId, grantId: grantKeyMacGrantId, wrappedKey: wrappedKey)
        let underMACKey = Data(HMAC<SHA256>.authenticationCode(for: message, using: keys.macKey))
        let underNameKey = Data(HMAC<SHA256>.authenticationCode(for: message, using: keys.nameKey))
        XCTAssertNotEqual(mac, underMACKey)
        XCTAssertNotEqual(mac, underNameKey)
        XCTAssertNotEqual(bytes(of: keys.grantKeyMacKey), bytes(of: keys.macKey))
        XCTAssertNotEqual(bytes(of: keys.grantKeyMacKey), bytes(of: keys.nameKey))
    }

    func testGrantKeyMacVerifiesWithARealWrappedKey() throws {
        let keys = try ShareCrypto.deriveInviteKeys(token: token, code: "ABCDEFGH", iterations: fastIterations)
        let viewer = Curve25519.KeyAgreement.PrivateKey()
        let wrapped = try ShareCrypto.wrapGrantKey(ShareCrypto.makeGrantKey(), to: viewer.publicKey)
        let grantId = UUID()
        let mac = ShareCrypto.grantKeyMac(keys: keys, inviteId: inviteId, grantId: grantId, wrappedKey: wrapped)
        XCTAssertTrue(ShareCrypto.verifyGrantKeyMac(mac, keys: keys, inviteId: inviteId, grantId: grantId, wrappedKey: wrapped))
    }

    func testGrantKeyMacFailsForAnyChangedInput() throws {
        let keys = try ShareCrypto.deriveInviteKeys(token: token, code: "ABCDEFGH", iterations: fastIterations)
        let grantId = grantKeyMacGrantId
        let mac = ShareCrypto.grantKeyMac(keys: keys, inviteId: inviteId, grantId: grantId, wrappedKey: wrappedKey)
        XCTAssertTrue(ShareCrypto.verifyGrantKeyMac(mac, keys: keys, inviteId: inviteId, grantId: grantId, wrappedKey: wrappedKey))

        let otherCodeKeys = try ShareCrypto.deriveInviteKeys(token: token, code: "ABCDEFGJ", iterations: fastIterations)
        let otherTokenKeys = try ShareCrypto.deriveInviteKeys(token: flipping(token, at: 0), code: "ABCDEFGH", iterations: fastIterations)
        let otherInvite = UUID(uuidString: "00112233-4455-6677-8899-AABBCCDDEEF0")!
        let otherGrant = UUID(uuidString: "FFEEDDCC-BBAA-9988-7766-554433221101")!

        let variants: [(String, InviteKeys, UUID, UUID, Data)] = [
            ("different code", otherCodeKeys, inviteId, grantId, wrappedKey),
            ("different token", otherTokenKeys, inviteId, grantId, wrappedKey),
            ("different invite id", keys, otherInvite, grantId, wrappedKey),
            ("different grant id", keys, inviteId, otherGrant, wrappedKey),
            ("first wrapped byte changed", keys, inviteId, grantId, flipping(wrappedKey, at: 0)),
            ("last wrapped byte changed", keys, inviteId, grantId, flipping(wrappedKey, at: 79)),
            ("wrapped key cut", keys, inviteId, grantId, wrappedKey.dropLast()),
            ("wrapped key extended", keys, inviteId, grantId, wrappedKey + Data([0])),
        ]
        for (name, variantKeys, variantInvite, variantGrant, variantWrapped) in variants {
            let otherMAC = ShareCrypto.grantKeyMac(
                keys: variantKeys, inviteId: variantInvite, grantId: variantGrant, wrappedKey: variantWrapped
            )
            XCTAssertNotEqual(otherMAC, mac, name)
            XCTAssertFalse(
                ShareCrypto.verifyGrantKeyMac(
                    mac, keys: variantKeys, inviteId: variantInvite, grantId: variantGrant, wrappedKey: variantWrapped
                ),
                name
            )
        }

        // The ids are not interchangeable.
        XCTAssertFalse(ShareCrypto.verifyGrantKeyMac(mac, keys: keys, inviteId: grantId, grantId: inviteId, wrappedKey: wrappedKey))
        // A changed, cut or empty MAC fails.
        XCTAssertFalse(ShareCrypto.verifyGrantKeyMac(flipping(mac, at: 31), keys: keys, inviteId: inviteId, grantId: grantId, wrappedKey: wrappedKey))
        XCTAssertFalse(ShareCrypto.verifyGrantKeyMac(mac.dropLast(), keys: keys, inviteId: inviteId, grantId: grantId, wrappedKey: wrappedKey))
        XCTAssertFalse(ShareCrypto.verifyGrantKeyMac(Data(), keys: keys, inviteId: inviteId, grantId: grantId, wrappedKey: wrappedKey))
        // bindMac does not pass as grantKeyMac.
        let bindMac = ShareCrypto.inviteMAC(keys: keys, viewerPub: viewerPub, inviteId: inviteId)
        XCTAssertFalse(ShareCrypto.verifyGrantKeyMac(bindMac, keys: keys, inviteId: inviteId, grantId: grantId, wrappedKey: wrappedKey))
    }

    // MARK: - Check code

    func testCheckCodeMatchesTheReferenceVector() {
        XCTAssertEqual(ShareCrypto.checkCode(viewerPub: viewerPub, inviteId: inviteId), "3207")
    }

    func testCheckCodeIsFourDigitsAndDependsOnKeyAndInvite() {
        let otherInvite = UUID(uuidString: "00112233-4455-6677-8899-AABBCCDDEEF0")!
        let base = ShareCrypto.checkCode(viewerPub: viewerPub, inviteId: inviteId)
        XCTAssertNotEqual(ShareCrypto.checkCode(viewerPub: Data(repeating: 7, count: 32), inviteId: inviteId), base)
        XCTAssertNotEqual(ShareCrypto.checkCode(viewerPub: viewerPub, inviteId: otherInvite), base)

        for _ in 0..<50 {
            let pub = Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation
            let code = ShareCrypto.checkCode(viewerPub: pub, inviteId: UUID())
            XCTAssertEqual(code.count, 4)
            XCTAssertTrue(code.allSatisfy(\.isASCII) && code.allSatisfy(\.isNumber), code)
        }
    }

    // MARK: - Helpers

    private func assertOpenFails(
        _ blob: Data, schemaVersion: UInt32, key: SymmetricKey, grantId: UUID, _ message: String,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertThrowsError(
            try ShareCrypto.open(blob, schemaVersion: schemaVersion, grantKey: key, grantId: grantId),
            message, file: file, line: line
        ) { XCTAssertEqual($0 as? ShareCryptoError, .openFailed, message, file: file, line: line) }
    }

    private func assertUnwrapFails(
        _ wrapped: Data, with key: Curve25519.KeyAgreement.PrivateKey, _ message: String,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertThrowsError(try ShareCrypto.unwrapGrantKey(wrapped, with: key), message, file: file, line: line) {
            XCTAssertEqual($0 as? ShareCryptoError, .unwrapFailed, message, file: file, line: line)
        }
    }

    /// A copy of `data` with the byte at `offset` (from the start) changed.
    private func flipping(_ data: Data, at offset: Int) -> Data {
        var bytes = [UInt8](data)
        bytes[offset] ^= 0x01
        return Data(bytes)
    }

    private func bytes(of key: SymmetricKey) -> Data {
        key.withUnsafeBytes { Data($0) }
    }

    private func hex(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }
}

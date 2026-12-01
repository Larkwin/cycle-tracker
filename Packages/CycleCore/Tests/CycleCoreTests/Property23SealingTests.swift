// Feature: we-want-to-build-an, Property 23: Sealing round-trips and fails closed
// Validates: Requirements 9.2
//
// design.md, "Correctness Properties" and "Sharing and encryption";
// docs/sharing-protocol.md, "Grant key wrap", "Padding" and "Snapshots";
// task 4.5. ShareCryptoTests has the reference vectors and scripted cases.
// This test seals random bytes and random snapshots with random keys and ids,
// then opens them with the right inputs and with each input changed.

import CryptoKit
import CycleCore
import Foundation
import SwiftCheck
import XCTest

final class Property23SealingTests: XCTestCase {
    /// design.md, "Property-based tests" asks for at least 100 iterations.
    /// This runs 500, like the other sharing properties.
    private let arguments = CheckerArguments(maxAllowableSuccessfulTests: 500)

    func testSealingRoundTripsAndFailsClosed() {
        property("a blob opens only with the key, grant id and schema it was sealed with, and a wrapped key only for its Viewer", arguments: arguments)
            <- forAllNoShrink(SealScenario.arbitrary) { scenario in
                let problems = SealRun.problems(scenario)
                let result = problems.first.map { TestResult.failed("\($0)\n\(scenario)") } ?? TestResult.succeeded
                // Floors about half the lowest rate six runs of 500 reached
                // (shown after each line).
                return result
                    .cover(scenario.plaintext.isEmpty, percentage: 1, label: "the plaintext was empty") // 3–6%
                    .cover((scenario.plaintext.count + 4) % ShareCrypto.snapshotBucketSize == 0, percentage: 3, label: "the plaintext exactly filled its buckets") // 7–10%
                    .cover(scenario.plaintext.count + 4 > ShareCrypto.snapshotBucketSize, percentage: 27, label: "the plaintext needed two buckets or more") // 55–64%
            }
    }
}

// MARK: - Generator

private struct SealScenario: CustomStringConvertible {
    var plaintext: Data
    var schema: UInt32
    var key: SymmetricKey
    var otherKey: SymmetricKey
    var grantId: UUID
    var otherGrantId: UUID
    /// Where to change a byte of the blob, taken modulo its length.
    var flipAt: Int
    /// The bits to flip there, never zero.
    var flipMask: UInt8
    var snapshot: ViewerSnapshot
    var viewer: Curve25519.KeyAgreement.PrivateKey
    var otherViewer: Curve25519.KeyAgreement.PrivateKey

    var description: String {
        "plaintext \(plaintext.count) bytes, schema \(schema), flip 0x\(String(flipMask, radix: 16)) at \(flipAt), "
            + "grant \(grantId) / other \(otherGrantId)"
    }

    /// Lengths around the 4 KiB bucket edges (the length prefix takes 4
    /// bytes), or anything up to three buckets.
    private static var length: Gen<Int> {
        Gen<Int>.frequency([
            (2, Gen<Int>.fromElements(of: [0, 1, 4091, 4092, 4093, 8187, 8188, 8189])),
            (3, Gen<Int>.choose((0, 3 * 4096))),
        ])
    }

    private static var schema: Gen<UInt32> {
        Gen<UInt32>.frequency([
            (3, Gen<UInt32>.fromElements(of: [1, 2])),
            (1, Gen<UInt32>.fromElements(of: [0, 3, UInt32.max])),
        ])
    }

    private static var privateKey: Gen<Curve25519.KeyAgreement.PrivateKey> {
        // Every 32 bytes is a valid X25519 private key.
        IDGen.bytes(32).map { try! Curve25519.KeyAgreement.PrivateKey(rawRepresentation: $0) }
    }

    static var arbitrary: Gen<SealScenario> {
        let snapshot = Gen<(DayLog, Set<ShareCategory>, Int)>.zip(DayLog.arbitrary, DayLog.grant, Gen<Int>.choose((0, 1_000)))
            .map { log, grant, seq in log.projection(grant, seq: UInt64(seq)) }
        let keys = Gen<(SymmetricKey, SymmetricKey)>.zip(IDGen.symmetricKey, IDGen.symmetricKey)
            .suchThat { !SealRun.same($0.0, $0.1) }
        let ids = Gen<(UUID, UUID)>.zip(IDGen.uuid, IDGen.uuid).suchThat { $0.0 != $0.1 }
        let viewers = Gen<(Curve25519.KeyAgreement.PrivateKey, Curve25519.KeyAgreement.PrivateKey)>
            .zip(privateKey, privateKey).suchThat { $0.0.publicKey.rawRepresentation != $0.1.publicKey.rawRepresentation }
        let plaintext = length.flatMap { IDGen.bytes($0) }
        return Gen<(Data, UInt32, (SymmetricKey, SymmetricKey), (UUID, UUID), Int, UInt8, ViewerSnapshot,
                    (Curve25519.KeyAgreement.PrivateKey, Curve25519.KeyAgreement.PrivateKey))>
            .zip(plaintext, schema, keys, ids, Gen<Int>.choose((0, Int(Int32.max))),
                 Gen<UInt8>.choose((1, 255)), snapshot, viewers)
            .map { plaintext, schema, keys, ids, flipAt, flipMask, snapshot, viewers in
                SealScenario(plaintext: plaintext, schema: schema, key: keys.0, otherKey: keys.1, grantId: ids.0,
                             otherGrantId: ids.1, flipAt: flipAt, flipMask: flipMask, snapshot: snapshot,
                             viewer: viewers.0, otherViewer: viewers.1)
            }
    }
}

// MARK: - Checks

private enum SealRun {
    static func same(_ a: SymmetricKey, _ b: SymmetricKey) -> Bool {
        a.withUnsafeBytes { Data($0) } == b.withUnsafeBytes { Data($0) }
    }

    /// Whether `body` throws exactly `expected`. A different error, or none,
    /// means the call did not fail closed in the one way it promises.
    static func throwsExactly(_ expected: ShareCryptoError, _ body: () throws -> Any) -> Bool {
        do {
            _ = try body()
            return false
        } catch let error as ShareCryptoError {
            return error == expected
        } catch {
            return false
        }
    }

    static func problems(_ s: SealScenario) -> [String] {
        var problems: [String] = []
        do {
            // Bytes: round trip and size.
            let blob = try ShareCrypto.seal(s.plaintext, schemaVersion: s.schema, grantKey: s.key, grantId: s.grantId)
            let opened = try ShareCrypto.open(blob, schemaVersion: s.schema, grantKey: s.key, grantId: s.grantId)
            if opened != s.plaintext { problems.append("the blob opened to different bytes") }
            let bucket = ShareCrypto.snapshotBucketSize
            let expectedSize = 12 + (s.plaintext.count + 4 + bucket - 1) / bucket * bucket + 16
            if blob.count != expectedSize { problems.append("the blob is \(blob.count) bytes, not \(expectedSize)") }

            // Bytes: every changed input fails, with the one error.
            var flipped = blob
            let index = s.flipAt % blob.count
            flipped[flipped.startIndex + index] ^= s.flipMask
            let otherSchema = s.schema == UInt32.max ? 0 : s.schema + 1
            let attempts: [(String, () throws -> Any)] = [
                ("another key", { try ShareCrypto.open(blob, schemaVersion: s.schema, grantKey: s.otherKey, grantId: s.grantId) }),
                ("another grant id", { try ShareCrypto.open(blob, schemaVersion: s.schema, grantKey: s.key, grantId: s.otherGrantId) }),
                ("another schema", { try ShareCrypto.open(blob, schemaVersion: otherSchema, grantKey: s.key, grantId: s.grantId) }),
                ("byte \(index) changed", { try ShareCrypto.open(flipped, schemaVersion: s.schema, grantKey: s.key, grantId: s.grantId) }),
                ("the last byte cut off", { try ShareCrypto.open(blob.dropLast(), schemaVersion: s.schema, grantKey: s.key, grantId: s.grantId) }),
                ("no bytes", { try ShareCrypto.open(Data(), schemaVersion: s.schema, grantKey: s.key, grantId: s.grantId) }),
            ]
            for (change, attempt) in attempts where !throwsExactly(.openFailed, attempt) {
                problems.append("opening with \(change) did not fail with openFailed")
            }

            // Snapshots: round trip, and another grant id fails.
            let sealed = try ShareCrypto.seal(s.snapshot, grantKey: s.key, grantId: s.grantId)
            if try ShareCrypto.open(sealed, grantKey: s.key, grantId: s.grantId) != s.snapshot {
                problems.append("the snapshot opened to a different value")
            }
            if !throwsExactly(.openFailed, { try ShareCrypto.open(sealed, grantKey: s.key, grantId: s.otherGrantId) }) {
                problems.append("the snapshot opened under another grant id")
            }

            // Grant key wrap: round trip for the Viewer, nobody else, no changed byte.
            let wrapped = try ShareCrypto.wrapGrantKey(s.key, to: s.viewer.publicKey)
            if !same(try ShareCrypto.unwrapGrantKey(wrapped, with: s.viewer), s.key) {
                problems.append("the Viewer unwrapped a different grant key")
            }
            var changedWrap = wrapped
            changedWrap[changedWrap.startIndex + s.flipAt % wrapped.count] ^= s.flipMask
            for (change, attempt) in [
                ("another Viewer's key", { try ShareCrypto.unwrapGrantKey(wrapped, with: s.otherViewer) }),
                ("a changed byte", { try ShareCrypto.unwrapGrantKey(changedWrap, with: s.viewer) }),
                ("the last byte cut off", { try ShareCrypto.unwrapGrantKey(wrapped.dropLast(), with: s.viewer) }),
            ] as [(String, () throws -> Any)] where !throwsExactly(.unwrapFailed, attempt) {
                problems.append("unwrapping with \(change) did not fail with unwrapFailed")
            }
        } catch {
            problems.append("a call that should succeed threw \(error)")
        }
        return problems
    }
}

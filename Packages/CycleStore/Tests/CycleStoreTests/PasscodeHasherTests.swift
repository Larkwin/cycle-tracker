@testable import CycleStore
import Foundation
import XCTest

final class PasscodeHasherTests: XCTestCase {
    private let hasher = PasscodeHasher(iterations: 1_000)

    /// PBKDF2-HMAC-SHA256 with P = "passwd", S = "salt", c = 1 (RFC 7914,
    /// section 11), first 32 bytes.
    func testDerivationMatchesTheKnownVector() throws {
        let derived = try PasscodeHasher.derive("passwd", salt: Data("salt".utf8), iterations: 1)
        XCTAssertEqual(derived.map { String(format: "%02x", $0) }.joined(),
                       "55ac046e56e3089fec1691c22544b605f94185216dde0465e68b9d57c20dacbc")
    }

    func testARecordMatchesOnlyItsPasscodeAndRoundTrips() throws {
        let record = try hasher.makeRecord(for: "2468")
        XCTAssertTrue(try hasher.matches("2468", record))
        XCTAssertFalse(try hasher.matches("2469", record))
        XCTAssertFalse(try hasher.matches("24680", record))

        let encoded = record.encoded
        XCTAssertEqual(encoded.count, 53)
        XCTAssertEqual(PasscodeRecord(encoded: encoded), record)
        XCTAssertNil(encoded.range(of: Data("2468".utf8)))
        XCTAssertFalse(String(describing: record).contains(record.hash.base64EncodedString()))
    }

    func testEachRecordHasItsOwnSalt() throws {
        let first = try hasher.makeRecord(for: "2468")
        let second = try hasher.makeRecord(for: "2468")
        XCTAssertNotEqual(first.salt, second.salt)
        XCTAssertNotEqual(first.hash, second.hash)
    }

    /// Checking uses the count stored in the record, so the default can change.
    func testCheckingUsesTheStoredIterationCount() throws {
        let record = try hasher.makeRecord(for: "2468")
        XCTAssertEqual(record.iterations, 1_000)
        XCTAssertTrue(try PasscodeHasher(iterations: 5_000).matches("2468", record))
    }

    func testMalformedRecordsAreRejected() throws {
        let encoded = try hasher.makeRecord(for: "2468").encoded
        XCTAssertNil(PasscodeRecord(encoded: encoded.dropLast()))
        XCTAssertNil(PasscodeRecord(encoded: Data([2]) + encoded.dropFirst()))
        XCTAssertNil(PasscodeRecord(encoded: Data()))
    }

    /// The same characters typed as one code point or as a base and a
    /// combining mark give the same passcode.
    func testCanonicallyEquivalentPasscodesMatch() throws {
        let record = try hasher.makeRecord(for: "caf\u{E9}1")
        XCTAssertTrue(try hasher.matches("cafe\u{301}1", record))
    }

    func testMinimumLength() {
        XCTAssertFalse(PasscodeHasher.isAcceptable("123"))
        XCTAssertTrue(PasscodeHasher.isAcceptable("1234"))
    }

    func testDefaultIterationCountIsStrong() {
        XCTAssertGreaterThanOrEqual(PasscodeHasher().iterations, 600_000)
    }
}

import CommonCrypto
import Foundation
import Security

// The app lock passcode is never stored. Only a PBKDF2-HMAC-SHA256 hash of it
// is, with a random salt, under `SecretAccount.passcodeHash` (design.md,
// "LogStore and view models", `AppLock`).
//
// CycleCore has its own PBKDF2 helper for invite codes, but it is internal to
// that package, so this file has a small copy over CommonCrypto.

/// The stored form of a passcode: salt, iteration count and derived key.
///
/// Encoded as 53 raw bytes: a version byte (1), the iteration count as a
/// big-endian `UInt32`, the 16-byte salt and the 32-byte derived key. The
/// iteration count is part of the record, so a later version can raise the
/// default and still check passcodes set under the old one.
public struct PasscodeRecord: Sendable, Equatable {
    static let version: UInt8 = 1
    static let saltByteCount = 16
    static let hashByteCount = 32
    static let encodedByteCount = 1 + 4 + saltByteCount + hashByteCount

    public let iterations: UInt32
    let salt: Data
    let hash: Data

    init(iterations: UInt32, salt: Data, hash: Data) {
        self.iterations = iterations
        self.salt = salt
        self.hash = hash
    }

    /// nil unless `data` is a well-formed record of the current version.
    init?(encoded data: Data) {
        let bytes = [UInt8](data)
        guard bytes.count == Self.encodedByteCount, bytes[0] == Self.version else { return nil }
        let iterations = bytes[1...4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        guard iterations > 0 else { return nil }
        let saltEnd = 5 + Self.saltByteCount
        self.init(iterations: iterations, salt: Data(bytes[5..<saltEnd]), hash: Data(bytes[saltEnd...]))
    }

    var encoded: Data {
        var data = Data([Self.version])
        withUnsafeBytes(of: iterations.bigEndian) { data.append(contentsOf: $0) }
        data.append(salt)
        data.append(hash)
        return data
    }
}

extension PasscodeRecord: CustomStringConvertible, CustomDebugStringConvertible {
    /// Never prints the salt or hash.
    public var description: String { "PasscodeRecord(iterations: \(iterations), redacted)" }
    public var debugDescription: String { description }
}

/// Hashes and checks app lock passcodes.
public struct PasscodeHasher: Sendable, Equatable {
    /// PBKDF2-HMAC-SHA256 iterations for new passcodes. 600,000 follows the
    /// OWASP guidance for this PRF and matches the invite code (design.md,
    /// "Residual risk"). It takes a fraction of a second on a recent iPhone,
    /// so `AppLock` runs it off the main actor.
    public static let defaultIterations: UInt32 = 600_000

    /// The fewest characters a passcode may have.
    public static let minimumLength = 4

    public let iterations: UInt32

    /// - Parameter iterations: for new passcodes. Tests pass a small number to
    ///   stay fast. Checking always uses the count stored in the record.
    public init(iterations: UInt32 = PasscodeHasher.defaultIterations) {
        precondition(iterations > 0, "PBKDF2 needs at least one iteration")
        self.iterations = iterations
    }

    /// Whether `passcode` is long enough to be set.
    public static func isAcceptable(_ passcode: String) -> Bool {
        passcode.count >= minimumLength
    }

    /// A record for `passcode` with a new random salt.
    public func makeRecord(for passcode: String) throws -> PasscodeRecord {
        let salt = try Self.randomBytes(PasscodeRecord.saltByteCount)
        let hash = try Self.derive(passcode, salt: salt, iterations: iterations)
        return PasscodeRecord(iterations: iterations, salt: salt, hash: hash)
    }

    /// Whether `passcode` matches `record`. The comparison takes the same time
    /// wherever the first differing byte is.
    public func matches(_ passcode: String, _ record: PasscodeRecord) throws -> Bool {
        let candidate = try Self.derive(passcode, salt: record.salt, iterations: record.iterations)
        return Self.constantTimeEqual(candidate, record.hash)
    }

    /// The passcode in Unicode canonical composition, so that the same
    /// characters typed two ways give the same bytes.
    static func passwordBytes(_ passcode: String) -> Data {
        Data(passcode.precomposedStringWithCanonicalMapping.utf8)
    }

    static func derive(_ passcode: String, salt: Data, iterations: UInt32) throws -> Data {
        let password = [UInt8](passwordBytes(passcode))
        let saltBytes = [UInt8](salt)
        var derived = [UInt8](repeating: 0, count: PasscodeRecord.hashByteCount)
        let status = derived.withUnsafeMutableBufferPointer { out in
            password.withUnsafeBufferPointer { pw in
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
        guard status == Int32(kCCSuccess) else { throw AppLockError.keyDerivationFailed }
        return Data(derived)
    }

    static func constantTimeEqual(_ lhs: Data, _ rhs: Data) -> Bool {
        guard lhs.count == rhs.count else { return false }
        var difference: UInt8 = 0
        for (a, b) in zip(lhs, rhs) {
            difference |= a ^ b
        }
        return difference == 0
    }

    static func randomBytes(_ count: Int) throws -> Data {
        var bytes = Data(count: count)
        let status = bytes.withUnsafeMutableBytes { buffer in
            SecRandomCopyBytes(kSecRandomDefault, buffer.count, buffer.baseAddress!)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        return bytes
    }
}

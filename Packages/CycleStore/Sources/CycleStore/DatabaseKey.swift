import Foundation
import Security

/// The 256-bit SQLCipher key of the app database.
///
/// It lives only in the `SecretStore` under `SecretAccount.databaseKey`.
/// Destroying it makes the whole database unreadable at once, which is what
/// delete everything relies on (Req 9.7).
public struct DatabaseKey: Sendable, Equatable {
    public static let byteCount = 32

    let bytes: Data

    /// nil unless `bytes` is exactly 32 bytes.
    public init?(bytes: Data) {
        guard bytes.count == Self.byteCount else { return nil }
        self.bytes = bytes
    }

    /// A new key from the system's secure random generator.
    public static func random() throws -> DatabaseKey {
        var bytes = Data(count: byteCount)
        let status = bytes.withUnsafeMutableBytes { buffer in
            SecRandomCopyBytes(kSecRandomDefault, buffer.count, buffer.baseAddress!)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        return DatabaseKey(bytes: bytes)!
    }

    /// The key in SQLCipher's raw-key form, `x'<64 hex digits>'`.
    ///
    /// SQLCipher uses a raw key as it is and skips its PBKDF2 step. A random
    /// 256-bit key needs no stretching, and PBKDF2 would otherwise run every
    /// time a connection opens.
    var sqlCipherPassphrase: Data {
        let hex = bytes.map { String(format: "%02x", $0) }.joined()
        return Data("x'\(hex)'".utf8)
    }
}

extension DatabaseKey: CustomStringConvertible, CustomDebugStringConvertible {
    /// Never prints the key bytes, so a key cannot end up in a log or a test
    /// failure message.
    public var description: String { "DatabaseKey(redacted)" }
    public var debugDescription: String { description }
}

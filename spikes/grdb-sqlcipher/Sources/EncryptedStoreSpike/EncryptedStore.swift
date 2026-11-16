import Foundation
import GRDB
import Security

/// A 256-bit SQLCipher file key.
///
/// In the app this key lives in the Keychain with a `ThisDeviceOnly`
/// accessibility class. Deleting it makes the database unreadable.
public struct DatabaseKey: Sendable, Equatable {
    public let bytes: Data

    public init(bytes: Data) {
        precondition(bytes.count == 32, "SQLCipher raw keys are 32 bytes")
        self.bytes = bytes
    }

    public static func random() -> DatabaseKey {
        var bytes = Data(count: 32)
        let status = bytes.withUnsafeMutableBytes { buffer in
            SecRandomCopyBytes(kSecRandomDefault, buffer.count, buffer.baseAddress!)
        }
        precondition(status == errSecSuccess, "SecRandomCopyBytes failed: \(status)")
        return DatabaseKey(bytes: bytes)
    }

    /// The key in SQLCipher's raw-key form, `x'<64 hex digits>'`.
    ///
    /// SQLCipher uses a raw key as it is and skips its PBKDF2 step. A random
    /// 256-bit key needs no stretching, and PBKDF2 would otherwise run on
    /// every connection open.
    var rawKeyLiteral: Data {
        let hex = bytes.map { String(format: "%02x", $0) }.joined()
        return Data("x'\(hex)'".utf8)
    }
}

public enum EncryptedStore {
    /// Opens (or creates) a SQLCipher database at `path`.
    ///
    /// Pass `nil` to open without a key, which is how the app would behave
    /// after the key has been destroyed.
    public static func open(at path: String, key: DatabaseKey?) throws -> DatabasePool {
        var config = Configuration()
        if let key {
            // Runs for every connection the pool opens (writer and readers).
            config.prepareDatabase { db in
                try db.usePassphrase(key.rawKeyLiteral)
            }
        }
        return try DatabasePool(path: path, configuration: config)
    }
}

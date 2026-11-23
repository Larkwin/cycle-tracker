import CryptoKit
import Foundation

// The account's identity keys and request signing (task 7.3; design.md,
// "Sharing and encryption" and "Request signing").
//
// An account is two key pairs on the phone, nothing more: an Ed25519 key that
// signs every request, and an X25519 key that grant keys are wrapped to. There
// are no sessions, no login and no push tokens. The service knows an account
// by `base64url(SHA-256(signingPub))`, which it derives from `X-Key`.
//
// Both private keys live in the app's `SecretStore` as their CryptoKit
// `rawRepresentation`, under `SecretAccount.identitySigningKey` and
// `identityAgreementKey`. The signing key is stored before `POST /accounts`
// is sent, because its presence is what tells delete everything there is an
// account (SecretInventory.swift).

/// The account's identity keys.
public struct SharingIdentity: Sendable {
    public let signingKey: Curve25519.Signing.PrivateKey
    public let agreementKey: Curve25519.KeyAgreement.PrivateKey

    /// The id the service knows this account by: `base64url(SHA-256(signingPub))`.
    public var accountID: String {
        Base64URL.encode(Data(SHA256.hash(data: signingKey.publicKey.rawRepresentation)))
    }

    /// Both stored keys, or nil when either is missing.
    public static func load(from secrets: any SecretStore) throws -> SharingIdentity? {
        guard let signing = try loadSigningKey(from: secrets),
              let agreementBytes = try secrets.data(for: SecretAccount.identityAgreementKey)
        else { return nil }
        return SharingIdentity(signingKey: signing,
                               agreementKey: try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: agreementBytes))
    }

    /// The stored keys, making and storing whichever is missing first. Called
    /// on first share and when joining someone's Circle.
    public static func loadOrCreate(in secrets: any SecretStore) throws -> SharingIdentity {
        let signing: Curve25519.Signing.PrivateKey
        if let stored = try loadSigningKey(from: secrets) {
            signing = stored
        } else {
            signing = Curve25519.Signing.PrivateKey()
            try secrets.setData(signing.rawRepresentation, for: SecretAccount.identitySigningKey)
        }
        let agreement: Curve25519.KeyAgreement.PrivateKey
        if let bytes = try secrets.data(for: SecretAccount.identityAgreementKey) {
            agreement = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: bytes)
        } else {
            agreement = Curve25519.KeyAgreement.PrivateKey()
            try secrets.setData(agreement.rawRepresentation, for: SecretAccount.identityAgreementKey)
        }
        return SharingIdentity(signingKey: signing, agreementKey: agreement)
    }

    /// The signing key alone. `DELETE /account` needs only this one, because
    /// delete everything's local cleanup has already removed the other.
    public static func loadSigningKey(from secrets: any SecretStore) throws -> Curve25519.Signing.PrivateKey? {
        guard let bytes = try secrets.data(for: SecretAccount.identitySigningKey) else { return nil }
        return try Curve25519.Signing.PrivateKey(rawRepresentation: bytes)
    }
}

/// Signs requests as design.md "Request signing" describes.
struct RequestSigner: Sendable {
    let key: Curve25519.Signing.PrivateKey

    /// `METHOD\nPATH\nX-Time\nhex(SHA-256(body))`, with lower-case hex. A call
    /// with no body hashes the empty string.
    static func signedString(method: String, path: String, time: Int64, body: Data) -> String {
        let hash = SHA256.hash(data: body).map { String(format: "%02x", $0) }.joined()
        return "\(method)\n\(path)\n\(time)\n\(hash)"
    }

    /// `X-Key`, `X-Time` and `X-Sig` for one request. `path` must be the path
    /// exactly as sent.
    func headers(method: String, path: String, time: Int64, body: Data) throws -> [String: String] {
        let message = Data(Self.signedString(method: method, path: path, time: time, body: body).utf8)
        let signature = try key.signature(for: message)
        return [
            "X-Key": Base64URL.encode(key.publicKey.rawRepresentation),
            "X-Time": String(time),
            "X-Sig": Base64URL.encode(signature),
        ]
    }
}

/// Base64url without padding, the form of every binary value on the wire.
enum Base64URL {
    static func encode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Strict, like the service: nil for padding, stray characters or a
    /// spelling that does not encode back to itself.
    static func decode(_ text: String) -> Data? {
        guard text.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }),
              text.count % 4 != 1
        else { return nil }
        var base64 = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard let data = Data(base64Encoded: base64), encode(data) == text else { return nil }
        return data
    }
}

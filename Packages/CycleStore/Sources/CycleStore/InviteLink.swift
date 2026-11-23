import CycleCore
import Foundation

// Invite links (task 7.9; design.md, "Invite link").
//
// The link is `https://<host>/i#<inviteId>.<token>`: the invite id in lower
// case, as on the wire, and the token in base64url without padding. The part
// after `#` never reaches a server, so neither the Sharing Service nor
// anything that logs URLs sees the token. The host is the Sharing Service's,
// the same one `SharingServiceConfiguration` reads, and its
// apple-app-site-association file sends exactly `/i` to the app.
//
// This is the only place that makes or reads the link. The owner's phone
// makes it from `SyncClient`'s `CreatedInvite`. The recipient's phone reads it
// strictly and ignores anything else:
// - `https`, this build's host, no port, no user or password;
// - the path exactly `/i`, and no query;
// - a fragment of exactly two parts joined by one `.`: a UUID, and a strict
//   base64url token (no padding, no percent escapes, one spelling per value)
//   of at least 16 bytes.
//
// A link carries a secret, so nothing here logs it.

/// An invite id and token, as the link carries them.
public struct InviteLink: Hashable, Sendable {
    /// Where the link points on the Sharing Service's host.
    public static let path = "/i"

    public let inviteID: UUID
    /// At least 16 bytes.
    public let token: Data

    /// Nil when `token` is shorter than 16 bytes.
    public init?(inviteID: UUID, token: Data) {
        guard token.count >= ShareCrypto.minimumInviteTokenByteCount else { return nil }
        self.inviteID = inviteID
        self.token = token
    }

    /// The link for an invite the owner's phone just made.
    public init?(_ invite: CreatedInvite) {
        self.init(inviteID: invite.id, token: invite.token)
    }

    /// `https://<host>/i#<inviteId>.<token>`.
    public func url(host: String) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.path = Self.path
        components.percentEncodedFragment = "\(inviteID.uuidString.lowercased()).\(Base64URL.encode(token))"
        return components.url
    }

    /// Reads `url` strictly as an invite link for `host`. Nil for anything
    /// else; see the file header for what is accepted.
    public init?(url: URL, host: String) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "https",
              let linkHost = components.host, !host.isEmpty, linkHost.lowercased() == host.lowercased(),
              components.port == nil, components.user == nil, components.password == nil,
              components.percentEncodedPath == Self.path,
              components.percentEncodedQuery == nil,
              let fragment = components.percentEncodedFragment
        else { return nil }

        let parts = fragment.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let inviteID = UUID(uuidString: String(parts[0])),
              let token = Base64URL.decode(String(parts[1]))
        else { return nil }
        self.init(inviteID: inviteID, token: token)
    }
}

extension SharingServiceConfiguration {
    /// This build's Sharing Service host, from the base URL in `bundle`'s
    /// Info.plist. Invite links are made and read for this host only.
    public static func host(in bundle: Bundle = .main) -> String? {
        baseURL(in: bundle)?.host
    }
}

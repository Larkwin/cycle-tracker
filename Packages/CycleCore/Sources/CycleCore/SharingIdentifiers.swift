// Identifiers used by the grant ledger and the snapshot authorizer.
//
// Both wrap the opaque string the Sharing Service issues. The shared fixtures
// use short aliases instead ("A", "g1"), and the service harness maps them.

/// An account on the Sharing Service. An account is a set of public keys
/// (design.md, "Sharing and encryption"); this is the service's id for it.
public struct AccountID: RawRepresentable, Hashable, Comparable, Sendable,
    ExpressibleByStringLiteral, CustomStringConvertible
{
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public init(stringLiteral value: String) {
        self.rawValue = value
    }

    public static func < (lhs: AccountID, rhs: AccountID) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public var description: String { rawValue }
}

/// A grant on the Sharing Service: one owner's permission for one Viewer.
public struct GrantID: RawRepresentable, Hashable, Comparable, Sendable,
    ExpressibleByStringLiteral, CustomStringConvertible
{
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public init(stringLiteral value: String) {
        self.rawValue = value
    }

    public static func < (lhs: GrantID, rhs: GrantID) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public var description: String { rawValue }
}

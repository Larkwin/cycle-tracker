// Snapshot write authorization (design.md, "Viewer-only mode"; Req 8.11).

/// Decides who may change shared data.
public enum Authorizer {
    /// Only the grant's owner may upload a snapshot for it. The Viewer and every
    /// other account are refused, and the service answers 403 (Req 8.11).
    ///
    /// This checks ownership only. Whether the grant is still live is a ledger
    /// question, answered by `GrantLedger.isLive(_:)`.
    public static func canWriteSnapshot(account: AccountID, grant: Grant) -> Bool {
        account == grant.owner
    }
}

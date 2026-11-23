// Grant ledger (design.md, "Revocation and offline Viewers"; Req 8.2, 8.9,
// 8.13, 8.15, 8.16).
//
// The rules below are also written down in fixtures/transitions/grant-ledger.json,
// which the client tests and the Sharing Service tests both replay.

/// One owner's permission for one Viewer to read the owner's snapshot.
///
/// An owner can hold any number of grants (Req 8.2). Two people sharing with
/// each other hold two independent grants, one in each direction (Req 8.13).
public struct Grant: Hashable, Sendable {
    public var owner: AccountID
    public var viewer: AccountID
    /// Set when the owner removes this person (Req 8.9). Never cleared.
    public var revoked: Bool
    /// The owner's generation when the grant was made. "Stop all sharing"
    /// moves the owner's generation on, which ends the grant (Req 8.15).
    public var generation: Int
    /// What the Viewer may see. Empty for a new grant (Req 8.6). Category
    /// settings stay on the owner's device; the service never sees them.
    public var categories: Set<ShareCategory>

    public init(
        owner: AccountID,
        viewer: AccountID,
        revoked: Bool = false,
        generation: Int = 0,
        categories: Set<ShareCategory> = []
    ) {
        self.owner = owner
        self.viewer = viewer
        self.revoked = revoked
        self.generation = generation
        self.categories = categories
    }
}

/// A change to the ledger. Each op is made by the owner of the grant or account
/// it names; checking the caller is the service's job.
public enum GrantOp: Hashable, Sendable {
    /// The owner approved an invite: `viewer` may now read, with nothing shared yet.
    case add(grant: GrantID, owner: AccountID, viewer: AccountID)
    /// The owner switched categories on or off for one person.
    case setCategories(grant: GrantID, categories: Set<ShareCategory>)
    /// The owner removed one person (Req 8.9).
    case remove(grant: GrantID)
    /// The owner stopped all sharing in one action (Req 8.15).
    case stopAll(owner: AccountID)
    /// The account owner chose "delete everything" and the service started the
    /// staged delete (Req 9.7).
    case deleteAccount(account: AccountID)
}

/// Something the service sends because of a ledger op.
///
/// There is deliberately no alert case. Removing a person or switching a
/// category off never sends that person a notice (Req 8.16, Property 27). The
/// only effect is a data-changed signal with no content, the same one any
/// other change produces, so removal looks like an update. The first version
/// has no push: the Viewer's app picks the change up on its next sync.
public enum GrantEffect: Hashable, Sendable {
    /// `viewer`'s readable data changed. It carries no alert text and no
    /// content; the Viewer's app learns what changed by syncing.
    case silentDataChanged(viewer: AccountID)
}

/// Who can read whose snapshot, as a pure value. `apply` returns the next
/// ledger and never changes the receiver.
///
/// A grant is live when it exists, is not revoked, carries its owner's current
/// generation, and the owner's status is `active`. A Viewer can read a grant
/// exactly when it is live and names them as the Viewer.
///
/// Ops whose owner or account is `deleting` are ignored, except
/// `deleteAccount`, which is idempotent. Ops that name an account the ledger
/// does not hold are ignored too, and a grant whose owner it does not hold is
/// never live. An ignored op returns an equal ledger and has no effects.
public struct GrantLedger: Hashable, Sendable {
    /// What the ledger knows about one account.
    public struct Account: Hashable, Sendable {
        public enum Status: String, Hashable, Sendable {
            case active
            /// The staged delete has started. Every read of the account's
            /// grants fails from this point (design.md, "Delete everything").
            case deleting
        }

        public var status: Status
        /// Bumped by `stopAll`. Grants made under an older generation are dead.
        public var generation: Int

        public init(status: Status = .active, generation: Int = 0) {
            self.status = status
            self.generation = generation
        }
    }

    public private(set) var accounts: [AccountID: Account]
    public private(set) var grants: [GrantID: Grant]

    public init(accounts: [AccountID: Account] = [:], grants: [GrantID: Grant] = [:]) {
        self.accounts = accounts
        self.grants = grants
    }

    // MARK: - Ops

    /// Applies `op` and returns the next ledger.
    ///
    /// - `add`: ignored if the grant id is taken. Otherwise creates a grant that
    ///   is not revoked, carries the owner's current generation and shares no
    ///   categories.
    /// - `setCategories`: applied only to a live grant.
    /// - `remove`: marks the grant revoked. A repeat remove changes nothing.
    /// - `stopAll`: moves the owner's generation on by one, which ends every
    ///   grant of that owner in one change, whatever their number.
    /// - `deleteAccount`: sets the account to `deleting`. Generation and grants
    ///   stay; the service purges them afterwards.
    public func apply(_ op: GrantOp) -> GrantLedger {
        var next = self
        switch op {
        case .add(let grant, let owner, let viewer):
            guard grants[grant] == nil, let account = activeAccount(owner) else { return self }
            next.grants[grant] = Grant(owner: owner, viewer: viewer, generation: account.generation)

        case .setCategories(let grant, let categories):
            guard isLive(grant) else { return self }
            next.grants[grant]?.categories = categories

        case .remove(let grant):
            guard let existing = grants[grant], activeAccount(existing.owner) != nil else { return self }
            next.grants[grant]?.revoked = true

        case .stopAll(let owner):
            guard activeAccount(owner) != nil else { return self }
            next.accounts[owner]?.generation += 1

        case .deleteAccount(let account):
            guard accounts[account] != nil else { return self }
            next.accounts[account]?.status = .deleting
        }
        return next
    }

    /// The messages the service sends when `op` is applied to this ledger.
    ///
    /// Each Viewer whose readable grants or visible categories change gets one
    /// `silentDataChanged`, whatever the op and however many of their grants it
    /// touched. Nobody else gets anything, and an op that changes nothing a
    /// Viewer can read sends nothing. The result is sorted by Viewer.
    public func effects(of op: GrantOp) -> [GrantEffect] {
        let next = apply(op)
        guard next != self else { return [] }
        let viewers = Set(grants.values.map(\.viewer)).union(next.grants.values.map(\.viewer))
        return viewers
            .filter { readableGrants(viewer: $0) != next.readableGrants(viewer: $0) }
            .sorted()
            .map { GrantEffect.silentDataChanged(viewer: $0) }
    }

    // MARK: - Reads

    /// Whether `grant` exists, is not revoked, carries its owner's current
    /// generation, and its owner is `active`.
    public func isLive(_ grant: GrantID) -> Bool {
        guard let stored = grants[grant], let owner = accounts[stored.owner] else { return false }
        return !stored.revoked && stored.generation == owner.generation && owner.status == .active
    }

    /// Whether `viewer` may read `grant` now. An unknown grant is not readable.
    public func canRead(viewer: AccountID, grant: GrantID) -> Bool {
        grants[grant]?.viewer == viewer && isLive(grant)
    }

    /// The categories a read of `grant` by `viewer` returns: the grant's
    /// categories when `canRead` holds, and none otherwise. A failed read looks
    /// the same as a grant with every category off (Req 8.10, 8.16).
    public func visibleCategories(viewer: AccountID, grant: GrantID) -> Set<ShareCategory> {
        guard canRead(viewer: viewer, grant: grant), let stored = grants[grant] else { return [] }
        return stored.categories
    }

    /// Every grant `viewer` can read now, with its categories.
    public func readableGrants(viewer: AccountID) -> [GrantID: Set<ShareCategory>] {
        var readable: [GrantID: Set<ShareCategory>] = [:]
        for (id, grant) in grants where grant.viewer == viewer && isLive(id) {
            readable[id] = grant.categories
        }
        return readable
    }

    // MARK: - Private

    private func activeAccount(_ id: AccountID) -> Account? {
        guard let account = accounts[id], account.status == .active else { return nil }
        return account
    }
}

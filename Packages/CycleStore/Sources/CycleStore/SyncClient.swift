import CryptoKit
import CycleCore
import Foundation
import GRDB

// SyncClient: the phone's client for the Sharing Service (task 7.3; design.md,
// "Sharing Service API", "Invite flow", "Repeated writes" and "Invite
// secrets"). The service is TypeScript on AWS Lambda, in `Services/sharing`.
//
// Requests
// - Every call is signed with the identity signing key (SharingIdentity.swift):
//   `X-Key`, `X-Time` and `X-Sig` over `METHOD\nPATH\nX-Time\nhex(SHA-256(body))`,
//   with the path exactly as sent. No sessions and no push tokens.
// - Ids are lower case in paths and bodies; `UUID.uuidString` is upper case,
//   so every id is lower-cased here. Ids stored on the phone stay upper case.
// - Bodies are JSON with camelCase fields and base64url binary values. Calls
//   with no body send none, and sign the hash of the empty string.
// - Network failures, timeouts, `429` and `5xx` throw `.retryable`, and
//   `401 clockSkew` throws `.clockSkew`; callers retry both with backoff.
//   `clockLooksWrong` turns on with a `clockSkew` answer and off with the next
//   other answer, so the app can ask the user to check the phone's date and
//   time.
//
// Repeated writes
// - After an error or a timeout on create, redeem or approve, the same call is
//   sent again, with no lookup first, up to `retryAttempts` times with
//   backoff. An exact repeat of a write that succeeded answers `204`, which
//   reads as success.
// - An approve is an exact repeat only with the same grant id, so the caller
//   makes one grant id per bind and passes it to every approve of that bind.
//   The Circle stores it with the member before the first approve is sent
//   (`CircleMember.grantBindMac`), so it survives a relaunch too.
// - Stop all sharing (`DELETE /grants`) is stored in
//   `settings.stop_all_pending_since` before it is sent, and cleared once it
//   answers `204`. No approve goes out while one is pending: approve first
//   sends the pending `DELETE /grants`, also after a relaunch, and only after
//   its `204` sends the approve.
// - At most one upload per grant is in flight: a second waits until the
//   first has answered or timed out. A `409 staleSeq` whose `current` equals
//   the `seq` sent reads as stored, because only this phone writes the grant's
//   copies and its `seq` only goes up.
//
// Invites
// - Owner: `createInvite(for:)`, `pollOwnerInvite(_:)`, `approve(_:grantID:owner:)`,
//   `reject(_:bindMac:)` and `decline(_:)`. Recipient: `redeem(_:displayName:)`
//   and `pollRecipientInvite(_:)`, which hands an active invite to the grant
//   key check (GrantKeyCheck.swift).
// - Every outcome that ends or trims an invite's secrets goes through
//   `InviteSecrets.apply(_:to:)`, the one place those rules live. For the
//   generic invite error: a redeem deletes the secrets ("This invite can't be
//   used"); the recipient's poll keeps the token and drops the code
//   ("Couldn't connect yet"); the owner's reject keeps the secrets, and the
//   next poll decides; any other owner call deletes them.
// - `watchInvite(_:)` polls every 5 seconds (`invitePollInterval`): the
//   recipient's waiting screen and the Circle tab use it. The owner's open
//   invite screen polls every 2 seconds (CycleFeatures,
//   `CircleViewModel.inviteScreenPollInterval`). The app polls each open
//   invite once when it opens (`pollOpenInvites()`). There is no push.
//
// The invite keys come from PBKDF2 at 600,000 iterations. They are derived
// off the actor, kept in memory only, and reused while the code stays the same.

// MARK: - Configuration

/// Where the Sharing Service is. Each build configuration sets it through an
/// xcconfig: Debug points at `SharingDev`, Release at `SharingProd`.
public enum SharingServiceConfiguration {
    /// The Info.plist key, set from `SHARING_SERVICE_HOST` in Config/*.xcconfig.
    public static let infoPlistKey = "SharingServiceBaseURL"

    /// The base URL in `bundle`'s Info.plist, or nil when it is missing or is
    /// not an `https` URL with a host.
    public static func baseURL(in bundle: Bundle = .main) -> URL? {
        guard let text = bundle.object(forInfoDictionaryKey: infoPlistKey) as? String,
              let url = URL(string: text), url.scheme == "https", let host = url.host, !host.isEmpty
        else { return nil }
        return url
    }

    /// An ephemeral session with no cache and no cookies, so a `304` reaches
    /// the client as a `304`. Tests pass their `URLProtocol` stub here.
    public static func makeSession(protocolClasses: [AnyClass]? = nil,
                                   timeout: TimeInterval = 30) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = timeout
        if let protocolClasses { configuration.protocolClasses = protocolClasses }
        return URLSession(configuration: configuration)
    }
}

// MARK: - Errors and outcomes

public enum SyncClientError: Error, Hashable, Sendable {
    /// No network, a timeout, a lost response, `429` or a `5xx`. Retry with
    /// backoff. `status` is nil when no response arrived.
    case retryable(status: Int?)
    /// `401 clockSkew`: the phone's clock is more than 5 minutes off. Retry
    /// with backoff, and ask the user to check the phone's date and time.
    case clockSkew
    /// `401 unauthorized`: the service did not accept the signature.
    case unauthorized
    /// `400 badRequest`: this client sent something the service refuses.
    case badRequest
    /// `409 duplicateId`: an invite or grant id the service already holds.
    case duplicateId
    /// `413 tooLarge` on approve.
    case tooLarge
    /// An answer this client does not expect, or a body it cannot read.
    case unexpectedResponse(status: Int)
    /// There are no identity keys on this phone.
    case noAccount
    /// No invite with this id is open on this phone in the role the call needs.
    case inviteNotOpen(UUID)
    /// The recipient has not entered the code for this invite.
    case codeMissing(UUID)

    /// True for the failures a later attempt can fix.
    public var isRetryable: Bool {
        switch self {
        case .retryable, .clockSkew: true
        default: false
        }
    }
}

/// An invite the owner's phone made: what to give the invited person. The
/// link carries the id and the token, and the code goes by another channel.
public struct CreatedInvite: Hashable, Sendable {
    public let id: UUID
    public let token: Data
    public let code: String

    public init(id: UUID, token: Data, code: String) {
        self.id = id
        self.token = token
        self.code = code
    }
}

/// A bound invite whose `bindMac` the owner's phone checked: what the approval
/// card shows, and what approve and reject need.
public struct BindForApproval: Hashable, Sendable {
    public let inviteID: UUID
    /// The recipient's chosen display name, opened from `sealedName`.
    public let displayName: String
    /// The four digits both phones show.
    public let checkCode: String
    /// The recipient's X25519 key, which the grant key is wrapped to.
    public let agreementPub: Data
    public let bindMac: Data

    public init(inviteID: UUID, displayName: String, checkCode: String, agreementPub: Data, bindMac: Data) {
        self.inviteID = inviteID
        self.displayName = displayName
        self.checkCode = checkCode
        self.agreementPub = agreementPub
        self.bindMac = bindMac
    }
}

/// The owner's view of an invite after a poll.
public enum OwnerInviteStatus: Hashable, Sendable {
    /// `pending`: nobody has redeemed it yet.
    case waitingForRedeem
    /// `bound`, and the `bindMac` verified: show the approval card.
    case awaitingApproval(BindForApproval)
    /// `bound`, but the `bindMac` or the sealed name did not verify: "Couldn't
    /// confirm this person". Nothing was sent. The owner rejects the bind with
    /// `reject(_:bindMac:)` and this `bindMac`, and the invite goes back to
    /// `pending`.
    case bindFailedCheck(bindMac: Data)
    /// `active`: approved.
    case approved
    /// The generic invite error: expired, declined, dead or unknown. The
    /// invite secrets are deleted.
    case unavailable
}

/// The recipient's view of an invite after a poll.
public enum RecipientInviteStatus: Hashable, Sendable {
    /// `bound`: waiting for the owner to approve.
    case waitingForApproval
    /// `active`, and the grant key check passed: the connection is added.
    case connected(connectionID: UUID, grantID: GrantID)
    /// "This invite can't be used": the grant key check failed. The invite
    /// secrets are deleted.
    case unusable
    /// "Couldn't connect yet": the generic invite error after an accepted
    /// redeem. The token stays and the entered code is dropped.
    case couldNotConnectYet
    /// No redeem has been accepted, and there is no code and display name to
    /// send one with: the recipient is at code entry. Nothing was sent.
    case awaitingCode
}

/// What a poll of `GET /invites/{id}` found, by this phone's role.
public enum InvitePollResult: Hashable, Sendable {
    case owner(OwnerInviteStatus)
    case recipient(RecipientInviteStatus)

    /// True when the waiting screen has nothing more to wait for.
    public var isFinal: Bool {
        switch self {
        // `.awaitingCode` is final: nothing changes until the code is entered.
        // `.bindFailedCheck` is final: it waits for the owner's reject.
        case .owner(.waitingForRedeem), .recipient(.waitingForApproval): false
        default: true
        }
    }
}

/// What a redeem got.
public enum RedeemOutcome: Hashable, Sendable {
    /// Accepted: wait for the owner, showing `checkCode`.
    case accepted(checkCode: String)
    /// "This invite can't be used". The invite secrets are deleted.
    case unusable
}

/// What an owner's approve, reject or decline got.
public enum OwnerInviteCallOutcome: Hashable, Sendable {
    /// `204`.
    case done
    /// The generic invite error. The invite secret rules decided what stays.
    case unavailable
}

// MARK: - SyncClient

/// The Sharing Service client. See the file header.
public actor SyncClient: SnapshotUploading, SnapshotFetching, AccountDeleting {
    /// How often a waiting screen polls `GET /invites/{id}`.
    public static let invitePollInterval: Duration = .seconds(5)

    private let http: SignedHTTP
    private let database: AppDatabase
    private let secrets: any SecretStore
    private let invites: InviteSecrets
    private let viewerStore: ViewerStore
    private let clock: @Sendable () -> Date
    private let sleeper: any DeleteRetrySleeper
    private let backoff: DeleteBackoff
    private let jitter: @Sendable () -> Double
    private let retryAttempts: Int
    private let inviteIterations: UInt32

    private var registered = false
    private var inviteKeys: [UUID: (code: String, keys: InviteKeys)] = [:]
    private var uploadsInFlight: Set<GrantID> = []
    private var uploadWaiters: [GrantID: [CheckedContinuation<Void, Never>]] = [:]
    private var stopAllInFlight: Task<Void, any Error>?
    private var clockSubscribers: [UUID: AsyncStream<Bool>.Continuation] = [:]

    /// True after a `401 clockSkew`, until the next answer that is not one.
    public private(set) var clockLooksWrong = false

    /// - Parameters:
    ///   - baseURL: `SharingServiceConfiguration.baseURL()`.
    ///   - session: `SharingServiceConfiguration.makeSession()`.
    ///   - database: the app database, for `invite_local`, `settings` and the
    ///     `seq` counter.
    ///   - secrets: the app's one `SecretStore`.
    ///   - viewerStore: where the grant key check adds a connection.
    ///   - retryAttempts: how many times create, redeem, approve, stop all
    ///     sharing and registration are sent before the error is thrown.
    ///   - inviteIterations: PBKDF2 iterations for the invite keys. Lower only
    ///     in tests.
    public init(baseURL: URL,
                session: URLSession,
                database: AppDatabase,
                secrets: any SecretStore,
                viewerStore: ViewerStore,
                clock: @escaping @Sendable () -> Date = { Date() },
                sleeper: any DeleteRetrySleeper = ContinuousClockSleeper(),
                backoff: DeleteBackoff = .standard,
                jitter: @escaping @Sendable () -> Double = { Double.random(in: 0..<1) },
                retryAttempts: Int = 4,
                inviteIterations: UInt32 = ShareCrypto.defaultInviteIterations) {
        precondition(retryAttempts >= 1, "at least one attempt")
        self.http = SignedHTTP(baseURL: baseURL, session: session, clock: clock)
        self.database = database
        self.secrets = secrets
        self.invites = InviteSecrets(database: database, secrets: secrets)
        self.viewerStore = viewerStore
        self.clock = clock
        self.sleeper = sleeper
        self.backoff = backoff
        self.jitter = jitter
        self.retryAttempts = retryAttempts
        self.inviteIterations = inviteIterations
    }

    // MARK: Account

    /// Makes the identity keys if there are none, storing the signing key
    /// first, then sends `POST /accounts` once per launch. The service treats
    /// a repeat as a no-op.
    @discardableResult
    public func ensureAccount() async throws -> SharingIdentity {
        let identity = try SharingIdentity.loadOrCreate(in: secrets)
        if !registered {
            let body = try Self.encode(AccountBody(agreementPub: Base64URL.encode(identity.agreementKey.publicKey.rawRepresentation)))
            let response = try await sendRetrying("POST", "/accounts", body: body, identity: identity)
            guard response.status == 204 else { throw Self.unexpected(response) }
            registered = true
        }
        return identity
    }

    /// `DELETE /account`, signed with the identity signing key alone. The
    /// service answers `204` once the purge is complete, also for an account
    /// it no longer holds. Without a signing key there is nothing to delete.
    public func deleteAccount() async throws -> AccountDeletionOutcome {
        guard let key = try SharingIdentity.loadSigningKey(from: secrets) else { return .alreadyGone }
        let response = try await send("DELETE", "/account", body: nil, signer: RequestSigner(key: key))
        guard response.status == 204 else { throw Self.unexpected(response) }
        return .deleted
    }

    // MARK: Snapshots

    /// `PUT /grants/{id}/snapshot`. Waits while another upload to the same
    /// grant is in flight.
    public func upload(_ snapshot: SealedSnapshot) async throws -> SnapshotUploadOutcome {
        await beginUpload(snapshot.grantID)
        defer { endUpload(snapshot.grantID) }

        let identity = try requireIdentity()
        let body = try Self.encode(SnapshotBody(seq: snapshot.seq, blob: Base64URL.encode(snapshot.blob)))
        let response = try await send("PUT", Self.snapshotPath(snapshot.grantID), body: body, identity: identity)
        switch (response.status, response.errorCode) {
        case (204, _):
            return .uploaded
        case (409, "staleSeq"):
            guard let current = response.current else { throw Self.unexpected(response) }
            // Only this phone writes the grant's copies, so the copy held at
            // the `seq` just sent is this one, after a lost response.
            return current == snapshot.seq ? .uploaded : .staleSeq(current: current)
        case (403, "notOwner"):
            return .notOwner
        case (410, "grantGone"):
            return .grantGone
        case (413, "tooLarge"):
            return .tooLarge
        default:
            throw Self.unexpected(response)
        }
    }

    /// `GET /grants/{id}/snapshot`, with `If-None-Match` when `etag` is given.
    public func fetchSnapshot(grant: GrantID, ifNoneMatch etag: SnapshotETag?) async throws -> SnapshotFetchOutcome {
        let identity = try requireIdentity()
        var headers: [String: String] = [:]
        if let etag { headers["If-None-Match"] = etag.rawValue }
        let response = try await send("GET", Self.snapshotPath(grant), body: nil, identity: identity, headers: headers)
        switch response.status {
        case 200:
            guard let snapshot = try? JSONDecoder().decode(SnapshotResponse.self, from: response.body),
                  let blob = Base64URL.decode(snapshot.blob), !blob.isEmpty
            else { throw Self.unexpected(response) }
            return .snapshot(blob: blob, etag: response.headers["etag"].map(SnapshotETag.init(rawValue:)))
        case 304:
            return .notModified
        case 204:
            return .empty
        default:
            throw Self.unexpected(response)
        }
    }

    // MARK: Grants

    /// `DELETE /grants/{id}`: removes one person. The service answers `204`
    /// for every id, so a retry is always safe.
    public func removeGrant(_ grant: GrantID) async throws {
        let response = try await send("DELETE", "/grants/\(grant.rawValue.lowercased())", body: nil,
                                      identity: try requireIdentity())
        guard response.status == 204 else { throw Self.unexpected(response) }
    }

    /// Stop all sharing. Stored as pending before `DELETE /grants` is sent,
    /// and cleared once it answers `204`. Until then no approve goes out.
    /// Without identity keys there is no account and so no grant: nothing is
    /// stored or sent.
    public func stopAllSharing() async throws {
        guard try SharingIdentity.load(from: secrets) != nil else { return }
        try setStopAllPending(clock())
        try await sendPendingStopAll()
    }

    /// Sends a stored, unconfirmed stop all sharing until it answers `204`.
    /// Call it when the app opens; approve calls it too.
    public func sendPendingStopAll() async throws {
        if let running = stopAllInFlight {
            try await running.value
            return
        }
        guard try stopAllPendingSince() != nil else { return }
        let task = Task { try await self.deleteAllGrants() }
        stopAllInFlight = task
        defer { stopAllInFlight = nil }
        try await task.value
    }

    /// When a stop all sharing was stored as sent and not yet confirmed.
    public func stopAllPendingSince() throws -> Date? {
        try database.writer.read { db in
            // nil for NULL; the settings row always exists.
            try Date.fetchOne(db, sql: "SELECT stop_all_pending_since FROM settings WHERE id = 1")
        }
    }

    // MARK: Invites: owner

    /// Makes an invite for the Circle member `memberID`: a new invite id,
    /// token and code, stored as the invite's secrets before anything is
    /// sent, then `POST /invites`. If that throws, the invite stays stored and
    /// `sendCreate(_:)` sends it again.
    public func createInvite(for memberID: UUID) async throws -> CreatedInvite {
        try await ensureAccount()
        let invite = CreatedInvite(id: UUID(), token: InviteSecrets.makeToken(), code: InviteSecrets.makeCode())
        try invites.addOwnerInvite(invite.id, memberID: memberID, token: invite.token, code: invite.code)
        try await sendCreate(invite.id)
        return invite
    }

    /// `POST /invites` for an invite already stored on this phone, with the
    /// `redeemHash` rebuilt from its token. A repeat answers `204`.
    public func sendCreate(_ inviteID: UUID) async throws {
        let identity = try await ensureAccount()
        let secret = try requireSecret(inviteID, role: .owner)
        let redeemHash = ShareCrypto.redeemHash(try ShareCrypto.redeemKey(token: secret.token))
        let body = try Self.encode(CreateBody(inviteId: Self.wire(inviteID), redeemHash: Base64URL.encode(redeemHash)))
        let response = try await sendRetrying("POST", "/invites", body: body, identity: identity)
        switch (response.status, response.errorCode) {
        case (204, _): return
        case (409, "duplicateId"): throw SyncClientError.duplicateId
        default: throw Self.unexpected(response)
        }
    }

    /// The owner's poll of `GET /invites/{id}`. A bound invite whose
    /// `bindMac` or sealed name does not verify is `.bindFailedCheck`: the
    /// owner is asked to reject it (design.md, Error Handling), and nothing is
    /// sent until they do.
    public func pollOwnerInvite(_ inviteID: UUID) async throws -> OwnerInviteStatus {
        let identity = try requireIdentity()
        let secret = try requireSecret(inviteID, role: .owner)
        let response = try await send("GET", Self.invitePath(inviteID), body: nil, identity: identity)
        if response.isInviteUnavailable {
            try invites.apply(.ownerGotGenericError(.poll), to: inviteID)
            return .unavailable
        }
        guard response.status == 200,
              let view = try? JSONDecoder().decode(InviteResponse.self, from: response.body)
        else { throw Self.unexpected(response) }

        switch view.state {
        case "pending":
            return .waitingForRedeem
        case "active":
            return .approved
        case "bound":
            guard let agreementPub = view.agreementPub.flatMap(Base64URL.decode),
                  let bindMac = view.bindMac.flatMap(Base64URL.decode),
                  let sealedName = view.sealedName.flatMap(Base64URL.decode)
            else { throw Self.unexpected(response) }
            let keys = try await keys(for: inviteID, secret: secret)
            if ShareCrypto.verifyInviteMAC(bindMac, keys: keys, viewerPub: agreementPub, inviteId: inviteID),
               let name = try? ShareCrypto.openName(sealedName, keys: keys, inviteId: inviteID) {
                return .awaitingApproval(BindForApproval(
                    inviteID: inviteID, displayName: name,
                    checkCode: ShareCrypto.checkCode(viewerPub: agreementPub, inviteId: inviteID),
                    agreementPub: agreementPub, bindMac: bindMac
                ))
            }
            // Only someone with the code and the token can make a valid
            // bindMac, so this bind is not the invited person's.
            return .bindFailedCheck(bindMac: bindMac)
        default:
            throw Self.unexpected(response)
        }
    }

    /// Approves the bind the owner checked: makes and stores the grant key for
    /// `grantID` (or reuses the one stored by an earlier attempt), wraps it to
    /// the recipient's key, and sends it with `grantKeyMac` and the first
    /// all-empty copy, sealed at the next `seq` of the outbox's counter.
    ///
    /// No approve goes out while a stop all sharing is unconfirmed: a pending
    /// `DELETE /grants` is sent first, and if it fails, so does this.
    @discardableResult
    public func approve(_ bind: BindForApproval, grantID: GrantID, owner: OwnerDisplay) async throws
        -> OwnerInviteCallOutcome
    {
        let identity = try requireIdentity()
        let secret = try requireSecret(bind.inviteID, role: .owner)
        let grantUUID = try grantID.sealingUUID()
        try await sendPendingStopAll()

        let grantKey: SymmetricKey
        if let stored = try GrantKeys.load(for: grantID, from: secrets) {
            grantKey = stored
        } else {
            grantKey = ShareCrypto.makeGrantKey()
            try GrantKeys.store(grantKey, for: grantID, in: secrets)
        }
        let recipient = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: bind.agreementPub)
        let wrappedKey = try ShareCrypto.wrapGrantKey(grantKey, to: recipient)
        let keys = try await keys(for: bind.inviteID, secret: secret)
        let grantKeyMac = ShareCrypto.grantKeyMac(keys: keys, inviteId: bind.inviteID, grantId: grantUUID,
                                                  wrappedKey: wrappedKey)
        let seq = try Outbox.nextSeq(for: grantID, in: database)
        let firstCopy = try SnapshotSealer(secrets: secrets).seal(ViewerSnapshot(seq: seq, owner: owner), for: grantID)

        let body = try Self.encode(ApproveBody(
            bindMac: Base64URL.encode(bind.bindMac), grantId: Self.wire(grantUUID),
            wrappedKey: Base64URL.encode(wrappedKey), grantKeyMac: Base64URL.encode(grantKeyMac),
            seq: seq, blob: Base64URL.encode(firstCopy.blob)
        ))
        // A stop all sharing that started during the steps above is sent first.
        try await sendPendingStopAll()
        let response = try await sendRetrying("POST", Self.invitePath(bind.inviteID) + "/approve", body: body,
                                              identity: identity)
        if response.isInviteUnavailable {
            try invites.apply(.ownerGotGenericError(.approve), to: bind.inviteID)
            try? GrantKeys.remove(for: grantID, from: secrets)
            return .unavailable
        }
        switch (response.status, response.errorCode) {
        case (204, _):
            try invites.apply(.approveSucceeded, to: bind.inviteID)
            return .done
        case (409, "duplicateId"):
            try? GrantKeys.remove(for: grantID, from: secrets)
            throw SyncClientError.duplicateId
        case (413, "tooLarge"):
            throw SyncClientError.tooLarge
        default:
            throw Self.unexpected(response)
        }
    }

    /// Rejects the bind whose `bindMac` the owner checked. The invite goes
    /// back to `pending`. The generic invite error keeps the invite secrets,
    /// because it may answer the retry of a reject that succeeded.
    @discardableResult
    public func reject(_ inviteID: UUID, bindMac: Data) async throws -> OwnerInviteCallOutcome {
        let body = try Self.encode(RejectBody(bindMac: Base64URL.encode(bindMac)))
        let response = try await send("POST", Self.invitePath(inviteID) + "/reject", body: body,
                                      identity: try requireIdentity())
        if response.isInviteUnavailable {
            try invites.apply(.ownerGotGenericError(.reject), to: inviteID)
            return .unavailable
        }
        guard response.status == 204 else { throw Self.unexpected(response) }
        return .done
    }

    /// "Decline": `DELETE /invites/{id}`. The invite secrets go either way.
    @discardableResult
    public func decline(_ inviteID: UUID) async throws -> OwnerInviteCallOutcome {
        let response = try await send("DELETE", Self.invitePath(inviteID), body: nil, identity: try requireIdentity())
        if response.isInviteUnavailable {
            try invites.apply(.ownerGotGenericError(.decline), to: inviteID)
            return .unavailable
        }
        guard response.status == 204 else { throw Self.unexpected(response) }
        try invites.apply(.declineSucceeded, to: inviteID)
        return .done
    }

    // MARK: Invites: recipient

    /// Redeems an invite whose link was opened and whose code was entered
    /// (`InviteSecrets.addRecipientInvite` and `setCode`). Sends `redeemKey`,
    /// never the token. `displayName` is stored with the code first, so the
    /// redeem can be sent again at app open, and a `204` is recorded with
    /// `InviteSecrets.markRedeemAccepted`.
    public func redeem(_ inviteID: UUID, displayName: String) async throws -> RedeemOutcome {
        let identity = try await ensureAccount()
        _ = try requireInvite(inviteID, role: .recipient)
        try invites.setDisplayName(displayName, for: inviteID)
        let secret = try requireSecret(inviteID, role: .recipient)
        let keys = try await keys(for: inviteID, secret: secret)
        let agreementPub = identity.agreementKey.publicKey.rawRepresentation
        let bindMac = ShareCrypto.inviteMAC(keys: keys, viewerPub: agreementPub, inviteId: inviteID)
        let body = try Self.encode(RedeemBody(
            redeemKey: Base64URL.encode(try ShareCrypto.redeemKey(token: secret.token)),
            agreementPub: Base64URL.encode(agreementPub),
            bindMac: Base64URL.encode(bindMac),
            sealedName: Base64URL.encode(try ShareCrypto.sealName(displayName, keys: keys, inviteId: inviteID))
        ))
        let response = try await sendRetrying("POST", Self.invitePath(inviteID) + "/redeem", body: body,
                                              identity: identity)
        if response.isInviteUnavailable {
            try invites.apply(.redeemGotGenericError, to: inviteID)
            inviteKeys[inviteID] = nil
            return .unusable
        }
        guard response.status == 204 else { throw Self.unexpected(response) }
        try invites.markRedeemAccepted(inviteID)
        return .accepted(checkCode: ShareCrypto.checkCode(viewerPub: agreementPub, inviteId: inviteID))
    }

    /// The recipient's side of a poll, as the app opens and on a waiting
    /// screen (docs/end-of-cycle-checks.md, "The poll at app open can drop a
    /// correct code"):
    /// - a redeem was accepted: poll `GET /invites/{id}`;
    /// - none was, and a code and display name are stored: the redeem never
    ///   reached the service (sent offline, or timed out), so send it again.
    ///   Polling instead would get the generic invite error and drop a code
    ///   that may be right. An accepted redeem is then polled at once;
    /// - none was, and there is no code: `.awaitingCode`, with nothing sent.
    public func resumeRecipientInvite(_ inviteID: UUID) async throws -> RecipientInviteStatus {
        let invite = try requireInvite(inviteID, role: .recipient)
        if invite.redeemAccepted { return try await pollRecipientInvite(inviteID) }
        guard let secret = try invites.secret(for: inviteID), secret.code != nil, let name = secret.displayName else {
            return .awaitingCode
        }
        switch try await redeem(inviteID, displayName: name) {
        case .accepted: return try await pollRecipientInvite(inviteID)
        case .unusable: return .unusable
        }
    }

    /// The recipient's poll of `GET /invites/{id}`. An active invite goes to
    /// the grant key check before anything is stored.
    public func pollRecipientInvite(_ inviteID: UUID) async throws -> RecipientInviteStatus {
        let identity = try requireIdentity()
        _ = try requireInvite(inviteID, role: .recipient)
        let response = try await send("GET", Self.invitePath(inviteID), body: nil, identity: identity)
        if response.isInviteUnavailable {
            try invites.apply(.pollGotGenericError, to: inviteID)
            inviteKeys[inviteID] = nil
            return .couldNotConnectYet
        }
        guard response.status == 200,
              let view = try? JSONDecoder().decode(InviteResponse.self, from: response.body)
        else { throw Self.unexpected(response) }

        switch view.state {
        case "pending", "bound":
            return .waitingForApproval
        case "active":
            guard let grantID = view.grantId.flatMap(UUID.init(uuidString:)),
                  let wrappedKey = view.wrappedKey.flatMap(Base64URL.decode),
                  let grantKeyMac = view.grantKeyMac.flatMap(Base64URL.decode)
            else { throw Self.unexpected(response) }
            let check = GrantKeyCheck(invites: invites, viewerStore: viewerStore, iterations: inviteIterations)
            let active = ActiveInvite(inviteID: inviteID, grantID: grantID, wrappedKey: wrappedKey, grantKeyMac: grantKeyMac)
            let outcome = try await check.run(active, agreementKey: identity.agreementKey)
            inviteKeys[inviteID] = nil
            switch outcome {
            case .connected(let connectionID, let grant): return .connected(connectionID: connectionID, grantID: grant)
            case .failed: return .unusable
            }
        default:
            throw Self.unexpected(response)
        }
    }

    // MARK: Invites: polling

    /// Polls the open invite `inviteID` in this phone's role. On the
    /// recipient's phone that is `resumeRecipientInvite(_:)`.
    public func pollInvite(_ inviteID: UUID) async throws -> InvitePollResult {
        guard let invite = try invites.invite(inviteID) else { throw SyncClientError.inviteNotOpen(inviteID) }
        switch invite.role {
        case .owner: return .owner(try await pollOwnerInvite(inviteID))
        case .recipient: return .recipient(try await resumeRecipientInvite(inviteID))
        }
    }

    /// Polls every open invite once, as the app does when it opens, after any
    /// pending stop all sharing. A failure for one invite does not stop the
    /// others.
    public func pollOpenInvites() async throws -> [(id: UUID, result: Result<InvitePollResult, any Error>)] {
        var results: [(id: UUID, result: Result<InvitePollResult, any Error>)] = []
        for invite in try invites.openInvites() {
            do {
                results.append((invite.id, .success(try await pollInvite(invite.id))))
            } catch {
                results.append((invite.id, .failure(error)))
            }
        }
        return results
    }

    /// For a waiting screen: polls now, then every 5 seconds, yielding each
    /// result, until a result is final or the iterating task is cancelled. A
    /// failed poll is yielded too, and polling goes on.
    public nonisolated func watchInvite(_ inviteID: UUID) -> AsyncStream<Result<InvitePollResult, any Error>> {
        AsyncStream { continuation in
            let task = Task {
                while !Task.isCancelled {
                    do {
                        let result = try await self.pollInvite(inviteID)
                        continuation.yield(.success(result))
                        if result.isFinal { break }
                    } catch is CancellationError {
                        break
                    } catch {
                        continuation.yield(.failure(error))
                        if case SyncClientError.inviteNotOpen = error { break }
                    }
                    do {
                        try await self.sleeper.sleep(for: Self.invitePollInterval)
                    } catch {
                        break
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: Clock skew

    /// The current value of `clockLooksWrong` at once, then each change.
    public func clockStatusUpdates() -> AsyncStream<Bool> {
        let (stream, continuation) = AsyncStream.makeStream(of: Bool.self, bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        clockSubscribers[id] = continuation
        continuation.yield(clockLooksWrong)
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeClockSubscriber(id) }
        }
        return stream
    }

    private func removeClockSubscriber(_ id: UUID) {
        clockSubscribers[id] = nil
    }

    private func setClockLooksWrong(_ value: Bool) {
        guard clockLooksWrong != value else { return }
        clockLooksWrong = value
        for continuation in clockSubscribers.values { continuation.yield(value) }
    }

    // MARK: Private: invites

    private func requireInvite(_ inviteID: UUID, role: InviteRole) throws -> OpenInvite {
        guard let invite = try invites.invite(inviteID), invite.role == role else {
            throw SyncClientError.inviteNotOpen(inviteID)
        }
        return invite
    }

    private func requireSecret(_ inviteID: UUID, role: InviteRole) throws -> InviteSecret {
        _ = try requireInvite(inviteID, role: role)
        guard let secret = try invites.secret(for: inviteID) else { throw SyncClientError.inviteNotOpen(inviteID) }
        return secret
    }

    /// The invite keys for the stored token and code, derived off the actor
    /// once per code and kept in memory only.
    private func keys(for inviteID: UUID, secret: InviteSecret) async throws -> InviteKeys {
        guard let code = secret.code else { throw SyncClientError.codeMissing(inviteID) }
        if let cached = inviteKeys[inviteID], cached.code == code { return cached.keys }
        let token = secret.token
        let iterations = inviteIterations
        let keys = try await Task.detached(priority: .userInitiated) {
            try ShareCrypto.deriveInviteKeys(token: token, code: code, iterations: iterations)
        }.value
        inviteKeys[inviteID] = (code, keys)
        return keys
    }

    // MARK: Private: stop all sharing

    private func setStopAllPending(_ date: Date) throws {
        try database.writer.write { db in
            try db.execute(sql: "UPDATE settings SET stop_all_pending_since = ? WHERE id = 1", arguments: [date])
        }
    }

    /// `DELETE /grants`, then clears the pending mark. A mark with no identity
    /// keys behind it has no grants to end, so it is cleared with nothing sent;
    /// otherwise it would hold back every approve.
    private func deleteAllGrants() async throws {
        if let identity = try SharingIdentity.load(from: secrets) {
            let response = try await sendRetrying("DELETE", "/grants", body: nil, identity: identity)
            guard response.status == 204 else { throw Self.unexpected(response) }
        }
        try await database.writer.write { db in
            try db.execute(sql: "UPDATE settings SET stop_all_pending_since = NULL WHERE id = 1")
        }
    }

    // MARK: Private: one upload per grant

    private func beginUpload(_ grant: GrantID) async {
        while uploadsInFlight.contains(grant) {
            await withCheckedContinuation { uploadWaiters[grant, default: []].append($0) }
        }
        uploadsInFlight.insert(grant)
    }

    private func endUpload(_ grant: GrantID) {
        uploadsInFlight.remove(grant)
        if var waiting = uploadWaiters[grant], !waiting.isEmpty {
            let next = waiting.removeFirst()
            uploadWaiters[grant] = waiting.isEmpty ? nil : waiting
            next.resume()
        }
    }

    // MARK: Private: HTTP

    private typealias Response = SignedHTTP.Response

    private func requireIdentity() throws -> SharingIdentity {
        guard let identity = try SharingIdentity.load(from: secrets) else { throw SyncClientError.noAccount }
        return identity
    }

    private func send(_ method: String, _ path: String, body: Data?, identity: SharingIdentity,
                      headers: [String: String] = [:]) async throws -> Response {
        try await send(method, path, body: body, signer: RequestSigner(key: identity.signingKey), headers: headers)
    }

    /// One signed request. Throws `.retryable` for no response, `429` and
    /// `5xx`, `.clockSkew` and `.unauthorized` for `401`, and `.badRequest`
    /// for `400`. Returns every other answer.
    private func send(_ method: String, _ path: String, body: Data?, signer: RequestSigner,
                      headers: [String: String] = [:]) async throws -> Response {
        let response = try await http.send(method, path, body: body, signer: signer, headers: headers)
        if response.status == 401 {
            if response.errorCode == "clockSkew" {
                setClockLooksWrong(true)
                throw SyncClientError.clockSkew
            }
            setClockLooksWrong(false)
            throw SyncClientError.unauthorized
        }
        setClockLooksWrong(false)
        if response.status == 400 { throw SyncClientError.badRequest }
        return response
    }

    /// `send`, then the same call again after a retryable failure, with
    /// backoff, up to `retryAttempts` attempts in all. No lookup in between.
    private func sendRetrying(_ method: String, _ path: String, body: Data?,
                              identity: SharingIdentity) async throws -> Response {
        var failures = 0
        while true {
            do {
                return try await send(method, path, body: body, identity: identity)
            } catch let error as SyncClientError where error.isRetryable && failures + 1 < retryAttempts {
                failures += 1
                try await sleeper.sleep(for: backoff.delay(afterFailures: failures, unit: jitter()))
            }
        }
    }

    // MARK: Private: wire format

    private static func wire(_ id: UUID) -> String { id.uuidString.lowercased() }
    private static func invitePath(_ id: UUID) -> String { "/invites/\(wire(id))" }
    private static func snapshotPath(_ grant: GrantID) -> String { "/grants/\(grant.rawValue.lowercased())/snapshot" }

    private static func encode(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }

    private static func unexpected(_ response: Response) -> SyncClientError {
        .unexpectedResponse(status: response.status)
    }

    private struct AccountBody: Encodable { let agreementPub: String }
    private struct CreateBody: Encodable { let inviteId: String; let redeemHash: String }
    private struct RedeemBody: Encodable {
        let redeemKey: String
        let agreementPub: String
        let bindMac: String
        let sealedName: String
    }
    private struct RejectBody: Encodable { let bindMac: String }
    private struct ApproveBody: Encodable {
        let bindMac: String
        let grantId: String
        let wrappedKey: String
        let grantKeyMac: String
        let seq: UInt64
        let blob: String
    }
    private struct SnapshotBody: Encodable { let seq: UInt64; let blob: String }

    private struct SnapshotResponse: Decodable { let blob: String }
    private struct InviteResponse: Decodable {
        let state: String
        let agreementPub: String?
        let bindMac: String?
        let sealedName: String?
        let grantId: String?
        let wrappedKey: String?
        let grantKeyMac: String?
    }
}

// MARK: - Account delete without the database

/// The server step of delete everything: `DELETE /account`, signed with the
/// identity signing key alone.
///
/// It needs no database, so the app can give it to the `DeleteExecutor`,
/// which is made before the database opens and runs on after the database is
/// gone. `SyncClient.deleteAccount()` is this call too. The service answers
/// `204` once the purge is complete, also for an account it no longer holds.
public struct SharingAccountDeleter: AccountDeleting {
    private let http: SignedHTTP
    private let secrets: any SecretStore

    public init(baseURL: URL, session: URLSession, secrets: any SecretStore,
                clock: @escaping @Sendable () -> Date = { Date() }) {
        http = SignedHTTP(baseURL: baseURL, session: session, clock: clock)
        self.secrets = secrets
    }

    /// Without a signing key there is nothing to delete, and nothing is sent.
    /// Throws `.retryable` and `.clockSkew` for what a retry can fix.
    public func deleteAccount() async throws -> AccountDeletionOutcome {
        guard let key = try SharingIdentity.loadSigningKey(from: secrets) else { return .alreadyGone }
        let response = try await http.send("DELETE", "/account", body: nil, signer: RequestSigner(key: key))
        switch response.status {
        case 204: return .deleted
        case 401: throw response.errorCode == "clockSkew" ? SyncClientError.clockSkew : .unauthorized
        case 400: throw SyncClientError.badRequest
        default: throw SyncClientError.unexpectedResponse(status: response.status)
        }
    }
}

// MARK: - One signed request

/// Sends one request signed as design.md "Request signing" describes, and
/// reads the answer. Shared by `SyncClient` and `SharingAccountDeleter`.
struct SignedHTTP: Sendable {
    struct Response: Sendable {
        let status: Int
        /// Header names in lower case.
        let headers: [String: String]
        let body: Data

        var error: ErrorBody? { try? JSONDecoder().decode(ErrorBody.self, from: body) }
        var errorCode: String? { error?.error }
        var current: UInt64? { error?.current }
        var isInviteUnavailable: Bool { status == 404 && errorCode == "inviteUnavailable" }
    }

    struct ErrorBody: Decodable { let error: String; let current: UInt64? }

    let baseURL: URL
    let session: URLSession
    let clock: @Sendable () -> Date

    /// Throws `.retryable` for no response, `429` and `5xx`, and returns every
    /// other answer, `401` and `400` included.
    func send(_ method: String, _ path: String, body: Data?, signer: RequestSigner,
              headers: [String: String] = [:]) async throws -> Response {
        guard let url = URL(string: baseURL.absoluteString.trimmingSuffix("/") + path) else {
            throw SyncClientError.badRequest
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        let time = Int64(clock().timeIntervalSince1970.rounded(.down))
        for (name, value) in try signer.headers(method: method, path: path, time: time, body: body ?? Data()) {
            request.setValue(value, forHTTPHeaderField: name)
        }
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        let data: Data
        let urlResponse: URLResponse
        do {
            (data, urlResponse) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled && Task.isCancelled {
            throw CancellationError()
        } catch {
            throw SyncClientError.retryable(status: nil)
        }
        guard let http = urlResponse as? HTTPURLResponse else { throw SyncClientError.retryable(status: nil) }
        var lowered: [String: String] = [:]
        for (name, value) in http.allHeaderFields {
            if let name = name.base as? String, let value = value as? String { lowered[name.lowercased()] = value }
        }
        switch http.statusCode {
        case 429, 500...599: throw SyncClientError.retryable(status: http.statusCode)
        default: return Response(status: http.statusCode, headers: lowered, body: data)
        }
    }
}

private extension String {
    func trimmingSuffix(_ suffix: String) -> String {
        hasSuffix(suffix) ? String(dropLast(suffix.count)) : self
    }
}

import CycleCore
import CycleStore
import Foundation
import Observation

// CircleViewModel: the Circle screens' state and actions (task 8.8; design.md
// "Circle", "Add a person", "Preview", "Invite", "Invite flow", "Repeated
// writes" and Error Handling; Req 8.1 to 8.9, 8.13 to 8.18).
//
// People
// - The Circle is `RawLog.circle`, followed with `store.observe()`. Every
//   change made here is a `LogStore` write, so `ShareUploadCoordinator`, which
//   follows the same store, sees a category switched or a person removed as it
//   sees any other change to the log, and uploads with no call from here.
// - A person's status comes from the member, the invite for them that is open
//   on this phone (`invite_local`), and the latest poll of that invite: active;
//   invited; awaiting approval (the approval card); a bind that failed the
//   check ("Couldn't confirm this person"); an invite whose `POST /invites`
//   has not gone through; and an invite that has ended (expired, declined, or
//   dead after the third rejected bind), which tells the owner to make a new
//   one.
// - Category switches save on tap and show at once, laid over the store's
//   value until the store has them, as in Settings. Every switch starts off
//   (Req 8.6).
//
// Polls
// - `watchInvites()` polls each open invite every 5 seconds while the Circle is
//   on screen, through the sharing session so the results are recorded there
//   too. Until a poll here answers, a status is what the poll at app open
//   found (`CircleSharing.inviteStatuses`).
// - Not polled: an invite whose `POST /invites` has not gone through, because
//   the service would answer the generic invite error and the invite would
//   end; and one waiting for the owner (the approval card or "Couldn't confirm
//   this person"), until the owner acts.
//
// Approve (docs/end-of-cycle-checks.md, "A retried approve must reuse its grant
// id")
// - The grant id is made once per bind, an invite and its `bindMac`, and stored
//   with the member as `bound` before the first approve is sent. Every retry of
//   that bind sends the same id, so a retry after a lost response is an exact
//   repeat and answers `204`.
// - `204`: the member becomes `active` and the uploads flush, so the first full
//   copy goes out at once. The generic invite error: the grant is cleared and
//   the invite has ended. `duplicateId`: the grant is cleared, so the next tap
//   makes a new id. Any other failure keeps the grant for the retry.
// - A poll that finds the invite `active` after an approve whose answer never
//   arrived: the member becomes active with the grant it stored.
//
// Reject, decline, remove, stop all
// - Reject sends the `bindMac` of the bind that failed the check. Whatever it
//   gets, the card goes back to waiting and the next poll decides; a generic
//   invite error keeps the invite's secrets. After the third rejected bind,
//   that poll finds the invite dead.
// - Decline (`DELETE /invites/{id}`) ends the invite at once, whatever it gets.
//   The person stays, with the invite ended, so the owner can make a new one.
// - Removing a person who holds a grant sends `DELETE /grants/{id}` first, and
//   removes them here only once it answered, so nobody keeps access while this
//   phone shows them as removed (Req 8.9). Someone only invited is removed at
//   once: the invite is declined if the service can be reached, and forgotten
//   on this phone either way.
// - Stop all sharing (Req 8.15) sends `DELETE /grants` when anyone holds a
//   grant. `SyncClient` stores it as pending before sending it, so everyone is
//   removed here even when it could not be sent. It goes out again at the next
//   app open and the next poll here, and until it has, the Circle says sharing
//   hasn't stopped yet.
//
// Shared with me (task 8.15)
// - `CircleContent.sharedWithMe` names who shares with this phone, read from
//   the stored connections through `CircleSharing.sharedWithMeOwners()`. A
//   tracker who accepted someone's invite, and a Viewer who chose "Start
//   tracking", find their connections in a row at the bottom of the Circle,
//   which opens "Shared with me". It is nil while there is no connection.
// - Nothing is fetched for the row: "Shared with me" syncs only while it is
//   open. Until a connection's first copy arrives, the row can't name its
//   owner and says "Someone shares with you".
//
// A person whose approved grant is never collected (the recipient removed the
// invite, or didn't open the app within 30 days of approval) shows as active.
// This is accepted: the owner can remove them and invite them again.

/// What the Circle screens need from sharing. `SharingSession` in the app.
@MainActor
public protocol CircleSharing: AnyObject {
    /// This build's Sharing Service host, for invite links.
    var serviceHost: String? { get }
    /// What the poll at app open, and any poll since, found.
    var inviteStatuses: [UUID: InvitePollResult] { get }
    func createInvite(for memberID: UUID) async throws -> CreatedInvite
    /// `POST /invites` again for an invite stored on this phone.
    func resendInvite(_ inviteID: UUID) async throws
    /// The open invites this phone made.
    func ownerInvites() throws -> [OpenInvite]
    func inviteSecret(_ inviteID: UUID) throws -> InviteSecret?
    func poll(_ inviteID: UUID) async throws -> InvitePollResult
    func approve(_ bind: BindForApproval, grantID: GrantID, owner: OwnerDisplay) async throws -> OwnerInviteCallOutcome
    func reject(_ inviteID: UUID, bindMac: Data) async throws -> OwnerInviteCallOutcome
    func decline(_ inviteID: UUID) async throws -> OwnerInviteCallOutcome
    func removeGrant(_ grant: GrantID) async throws
    func stopAllSharing() async throws
    func sendPendingStopAll() async throws
    func stopAllPendingSince() async throws -> Date?
    /// The owner removed the person, or stopped all sharing: the invite's
    /// secrets go (`InviteSecretEvent.removedByOwner`).
    func forgetInvite(_ inviteID: UUID) throws
    /// A poll found the invite approved: the secrets go, as after approve's
    /// `204` (`InviteSecretEvent.approveSucceeded`).
    func approvedElsewhere(_ inviteID: UUID) throws
    /// Deletes this phone's grant key for `grant`, if any.
    func discardGrant(_ grant: GrantID)
    /// `ShareUploadCoordinator.flushNow()`.
    func flushUploads()
    /// Who shares with this phone, as their Viewer (Req 8.13): the owner of
    /// each connection, in the order the connections were made, at once and
    /// after each change, until the iterating task is cancelled. nil for a
    /// connection whose first copy hasn't arrived. Reads what is stored and
    /// fetches nothing.
    func sharedWithMeOwners() async -> AsyncStream<[OwnerDisplay?]>
}

/// A person's state in the Circle.
public enum CirclePersonStatus: Hashable, Sendable {
    /// Approved: "Active".
    case active
    /// The invite is out and nobody has redeemed it: "Invited · waiting for
    /// them to accept".
    case invited
    /// Someone redeemed the invite and the bind checked: the approval card.
    case awaitingApproval(BindForApproval)
    /// A bind that failed the check: "Couldn't confirm this person", with Reject.
    case couldNotConfirm(inviteID: UUID, bindMac: Data)
    /// `POST /invites` has not gone through: "Try again".
    case inviteNotSent
    /// No open invite: expired, declined or dead. "Make a new invite".
    case inviteEnded
}

/// One person as the Circle screens show them.
public struct CirclePerson: Hashable, Sendable, Identifiable {
    public let id: UUID
    /// The owner's label for them (Req 8.3).
    public let label: String
    /// Switch taps not yet saved are included.
    public let categories: Set<ShareCategory>
    public let status: CirclePersonStatus
    /// An action for this person is running: its buttons are off.
    public let isBusy: Bool
    /// Each saved switch adds one: "Saved".
    public let savedCount: Int

    public init(id: UUID, label: String, categories: Set<ShareCategory>, status: CirclePersonStatus,
                isBusy: Bool = false, savedCount: Int = 0) {
        self.id = id
        self.label = label
        self.categories = categories
        self.status = status
        self.isBusy = isBusy
        self.savedCount = savedCount
    }
}

/// What went wrong with the last action.
public enum CircleFailure: Hashable, Sendable {
    /// A write to the log: "Couldn't save, try again". nil for the person
    /// being added.
    case couldNotSave(memberID: UUID?)
    /// A call to the Sharing Service: "Couldn't do that right now…". nil for
    /// stop all sharing and for the person being added.
    case couldNotReach(memberID: UUID?)

    public var memberID: UUID? {
        switch self {
        case .couldNotSave(let id), .couldNotReach(let id): id
        }
    }
}

/// "Add a person" before the invite is made.
public struct CircleDraft: Hashable, Sendable {
    public var label = ""
    /// All off at first (Req 8.6).
    public var categories: Set<ShareCategory> = []
    /// Set once the person is added, so trying again doesn't add them twice.
    /// The label can't change after that.
    public internal(set) var memberID: UUID?

    public init() {}

    /// The label has a visible character.
    public var canCreate: Bool { label.contains { !$0.isWhitespace } }
}

/// What the Invite screen shows (Req 8.4, 8.17).
public struct CircleInvite: Hashable, Sendable, Identifiable {
    public let inviteID: UUID
    public let memberID: UUID
    public let label: String
    /// `https://<host>/i#<invite id>.<token>`: works once, for 7 days.
    public let link: URL
    /// "K7QM-2XRD".
    public let code: String

    public var id: UUID { inviteID }

    public init(inviteID: UUID, memberID: UUID, label: String, link: URL, code: String) {
        self.inviteID = inviteID
        self.memberID = memberID
        self.label = label
        self.link = link
        self.code = code
    }

    /// The code in its two groups of four: ["K7QM", "2XRD"].
    public var codeGroups: [String] {
        code.split(separator: "-").map(String.init)
    }
}

/// The "Shared with me" row at the bottom of the Circle (task 8.15; Req 8.13):
/// who shares with this phone, as their Viewer. The Circle shows it only while
/// the phone has at least one connection, and the row opens "Shared with me".
public struct CircleSharedWithMe: Hashable, Sendable {
    /// Each owner's name once, trimmed, in the order the connections were made.
    public let names: [String]
    /// Connections with no name to show: their first copy hasn't arrived, or
    /// the owner gave no name.
    public let unnamed: Int

    /// nil when there are no connections.
    public init?(owners: [OwnerDisplay?]) {
        guard !owners.isEmpty else { return nil }
        var names: [String] = []
        var unnamed = 0
        for owner in owners {
            let name = owner?.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if name.isEmpty {
                unnamed += 1
            } else if !names.contains(name) {
                names.append(name)
            }
        }
        self.names = names
        self.unnamed = unnamed
    }

    /// The row: "Alex shares with you", "Alex and Jo share with you", "Alex
    /// and someone else share with you", "Someone shares with you" or "2
    /// people share with you". Names are listed in `locale`'s style.
    public func title(locale: Locale) -> String {
        let lexicon = Lexicon()
        guard !names.isEmpty else {
            return unnamed == 1
                ? render(.circleSharedWithMeSomeone, lexicon: lexicon)
                : render(.circleSharedWithMePeople, lexicon: lexicon, values: [.count: String(unnamed)])
        }
        var items = names
        switch unnamed {
        case 0: break
        case 1: items.append(render(.circleSharedWithMeSomeoneElse, lexicon: lexicon))
        default: items.append(render(.circleSharedWithMeOthers, lexicon: lexicon, values: [.count: String(unnamed)]))
        }
        guard items.count > 1 else {
            return render(.circleSharedWithMeOne, lexicon: lexicon, values: [.name: items[0]])
        }
        return render(.circleSharedWithMeMany, lexicon: lexicon,
                      values: [.names: items.formatted(.list(type: .and).locale(locale))])
    }
}

/// Everything the Circle screen shows.
public struct CircleContent: Hashable, Sendable {
    public var people: [CirclePerson]
    /// The owner's word, for "{Bleed} days".
    public var lexicon: Lexicon
    /// The day the preview is for.
    public var today: LocalDay
    /// Stop all sharing was stored and `DELETE /grants` has not answered yet.
    public var stopAllPending: Bool
    public var isStoppingAll: Bool
    public var failure: CircleFailure?
    /// The "Shared with me" row: nil while the phone has no connection.
    public var sharedWithMe: CircleSharedWithMe?

    public init(people: [CirclePerson], lexicon: Lexicon, today: LocalDay, stopAllPending: Bool = false,
                isStoppingAll: Bool = false, failure: CircleFailure? = nil, sharedWithMe: CircleSharedWithMe? = nil) {
        self.people = people
        self.lexicon = lexicon
        self.today = today
        self.stopAllPending = stopAllPending
        self.isStoppingAll = isStoppingAll
        self.failure = failure
        self.sharedWithMe = sharedWithMe
    }

    /// The approval cards and "Couldn't confirm this person" cards, above the
    /// people.
    public var requests: [CirclePerson] {
        people.filter { person in
            switch person.status {
            case .awaitingApproval, .couldNotConfirm: true
            default: false
            }
        }
    }

    public func person(_ id: UUID) -> CirclePerson? {
        people.first { $0.id == id }
    }
}

/// The Circle screens' state. See the file header.
@MainActor
@Observable
public final class CircleViewModel {
    /// "Add a person", until the invite is made.
    public private(set) var draft = CircleDraft()
    /// True while "Create invite" runs.
    public private(set) var isCreatingInvite = false
    public private(set) var failure: CircleFailure?
    public private(set) var isStoppingAll = false
    public private(set) var stopAllPending = false

    private let store: any LogStore
    private let sharing: (any CircleSharing)?
    private let clock: DayClock
    private let sleep: @Sendable (Duration) async throws -> Void

    private var latest: RawLog?
    /// The open invites this phone made, re-read after every change.
    private var invites: [OpenInvite] = []
    /// The latest poll here of each invite, over `sharing.inviteStatuses`.
    private var statuses: [UUID: OwnerInviteStatus] = [:]
    /// People whose invite didn't go out: making it failed, before or after it
    /// was stored on this phone, or `POST /invites` did.
    private var notSent: Set<UUID> = []
    /// People whose invite is being made.
    private var creating: Set<UUID> = []
    private var busy: Set<UUID> = []
    private var pending: [UUID: PendingCategories] = [:]
    private var savedCounts: [UUID: Int] = [:]
    /// The owner of each connection this phone has as a Viewer, followed
    /// while `run()` runs.
    private var sharers: [OwnerDisplay?] = []
    /// A `pollOnce()` pass is running.
    @ObservationIgnored private var isPolling = false
    @ObservationIgnored private var writeChain: Task<Void, Never>?

    /// - Parameters:
    ///   - sharing: nil when the build has no Sharing Service. The people
    ///     still show, and every call to the service fails.
    ///   - clock: "today" for the preview.
    ///   - sleep: waits between polls, and throws when its task is cancelled.
    ///     Tests pass one they end by hand.
    public init(store: any LogStore, sharing: (any CircleSharing)?, clock: DayClock = .system,
                sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.store = store
        self.sharing = sharing
        self.clock = clock
        self.sleep = sleep
    }

    // MARK: Content

    /// What to show, or nil until the store's first value arrives.
    public var content: CircleContent? {
        guard let latest else { return nil }
        let people = latest.circle.map { member in
            CirclePerson(id: member.id, label: member.label,
                         categories: pending[member.id]?.categories ?? member.categories,
                         status: status(of: member), isBusy: busy.contains(member.id),
                         savedCount: savedCounts[member.id] ?? 0)
        }
        return CircleContent(people: people, lexicon: Lexicon(periodWord: latest.settings.periodWord),
                             today: clock.today(), stopAllPending: stopAllPending, isStoppingAll: isStoppingAll,
                             failure: failure, sharedWithMe: CircleSharedWithMe(owners: sharers))
    }

    /// Exactly what a Viewer with `categories` would get now, built by the
    /// same projection as the upload (Req 8.8, Property 22).
    public func preview(categories: Set<ShareCategory>) -> ViewerSnapshot? {
        guard let latest else { return nil }
        return ShareProjection.snapshot(categories: categories, in: latest, today: clock.today())
    }

    /// The link and code of `memberID`'s open invite, for "Show the link and
    /// code". nil once someone has redeemed it, or when it isn't out.
    public func invite(for memberID: UUID) -> CircleInvite? {
        guard let member = member(memberID), status(of: member) == .invited, let open = openInvite(for: memberID),
              let secret = try? sharing?.inviteSecret(open.id), let code = secret.code
        else { return nil }
        return makeInvite(id: open.id, token: secret.token, code: code, member: member)
    }

    public func dismissFailure() {
        failure = nil
    }

    // MARK: Running

    /// Follows the store, and who shares with this phone for the "Shared with
    /// me" row, until the calling task is cancelled or the store's stream
    /// finishes. The row reads the stored connections and fetches nothing:
    /// "Shared with me" syncs only while it is open.
    public func run() async {
        await refreshStopAllPending()
        let owners = await sharing?.sharedWithMeOwners()
        await withTaskGroup(of: Void.self) { group in
            if let owners {
                group.addTask {
                    for await list in owners { await self.sharersChanged(list) }
                }
            }
            for await value in store.observe() {
                latest = value
                prune(countingNewValue: true)
                refreshInvites()
            }
            group.cancelAll()
        }
    }

    private func sharersChanged(_ owners: [OwnerDisplay?]) {
        if owners != sharers { sharers = owners }
    }

    /// How often an invite screen polls while it is open: every 2 seconds, not
    /// the Circle tab's 5. The owner is watching for the redeem then, and at 5
    /// seconds a redeem that just missed a poll left the card waiting long
    /// enough that people went back to the Circle to look (Diya, 26 November
    /// 2026). One person's open invite screen sends one request every 2
    /// seconds, well inside the service's throttle.
    public static let inviteScreenPollInterval: Duration = .seconds(2)

    /// Polls the open invites now and every `interval`, until the calling task
    /// is cancelled. Run it while the Circle, or an invite screen, is on
    /// screen and the app is active.
    public func watchInvites(every interval: Duration = SyncClient.invitePollInterval) async {
        while !Task.isCancelled {
            await pollOnce()
            do {
                try await sleep(interval)
            } catch {
                return
            }
        }
    }

    /// One pass: any unconfirmed stop all sharing first, then each invite that
    /// can change. A pass that starts while another runs does nothing, so the
    /// Circle tab and the invite screen never poll the same invite twice at
    /// once.
    public func pollOnce() async {
        guard let sharing, latest != nil, !isPolling else { return }
        isPolling = true
        defer { isPolling = false }
        if stopAllPending {
            try? await sharing.sendPendingStopAll()
            await refreshStopAllPending()
        }
        refreshInvites()
        for invite in invites {
            guard let memberID = invite.memberID, !notSent.contains(memberID), !busy.contains(memberID),
                  !waitsForOwner(invite.id) else { continue }
            guard case .owner(let status)? = try? await sharing.poll(invite.id) else { continue }
            statuses[invite.id] = status
            // An action that started meanwhile settles the invite itself.
            guard !busy.contains(memberID) else { continue }
            await settle(status, inviteID: invite.id, memberID: memberID)
        }
        refreshInvites()
    }

    // MARK: Add a person (Req 8.2, 8.3, 8.5, 8.6)

    /// A new "Add a person", with every switch off.
    public func startDraft() {
        draft = CircleDraft()
        failure = nil
    }

    public func editDraftLabel(_ label: String) {
        guard draft.memberID == nil else { return }
        draft.label = label
    }

    public func setDraftCategory(_ category: ShareCategory, on: Bool) {
        if on {
            draft.categories.insert(category)
        } else {
            draft.categories.remove(category)
        }
    }

    /// "Create invite": adds the person, then makes and sends their invite.
    /// nil when either failed; `failure` says which. Trying again doesn't add
    /// the person a second time.
    public func createInvite() async -> CircleInvite? {
        guard draft.canCreate, !isCreatingInvite else { return nil }
        isCreatingInvite = true
        defer { isCreatingInvite = false }
        failure = nil
        let memberID: UUID
        if let added = draft.memberID, let member = await storedMember(added) {
            memberID = added
            if member.categories != draft.categories {
                do {
                    try await store.setCircleCategories(draft.categories, for: added)
                } catch {
                    failure = .couldNotSave(memberID: nil)
                    return nil
                }
            }
        } else {
            do {
                memberID = try await store.addCircleMember(label: draft.label, categories: draft.categories).id
            } catch {
                failure = .couldNotSave(memberID: nil)
                return nil
            }
            draft.memberID = memberID
        }
        return await sendInvite(for: memberID)
    }

    /// "Try again" for an invite that wasn't sent, and "Make a new invite"
    /// for one that ended. nil when it failed.
    public func sendInvite(for memberID: UUID) async -> CircleInvite? {
        guard !creating.contains(memberID) else { return nil }
        creating.insert(memberID)
        defer { creating.remove(memberID) }
        guard let member = await storedMember(memberID), member.status != .active else { return nil }
        guard let sharing else {
            failure = .couldNotReach(memberID: memberID)
            return nil
        }
        if failure?.memberID == memberID { failure = nil }
        refreshInvites()
        do {
            if let open = openInvite(for: memberID) {
                // Stored on this phone: send it again if it didn't go out.
                if notSent.contains(memberID) { try await sharing.resendInvite(open.id) }
                notSent.remove(memberID)
                guard let secret = try sharing.inviteSecret(open.id), let code = secret.code else {
                    throw SyncClientError.inviteNotOpen(open.id)
                }
                return makeInvite(id: open.id, token: secret.token, code: code, member: member)
            }
            // A grant left from an approve that never went through.
            if member.grantID != nil { await clearGrant(memberID, askService: true) }
            let created = try await sharing.createInvite(for: memberID)
            notSent.remove(memberID)
            refreshInvites()
            return makeInvite(id: created.id, token: created.token, code: created.code, member: member)
        } catch {
            refreshInvites()
            notSent.insert(memberID)
            failure = .couldNotReach(memberID: memberID)
            return nil
        }
    }

    // MARK: Switches (Req 8.5, 8.9)

    /// Switches a category on or off for a person. It saves on tap, and the
    /// person's view changes the next time their app checks in.
    public func setCategory(_ category: ShareCategory, on: Bool, for memberID: UUID) async {
        guard let person = content?.person(memberID) else { return }
        var categories = person.categories
        if on {
            categories.insert(category)
        } else {
            categories.remove(category)
        }
        guard categories != person.categories else { return }
        if failure == .couldNotSave(memberID: memberID) { failure = nil }
        let edit = PendingCategories(categories: categories)
        pending[memberID] = edit
        await serialized { [store] in
            do {
                try await store.setCircleCategories(categories, for: memberID)
                if self.pending[memberID]?.id == edit.id {
                    self.pending[memberID]?.settled = true
                    self.prune(countingNewValue: false)
                }
                self.savedCounts[memberID, default: 0] += 1
            } catch {
                if self.pending[memberID]?.id == edit.id { self.pending[memberID] = nil }
                self.failure = .couldNotSave(memberID: memberID)
            }
        }
    }

    // MARK: The approval card (Req 8.17, 8.18)

    /// "Approve": shares with the person from now on. See the file header for
    /// how the grant id is kept for retries.
    public func approve(_ memberID: UUID) async {
        guard let sharing, let latest, !busy.contains(memberID) else { return }
        busy.insert(memberID)
        defer { busy.remove(memberID) }
        guard let member = await storedMember(memberID), case .awaitingApproval(let bind) = status(of: member) else {
            return
        }
        failure = nil

        let grant: GrantID
        if let stored = member.grantID, member.grantBindMac == bind.bindMac {
            grant = stored
        } else {
            grant = GrantID(rawValue: UUID().uuidString)
        }
        if member.grantID != grant || member.status != .bound {
            do {
                try await store.setCircleMemberState(.bound, grantID: grant, grantBindMac: bind.bindMac, for: memberID)
            } catch {
                failure = .couldNotSave(memberID: memberID)
                return
            }
            // A grant made for an earlier bind never went through: that bind
            // is not the invite's any more.
            if let old = member.grantID, old != grant { sharing.discardGrant(old) }
        }

        do {
            let outcome = try await sharing.approve(bind, grantID: grant,
                                                    owner: ShareProjection.ownerDisplay(latest.settings))
            switch outcome {
            case .done:
                do {
                    try await store.setCircleMemberState(.active, grantID: grant, grantBindMac: bind.bindMac,
                                                         for: memberID)
                } catch {
                    failure = .couldNotSave(memberID: memberID)
                }
                sharing.flushUploads()
            case .unavailable:
                statuses[bind.inviteID] = .unavailable
                await clearGrant(memberID, askService: false)
            }
        } catch SyncClientError.duplicateId {
            // The id is someone else's: the next tap makes a new one.
            await clearGrant(memberID, askService: false)
            failure = .couldNotReach(memberID: memberID)
        } catch SyncClientError.inviteNotOpen {
            statuses[bind.inviteID] = .unavailable
            await clearGrant(memberID, askService: false)
        } catch {
            // The grant stays, so trying again sends the same id.
            failure = .couldNotReach(memberID: memberID)
        }
        refreshInvites()
    }

    /// "Decline": `DELETE /invites/{id}`, which ends the invite at once.
    public func decline(_ memberID: UUID) async {
        guard let sharing, !busy.contains(memberID) else { return }
        busy.insert(memberID)
        defer { busy.remove(memberID) }
        guard let member = await storedMember(memberID), case .awaitingApproval(let bind) = status(of: member) else {
            return
        }
        failure = nil
        do {
            _ = try await sharing.decline(bind.inviteID)
        } catch {
            failure = .couldNotReach(memberID: memberID)
            return
        }
        // The secrets went either way.
        statuses[bind.inviteID] = .unavailable
        if member.grantID != nil { await clearGrant(memberID, askService: true) }
        refreshInvites()
    }

    /// "Reject" on "Couldn't confirm this person": sends the `bindMac` of the
    /// bind that failed the check. The next poll decides what shows.
    public func reject(_ memberID: UUID) async {
        guard let sharing, let member = member(memberID), !busy.contains(memberID),
              case .couldNotConfirm(let inviteID, let bindMac) = status(of: member) else { return }
        busy.insert(memberID)
        defer { busy.remove(memberID) }
        failure = nil
        do {
            _ = try await sharing.reject(inviteID, bindMac: bindMac)
        } catch {
            failure = .couldNotReach(memberID: memberID)
            return
        }
        statuses[inviteID] = .waitingForRedeem
        refreshInvites()
    }

    // MARK: Removing (Req 8.9, 8.15, 8.16)

    /// "Remove {label}". True once they are removed. Nobody is told (Req 8.16).
    @discardableResult
    public func remove(_ memberID: UUID) async -> Bool {
        guard !busy.contains(memberID) else { return false }
        busy.insert(memberID)
        defer { busy.remove(memberID) }
        guard let member = await storedMember(memberID) else { return false }
        failure = nil
        if let grant = member.grantID {
            do {
                guard let sharing else { throw SyncClientError.noAccount }
                try await sharing.removeGrant(grant)
            } catch {
                failure = .couldNotReach(memberID: memberID)
                return false
            }
        }
        await forgetInvites { $0.memberID == memberID }
        do {
            try await store.removeCircleMember(memberID)
        } catch {
            failure = .couldNotSave(memberID: memberID)
            return false
        }
        if let grant = member.grantID { sharing?.discardGrant(grant) }
        pending[memberID] = nil
        savedCounts[memberID] = nil
        notSent.remove(memberID)
        refreshInvites()
        return true
    }

    /// "Stop all sharing": removes everyone at once (Req 8.15). True once they
    /// are removed here, which is also when `DELETE /grants` is stored but
    /// not yet sent.
    @discardableResult
    public func stopAllSharing() async -> Bool {
        guard !isStoppingAll else { return false }
        isStoppingAll = true
        defer { isStoppingAll = false }
        guard let log = await storedLog() else { return false }
        failure = nil
        let members = log.circle
        let grants = members.compactMap(\.grantID)
        if !grants.isEmpty {
            do {
                guard let sharing else { throw SyncClientError.noAccount }
                do {
                    try await sharing.stopAllSharing()
                } catch {
                    // Stored as pending, it goes out again later. Not stored,
                    // nothing would end the grants, so nobody is removed.
                    guard try await sharing.stopAllPendingSince() != nil else { throw error }
                }
            } catch {
                failure = .couldNotReach(memberID: nil)
                return false
            }
        }
        await forgetInvites { _ in true }
        var removedAll = true
        for member in members {
            do {
                try await store.removeCircleMember(member.id)
                pending[member.id] = nil
                savedCounts[member.id] = nil
                notSent.remove(member.id)
            } catch {
                removedAll = false
            }
        }
        if !removedAll { failure = .couldNotSave(memberID: nil) }
        for grant in grants { sharing?.discardGrant(grant) }
        await refreshStopAllPending()
        refreshInvites()
        return removedAll
    }

    // MARK: Status

    private func member(_ id: UUID) -> CircleMember? {
        latest?.circle.first { $0.id == id }
    }

    /// The log as stored now, which can be newer than `latest`: actions read
    /// it, so a grant id stored a moment ago is always seen. `latest` when
    /// the read fails.
    private func storedLog() async -> RawLog? {
        (try? await store.snapshot()) ?? latest
    }

    private func storedMember(_ id: UUID) async -> CircleMember? {
        await storedLog()?.circle.first { $0.id == id }
    }

    private func openInvite(for memberID: UUID) -> OpenInvite? {
        invites.first { $0.memberID == memberID }
    }

    private func status(of member: CircleMember) -> CirclePersonStatus {
        if member.status == .active { return .active }
        if creating.contains(member.id) { return .invited }
        if notSent.contains(member.id) { return .inviteNotSent }
        guard let invite = openInvite(for: member.id) else { return .inviteEnded }
        switch ownerStatus(invite.id) {
        case .awaitingApproval(let bind)?: return .awaitingApproval(bind)
        case .bindFailedCheck(let bindMac)?: return .couldNotConfirm(inviteID: invite.id, bindMac: bindMac)
        case .unavailable?: return .inviteEnded
        case .waitingForRedeem?, .approved?, nil: return .invited
        }
    }

    private func ownerStatus(_ inviteID: UUID) -> OwnerInviteStatus? {
        if let polled = statuses[inviteID] { return polled }
        if case .owner(let status)? = sharing?.inviteStatuses[inviteID] { return status }
        return nil
    }

    /// The approval card and "Couldn't confirm this person" wait for the owner.
    private func waitsForOwner(_ inviteID: UUID) -> Bool {
        switch ownerStatus(inviteID) {
        case .awaitingApproval?, .bindFailedCheck?: true
        default: false
        }
    }

    private func refreshInvites() {
        guard let sharing, let opened = try? sharing.ownerInvites() else { return }
        if opened != invites { invites = opened }
    }

    private func refreshStopAllPending() async {
        guard let sharing else { return }
        let pending = (try? await sharing.stopAllPendingSince()) != nil
        if pending != stopAllPending { stopAllPending = pending }
    }

    // MARK: Acting on polls

    private func settle(_ status: OwnerInviteStatus, inviteID: UUID, memberID: UUID) async {
        guard let sharing, let member = await storedMember(memberID) else { return }
        switch status {
        case .approved:
            // Only after an approve whose answer never arrived. Its grant id
            // was stored before it was sent.
            guard let grant = member.grantID else {
                try? sharing.forgetInvite(inviteID)
                return
            }
            busy.insert(memberID)
            defer { busy.remove(memberID) }
            do {
                if member.status != .active {
                    try await store.setCircleMemberState(.active, grantID: grant, grantBindMac: member.grantBindMac,
                                                         for: memberID)
                }
                try sharing.approvedElsewhere(inviteID)
                sharing.flushUploads()
            } catch {
                // The next poll tries again.
            }
        case .unavailable:
            if member.grantID != nil, member.status != .active {
                busy.insert(memberID)
                defer { busy.remove(memberID) }
                await clearGrant(memberID, askService: true)
            }
        case .waitingForRedeem, .awaitingApproval, .bindFailedCheck:
            break
        }
    }

    /// Puts a person who isn't active back to invited with no grant, and
    /// deletes the grant key. With `askService`, `DELETE /grants/{id}` goes
    /// first, in case an approve whose answer never arrived went through.
    private func clearGrant(_ memberID: UUID, askService: Bool) async {
        guard let member = await storedMember(memberID), member.status != .active, let grant = member.grantID else {
            return
        }
        if askService { try? await sharing?.removeGrant(grant) }
        do {
            try await store.setCircleMemberState(.invited, grantID: nil, grantBindMac: nil, for: memberID)
        } catch {
            return
        }
        sharing?.discardGrant(grant)
    }

    /// Declines each matching invite the service has, whatever that gets, and
    /// forgets it on this phone.
    private func forgetInvites(where matches: (OpenInvite) -> Bool) async {
        refreshInvites()
        for invite in invites where matches(invite) {
            let memberID = invite.memberID
            if let memberID, !notSent.contains(memberID) { _ = try? await sharing?.decline(invite.id) }
            try? sharing?.forgetInvite(invite.id)
            statuses[invite.id] = nil
        }
        refreshInvites()
    }

    private func makeInvite(id: UUID, token: Data, code: String, member: CircleMember) -> CircleInvite? {
        guard let host = sharing?.serviceHost, let link = InviteLink(inviteID: id, token: token)?.url(host: host) else {
            return nil
        }
        return CircleInvite(inviteID: id, memberID: member.id, label: member.label, link: link, code: code)
    }

    // MARK: Pending switches

    /// A switch tap laid over the store's value. `settled` once its write has
    /// returned; dropped when a store value has it, or after a few that don't.
    private struct PendingCategories {
        let id = UUID()
        let categories: Set<ShareCategory>
        var settled = false
        var staleValues = 0
    }

    private func prune(countingNewValue: Bool) {
        guard let latest else { return }
        for (memberID, edit) in pending where edit.settled {
            let stored = latest.circle.first { $0.id == memberID }?.categories
            if stored == nil || stored == edit.categories {
                pending[memberID] = nil
            } else if countingNewValue {
                if edit.staleValues >= 2 {
                    pending[memberID] = nil
                } else {
                    pending[memberID]?.staleValues += 1
                }
            }
        }
    }

    /// Runs `work` after every write started before it, so the store sees the
    /// switches in tap order. It finishes even if the calling task is cancelled.
    private func serialized(_ work: @escaping @MainActor () async -> Void) async {
        let previous = writeChain
        let task = Task { @MainActor in
            await previous?.value
            await work()
        }
        writeChain = task
        await task.value
    }
}

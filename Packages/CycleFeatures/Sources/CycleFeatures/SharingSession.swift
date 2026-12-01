import CycleCore
import CycleStore
import Foundation
import Observation

// Sharing in the running app (task 10.1, sharing parts; design.md, "LogStore
// and view models" (the `SyncClient` and `Outbox` bullet), "Invite flow" and
// "Viewer-only mode"; docs/sharing-lifecycle.md). It follows the recipe in
// the header of BackgroundShareSync.swift:
//
// - One `ViewerStore` and one `SyncClient` per open database, in either mode.
//   A tracker can also be someone's Viewer (Req 8.13).
// - Tracker mode adds the `Outbox` and the `ShareUploadCoordinator` on the
//   session's `LogStore`. Viewer-only mode has no `LogStore`, so it has
//   neither (Req 8.12).
// - `ViewerSyncEngine` for "Shared with me" and the background task.
// - While the session runs: the uploads coordinator, the background task's
//   participants, and once, at app open, any pending stop all sharing and
//   then one poll of each open invite (`SyncClient.pollOpenInvites`).
//
// Without an account the services find nothing to do: no Circle member holds a
// grant, no connection exists and no invite is open, so nothing is sent.
//
// The screens plug in here (tasks 8.8 and 8.9): `client` for every invite call,
// `poll(_:)` and `watch(_:)` for the waiting screens and the approval card,
// `inviteStatuses` for what the poll at app open found, and `viewerSync` with
// `pathMonitor` for `SharedWithMeViewModel`. Polls go through this session,
// not straight to `client`, so that a first connection reaches the app
// composition, which then saves the app mode. The Circle reaches all of it
// through `CircleSharing` (CircleViewModel.swift), which this session
// implements at the end of this file.

/// What the app needs to reach the Sharing Service. `AppEnvironment.sharing`;
/// nil turns sharing off.
public struct SharingEnvironment {
    public var baseURL: URL
    public var session: URLSession
    /// The app's one `SecretStore`, the same items `StoreBootstrap`, `AppLock`
    /// and the `DeleteExecutor` use.
    public var secrets: any SecretStore
    public var makePathMonitor: @MainActor () -> any NetworkPathMonitoring
    public var availability: any ProtectedDataAvailability
    /// Registered in `App.init`. Each session sets its participants.
    public var backgroundSync: BackgroundShareSync?
    /// Asks iOS for the next background run, when the app moves to the background.
    public var scheduleBackgroundSync: @MainActor () -> Void
    /// PBKDF2 iterations for the invite keys. Lower only in tests.
    public var inviteIterations: UInt32
    /// Waits between retries. Tests pass one that returns at once.
    public var sleeper: any DeleteRetrySleeper
    public var clock: @Sendable () -> Date
    /// DEBUG builds only, from `-ViewerReminderInSeconds`: every Viewer
    /// reminder fires this many seconds after it is planned (step 25f).
    public var viewerReminderTestDelay: TimeInterval?

    public init(baseURL: URL,
                session: URLSession,
                secrets: any SecretStore,
                makePathMonitor: @escaping @MainActor () -> any NetworkPathMonitoring = { SystemNetworkPathMonitor() },
                availability: any ProtectedDataAvailability,
                backgroundSync: BackgroundShareSync? = nil,
                scheduleBackgroundSync: @escaping @MainActor () -> Void = {},
                inviteIterations: UInt32 = ShareCrypto.defaultInviteIterations,
                sleeper: any DeleteRetrySleeper = ContinuousClockSleeper(),
                clock: @escaping @Sendable () -> Date = { Date() }) {
        self.baseURL = baseURL
        self.session = session
        self.secrets = secrets
        self.makePathMonitor = makePathMonitor
        self.availability = availability
        self.backgroundSync = backgroundSync
        self.scheduleBackgroundSync = scheduleBackgroundSync
        self.inviteIterations = inviteIterations
        self.sleeper = sleeper
        self.clock = clock
    }

    /// This build's Sharing Service host: invite links are read for it only.
    public var host: String? { baseURL.host }

    /// The server step of delete everything. The executor is made before the
    /// database opens, so this needs none.
    public var accountDeleter: SharingAccountDeleter {
        SharingAccountDeleter(baseURL: baseURL, session: session, secrets: secrets, clock: clock)
    }

    /// The app's: the base URL in the Info.plist (Config/*.xcconfig), the
    /// Keychain, `NWPathMonitor` and the system's protected data state. Nil
    /// when the Info.plist has no base URL.
    public static func live(backgroundSync: BackgroundShareSync? = nil) -> SharingEnvironment? {
        guard let baseURL = SharingServiceConfiguration.baseURL() else { return nil }
        #if canImport(UIKit) && os(iOS)
        let availability: any ProtectedDataAvailability = SystemProtectedDataAvailability()
        #else
        let availability: any ProtectedDataAvailability = AlwaysAvailableProtectedData()
        #endif
        #if canImport(BackgroundTasks) && os(iOS)
        let schedule: @MainActor () -> Void = { try? BackgroundShareSync.schedule() }
        #else
        let schedule: @MainActor () -> Void = {}
        #endif
        return SharingEnvironment(baseURL: baseURL, session: SharingServiceConfiguration.makeSession(),
                                  secrets: KeychainSecretStore(), availability: availability,
                                  backgroundSync: backgroundSync, scheduleBackgroundSync: schedule)
    }
}

/// The sharing services of one open session. See the file header.
@MainActor
@Observable
public final class SharingSession {
    public let client: SyncClient
    public let invites: InviteSecrets
    public let viewerStore: ViewerStore
    public let viewerSync: ViewerSyncEngine
    /// The Viewer's "expected soon" reminders, in both modes (step 25f).
    public let viewerReminders: ViewerReminderScheduler
    /// Tracker mode only.
    public let outbox: Outbox?
    /// Tracker mode only. After approving a person, call `flushNow()`.
    public let uploads: ShareUploadCoordinator?
    /// For `SharedWithMeViewModel`.
    public let pathMonitor: any NetworkPathMonitoring
    /// This build's Sharing Service host, which invite links point at.
    public let serviceHost: String?

    /// The latest poll result for each invite, from the poll at app open,
    /// `poll(_:)` and `watch(_:)`.
    public private(set) var inviteStatuses: [UUID: InvitePollResult] = [:]
    /// True once the work at app open has run.
    public private(set) var appOpenFinished = false

    /// Called with the invite id when a poll added a connection after a
    /// passing grant key check. The app composition saves the app mode here.
    @ObservationIgnored var onConnectionAdded: (@MainActor (UUID) -> Void)?
    @ObservationIgnored private let backgroundSync: BackgroundShareSync?
    @ObservationIgnored private let secrets: any SecretStore
    @ObservationIgnored private var services: Task<Void, Never>?

    init(client: SyncClient, invites: InviteSecrets, viewerStore: ViewerStore, outbox: Outbox?,
         uploads: ShareUploadCoordinator?, pathMonitor: any NetworkPathMonitoring,
         backgroundSync: BackgroundShareSync?, secrets: any SecretStore, serviceHost: String?,
         makeViewerReminders: (ViewerSyncEngine) -> ViewerReminderScheduler) {
        self.client = client
        self.invites = invites
        self.viewerStore = viewerStore
        let viewerSync = ViewerSyncEngine(store: viewerStore, fetcher: client)
        self.viewerSync = viewerSync
        viewerReminders = makeViewerReminders(viewerSync)
        self.outbox = outbox
        self.uploads = uploads
        self.pathMonitor = pathMonitor
        self.backgroundSync = backgroundSync
        self.secrets = secrets
        self.serviceHost = serviceHost
    }

    /// The services for `database`: with the uploads side when `store` is
    /// given (tracker mode), without it in viewer-only mode. Throws when the
    /// Keychain cannot be read.
    ///
    /// `notifications` schedules the Viewer reminders. In tracker mode their
    /// default text also avoids the user's own word, read from `store`.
    static func make(_ environment: SharingEnvironment, database: AppDatabase, store: (any LogStore)?,
                     clock: DayClock, notifications: any UserNotificationCenter) throws -> SharingSession {
        let viewerStore = try ViewerStore(database: database, secrets: environment.secrets)
        let client = SyncClient(baseURL: environment.baseURL, session: environment.session, database: database,
                                secrets: environment.secrets, viewerStore: viewerStore, clock: environment.clock,
                                sleeper: environment.sleeper, inviteIterations: environment.inviteIterations)
        let pathMonitor = environment.makePathMonitor()
        var outbox: Outbox?
        var uploads: ShareUploadCoordinator?
        if let store {
            let made = Outbox(database: database, log: store, today: { clock.today() },
                              sealer: SnapshotSealer(secrets: environment.secrets), uploader: client,
                              availability: environment.availability)
            outbox = made
            uploads = ShareUploadCoordinator(store: store, outbox: made, pathMonitor: pathMonitor, clock: clock)
        }
        return SharingSession(client: client, invites: InviteSecrets(database: database, secrets: environment.secrets),
                              viewerStore: viewerStore, outbox: outbox, uploads: uploads, pathMonitor: pathMonitor,
                              backgroundSync: environment.backgroundSync, secrets: environment.secrets,
                              serviceHost: environment.host,
                              makeViewerReminders: { sync in
                                  let viewerWord: @Sendable () async -> String?
                                  var wordChanges: (@Sendable () async -> AsyncStream<String?>)?
                                  if let store {
                                      viewerWord = { try? await store.snapshot().settings.periodWord }
                                      wordChanges = { Self.wordChanges(of: store) }
                                  } else {
                                      viewerWord = { nil }
                                  }
                                  return ViewerReminderScheduler(store: viewerStore, sync: sync, center: notifications,
                                                                 clock: clock, viewerWord: viewerWord,
                                                                 wordChanges: wordChanges,
                                                                 testDelay: environment.viewerReminderTestDelay)
                              })
    }

    /// The user's own word as typed, each time it changes, for the Viewer
    /// reminders' default text (step 25f).
    nonisolated static func wordChanges(of store: any LogStore) -> AsyncStream<String?> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let task = Task {
                var last: String??
                for await log in store.observe() {
                    let word = log.settings.periodWord
                    guard last != .some(word) else { continue }
                    last = .some(word)
                    continuation.yield(word)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: Running

    /// Hands the background task its participants, runs the uploads
    /// coordinator, and does the work at app open once.
    func start() {
        guard services == nil else { return }
        backgroundSync?.uploads = uploads
        backgroundSync?.viewer = viewerSync
        backgroundSync?.viewerReminders = viewerReminders
        let uploads = self.uploads
        let viewerReminders = self.viewerReminders
        services = Task { [weak self] in
            await withTaskGroup(of: Void.self) { group in
                if let uploads {
                    group.addTask { await uploads.run() }
                }
                group.addTask { await viewerReminders.run() }
                group.addTask { await self?.openApp() }
            }
        }
    }

    /// Stops everything `start()` started, and waits until it has stopped.
    func stop() async {
        backgroundSync?.uploads = nil
        backgroundSync?.viewer = nil
        backgroundSync?.viewerReminders = nil
        guard let running = services else { return }
        services = nil
        running.cancel()
        await running.value
    }

    /// At app open: any stop all sharing stored as unconfirmed goes out
    /// first, then each open invite is polled once. Failures wait for the
    /// next app open or the waiting screens.
    func openApp() async {
        try? await client.sendPendingStopAll()
        guard !Task.isCancelled else { return }
        if let results = try? await client.pollOpenInvites() {
            for (id, result) in results {
                if case .success(let status) = result { record(status, for: id) }
            }
        }
        appOpenFinished = true
    }

    // MARK: Polls for the screens

    /// One poll of the open invite `inviteID` in this phone's role.
    public func poll(_ inviteID: UUID) async throws -> InvitePollResult {
        let result = try await client.pollInvite(inviteID)
        record(result, for: inviteID)
        return result
    }

    /// For a waiting screen: `SyncClient.watchInvite(_:)`, with each result
    /// recorded here first.
    public func watch(_ inviteID: UUID) -> AsyncStream<Result<InvitePollResult, any Error>> {
        let source = client.watchInvite(inviteID)
        return AsyncStream { continuation in
            let task = Task { @MainActor [weak self] in
                for await result in source {
                    if case .success(let status) = result { self?.record(status, for: inviteID) }
                    continuation.yield(result)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func record(_ result: InvitePollResult, for inviteID: UUID) {
        inviteStatuses[inviteID] = result
        if case .recipient(.connected) = result {
            onConnectionAdded?(inviteID)
        }
    }
}

// MARK: - The Circle's calls

extension SharingSession: CircleSharing {
    public func createInvite(for memberID: UUID) async throws -> CreatedInvite {
        try await client.createInvite(for: memberID)
    }

    public func resendInvite(_ inviteID: UUID) async throws {
        try await client.sendCreate(inviteID)
    }

    public func ownerInvites() throws -> [OpenInvite] {
        try invites.openInvites().filter { $0.role == .owner }
    }

    public func inviteSecret(_ inviteID: UUID) throws -> InviteSecret? {
        try invites.secret(for: inviteID)
    }

    public func approve(_ bind: BindForApproval, grantID: GrantID, owner: OwnerDisplay) async throws
        -> OwnerInviteCallOutcome {
        try await client.approve(bind, grantID: grantID, owner: owner)
    }

    public func reject(_ inviteID: UUID, bindMac: Data) async throws -> OwnerInviteCallOutcome {
        try await client.reject(inviteID, bindMac: bindMac)
    }

    public func decline(_ inviteID: UUID) async throws -> OwnerInviteCallOutcome {
        try await client.decline(inviteID)
    }

    public func removeGrant(_ grant: GrantID) async throws {
        try await client.removeGrant(grant)
    }

    public func stopAllSharing() async throws {
        try await client.stopAllSharing()
    }

    public func sendPendingStopAll() async throws {
        try await client.sendPendingStopAll()
    }

    public func stopAllPendingSince() async throws -> Date? {
        try await client.stopAllPendingSince()
    }

    public func forgetInvite(_ inviteID: UUID) throws {
        try invites.apply(.removedByOwner, to: inviteID)
    }

    public func approvedElsewhere(_ inviteID: UUID) throws {
        try invites.apply(.approveSucceeded, to: inviteID)
    }

    public func discardGrant(_ grant: GrantID) {
        try? GrantKeys.remove(for: grant, from: secrets)
    }

    public func flushUploads() {
        uploads?.flushNow()
    }

    /// `ViewerStore.updates()`, reduced to each connection's owner. A change
    /// that leaves every owner the same, such as a card going to checking, is
    /// not passed on.
    public func sharedWithMeOwners() async -> AsyncStream<[OwnerDisplay?]> {
        let updates = await viewerStore.updates()
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let task = Task {
                var last: [OwnerDisplay?]?
                for await list in updates {
                    let owners = list.map(\.card.owner)
                    guard owners != last else { continue }
                    last = owners
                    continuation.yield(owners)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

// MARK: - The recipient's calls

extension SharingSession: RecipientSharing {
    public func openInvite(_ inviteID: UUID) throws -> OpenInvite? {
        try invites.invite(inviteID)
    }

    public func storeCode(_ code: String, displayName: String, for inviteID: UUID) throws {
        try invites.setCode(code, for: inviteID)
        try invites.setDisplayName(displayName, for: inviteID)
    }

    public func redeem(_ inviteID: UUID, displayName: String) async throws -> RedeemOutcome {
        try await client.redeem(inviteID, displayName: displayName)
    }

    public func checkCode(for inviteID: UUID) throws -> String? {
        guard let identity = try SharingIdentity.load(from: secrets) else { return nil }
        return ShareCrypto.checkCode(viewerPub: identity.agreementKey.publicKey.rawRepresentation, inviteId: inviteID)
    }
}

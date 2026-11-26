import CycleCore
import CycleStore
import Foundation
import Observation

// AppComposition: what the app runs from launch to delete everything (task 10.1;
// design.md, "Architecture", "Delete everything", "LogStore and view models",
// "Viewer-only mode", "Invite flow" and the error handling table; Req 8.4, 8.12,
// 9.4, 9.5, 9.7, 9.10, 11.3, 12.1, 12.2).
//
// Startup order
// -------------
// 1. `DeleteExecutor.resume()`, before anything opens the database. Any phase
//    but `intact` means a delete is in progress: the app shows the delete
//    progress screen and never opens the store (`.deleting`). The executor's
//    server step is `SharingAccountDeleter`, which needs no database.
// 2. `StoreBootstrap.open()`, which runs `FirstLaunchCleanup` first. It throws
//    when the Keychain can't be read (for example a launch while the phone is
//    locked). That is not a missing key: the app shows a neutral retry screen
//    (`.unavailable`) and tries again when the scene becomes active.
//    Then, once per process, Costume with Shuffle picks this launch's variant
//    and stores it (`CostumeShuffler`), so every themed view draws in it.
// 3. `AppLock`, made only now, after first-launch cleanup, so a passcode left by
//    an earlier install is gone before the lock reads it (task 6.6).
// 4. The mode, from `settings` without a `LogStore` (`AppModeRecord`):
//    - `.viewerOnly` saved: viewer-only mode.
//    - onboarding finished: tracker mode.
//    - neither (a phone with nothing else on it): viewer-only mode, unsaved,
//      when an invite link was opened or a recipient's invite is in progress;
//      otherwise onboarding.
// 5. Tracker mode and onboarding: the `LogStore`, then (DEBUG only)
//    `prepareStore`, then one snapshot to choose onboarding or the tabs.
//    Viewer-only mode makes no `LogStore`, `ReminderScheduler` or
//    `ReminderCoordinator` (Req 8.12).
// 6. Sharing (`SharingSession`), when the build has a Sharing Service: the
//    `ViewerStore`, `SyncClient` and `ViewerSyncEngine`, plus the `Outbox` and
//    `ShareUploadCoordinator` in tracker mode and onboarding.
// 7. An opened invite link is stored (`InviteSecrets.addRecipientInvite`) and
//    routed to `recipientInvite`.
// 8. The session's long-lived services start: the `ReminderCoordinator`, the
//    uploads coordinator and the background task's participants, and once,
//    at app open, any pending stop all sharing, then one poll of each open
//    invite.
//
// What lives where
// ----------------
// - `AppSession` (tracker mode and onboarding) and `ViewerOnlySession` hold
//   what has no screen state and stays alive while the app lock is shut: the
//   database, the lock, sharing and, in tracker mode, the store, the one
//   `ReminderScheduler` (shared by the coordinator and Settings) and the
//   `ReminderCoordinator`.
// - Everything that shows log data or another person's data is built inside
//   an `UnlockedScope`'s `make` closure, so the lock tears it down (Req 9.5):
//   `OnboardingViewModel` during onboarding, `TrackerModels` after it, and
//   `ViewerOnlyModels` in viewer-only mode. The daily entry and Settings view
//   models are made on demand from `TrackerModels` and held by the screens
//   under the lock gate, so they go with it too.
// - One owner runs the shared `LogViewModel`: `TrackerModels`, for as long as it
//   lives. Today, the Calendar and Insights only read it (`runsLog: false`;
//   `InsightsViewModel(log:)` never runs it). The owner also moves it to a new
//   day on the system's day, clock and time zone changes and, through
//   `sceneBecameActive()`, on return to the foreground.
//
// Invite links
// ------------
// `openInviteLink(_:)` keeps a valid link as `pendingInviteLink`. Once a
// session is open it is stored with `InviteSecrets.addRecipientInvite` and
// becomes `recipientInvite`, which the recipient's screens show (task 8.9;
// `makeRecipientInvite(_:)` on `TrackerModels` and `ViewerOnlyModels`):
// - On a phone with nothing else on it (onboarding never finished, no saved
//   mode) the app switches to viewer-only mode, without saving it.
// - In tracker mode the tabs stay, and the invite shows over them.
// - The stored mode becomes `.viewerOnly` only when a poll adds the first
//   connection after a passing grant key check (`SharingSession.onConnectionAdded`).
// - "Remove this invite" (`removeRecipientInvite()`) deletes it through the
//   invite secret rules. On a phone with nothing else on it, the app returns
//   to the start screen a new install shows.
// The owner's side (task 8.8) uses `TrackerModels.sharing`.
//
// The costume start-up animation
// ------------------------------
// A costume variant's start-up animation plays at most once per cold launch
// (Req 11.10). The flag lives here, above the lock, and is not persisted:
// `AppLockGate` drops its content when it locks, so a flag kept there would
// replay the animation after every unlock. The first unlocked tracker
// appearance calls `consumeStartUp()` whether or not the animation then plays
// (Reduce Motion, VoiceOver, an invite over the tabs). "Play start-up" in
// Settings is `requestStartUpReplay()`, which the tabs take once.
//
// Delete everything (`DeleteEverythingPerforming`)
// ------------------------------------------------
// Stop the reminder coordinator, sharing and the shared log, drop the session
// and every view model (the phase becomes `.deleting`), then
// `confirm(closing:)` with the open database. Only `confirm` throwing makes
// this throw, and then the tracker phase is rebuilt on the same, still intact,
// store. Once the executor reaches `erased`, "Start again" bootstraps a fresh
// store with a new `AppLock` (the old one still believes a passcode exists)
// and shows onboarding. Viewer-only mode deletes the same way from its own
// Settings (`ViewerOnlyModels.makeSettings()`): it has no `LogStore`, so only
// sharing stops first, and a failed confirm rebuilds viewer-only mode.

/// What the composition makes and opens. The app uses `live(prepareStore:)`;
/// tests pass in-memory secrets, temporary folders and fakes.
public struct AppEnvironment {
    /// The delete executor, made once at the first launch attempt.
    public var makeDeleteExecutor: @MainActor () throws -> DeleteExecutor
    /// `StoreBootstrap.open()`: first-launch cleanup, then the database.
    public var openDatabase: @MainActor () throws -> AppDatabase
    /// A new app lock. Called after `openDatabase`, once per session.
    public var makeAppLock: @MainActor () -> AppLock
    public var makeStore: @MainActor (AppDatabase) -> any LogStore
    public var makeNotificationCenter: @MainActor () -> any UserNotificationCenter
    public var clock: DayClock
    /// Where the system posts day, clock and time zone changes.
    public var notificationCenter: NotificationCenter
    public var exportWriter: any ExportFileWriting
    /// Runs once on each newly opened store, before anything reads it. The app
    /// uses it only in DEBUG builds, for the sample history.
    public var prepareStore: @MainActor (any LogStore) async -> Void
    /// This build's Sharing Service host. Invite links for any other host are
    /// ignored, and with none every link is.
    public var serviceHost: String?
    /// The Sharing Service. Nil: no sharing, no viewer-only mode, and an
    /// invite link stays pending.
    public var sharing: SharingEnvironment?
    /// Costume with Shuffle. Nil: the stored pick is never changed, so
    /// Shuffle shows the same variant every launch.
    public var costumeShuffler: CostumeShuffler?

    public init(makeDeleteExecutor: @escaping @MainActor () throws -> DeleteExecutor,
                openDatabase: @escaping @MainActor () throws -> AppDatabase,
                makeAppLock: @escaping @MainActor () -> AppLock,
                makeStore: @escaping @MainActor (AppDatabase) -> any LogStore = { GRDBLogStore(database: $0) },
                makeNotificationCenter: @escaping @MainActor () -> any UserNotificationCenter,
                clock: DayClock = .system,
                notificationCenter: NotificationCenter = .default,
                exportWriter: any ExportFileWriting = TemporaryExportFileWriter(),
                prepareStore: @escaping @MainActor (any LogStore) async -> Void = { _ in },
                serviceHost: String? = nil,
                sharing: SharingEnvironment? = nil,
                costumeShuffler: CostumeShuffler? = nil) {
        self.makeDeleteExecutor = makeDeleteExecutor
        self.openDatabase = openDatabase
        self.makeAppLock = makeAppLock
        self.makeStore = makeStore
        self.makeNotificationCenter = makeNotificationCenter
        self.clock = clock
        self.notificationCenter = notificationCenter
        self.exportWriter = exportWriter
        self.prepareStore = prepareStore
        self.serviceHost = serviceHost ?? sharing?.host
        self.sharing = sharing
        self.costumeShuffler = costumeShuffler
    }

    /// The app's real locations, the Keychain, `LocalAuthentication`, the
    /// system notification center and the Sharing Service in the Info.plist.
    /// Making it touches nothing; `launch()` does.
    public static func live(costumeShuffler: CostumeShuffler,
                            prepareStore: @escaping @MainActor (any LogStore) async -> Void = { _ in },
                            backgroundSync: BackgroundShareSync? = nil,
                            viewerReminderTestDelay: TimeInterval? = nil) -> AppEnvironment {
        var sharing = SharingEnvironment.live(backgroundSync: backgroundSync)
        sharing?.viewerReminderTestDelay = viewerReminderTestDelay
        // The executor is made before the database opens, so its server step
        // is the account delete alone, which needs no database.
        let server: any AccountDeleting = sharing?.accountDeleter ?? NoSharingAccount()
        return AppEnvironment(
            makeDeleteExecutor: { try DeleteExecutor.live(server: server) },
            openDatabase: { try StoreBootstrap.live().open().database },
            makeAppLock: { AppLock.live() },
            makeNotificationCenter: { SystemUserNotificationCenter() },
            prepareStore: prepareStore,
            sharing: sharing,
            costumeShuffler: costumeShuffler
        )
    }
}

/// The server step of delete everything in a build with no Sharing Service,
/// such as a test environment.
///
/// It is never called: the executor calls the server only when an identity
/// signing key is stored, and without a Sharing Service nothing creates one.
/// If it were called, throwing keeps the delete in "sharing has not ended"
/// and retrying, rather than claiming the account was erased.
public struct NoSharingAccount: AccountDeleting {
    public struct NoSharingService: Error, Equatable {}

    public init() {}

    public func deleteAccount() async throws -> AccountDeletionOutcome {
        throw NoSharingService()
    }
}

// MARK: - Sessions

/// What stays alive while the store is open, locked or not, in tracker mode
/// and onboarding: services with no screen state.
@MainActor
public final class AppSession {
    public let database: AppDatabase
    public let store: any LogStore
    public let lock: AppLock
    /// The app's one scheduler, shared by `reminders` and Settings.
    public let scheduler: ReminderScheduler
    public let reminders: ReminderCoordinator
    public let clock: DayClock
    /// Sharing, when the build has a Sharing Service.
    public let sharing: SharingSession?

    private var services: Task<Void, Never>?

    init(database: AppDatabase, store: any LogStore, lock: AppLock, scheduler: ReminderScheduler,
         reminders: ReminderCoordinator, clock: DayClock, sharing: SharingSession?) {
        self.database = database
        self.store = store
        self.lock = lock
        self.scheduler = scheduler
        self.reminders = reminders
        self.clock = clock
        self.sharing = sharing
    }

    /// Starts the long-lived services. They run while the app is locked too.
    func startServices() {
        guard services == nil else { return }
        let reminders = self.reminders
        services = Task { await reminders.run() }
        sharing?.start()
    }

    /// Stops the services and waits until they have stopped reading the store.
    func stopServices() async {
        await sharing?.stop()
        guard let running = services else { return }
        services = nil
        running.cancel()
        await running.value
    }
}

/// What stays alive in viewer-only mode: the database, the lock and sharing.
/// There is no `LogStore` (Req 8.12).
///
/// Observable, so a screen that reads `isModeSaved` follows it at once: an
/// invite opened after the first connection offers Close (step 25c).
@MainActor
@Observable
public final class ViewerOnlySession {
    public let database: AppDatabase
    public let lock: AppLock
    public let sharing: SharingSession
    public let clock: DayClock
    /// `.viewerOnly` is the stored app mode. False on a fresh install opened
    /// from an invite link, until its first connection is added.
    public private(set) var isModeSaved: Bool

    init(database: AppDatabase, lock: AppLock, sharing: SharingSession, clock: DayClock, isModeSaved: Bool) {
        self.database = database
        self.lock = lock
        self.sharing = sharing
        self.clock = clock
        self.isModeSaved = isModeSaved
    }

    func startServices() {
        sharing.start()
    }

    func stopServices() async {
        await sharing.stop()
    }

    /// Saves `.viewerOnly` once. Called when the first connection is added.
    func saveMode() {
        guard !isModeSaved else { return }
        do {
            try database.saveAppMode(.viewerOnly)
            isModeSaved = true
        } catch {
            // The next connection, or the next launch's poll, tries again.
        }
    }
}

// MARK: - Unlocked models

/// The tracker-mode view models, built inside the unlocked scope and dropped
/// when the app locks (Req 9.5).
///
/// It owns the run of the shared `LogViewModel` that Today, the Calendar and
/// Insights read, from when the scope makes it until it is dropped, and moves
/// it to a new day on the system's day, clock and time zone changes.
@MainActor
public final class TrackerModels {
    public let log: LogViewModel
    public let today: TodayViewModel
    public let calendar: CalendarViewModel
    public let insights: InsightsViewModel
    /// Circle, Add a person, Preview, Invite and person detail (task 8.8).
    /// Drive it with `run()` while the tab exists, and `watchInvites()` while
    /// the Circle tab is on screen.
    public let circle: CircleViewModel

    private let session: AppSession
    private let deleter: any DeleteEverythingPerforming
    private let exportWriter: any ExportFileWriting
    private let costumeShuffler: CostumeShuffler?
    /// The run of `log`. Cancelled by `stopFollowing()` or when this is dropped.
    nonisolated(unsafe) private var following: Task<Void, Never>?

    init(session: AppSession, deleter: any DeleteEverythingPerforming, exportWriter: any ExportFileWriting,
         costumeShuffler: CostumeShuffler? = nil) {
        self.session = session
        self.deleter = deleter
        self.exportWriter = exportWriter
        self.costumeShuffler = costumeShuffler
        log = LogViewModel(store: session.store, clock: session.clock)
        today = TodayViewModel(store: session.store, log: log, runsLog: false)
        calendar = CalendarViewModel(log: log, runsLog: false)
        insights = InsightsViewModel(log: log)
        circle = CircleViewModel(store: session.store, sharing: session.sharing, clock: session.clock)
    }

    deinit {
        following?.cancel()
    }

    /// Sharing: `circle` uses it through `CircleSharing`. Nil when the build
    /// has no Sharing Service.
    public var sharing: SharingSession? { session.sharing }

    /// The daily entry for `day`, or for today when nil. Each call makes a new
    /// one; the screen that shows it keeps it.
    public func makeDailyEntry(for day: LocalDay?) -> DailyEntryViewModel {
        DailyEntryViewModel(store: session.store, day: day, clock: session.clock)
    }

    /// The recipient's screens for an invite opened in tracker mode (task
    /// 8.9), shown over the tabs. Nil when the build has no Sharing Service.
    /// Each call makes a new one; the screen keeps it.
    public func makeRecipientInvite(_ route: RecipientInviteRoute) -> RecipientInviteViewModel? {
        session.sharing.map { RecipientInviteViewModel(inviteID: route.inviteID, sharing: $0) }
    }

    /// "Shared with me" in tracker mode (task 8.15), opened from the row at
    /// the bottom of the Circle: the connections this phone has as someone's
    /// Viewer (Req 8.13), on the same `ViewerStore` as viewer-only mode. Nil
    /// when the build has no Sharing Service. Each call makes a new one; the
    /// screen keeps it, and runs it only while it is open and the app is
    /// active.
    public func makeSharedWithMe() -> SharedWithMeViewModel? {
        session.sharing.map {
            SharedWithMeViewModel(engine: $0.viewerSync, pathMonitor: $0.pathMonitor, reminders: $0.viewerReminders)
        }
    }

    /// Settings, on the session's store, lock and scheduler.
    public func makeSettings() -> SettingsViewModel {
        SettingsViewModel(store: session.store, appLock: session.lock, scheduler: session.scheduler,
                          deleter: deleter, mode: .tracker, clock: session.clock, exportWriter: exportWriter,
                          costumeShuffler: costumeShuffler)
    }

    /// Derives what the screens show again for the current day.
    public func refreshToday() {
        log.refreshToday()
    }

    func startFollowing(changesOn center: NotificationCenter) {
        guard following == nil else { return }
        let log = self.log
        following = Task { await Self.follow(log, center: center) }
    }

    /// Stops the run of `log` and waits until it has stopped reading the store.
    func stopFollowing() async {
        guard let running = following else { return }
        following = nil
        running.cancel()
        await running.value
    }

    private static func follow(_ log: LogViewModel, center: NotificationCenter) async {
        let changes = ReminderCoordinator.posts(of: ReminderCoordinator.clockChangeNotifications, on: center)
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                for await _ in changes { await log.refreshToday() }
            }
            await log.run()
            group.cancelAll()
        }
    }
}

/// The viewer-only view models, built inside the unlocked scope because they
/// hold another person's data (Req 9.5).
@MainActor
@Observable
public final class ViewerOnlyModels {
    /// "Shared with me" (task 8.9). Drive it with `run()` while the scene is
    /// active.
    public let sharedWithMe: SharedWithMeViewModel
    public let sharing: SharingSession
    /// The stored theme choice, for `Theme.resolved`, followed while `run()`
    /// runs.
    public private(set) var themeID: String?
    /// The stored Shuffle pick, for `Theme.resolved`, followed while `run()`
    /// runs.
    public private(set) var costumePick: String?

    @ObservationIgnored private let session: ViewerOnlySession
    @ObservationIgnored private let settings: SettingsRecordStore
    @ObservationIgnored private let deleter: any DeleteEverythingPerforming
    @ObservationIgnored private let costumeShuffler: CostumeShuffler?

    init(session: ViewerOnlySession, deleter: any DeleteEverythingPerforming, costumeShuffler: CostumeShuffler? = nil) {
        self.session = session
        self.deleter = deleter
        self.costumeShuffler = costumeShuffler
        sharing = session.sharing
        settings = SettingsRecordStore(database: session.database)
        sharedWithMe = SharedWithMeViewModel(engine: session.sharing.viewerSync,
                                             pathMonitor: session.sharing.pathMonitor,
                                             reminders: session.sharing.viewerReminders)
        let stored = try? settings.current()
        themeID = stored?.themeId
        costumePick = stored?.costumeLastPick
    }

    /// Follows the stored theme choice and pick until the calling task is
    /// cancelled.
    public func run() async {
        for await value in settings.observe() {
            if value.themeId != themeID { themeID = value.themeId }
            if value.costumeLastPick != costumePick { costumePick = value.costumeLastPick }
        }
    }

    /// Settings in viewer-only mode: the theme, the app lock, the privacy
    /// summary and delete everything. Each call makes a new one; the sheet
    /// that shows it keeps it.
    public func makeSettings() -> SettingsViewModel {
        SettingsViewModel(viewerOnly: settings, appLock: session.lock, deleter: deleter, clock: session.clock,
                          costumeShuffler: costumeShuffler)
    }

    /// The recipient's screens for `route`. Each call makes a new one, which
    /// reads the invite's stored state; the screen keeps it.
    public func makeRecipientInvite(_ route: RecipientInviteRoute) -> RecipientInviteViewModel {
        RecipientInviteViewModel(inviteID: route.inviteID, sharing: sharing)
    }
}

// MARK: - Phases

/// What the app root shows.
public enum AppPhase {
    /// Resuming a delete, opening the store and reading it. Shows nothing.
    case launching
    /// The store could not be opened, usually because the phone is locked and
    /// the Keychain can't be read. A neutral retry screen, never any data.
    case unavailable
    /// Delete everything is in progress or finished, until "Start again".
    case deleting(DeleteProgressViewModel)
    /// First run in tracker mode.
    case onboarding(AppSession, UnlockedScope<OnboardingViewModel>)
    /// The four tabs. The scope's content is nil while locked.
    case tracker(AppSession, UnlockedScope<TrackerModels>)
    /// "Shared with me" and the recipient's side of the invite flow, with no
    /// `LogStore` (Req 8.12). The scope's content is nil while locked.
    case viewerOnly(ViewerOnlySession, UnlockedScope<ViewerOnlyModels>)

    public enum Kind: Hashable, Sendable {
        case launching, unavailable, deleting, onboarding, tracker, viewerOnly
    }

    public var kind: Kind {
        switch self {
        case .launching: .launching
        case .unavailable: .unavailable
        case .deleting: .deleting
        case .onboarding: .onboarding
        case .tracker: .tracker
        case .viewerOnly: .viewerOnly
        }
    }

    /// The open session, in the onboarding and tracker phases.
    public var session: AppSession? {
        switch self {
        case .onboarding(let session, _), .tracker(let session, _): session
        case .launching, .unavailable, .deleting, .viewerOnly: nil
        }
    }

    /// Sharing, in any phase with an open session.
    public var sharing: SharingSession? {
        switch self {
        case .onboarding(let session, _), .tracker(let session, _): session.sharing
        case .viewerOnly(let session, _): session.sharing
        case .launching, .unavailable, .deleting: nil
        }
    }
}

/// The invite the recipient's screens show (task 8.9).
public struct RecipientInviteRoute: Identifiable, Hashable, Sendable {
    public let inviteID: UUID
    public var id: UUID { inviteID }
}

// MARK: - Composition

/// The app's launch state machine and its delete everything.
@MainActor
@Observable
public final class AppComposition {
    public private(set) var phase: AppPhase = .launching
    /// The last valid invite link the app was opened with, until a session is
    /// open to store it (task 7.9). In memory only, and never logged: it
    /// carries the invite token.
    public private(set) var pendingInviteLink: InviteLink?
    /// The recipient's invite the screens show: from an opened link, or the
    /// one in progress at launch. Nil when there is none to show.
    public private(set) var recipientInvite: RecipientInviteRoute?

    /// "Play start-up" was tapped and the tabs have not taken it yet.
    public private(set) var startUpReplayRequested = false

    @ObservationIgnored private let environment: AppEnvironment
    private var executor: DeleteExecutor?
    @ObservationIgnored private var launchTask: Task<Void, Never>?
    /// This process already resolved Shuffle (or found it not chosen).
    @ObservationIgnored private var costumeResolved = false
    /// This cold launch's start-up animation was already taken.
    @ObservationIgnored private var startUpConsumed = false

    public init(environment: AppEnvironment) {
        self.environment = environment
    }

    // MARK: Launching

    /// Runs the startup order once, from `.launching` or `.unavailable`. Call it
    /// from the root view's `.task`. Waits for a launch already in progress.
    public func launch() async {
        startLaunchIfNeeded()
        await launchTask?.value
    }

    /// "Try again" on the unavailable screen.
    public func retry() {
        startLaunchIfNeeded()
    }

    // MARK: Invite links

    /// `.onOpenURL`: keeps `url` when it is a valid invite link for this
    /// build's host, ignores anything else, and returns whether it kept it. A
    /// newer valid link replaces an older one. With a session open, the link
    /// is stored and shown at once (`handlingInviteLink` finishes when it has
    /// been); during launch, once the session opens.
    @discardableResult
    public func openInviteLink(_ url: URL) -> Bool {
        guard let host = environment.serviceHost, let link = InviteLink(url: url, host: host) else { return false }
        pendingInviteLink = link
        if launchTask == nil {
            handlingInviteLink = Task { await self.handlePendingInviteLink() }
        }
        return true
    }

    /// The handling of the last link opened while a session was open. For tests.
    @ObservationIgnored private(set) var handlingInviteLink: Task<Void, Never>?

    /// Hands the pending invite link over and forgets it.
    public func takePendingInviteLink() -> InviteLink? {
        defer { pendingInviteLink = nil }
        return pendingInviteLink
    }

    /// "Remove this invite": deletes the invite from this phone through the
    /// invite secret rules, without contacting the service. On a phone with
    /// nothing else on it, the app returns to the start screen a new install
    /// shows. When the Keychain cannot be written, nothing changes.
    public func removeRecipientInvite() async {
        guard let route = recipientInvite, let sharing = phase.sharing else { return }
        do {
            try sharing.invites.apply(.removedByRecipient, to: route.inviteID)
        } catch {
            return
        }
        recipientInvite = nil
        guard case .viewerOnly(let session, _) = phase, !session.isModeSaved else { return }
        if let next = Self.recipientInviteInProgress(sharing.invites) {
            recipientInvite = RecipientInviteRoute(inviteID: next)
        } else {
            await leaveViewerOnly(session)
        }
    }

    /// Hides the invite without removing it, where the app has something else
    /// to show: the tabs, or a saved viewer-only mode. It stays stored.
    public func dismissRecipientInvite() {
        if case .viewerOnly(let session, _) = phase, !session.isModeSaved { return }
        recipientInvite = nil
    }

    /// "Start tracking" in viewer-only mode (task 8.9): the stored mode becomes
    /// `.tracker`, and the app moves to cycle onboarding, or the tabs when
    /// onboarding finished before. The connections stay.
    public func startTracking() async {
        guard case .viewerOnly(let session, _) = phase else { return }
        do {
            try session.database.saveAppMode(.tracker)
        } catch {
            return
        }
        await leaveViewerOnly(session)
    }

    // MARK: Phase changes

    /// The last onboarding screen stored its answers: show the tabs.
    public func finishOnboarding() {
        guard case .onboarding(let session, _) = phase else { return }
        enterTracker(session)
    }

    /// The scene became active: try a failed launch again, store an invite
    /// link that could not be stored before, and bring "today", the reminders
    /// and the uploads up to date after time spent suspended. The delete
    /// progress screen retries the executor itself on `.active`.
    public func sceneBecameActive() {
        switch phase {
        case .unavailable:
            retry()
        case .tracker(let session, let scope):
            scope.content?.refreshToday()
            let reminders = session.reminders
            let uploads = session.sharing?.uploads
            let viewerReminders = session.sharing?.viewerReminders
            Task {
                await reminders.refresh()
                await uploads?.refresh()
                await viewerReminders?.refresh()
            }
        case .viewerOnly(let session, _):
            let viewerReminders = session.sharing.viewerReminders
            Task { await viewerReminders.refresh() }
        case .launching, .deleting, .onboarding:
            break
        }
        if pendingInviteLink != nil {
            Task { await handlePendingInviteLink() }
        }
    }

    /// The scene moved to the background: ask iOS for the next background
    /// sharing run.
    public func sceneEnteredBackground() {
        guard phase.sharing != nil else { return }
        environment.sharing?.scheduleBackgroundSync()
    }

    // MARK: The costume start-up animation

    /// Takes this cold launch's start-up animation: true the first time it is
    /// called in this process, false ever after, locks and unlocks included.
    /// The first unlocked tracker appearance calls it whether or not the
    /// animation then plays.
    public func consumeStartUp() -> Bool {
        defer { startUpConsumed = true }
        return !startUpConsumed
    }

    /// "Play start-up" in Settings: the tabs close Settings, select Today and
    /// play the active variant.
    public func requestStartUpReplay() {
        startUpReplayRequested = true
    }

    /// Takes a "Play start-up" request: true once per request.
    public func takeStartUpReplay() -> Bool {
        defer { startUpReplayRequested = false }
        return startUpReplayRequested
    }

    /// Waits for a launch or a start-again in progress. For tests.
    func waitForLaunch() async {
        await launchTask?.value
    }

    private func startLaunchIfNeeded() {
        guard launchTask == nil else { return }
        switch phase.kind {
        case .launching, .unavailable: break
        case .deleting, .onboarding, .tracker, .viewerOnly: return
        }
        phase = .launching
        launchTask = Task { [weak self] in
            await self?.performLaunch()
            self?.launchTask = nil
        }
    }

    private func performLaunch() async {
        do {
            let executor = try self.executor ?? environment.makeDeleteExecutor()
            self.executor = executor
            guard try executor.resume() == .intact else {
                phase = .deleting(DeleteProgressViewModel(source: DeleteProgressRelay(self)))
                return
            }
            let database = try environment.openDatabase()
            do {
                await resolveCostumeShuffle(database)
                let lock = environment.makeAppLock()
                if let viewer = try openViewerOnlySessionIfNeeded(database: database, lock: lock) {
                    viewer.startServices()
                    enterViewerOnly(viewer)
                } else {
                    let (session, needsOnboarding) = try await openTrackerSession(database: database, lock: lock)
                    session.startServices()
                    if needsOnboarding {
                        enterOnboarding(session)
                    } else {
                        enterTracker(session)
                    }
                }
            } catch {
                try? database.close()
                throw error
            }
        } catch {
            phase = .unavailable
            return
        }
        // A link opened before or during the launch: stored and shown now,
        // and on a phone with nothing else on it, viewer-only mode.
        await handlePendingInviteLink()
    }

    /// With Costume with Shuffle chosen, picks this launch's variant, never the
    /// last one, and stores it before anything themed is drawn. Once per
    /// process: done once the pick is written, or once the settings show
    /// another theme. A failed read or write leaves the stored pick, so the
    /// app shows the last variant, and the next launch attempt tries again.
    private func resolveCostumeShuffle(_ database: AppDatabase) async {
        guard !costumeResolved, let shuffler = environment.costumeShuffler else { return }
        let settings = SettingsRecordStore(database: database)
        do {
            if shuffler.isShuffle(try settings.current()) {
                try await settings.update { stored in
                    guard shuffler.isShuffle(stored) else { return }
                    stored.costumeLastPick = shuffler.pick(stored.costumeLastPick)
                }
            }
            costumeResolved = true
        } catch {
            // Shown with the stored pick; retried at the next launch attempt.
        }
    }

    /// Viewer-only mode when it is saved, or, on a phone with nothing else on
    /// it, when an invite link was opened or a recipient's invite is in
    /// progress. Nil for tracker mode and onboarding.
    private func openViewerOnlySessionIfNeeded(database: AppDatabase, lock: AppLock) throws -> ViewerOnlySession? {
        guard let sharingEnvironment = environment.sharing else { return nil }
        let record = try database.appModeRecord()
        let invites = InviteSecrets(database: database, secrets: sharingEnvironment.secrets)
        let viewerOnly: Bool
        if record.appMode == .viewerOnly {
            viewerOnly = true
        } else if record.onboardingFinished {
            viewerOnly = false
        } else {
            viewerOnly = pendingInviteLink != nil || Self.recipientInviteInProgress(invites) != nil
        }
        guard viewerOnly else { return nil }

        let sharing = try SharingSession.make(sharingEnvironment, database: database, store: nil, clock: environment.clock,
                                              notifications: environment.makeNotificationCenter())
        let session = ViewerOnlySession(database: database, lock: lock, sharing: sharing, clock: environment.clock,
                                        isModeSaved: record.appMode == .viewerOnly)
        if let invite = storePendingInviteLink(in: sharing.invites) ?? Self.recipientInviteInProgress(sharing.invites) {
            recipientInvite = RecipientInviteRoute(inviteID: invite)
        }
        return session
    }

    /// The store, the reminders and sharing for tracker mode and onboarding,
    /// and whether onboarding is still to do.
    private func openTrackerSession(database: AppDatabase, lock: AppLock) async throws
        -> (AppSession, needsOnboarding: Bool)
    {
        let store = environment.makeStore(database)
        await environment.prepareStore(store)
        let log = try await store.snapshot()
        let scheduler = ReminderScheduler(store: store, center: environment.makeNotificationCenter(),
                                          clock: environment.clock)
        let reminders = ReminderCoordinator(scheduler: scheduler, store: store, clock: environment.clock,
                                            notificationCenter: environment.notificationCenter)
        let sharing = try environment.sharing.map {
            try SharingSession.make($0, database: database, store: store, clock: environment.clock,
                                    notifications: environment.makeNotificationCenter())
        }
        let session = AppSession(database: database, store: store, lock: lock, scheduler: scheduler,
                                 reminders: reminders, clock: environment.clock, sharing: sharing)
        return (session, OnboardingViewModel.needsOnboarding(settings: log.settings))
    }

    private func enterOnboarding(_ session: AppSession) {
        let store = session.store
        let clock = session.clock
        let scope = UnlockedScope(lock: session.lock) {
            OnboardingViewModel(store: store, clock: clock)
        }
        watchConnections(of: session.sharing)
        phase = .onboarding(session, scope)
    }

    private func enterTracker(_ session: AppSession) {
        let deleter = DeleteEverythingAction { [weak self] in
            guard let self else { throw CompositionReleased() }
            try await self.deleteEverything()
        }
        let exportWriter = environment.exportWriter
        let center = environment.notificationCenter
        let shuffler = environment.costumeShuffler
        let scope = UnlockedScope(lock: session.lock) {
            let models = TrackerModels(session: session, deleter: deleter, exportWriter: exportWriter,
                                       costumeShuffler: shuffler)
            models.startFollowing(changesOn: center)
            return models
        }
        watchConnections(of: session.sharing)
        phase = .tracker(session, scope)
    }

    private func enterViewerOnly(_ session: ViewerOnlySession) {
        let deleter = DeleteEverythingAction { [weak self] in
            guard let self else { throw CompositionReleased() }
            try await self.deleteEverything()
        }
        let shuffler = environment.costumeShuffler
        let scope = UnlockedScope(lock: session.lock) {
            ViewerOnlyModels(session: session, deleter: deleter, costumeShuffler: shuffler)
        }
        watchConnections(of: session.sharing)
        phase = .viewerOnly(session, scope)
    }

    /// A poll that added a connection ends the invite's route. In viewer-only
    /// mode the first connection also saves `.viewerOnly` as the app mode.
    private func watchConnections(of sharing: SharingSession?) {
        sharing?.onConnectionAdded = { [weak self] inviteID in
            guard let self else { return }
            if self.recipientInvite?.inviteID == inviteID { self.recipientInvite = nil }
            if case .viewerOnly(let session, _) = self.phase { session.saveMode() }
        }
    }

    /// Leaves viewer-only mode on the same database and lock, for "Remove this
    /// invite" on a phone with nothing else on it and for "Start tracking".
    private func leaveViewerOnly(_ viewer: ViewerOnlySession) async {
        await viewer.stopServices()
        phase = .launching
        do {
            let (session, needsOnboarding) = try await openTrackerSession(database: viewer.database, lock: viewer.lock)
            session.startServices()
            if needsOnboarding {
                enterOnboarding(session)
            } else {
                enterTracker(session)
            }
        } catch {
            try? viewer.database.close()
            phase = .unavailable
        }
    }

    /// Stores the pending link once a session is open, and shows it. On a
    /// phone with nothing else on it, onboarding gives way to viewer-only mode.
    private func handlePendingInviteLink() async {
        guard pendingInviteLink != nil, let sharing = phase.sharing,
              let invite = storePendingInviteLink(in: sharing.invites)
        else { return }
        recipientInvite = RecipientInviteRoute(inviteID: invite)
        guard case .onboarding(let session, _) = phase, let sharingEnvironment = environment.sharing else { return }
        // Owner onboarding never finished: switch to viewer-only mode on the
        // same database, without saving the mode and without the `LogStore`.
        await session.stopServices()
        do {
            let viewerSharing = try SharingSession.make(sharingEnvironment, database: session.database, store: nil,
                                                        clock: environment.clock,
                                                        notifications: environment.makeNotificationCenter())
            let viewer = ViewerOnlySession(database: session.database, lock: session.lock, sharing: viewerSharing,
                                           clock: environment.clock, isModeSaved: false)
            viewer.startServices()
            enterViewerOnly(viewer)
        } catch {
            // The Keychain could not be read: stay in onboarding. The invite
            // is stored, and the next launch opens viewer-only mode for it.
            session.startServices()
        }
    }

    /// `pendingInviteLink`, stored as a recipient's invite. Returns its id to
    /// show: the new invite, or the same one already open on this phone. Nil
    /// when there is no link, when the link is this phone's own invite, or
    /// when it could not be stored (the Keychain is locked), and then the link
    /// stays pending for the next try.
    private func storePendingInviteLink(in invites: InviteSecrets) -> UUID? {
        guard let link = pendingInviteLink else { return nil }
        do {
            try invites.addRecipientInvite(link.inviteID, token: link.token)
        } catch InviteSecretsError.alreadyOpen(let id) {
            pendingInviteLink = nil
            // Opened again: show it, unless this phone made the invite.
            return (try? invites.invite(id))?.role == .recipient ? id : nil
        } catch {
            return nil
        }
        pendingInviteLink = nil
        return link.inviteID
    }

    /// The first recipient's invite open on this phone, if any.
    private static func recipientInviteInProgress(_ invites: InviteSecrets) -> UUID? {
        (try? invites.openInvites())?.first { $0.role == .recipient }?.id
    }
}

// MARK: - Delete everything

extension AppComposition: DeleteEverythingPerforming {
    public func deleteEverything() async throws {
        guard let executor else { throw NothingToDelete() }
        switch phase {
        case .onboarding(let session, _), .tracker(let session, _):
            let models: TrackerModels?
            if case .tracker(_, let scope) = phase { models = scope.content } else { models = nil }

            // 1. Stop everything that reads the store, sharing included, then drop it.
            await session.stopServices()
            await models?.stopFollowing()
            // The Viewer reminders (step 25f) go with the owner's, which
            // Settings has removed, and stay off while this runs.
            await session.sharing?.viewerReminders.removeAll()
            phase = .deleting(DeleteProgressViewModel(source: DeleteProgressRelay(self)))
            recipientInvite = nil

            // 2. The database key is destroyed; cleanup closes the database.
            do {
                try executor.confirm(closing: session.database)
            } catch {
                // Nothing was deleted. Rebuild what step 1 tore down.
                session.startServices()
                enterTracker(session)
                throw error
            }
        case .viewerOnly(let session, _):
            // The same steps with no `LogStore`: sharing reads the database
            // (the connections, their caches and the invites), so it stops
            // first. The server step then deletes the account, which purges
            // the grants made to it and the invites it redeemed.
            await session.stopServices()
            // Viewer-only mode has no `ReminderScheduler`, so its Viewer
            // reminders (step 25f) go here, before the database does.
            await session.sharing.viewerReminders.removeAll()
            phase = .deleting(DeleteProgressViewModel(source: DeleteProgressRelay(self)))
            recipientInvite = nil
            do {
                try executor.confirm(closing: session.database)
            } catch {
                session.startServices()
                enterViewerOnly(session)
                throw error
            }
        case .launching, .unavailable, .deleting:
            throw NothingToDelete()
        }
    }

    /// `deleteEverything()` was called with no open session.
    public struct NothingToDelete: Error, Equatable {}

    struct CompositionReleased: Error {}
}

// MARK: - Delete progress

extension AppComposition {
    /// The executor's status, `.intact` before it exists.
    public var deleteStatus: DeleteStatus {
        executor?.status ?? .intact
    }

    /// Cuts a waiting retry short.
    public func retryDelete() {
        executor?.retryNow()
    }

    /// "Start again" once everything is erased: a fresh store, a new app lock,
    /// then onboarding.
    public func startAgain() {
        guard let executor, executor.status.phase == .erased else { return }
        executor.startAgain()
        phase = .launching
        startLaunchIfNeeded()
    }
}

/// The delete progress screen's source. It forwards to the composition
/// without keeping it alive, so the phase that holds the progress view model
/// does not form a cycle with it.
@MainActor
private final class DeleteProgressRelay: DeleteProgressSource {
    private weak var composition: AppComposition?

    init(_ composition: AppComposition) {
        self.composition = composition
    }

    var status: DeleteStatus { composition?.deleteStatus ?? .intact }

    func retryNow() {
        composition?.retryDelete()
    }

    func startAgain() {
        composition?.startAgain()
    }
}

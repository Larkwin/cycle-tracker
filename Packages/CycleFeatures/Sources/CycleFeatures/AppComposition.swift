import CycleCore
import CycleStore
import Foundation
import Observation

// AppComposition: what the app runs from launch to delete everything (task 10.1,
// local half; design.md, "Architecture", "Delete everything", "LogStore and view
// models" and the error handling table; Req 9.4, 9.5, 9.7, 9.10, 11.3, 12.1).
//
// Startup order
// -------------
// 1. `DeleteExecutor.resume()`, before anything opens the database. Any phase
//    but `intact` means a delete is in progress: the app shows the delete
//    progress screen and never opens the store (`.deleting`).
// 2. `StoreBootstrap.open()`, which runs `FirstLaunchCleanup` first. It throws
//    when the Keychain can't be read (for example a launch while the phone is
//    locked). That is not a missing key: the app shows a neutral retry screen
//    (`.unavailable`) and tries again when the scene becomes active.
// 3. `AppLock`, made only now, after first-launch cleanup, so a passcode left by
//    an earlier install is gone before the lock reads it (task 6.6).
// 4. The `LogStore`, then (DEBUG only) `prepareStore`, then one snapshot to
//    choose onboarding or the tabs with `OnboardingViewModel.needsOnboarding`.
// 5. The session's long-lived services start: the `ReminderCoordinator`.
//
// What lives where
// ----------------
// - `AppSession` holds what has no screen state and stays alive while the app
//   lock is shut: the database, the store, the lock, the one `ReminderScheduler`
//   (shared by the coordinator and Settings) and the `ReminderCoordinator`.
// - Everything that shows log data is built inside an `UnlockedScope`'s `make`
//   closure, so the lock tears it down (Req 9.5): `OnboardingViewModel` during
//   onboarding, `TrackerModels` after it. The daily entry and Settings view
//   models are made on demand from `TrackerModels` and held by the screens
//   under the lock gate, so they go with it too.
// - One owner runs the shared `LogViewModel`: `TrackerModels`, for as long as it
//   lives. Today, the Calendar and Insights only read it (`runsLog: false`;
//   `InsightsViewModel(log:)` never runs it). The owner also moves it to a new
//   day on the system's day, clock and time zone changes and, through
//   `sceneBecameActive()`, on return to the foreground.
//
// Delete everything (`DeleteEverythingPerforming`)
// ------------------------------------------------
// Stop the reminder coordinator and the shared log, drop the session and every
// view model (the phase becomes `.deleting`), then `confirm(closing:)` with the
// open database. Only `confirm` throwing makes this throw, and then the tracker
// phase is rebuilt on the same, still intact, store. Once the executor reaches
// `erased`, "Start again" bootstraps a fresh store with a new `AppLock` (the old
// one still believes a passcode exists) and shows onboarding.
//
// 10.1 sharing: what is not wired yet
// -----------------------------------
// `SyncClient` exists (task 7.3, CycleStore), and task 10.1 wires it in. The
// recipe is in the header of BackgroundShareSync.swift; each place it plugs in
// here is marked `// 10.1 sharing:`. Until then the app makes no `SyncClient`,
// `Outbox`, `ShareUploadCoordinator`, `ViewerStore`, `ViewerSyncEngine`,
// background registration or viewer-only mode, and the app opens no network
// connection. An invite link the app is opened with is read and kept as
// `pendingInviteLink` (task 7.9), and nothing acts on it yet.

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

    public init(makeDeleteExecutor: @escaping @MainActor () throws -> DeleteExecutor,
                openDatabase: @escaping @MainActor () throws -> AppDatabase,
                makeAppLock: @escaping @MainActor () -> AppLock,
                makeStore: @escaping @MainActor (AppDatabase) -> any LogStore = { GRDBLogStore(database: $0) },
                makeNotificationCenter: @escaping @MainActor () -> any UserNotificationCenter,
                clock: DayClock = .system,
                notificationCenter: NotificationCenter = .default,
                exportWriter: any ExportFileWriting = TemporaryExportFileWriter(),
                prepareStore: @escaping @MainActor (any LogStore) async -> Void = { _ in },
                serviceHost: String? = nil) {
        self.makeDeleteExecutor = makeDeleteExecutor
        self.openDatabase = openDatabase
        self.makeAppLock = makeAppLock
        self.makeStore = makeStore
        self.makeNotificationCenter = makeNotificationCenter
        self.clock = clock
        self.notificationCenter = notificationCenter
        self.exportWriter = exportWriter
        self.prepareStore = prepareStore
        self.serviceHost = serviceHost
    }

    /// The app's real locations, the Keychain, `LocalAuthentication` and the
    /// system notification center. Making it touches nothing; `launch()` does.
    public static func live(prepareStore: @escaping @MainActor (any LogStore) async -> Void = { _ in }) -> AppEnvironment {
        AppEnvironment(
            // 10.1 sharing: pass `SyncClient` as the server step. Its init takes
            // the database, which opens after this executor is made, so 10.1
            // must make the client (or its account-delete call) without it.
            makeDeleteExecutor: { try DeleteExecutor.live(server: NoSharingAccount()) },
            openDatabase: { try StoreBootstrap.live().open().database },
            makeAppLock: { AppLock.live() },
            makeNotificationCenter: { SystemUserNotificationCenter() },
            prepareStore: prepareStore,
            serviceHost: SharingServiceConfiguration.host()
        )
    }
}

/// The server step of delete everything until task 10.1 wires `SyncClient`
/// in. TEMPORARY.
///
/// It is never called: the executor calls the server only when an identity
/// signing key is stored, and the app creates one only once 10.1 wires the
/// invite flow. If it were called, throwing keeps the delete in "sharing has
/// not ended" and retrying, rather than claiming the account was erased.
public struct NoSharingAccount: AccountDeleting {
    public struct NoSharingService: Error, Equatable {}

    public init() {}

    public func deleteAccount() async throws -> AccountDeletionOutcome {
        throw NoSharingService()
    }
}

// MARK: - Session

/// What stays alive while the store is open, locked or not: services with no
/// screen state.
@MainActor
public final class AppSession {
    public let database: AppDatabase
    public let store: any LogStore
    public let lock: AppLock
    /// The app's one scheduler, shared by `reminders` and Settings.
    public let scheduler: ReminderScheduler
    public let reminders: ReminderCoordinator
    public let clock: DayClock
    // 10.1 sharing: in tracker mode with an account, the `Outbox` and the
    // `ShareUploadCoordinator` live here (steps 3 and 4 of the recipe in
    // BackgroundShareSync.swift), with `ViewerSyncEngine` for "Shared with me".
    // In viewer-only mode the session holds a `ViewerStore` and no `LogStore`.

    private var services: Task<Void, Never>?

    init(database: AppDatabase, store: any LogStore, lock: AppLock, scheduler: ReminderScheduler,
         reminders: ReminderCoordinator, clock: DayClock) {
        self.database = database
        self.store = store
        self.lock = lock
        self.scheduler = scheduler
        self.reminders = reminders
        self.clock = clock
    }

    /// Starts the long-lived services. They run while the app is locked too.
    func startServices() {
        guard services == nil else { return }
        let reminders = self.reminders
        // 10.1 sharing: also run `uploads.run()` here, and set
        // `backgroundSync.uploads` and `backgroundSync.viewer`.
        services = Task { await reminders.run() }
    }

    /// Stops the services and waits until they have stopped reading the store.
    func stopServices() async {
        guard let running = services else { return }
        services = nil
        running.cancel()
        await running.value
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

    private let session: AppSession
    private let deleter: any DeleteEverythingPerforming
    private let exportWriter: any ExportFileWriting
    /// The run of `log`. Cancelled by `stopFollowing()` or when this is dropped.
    nonisolated(unsafe) private var following: Task<Void, Never>?

    init(session: AppSession, deleter: any DeleteEverythingPerforming, exportWriter: any ExportFileWriting) {
        self.session = session
        self.deleter = deleter
        self.exportWriter = exportWriter
        log = LogViewModel(store: session.store, clock: session.clock)
        today = TodayViewModel(store: session.store, log: log, runsLog: false)
        calendar = CalendarViewModel(log: log, runsLog: false)
        insights = InsightsViewModel(log: log)
    }

    deinit {
        following?.cancel()
    }

    /// The daily entry for `day`, or for today when nil. Each call makes a new
    /// one; the screen that shows it keeps it.
    public func makeDailyEntry(for day: LocalDay?) -> DailyEntryViewModel {
        DailyEntryViewModel(store: session.store, day: day, clock: session.clock)
    }

    /// Settings, on the session's store, lock and scheduler.
    public func makeSettings() -> SettingsViewModel {
        SettingsViewModel(store: session.store, appLock: session.lock, scheduler: session.scheduler,
                          deleter: deleter, mode: .tracker, clock: session.clock, exportWriter: exportWriter)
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
    // 10.1 sharing: `.viewerOnly(session, scope)` for "Shared with me"
    // (task 8.9), chosen when `settings.appMode == .viewerOnly` or when a fresh
    // install opens an invite link. It has no `LogStore`.

    public enum Kind: Hashable, Sendable {
        case launching, unavailable, deleting, onboarding, tracker
    }

    public var kind: Kind {
        switch self {
        case .launching: .launching
        case .unavailable: .unavailable
        case .deleting: .deleting
        case .onboarding: .onboarding
        case .tracker: .tracker
        }
    }

    /// The open session, in the onboarding and tracker phases.
    public var session: AppSession? {
        switch self {
        case .onboarding(let session, _), .tracker(let session, _): session
        case .launching, .unavailable, .deleting: nil
        }
    }
}

// MARK: - Composition

/// The app's launch state machine and its delete everything.
@MainActor
@Observable
public final class AppComposition {
    public private(set) var phase: AppPhase = .launching
    /// The last valid invite link the app was opened with, until something
    /// takes it (task 7.9). In memory only, and never logged: it carries the
    /// invite token.
    ///
    /// 10.1 sharing: take it with `takePendingInviteLink()` once the session
    /// is open, store it with `InviteSecrets.addRecipientInvite`, and show the
    /// recipient's screens (task 8.9). On a fresh install it skips onboarding
    /// and starts viewer-only mode (design.md, "Viewer-only mode").
    public private(set) var pendingInviteLink: InviteLink?

    @ObservationIgnored private let environment: AppEnvironment
    private var executor: DeleteExecutor?
    @ObservationIgnored private var launchTask: Task<Void, Never>?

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

    /// `.onOpenURL`: keeps `url` as `pendingInviteLink` when it is a valid
    /// invite link for this build's host, and ignores anything else. Returns
    /// whether it kept it. A newer valid link replaces an older one.
    @discardableResult
    public func openInviteLink(_ url: URL) -> Bool {
        guard let host = environment.serviceHost, let link = InviteLink(url: url, host: host) else { return false }
        pendingInviteLink = link
        return true
    }

    /// Hands the pending invite link over and forgets it.
    public func takePendingInviteLink() -> InviteLink? {
        defer { pendingInviteLink = nil }
        return pendingInviteLink
    }

    /// The last onboarding screen stored its answers: show the tabs.
    public func finishOnboarding() {
        guard case .onboarding(let session, _) = phase else { return }
        enterTracker(session)
    }

    /// The scene became active: try a failed launch again, and bring "today"
    /// and the reminders up to date after time spent suspended. The delete
    /// progress screen retries the executor itself on `.active`.
    public func sceneBecameActive() {
        switch phase {
        case .unavailable:
            retry()
        case .tracker(let session, let scope):
            scope.content?.refreshToday()
            let reminders = session.reminders
            Task { await reminders.refresh() }
            // 10.1 sharing: `await uploads.refresh()` (new day, jobs left from
            // while the phone was locked).
        case .launching, .deleting, .onboarding:
            break
        }
    }

    /// The scene moved to the background.
    public func sceneEnteredBackground() {
        // 10.1 sharing: `try? BackgroundShareSync.schedule()`.
    }

    /// Waits for a launch or a start-again in progress. For tests.
    func waitForLaunch() async {
        await launchTask?.value
    }

    private func startLaunchIfNeeded() {
        guard launchTask == nil else { return }
        switch phase.kind {
        case .launching, .unavailable: break
        case .deleting, .onboarding, .tracker: return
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
            let (session, needsOnboarding) = try await openSession()
            session.startServices()
            if needsOnboarding {
                enterOnboarding(session)
            } else {
                enterTracker(session)
            }
        } catch {
            phase = .unavailable
        }
    }

    private func openSession() async throws -> (AppSession, needsOnboarding: Bool) {
        let database = try environment.openDatabase()
        do {
            let lock = environment.makeAppLock()
            let store = environment.makeStore(database)
            await environment.prepareStore(store)
            let log = try await store.snapshot()
            // 10.1 sharing: `log.settings.appMode == .viewerOnly` opens
            // viewer-only mode here instead, with a `ViewerStore` and no
            // `LogStore`, `ReminderScheduler` or `ReminderCoordinator`.
            let scheduler = ReminderScheduler(store: store, center: environment.makeNotificationCenter(),
                                              clock: environment.clock)
            let reminders = ReminderCoordinator(scheduler: scheduler, store: store, clock: environment.clock,
                                                notificationCenter: environment.notificationCenter)
            let session = AppSession(database: database, store: store, lock: lock, scheduler: scheduler,
                                     reminders: reminders, clock: environment.clock)
            return (session, OnboardingViewModel.needsOnboarding(settings: log.settings))
        } catch {
            try? database.close()
            throw error
        }
    }

    private func enterOnboarding(_ session: AppSession) {
        let store = session.store
        let clock = session.clock
        let scope = UnlockedScope(lock: session.lock) {
            OnboardingViewModel(store: store, clock: clock)
        }
        phase = .onboarding(session, scope)
    }

    private func enterTracker(_ session: AppSession) {
        let deleter = DeleteEverythingAction { [weak self] in
            guard let self else { throw CompositionReleased() }
            try await self.deleteEverything()
        }
        let exportWriter = environment.exportWriter
        let center = environment.notificationCenter
        let scope = UnlockedScope(lock: session.lock) {
            let models = TrackerModels(session: session, deleter: deleter, exportWriter: exportWriter)
            models.startFollowing(changesOn: center)
            return models
        }
        phase = .tracker(session, scope)
    }
}

// MARK: - Delete everything

extension AppComposition: DeleteEverythingPerforming {
    public func deleteEverything() async throws {
        guard let executor, let session = phase.session else { throw NothingToDelete() }
        let models: TrackerModels?
        if case .tracker(_, let scope) = phase { models = scope.content } else { models = nil }

        // 1. Stop everything that reads the store, then drop it.
        await session.stopServices()
        await models?.stopFollowing()
        // 10.1 sharing: stop `uploads`, the outbox and `ViewerSyncEngine`
        // polling here, before confirming.
        phase = .deleting(DeleteProgressViewModel(source: DeleteProgressRelay(self)))

        // 2. The database key is destroyed; cleanup closes the database.
        do {
            try executor.confirm(closing: session.database)
        } catch {
            // Nothing was deleted. Rebuild what step 1 tore down.
            session.startServices()
            enterTracker(session)
            throw error
        }
    }

    /// `deleteEverything()` was called outside the onboarding and tracker phases.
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

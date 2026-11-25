import CycleCore
import CycleStore
import Foundation
import Observation

// "Shared with me": what the Viewer's screen (task 8.9) renders, and the sync
// that keeps it honest (task 6.8; design.md, "Revocation and offline Viewers";
// Req 8.9, 8.16, 12.3, 12.4).
//
// - Sync before render (Req 12.4). `run()` starts by putting every card in
//   `.checking`, so cached data is never shown as current. A card leaves
//   `.checking` only when its own fetch completes (or the device has no path).
// - Offline (Req 12.3). When the device has no network path, every card shows
//   the last data received, marked with its last sync time. A failed fetch
//   while a path exists is not "offline": the card keeps its state and the
//   next poll tries again.
// - Back online (Req 12.2). When a path returns, every card goes back to
//   `.checking` and syncs at once. A revoked grant then returns the empty
//   result, and the store deletes the cached copy and the key.
// - Polling. While `run()` runs (the screen is visible and the app is in the
//   foreground), every connection is fetched every 15 seconds, so a removal or
//   a switched-off category reaches the Viewer within the one-minute target
//   (Req 8.9). The view drives it with `.task(id:)` on the scene phase, so
//   polling stops in the background (see BackgroundShareSync.swift).
// - The view model only reads and fetches. Nothing here can write another
//   person's data (Req 8.11).

/// One card as the "Shared with me" screen shows it.
public struct SharedWithMeCard: Identifiable, Hashable, Sendable {
    /// The connection id.
    public let id: UUID
    /// The pure card from `ViewerCache`: owner, freshness, slots, last sync.
    public let card: ViewerCard
    /// The Viewer's reminder about this owner, nil when none is set (step 25f).
    public let reminder: ViewerReminderConfig?
    /// The owner's shared cycle in the newest copy the phone holds, also while
    /// the card is checking. The reminder is planned from it (step 25f).
    public let heldCycle: SharedCycle?

    public init(_ connection: ViewerConnection) {
        id = connection.id
        card = connection.card
        reminder = connection.reminder
        heldCycle = connection.sharedCycle
    }

    /// A card from a cache value, for previews and render tests. The held
    /// cycle is what the card shows.
    public init(id: UUID, card: ViewerCard, reminder: ViewerReminderConfig? = nil) {
        self.id = id
        self.card = card
        self.reminder = reminder
        heldCycle = card.slots?[.cycleAndPrediction]?.sharedCycle
    }

    /// The "Reminder" row shows only while the copy the phone holds has the
    /// owner's cycle and prediction (step 25f): never from bleed days alone.
    /// It follows the held copy rather than what the card shows, so it stays
    /// while the card is checking, for example after iOS's permission prompt,
    /// and the Viewer can still turn a reminder off while the server can't be
    /// reached.
    public var offersReminder: Bool { heldCycle != nil }

    /// Whether the reminder, if it were on, would be planned now: its moment
    /// (the range's first day minus the days chosen, at the chosen time) is
    /// still ahead. False while predictions are paused or the range has passed.
    public func reminderHasUpcomingDate(now: Date, timeZone: TimeZone) -> Bool {
        var config = reminder ?? ViewerReminderConfig()
        config.isOn = true
        return planViewerReminder(connectionID: id, config: config, cycle: heldCycle, now: now, timeZone: timeZone,
                                  avoiding: []) != nil
    }

    /// The owner's last known name, pronouns and word. nil before the first
    /// snapshot. Shown as "Morgan · they/them" when both are given.
    public var owner: OwnerDisplay? { card.owner }

    /// The owner's word, for rendering the slots ("Next visitor in 5–8 days").
    public var lexicon: Lexicon { Lexicon(periodWord: card.owner?.periodWord) }

    /// "Checking for changes…" with placeholder lines in place of the data.
    public var isChecking: Bool { card.freshness == .checking }

    /// "You're offline. This is what {name} last shared."
    public var isOffline: Bool { card.freshness == .offline }

    /// "Updated …": the time of the Viewer's last successful sync.
    public var lastSyncedAt: Date? { card.lastSyncedAt }

    /// The categories with something to show, in the fixed category order.
    /// Empty while checking.
    public var sharedCategories: [ShareCategory] {
        guard let slots = card.slots else { return [] }
        return ShareCategory.allCases.filter { !(slots[$0]?.isEmpty ?? true) }
    }

    /// "Nothing to show right now.": not checking, and no slot has content.
    /// A category switched off, nothing logged and a removed Viewer all look
    /// like this (Req 8.10, 8.16).
    public var showsNothing: Bool {
        card.slots != nil && sharedCategories.isEmpty
    }
}

/// What one round of fetches did.
public struct ViewerSyncPass: Hashable, Sendable {
    /// The store's outcome for each connection whose fetch returned.
    public var outcomes: [UUID: ViewerApplyOutcome] = [:]
    /// Connections whose fetch, or storing its result, failed. No event was
    /// sent for them.
    public var failed: Set<UUID> = []

    public init(outcomes: [UUID: ViewerApplyOutcome] = [:], failed: Set<UUID> = []) {
        self.outcomes = outcomes
        self.failed = failed
    }
}

/// Fetches every connection once and hands each result to the store. Used by
/// the view model while the screen is visible and by the background task.
public struct ViewerSyncEngine: Sendable {
    public let store: ViewerStore
    private let fetcher: any SnapshotFetching
    private let now: @Sendable () -> Date

    /// - Parameters:
    ///   - fetcher: `SyncClient` (task 7.3).
    ///   - now: the time a sync finished, shown as "Updated …".
    public init(store: ViewerStore, fetcher: any SnapshotFetching, now: @escaping @Sendable () -> Date = { Date() }) {
        self.store = store
        self.fetcher = fetcher
        self.now = now
    }

    /// Fetches all connections in parallel, each with its ETag, and applies
    /// each result as it arrives.
    public func syncAll() async -> ViewerSyncPass {
        await sync(await store.connections)
    }

    /// Fetches only the connections in `ids`, as `syncAll()` does. The Viewer
    /// reminders use it when the app becomes active (step 25f).
    public func sync(only ids: Set<UUID>) async -> ViewerSyncPass {
        await sync(await store.connections.filter { ids.contains($0.id) })
    }

    private func sync(_ connections: [ViewerConnection]) async -> ViewerSyncPass {
        let store = self.store
        let fetcher = self.fetcher
        let now = self.now
        return await withTaskGroup(of: (UUID, ViewerApplyOutcome?).self) { group in
            for connection in connections {
                group.addTask {
                    let etag = await store.etag(for: connection.id)
                    do {
                        let fetched = try await fetcher.fetchSnapshot(grant: connection.grantID, ifNoneMatch: etag)
                        return (connection.id, try await store.apply(fetched, to: connection.id, at: now()))
                    } catch {
                        return (connection.id, nil)
                    }
                }
            }
            var pass = ViewerSyncPass()
            for await (id, outcome) in group {
                if let outcome {
                    pass.outcomes[id] = outcome
                } else {
                    pass.failed.insert(id)
                }
            }
            return pass
        }
    }
}

/// The "Shared with me" screen's state. Build it inside `UnlockedScope.make`,
/// because its cards hold another person's data.
@MainActor
@Observable
public final class SharedWithMeViewModel {
    /// How often connections are fetched while the screen is visible.
    public static let pollInterval: Duration = .seconds(15)

    /// One card per connection, in the order the connections were made.
    public private(set) var cards: [SharedWithMeCard] = []
    /// The last path report: nil before the first one.
    public private(set) var isOnline: Bool?

    /// Why a reminder couldn't be turned on, or why it can't arrive, for the
    /// connection whose reminder page is open (step 25f).
    public private(set) var reminderNotice: [UUID: ReminderPermissionNotice] = [:]
    /// The reminder page's placeholder for each connection: the discreet
    /// default text its notification would use.
    public private(set) var defaultReminderTexts: [UUID: String] = [:]
    /// The connection whose reminder couldn't be saved, for a "not saved" note.
    public private(set) var reminderSaveFailed: UUID?

    @ObservationIgnored private let engine: ViewerSyncEngine
    @ObservationIgnored private let reminders: ViewerReminderScheduler?
    @ObservationIgnored private let pathMonitor: any NetworkPathMonitoring
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private let interval: Duration
    @ObservationIgnored private var syncTask: Task<Void, Never>?
    @ObservationIgnored private var syncTaskID: UUID?
    @ObservationIgnored private var syncAgain = false

    /// - Parameters:
    ///   - sleep: waits between polls and throws when cancelled. Tests pass
    ///     one they end by hand.
    ///   - reminders: the Viewer reminders (step 25f). nil hides the
    ///     "Reminder" row's actions, for previews.
    public init(engine: ViewerSyncEngine,
                pathMonitor: any NetworkPathMonitoring,
                reminders: ViewerReminderScheduler? = nil,
                sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
                pollInterval: Duration = SharedWithMeViewModel.pollInterval) {
        self.engine = engine
        self.reminders = reminders
        self.pathMonitor = pathMonitor
        self.sleep = sleep
        interval = pollInterval
    }

    /// Runs the screen until the calling task is cancelled: every card to
    /// `.checking`, a sync as soon as a network path is reported, then a sync
    /// every `pollInterval` while online. Drive it with `.task(id:)` on the
    /// scene phase, so that it stops in the background and starts again, with
    /// a fresh check, in the foreground.
    public func run() async {
        await engine.store.markNeedsCheck()
        let updates = await engine.store.updates()
        let paths = pathMonitor.pathUpdates()
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                for await list in updates { await self.publish(list) }
            }
            group.addTask {
                for await online in paths { await self.pathChanged(online) }
            }
            group.addTask {
                await self.poll()
            }
            await group.waitForAll()
        }
        syncTask?.cancel()
        syncTask = nil
        syncTaskID = nil
    }

    // MARK: Reminders (step 25f)

    /// Saves the reminder for `connection`. Turning it on asks for permission
    /// first; if notifications aren't allowed, nothing is saved and
    /// `reminderNotice` says why.
    public func setReminder(_ config: ViewerReminderConfig, for connection: UUID) async {
        guard let reminders else { return }
        do {
            switch try await reminders.setReminder(config, for: connection) {
            case .saved:
                reminderNotice[connection] = nil
            case .declined:
                reminderNotice[connection] = .declined
            case .previouslyDenied:
                reminderNotice[connection] = .offInSystemSettings
            }
            reminderSaveFailed = nil
        } catch {
            reminderSaveFailed = connection
        }
    }

    /// When the reminder page opens: the placeholder text, and whether a
    /// reminder that is on can't arrive because notifications are off in iOS
    /// Settings.
    public func prepareReminderPage(for connection: UUID) async {
        guard let reminders else { return }
        let card = cards.first { $0.id == connection }
        defaultReminderTexts[connection] = await reminders.defaultText(for: card?.owner)
        if card?.reminder?.isOn == true, await reminders.authorization() == .denied {
            reminderNotice[connection] = .offInSystemSettings
        }
    }

    /// Checks every connection now, for pull to refresh, and returns when the
    /// check is done. Does nothing while offline.
    public func refresh() async {
        guard isOnline != false else { return }
        requestSync()
        await syncTask?.value
    }

    // MARK: Private

    private func publish(_ list: [ViewerConnection]) {
        let next = list.map(SharedWithMeCard.init)
        if next != cards { cards = next }
    }

    /// Back online, a round still waiting on a fetch from before is given up
    /// and a fresh one starts at once. A fetch sent while the network was
    /// going could otherwise wait out its 30-second request timeout, and then
    /// the next 15-second poll, before the cards are checked (step 25c).
    private func pathChanged(_ online: Bool) async {
        let wasOffline = isOnline == false
        isOnline = online
        if online {
            if wasOffline {
                cancelSync()
                await engine.store.markNeedsCheck()
            }
            requestSync()
        } else {
            await engine.store.markOffline()
        }
    }

    /// Cancels the round in flight, and with it its fetches; a cancelled
    /// fetch applies nothing. The round no longer counts as running, so the
    /// next request starts a new one at once.
    private func cancelSync() {
        syncTask?.cancel()
        syncTask = nil
        syncTaskID = nil
        syncAgain = false
    }

    private func poll() async {
        while !Task.isCancelled {
            do {
                try await sleep(interval)
            } catch {
                return
            }
            if isOnline == true { requestSync() }
        }
    }

    /// One round of fetches at a time; a request during a round asks for one
    /// more.
    private func requestSync() {
        guard syncTask == nil else {
            syncAgain = true
            return
        }
        let id = UUID()
        syncTaskID = id
        syncTask = Task { [weak self] in
            await self?.syncRounds(id)
        }
    }

    private func syncRounds(_ id: UUID) async {
        repeat {
            if syncTaskID == id { syncAgain = false }
            _ = await engine.syncAll()
        } while syncTaskID == id && syncAgain && !Task.isCancelled
        if syncTaskID == id {
            syncTask = nil
            syncTaskID = nil
        }
    }
}

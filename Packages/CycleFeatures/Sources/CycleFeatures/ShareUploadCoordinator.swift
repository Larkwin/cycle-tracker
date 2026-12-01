import CycleCore
import CycleStore
import Foundation
#if canImport(UIKit)
import UIKit
#endif

// ShareUploadCoordinator: keeps what each Viewer can read in step with the
// owner's log, with no user action (task 6.8; Req 8.9, 12.2; design.md,
// "LogStore and view models", its `SyncClient` and `Outbox` bullet). The outbox
// itself is in CycleStore (Outbox.swift);
// this decides when to fill it and when to flush it. How the app wires it is
// in BackgroundShareSync.swift.
//
// Enqueueing. For each value the store emits, and when the day changes, the
// coordinator builds every active member's snapshot (`ShareProjection`) and
// compares its digest with the last one seen. Only grants whose view changed
// get a job, so a private note or a change in a category nobody sees uploads
// nothing (and reveals no upload time to the service). After a relaunch the
// comparison starts from the digests of the last accepted uploads, so an
// unchanged view is not uploaded again, and a change whose job was never
// written (the app was killed first) is found.
//
// Flushing. Triggers: a network path becoming satisfied, right after an
// enqueue while online, `refresh()` (returning to the foreground, protected
// data becoming available, a clock or day change), `flushNow()`, and the
// background task (`performBackgroundSync()`). One flush runs at a time; a
// trigger during a flush asks for one more pass. A pass with a retryable
// failure is retried with `OutboxBackoff` (about 2, 4, 8 … s, at most 5 min)
// while online; offline, the next satisfied path triggers the retry instead.
// A pass that found protected data unavailable is not retried on a timer: the
// next trigger after unlock flushes.

/// Finds the grants whose snapshot changed since it last looked. A plain value;
/// `ShareUploadCoordinator` keeps one.
public struct ShareChangeDetector: Sendable {
    private var digests: [GrantID: Data]
    private var previous: RawLog?
    private var previousDay: LocalDay?

    /// - Parameter uploadedDigests: `Outbox.uploadedDigests()`, so a grant
    ///   whose view equals its last upload is not reported.
    public init(uploadedDigests: [GrantID: Data] = [:]) {
        digests = uploadedDigests
    }

    /// The grants whose snapshot for `today` differs from the last one seen,
    /// with the reason for each. Remembers the new snapshots.
    public mutating func changes(in log: RawLog, today: LocalDay) -> [GrantID: OutboxReason] {
        var changed: [GrantID: OutboxReason] = [:]
        for member in ShareProjection.sharedMembers(in: log) {
            guard let grant = member.grantID else { continue }
            let snapshot = ShareProjection.snapshot(categories: member.categories, in: log, today: today)
            let digest = ShareProjection.digest(of: snapshot)
            guard digests[grant] != digest else { continue }
            changed[grant] = reason(for: member, grant: grant, in: log, today: today)
            digests[grant] = digest
        }
        previous = log
        previousDay = today
        return changed
    }

    /// Forgets what was seen for `grants`, so the next call reports them again.
    /// For when their jobs could not be written.
    public mutating func forget(_ grants: some Sequence<GrantID>) {
        for grant in grants { digests[grant] = nil }
    }

    private func reason(for member: CircleMember, grant: GrantID, in log: RawLog, today: LocalDay) -> OutboxReason {
        guard digests[grant] != nil else { return .shareStarted }
        guard let previous else { return .logChanged }
        let before = previous.circle.first { $0.grantID == grant }
        if before?.categories != member.categories || before?.status != member.status { return .categoriesChanged }
        if previous.trackers != log.trackers { return .trackersChanged }
        if ShareProjection.ownerDisplay(previous.settings) != ShareProjection.ownerDisplay(log.settings) {
            return .ownerDisplayChanged
        }
        if previous.days != log.days || previous.pauses != log.pauses
            || previous.settings.typicalCycleLength != log.settings.typicalCycleLength {
            return .logChanged
        }
        return previousDay != today ? .dayChanged : .logChanged
    }
}

/// Fills and flushes the outbox. One per open store, in tracker mode with an
/// account. See the file header.
@MainActor
public final class ShareUploadCoordinator {
    /// The system notifications after which the coordinator looks again:
    /// clock, time zone and day changes, and (on iOS) protected data becoming
    /// available after the phone is unlocked.
    public nonisolated static var defaultRefreshNotifications: [Notification.Name] {
        var names = ReminderCoordinator.clockChangeNotifications
        #if canImport(UIKit) && os(iOS)
        names.append(UIApplication.protectedDataDidBecomeAvailableNotification)
        #endif
        return names
    }

    /// The last path report: nil before the first one.
    public private(set) var isOnline: Bool?
    /// The result of the latest flush pass, for diagnosis.
    public private(set) var lastReport: OutboxFlushReport?

    private let store: any LogStore
    private let outbox: Outbox
    private let pathMonitor: any NetworkPathMonitoring
    private let clock: DayClock
    private let backoff: OutboxBackoff
    private let sleep: @Sendable (Duration) async throws -> Void
    private let jitter: @Sendable () -> Double
    private let notificationCenter: NotificationCenter
    private let refreshNotifications: [Notification.Name]

    private var detector: ShareChangeDetector?
    private var latestLog: RawLog?
    private var driver: Task<Void, Never>?
    private var backoffWait: Task<Void, Never>?
    private var flushAgain = false
    private var failures = 0

    /// - Parameters:
    ///   - store: the same store the outbox reads.
    ///   - clock: where "today" comes from; the outbox should use the same.
    ///   - sleep: waits out a backoff and throws when cancelled. Tests pass
    ///     one they end by hand.
    ///   - jitter: random numbers in `0..<1` for `backoff`.
    public init(store: any LogStore,
                outbox: Outbox,
                pathMonitor: any NetworkPathMonitoring,
                clock: DayClock = .system,
                backoff: OutboxBackoff = .standard,
                sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
                jitter: @escaping @Sendable () -> Double = { Double.random(in: 0..<1) },
                notificationCenter: NotificationCenter = .default,
                refreshNotifications: [Notification.Name] = ShareUploadCoordinator.defaultRefreshNotifications) {
        self.store = store
        self.outbox = outbox
        self.pathMonitor = pathMonitor
        self.clock = clock
        self.backoff = backoff
        self.sleep = sleep
        self.jitter = jitter
        self.notificationCenter = notificationCenter
        self.refreshNotifications = refreshNotifications
    }

    // MARK: Entry points

    /// Follows the store, the network path and the refresh notifications until
    /// the calling task is cancelled or the store's stream finishes. Then stops
    /// any flush in progress; the jobs stay in the outbox.
    public func run() async {
        await prepareDetector()
        let paths = pathMonitor.pathUpdates()
        let refreshes = ReminderCoordinator.posts(of: refreshNotifications, on: notificationCenter)
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                for await online in paths { await self.pathChanged(online) }
            }
            group.addTask {
                for await _ in refreshes { await self.refresh() }
            }
            for await log in store.observe() {
                latestLog = log
                await enqueueChanges(in: log)
            }
            group.cancelAll()
        }
        driver?.cancel()
        backoffWait?.cancel()
    }

    /// Looks again with a fresh "today" and flushes unless offline. Call it
    /// when the app becomes active.
    public func refresh() async {
        let log: RawLog
        if let latestLog {
            log = latestLog
        } else {
            guard let snapshot = try? await store.snapshot() else { return }
            log = snapshot
        }
        await enqueueChanges(in: log)
        if isOnline != false { requestFlush() }
    }

    /// Flushes now, cutting a backoff wait short. For example after approving
    /// a person, whose first full snapshot then goes out at once.
    public func flushNow() {
        requestFlush()
    }

    /// The background task's share of the work: look with a fresh "today",
    /// then flush. Returns true when nothing is left to upload.
    public func performBackgroundSync() async -> Bool {
        guard let log = try? await store.snapshot() else { return false }
        latestLog = log
        await enqueueChanges(in: log)
        var report = await outbox.flush()
        // A change folded in during the pass leaves its job for one more pass.
        if report.stopped == nil, !report.needsRetry, (report.remaining ?? 0) > 0 {
            report = await outbox.flush()
        }
        lastReport = report
        return report.stopped == nil && !report.needsRetry && report.remaining == 0
    }

    /// Waits until no flush is running or waiting to retry.
    func waitUntilIdle() async {
        while let driver {
            await driver.value
        }
    }

    // MARK: Enqueueing

    private func prepareDetector() async {
        guard detector == nil else { return }
        let digests = (try? await outbox.uploadedDigests()) ?? [:]
        if detector == nil {
            detector = ShareChangeDetector(uploadedDigests: digests)
        }
    }

    private func enqueueChanges(in log: RawLog) async {
        await prepareDetector()
        guard var detector else { return }
        let changes = detector.changes(in: log, today: clock.today())
        self.detector = detector
        guard !changes.isEmpty else { return }
        do {
            try await outbox.enqueue(changes)
        } catch {
            self.detector?.forget(changes.keys)
            return
        }
        if isOnline == true { requestFlush() }
    }

    // MARK: Flushing

    private func pathChanged(_ online: Bool) {
        isOnline = online
        if online { requestFlush() }
    }

    private func requestFlush() {
        if let backoffWait {
            backoffWait.cancel()
        } else if driver != nil {
            flushAgain = true
        } else {
            driver = Task { [weak self] in await self?.drive() }
        }
    }

    private func drive() async {
        defer { driver = nil }
        while !Task.isCancelled {
            flushAgain = false
            let report = await outbox.flush()
            lastReport = report
            if report.stopped != nil { return }
            if flushAgain { continue }
            guard report.needsRetry else {
                failures = 0
                return
            }
            failures += 1
            // Offline, the next satisfied path triggers the retry.
            guard isOnline != false else { return }
            await waitOutBackoff()
            guard isOnline != false else { return }
        }
    }

    private func waitOutBackoff() async {
        let delay = backoff.delay(afterFailures: failures, unit: jitter())
        let sleep = self.sleep
        let wait = Task { _ = try? await sleep(delay) }
        backoffWait = wait
        await wait.value
        backoffWait = nil
    }
}

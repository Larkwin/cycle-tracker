import CycleCore
import Foundation
import GRDB

// Outbox: the persisted queue of "re-seal and upload the snapshot for grant X"
// jobs on the owner's device (task 6.8; design.md, "LogStore and view models",
// its `SyncClient` and `Outbox` bullet; Req 8.9, 12.2; Property 30).
//
// Jobs
// - One row per grant in `outbox`, so jobs coalesce: enqueueing a grant that
//   already has a job replaces its reason and time and bumps its `revision`.
//   The job carries no snapshot. A flush builds the snapshot from the log as it
//   is at flush time, so the upload is always the projection of the newest
//   state, however many changes were folded in.
// - Who enqueues: `ShareUploadCoordinator` (CycleFeatures) compares each new
//   projection with the last one and enqueues the grants whose view changed:
//   log data, tracker switches, the word, name or pronouns, the grant's
//   categories, or the day moving on.
//
// Flushing (`flush()`): one pass over the pending jobs, one pass at a time.
// 1. Stop at once, touching nothing, while protected data is unavailable
//    (see "Background" below).
// 2. Read the jobs, then the log. Reading the log after the jobs means every
//    change that led to a job's revision is in the snapshot built for it.
// 3. For each job: no active member holds the grant → drop the job (removed
//    people get nothing; the removal itself is `DELETE /grants/{id}`, not an
//    upload). Otherwise take the next `seq`, seal, upload.
//    - `.uploaded`: record the digest and remove the job only if its revision
//      is unchanged. A change that arrived during the upload keeps the job, so
//      the next pass uploads again.
//    - `.staleSeq`: move the counter past the service's `seq` and try once more.
//    - `.grantGone`, `.notOwner`: drop the job; retrying cannot help.
//    - `.tooLarge`: drop the job so it is not retried forever, and record no
//      digest. The next change to that person's view enqueues a new job, which
//      tries again; a change that arrived during the upload keeps the job for
//      the next pass in the same way. Neither person is told.
//    - thrown by the uploader: keep the job. The caller retries with backoff
//      (`ShareUploadCoordinator`).
//    - the grant id is not a UUID, or its key is missing: drop the job.
//    - the Keychain or the database cannot be read: stop the pass and keep
//      every job.
//
// Seq. The design wants a monotonic `seq` per grant so the service and the
// Viewer refuse replays (ViewerCache accepts a snapshot only with a higher
// `seq`, or the same one while it still holds it). It is kept in
// `grant_upload.last_seq` in the app database and is written, in its own
// transaction, before each upload. So no two uploads for a grant ever share a
// `seq`, even after a crash between the upload and recording it, and the
// counter survives relaunches. Rows are never deleted, so a counter never
// restarts. Gaps (a failed upload burns a `seq`) are harmless. The database is
// deleted only by delete everything, which ends every grant.
//
// Background. Every secret, the database key included, uses a
// `WhenUnlockedThisDeviceOnly` class (task 6.1), so while the phone is locked
// a grant key cannot be read, and a process launched in the background while
// locked cannot open the database at all. The outbox does not change any
// accessibility class to work around this. A flush runs only while
// `ProtectedDataAvailability` says yes, and a locked phone keeps its jobs until
// the next trigger after unlock (foreground, protected data becoming
// available, the next background task). The tradeoff is that an edit made just
// before locking the phone may reach Viewers only after the next unlock.
//
// The outbox is used only in tracker mode with an account. Viewer-only mode has
// no `LogStore` and creates none of this.

/// Why a grant's snapshot needs uploading. Stored in `outbox.reason` for
/// diagnosis; a flush treats every reason alike.
public enum OutboxReason: String, CaseIterable, Hashable, Sendable {
    /// The grant has no uploaded snapshot yet, for example just after approval.
    case shareStarted
    /// The owner switched the person's categories on or off.
    case categoriesChanged
    /// The owner switched a tracker on or off.
    case trackersChanged
    /// The owner changed their word, name or pronouns.
    case ownerDisplayChanged
    /// Log data the person can see changed.
    case logChanged
    /// The day moved on, which moves the cycle day and the 90-day window.
    case dayChanged
}

/// One pending upload.
public struct OutboxJob: Hashable, Sendable {
    public let grantID: GrantID
    /// The reason of the latest change folded in.
    public let reason: OutboxReason
    /// When the latest change was folded in.
    public let enqueuedAt: Date
    /// 1 when the job was created, plus one for each change folded in since.
    public let revision: Int64
}

/// What one `Outbox.flush()` pass did.
public struct OutboxFlushReport: Hashable, Sendable {
    public enum Result: Hashable, Sendable {
        /// The service stored the snapshot with this `seq`.
        case uploaded(seq: UInt64)
        /// The uploader threw, or the `seq` was stale twice. The job is kept.
        case retryLater
        /// The service says the grant is gone. The job was dropped.
        case grantGone
        /// The service refused the upload with 403. The job was dropped.
        case notOwner
        /// The service refused the upload with 413: the blob is over its size
        /// limit. The job was dropped unless a change arrived meanwhile.
        case tooLarge
        /// No active Circle member holds the grant now. The job was dropped.
        case notShared
        /// The snapshot could not be sealed. The job was dropped.
        case sealingFailed(SnapshotSealingError)
    }

    public enum Stop: Hashable, Sendable {
        /// Protected data, the Keychain or the database could not be read.
        /// Nothing was dropped.
        case unavailable
        /// The calling task was cancelled.
        case cancelled
    }

    /// One entry for each job the pass handled.
    public var results: [GrantID: Result]
    /// Why the pass ended before handling every job, if it did.
    public var stopped: Stop?
    /// The jobs pending after the pass, or nil when the pass did not read them.
    public var remaining: Int?

    public init(results: [GrantID: Result] = [:], stopped: Stop? = nil, remaining: Int? = nil) {
        self.results = results
        self.stopped = stopped
        self.remaining = remaining
    }

    /// True when a job failed in a way that a later pass can fix.
    public var needsRetry: Bool {
        results.values.contains(.retryLater)
    }
}

/// The owner's persisted upload queue. See the file header for the rules.
public actor Outbox {
    private let database: AppDatabase
    private let log: any LogStore
    private let today: @Sendable () -> LocalDay
    private let sealer: SnapshotSealer
    private let uploader: any SnapshotUploading
    private let availability: any ProtectedDataAvailability
    private let clock: @Sendable () -> Date

    private var passRunning = false
    private var waitingPasses: [CheckedContinuation<Void, Never>] = []

    /// - Parameters:
    ///   - database: the app database, for the `outbox` and `grant_upload` tables.
    ///   - log: where a flush reads the current state. The same store the app
    ///     writes to.
    ///   - today: the owner's local day at flush time.
    ///   - sealer: seals with the grant keys in the app's `SecretStore`.
    ///   - uploader: `SyncClient` (task 7.3).
    ///   - availability: a flush does nothing while this says no.
    ///   - clock: the time written to `outbox.enqueued_at`.
    public init(database: AppDatabase,
                log: any LogStore,
                today: @escaping @Sendable () -> LocalDay,
                sealer: SnapshotSealer,
                uploader: any SnapshotUploading,
                availability: any ProtectedDataAvailability = AlwaysAvailableProtectedData(),
                clock: @escaping @Sendable () -> Date = { Date() }) {
        self.database = database
        self.log = log
        self.today = today
        self.sealer = sealer
        self.uploader = uploader
        self.availability = availability
        self.clock = clock
    }

    // MARK: Jobs

    /// Adds or refreshes the job for `grant`. There is at most one job per
    /// grant; the latest reason wins.
    public func enqueue(_ grant: GrantID, reason: OutboxReason) throws {
        try enqueue([grant: reason])
    }

    /// Adds or refreshes the jobs for several grants in one transaction.
    public func enqueue(_ reasons: [GrantID: OutboxReason]) throws {
        guard !reasons.isEmpty else { return }
        let now = clock()
        try database.writer.write { db in
            for (grant, reason) in reasons.sorted(by: { $0.key < $1.key }) {
                try db.execute(sql: """
                    INSERT INTO outbox (grant_id, reason, enqueued_at, revision) VALUES (?, ?, ?, 1)
                    ON CONFLICT(grant_id) DO UPDATE SET
                        reason = excluded.reason, enqueued_at = excluded.enqueued_at, revision = outbox.revision + 1
                    """, arguments: [grant.rawValue, reason.rawValue, now])
            }
        }
    }

    /// The pending jobs, oldest change first.
    public func pendingJobs() throws -> [OutboxJob] {
        try database.writer.read { db in
            try Row.fetchAll(db, sql: """
                SELECT grant_id, reason, enqueued_at, revision FROM outbox ORDER BY enqueued_at, grant_id
                """).map { row in
                OutboxJob(
                    grantID: GrantID(rawValue: try row.decode(String.self, forColumn: "grant_id")),
                    // An unknown reason (from a later version) is still a job.
                    reason: OutboxReason(rawValue: try row.decode(String.self, forColumn: "reason")) ?? .logChanged,
                    enqueuedAt: try row.decode(Date.self, forColumn: "enqueued_at"),
                    revision: try row.decode(Int64.self, forColumn: "revision")
                )
            }
        }
    }

    public func pendingCount() throws -> Int {
        try database.writer.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM outbox") ?? 0 }
    }

    // MARK: Seq and uploads

    /// Takes the next `seq` for `grant` and stores it before returning, so it
    /// is never handed out twice. The first is 1.
    ///
    /// Every upload for a grant must take its `seq` here, including the first
    /// snapshot `SyncClient` sends with `approve`.
    public func nextSeq(for grant: GrantID) throws -> UInt64 {
        try Self.nextSeq(for: grant, in: database)
    }

    /// The same counter as `nextSeq(for:)`, for `SyncClient`'s approve, which
    /// has the database but not the outbox. Each call is one transaction, so
    /// the two never hand out the same `seq`.
    static func nextSeq(for grant: GrantID, in database: AppDatabase) throws -> UInt64 {
        try database.writer.write { db in
            try db.execute(sql: """
                INSERT INTO grant_upload (grant_id, last_seq) VALUES (?, 1)
                ON CONFLICT(grant_id) DO UPDATE SET last_seq = last_seq + 1
                """, arguments: [grant.rawValue])
            let seq = try Int64.fetchOne(db, sql: "SELECT last_seq FROM grant_upload WHERE grant_id = ?",
                                         arguments: [grant.rawValue]) ?? 0
            return UInt64(max(seq, 0))
        }
    }

    /// The last `seq` handed out for `grant`, or nil when none was.
    public func lastSeq(for grant: GrantID) throws -> UInt64? {
        try database.writer.read { db in
            try Int64.fetchOne(db, sql: "SELECT last_seq FROM grant_upload WHERE grant_id = ?",
                               arguments: [grant.rawValue]).map { UInt64(max($0, 0)) }
        }
    }

    /// The digest (`ShareProjection.digest(of:)`) of the last snapshot the
    /// service accepted for each grant. Change detection starts from these
    /// after a relaunch, so an unchanged view is not uploaded again.
    public func uploadedDigests() throws -> [GrantID: Data] {
        try database.writer.read { db in
            var digests: [GrantID: Data] = [:]
            for row in try Row.fetchAll(db, sql: """
                SELECT grant_id, uploaded_digest FROM grant_upload WHERE uploaded_digest IS NOT NULL
                """) {
                digests[GrantID(rawValue: try row.decode(String.self, forColumn: "grant_id"))] =
                    try row.decode(Data.self, forColumn: "uploaded_digest")
            }
            return digests
        }
    }

    // MARK: Flushing

    /// Runs one pass over the pending jobs. A call made while a pass runs
    /// waits for it and then runs its own, so it sees jobs enqueued meanwhile.
    public func flush() async -> OutboxFlushReport {
        await acquirePass()
        defer { releasePass() }
        return await runPass()
    }

    private func runPass() async -> OutboxFlushReport {
        guard await availability.isAvailable() else { return OutboxFlushReport(stopped: .unavailable) }
        let jobs: [OutboxJob]
        do {
            jobs = try pendingJobs()
        } catch {
            return OutboxFlushReport(stopped: .unavailable)
        }
        guard !jobs.isEmpty else { return OutboxFlushReport(remaining: 0) }

        let current: RawLog
        do {
            current = try await log.snapshot()
        } catch {
            return OutboxFlushReport(stopped: .unavailable, remaining: jobs.count)
        }
        let day = today()

        var report = OutboxFlushReport()
        for job in jobs {
            if Task.isCancelled {
                report.stopped = .cancelled
                break
            }
            guard let result = await flush(job, log: current, today: day) else {
                report.stopped = .unavailable
                break
            }
            report.results[job.grantID] = result
        }
        report.remaining = try? pendingCount()
        return report
    }

    /// Handles one job. nil means the Keychain or the database could not be
    /// used, and the pass stops.
    private func flush(_ job: OutboxJob, log current: RawLog, today day: LocalDay) async -> OutboxFlushReport.Result? {
        guard let content = ShareProjection.snapshot(for: job.grantID, in: current, today: day) else {
            try? removeJob(job, onlyIfUnchanged: true)
            return .notShared
        }
        let digest = ShareProjection.digest(of: content)

        // A second attempt only follows `.staleSeq`.
        for _ in 0..<2 {
            var snapshot = content
            do {
                snapshot.seq = try nextSeq(for: job.grantID)
            } catch {
                return nil
            }
            let sealed: SealedSnapshot
            do {
                sealed = try sealer.seal(snapshot, for: job.grantID)
            } catch let error as SnapshotSealingError {
                try? removeJob(job, onlyIfUnchanged: true)
                return .sealingFailed(error)
            } catch {
                return nil
            }

            let outcome: SnapshotUploadOutcome
            do {
                outcome = try await uploader.upload(sealed)
            } catch {
                return .retryLater
            }
            switch outcome {
            case .uploaded:
                // If this write fails the job stays, and a later pass uploads
                // the same content again with a higher seq.
                try? recordUpload(job, digest: digest)
                return .uploaded(seq: sealed.seq)
            case .staleSeq(let serverSeq):
                do {
                    try raiseSeq(for: job.grantID, toAtLeast: serverSeq)
                } catch {
                    return nil
                }
            case .notOwner:
                try? removeJob(job, onlyIfUnchanged: false)
                return .notOwner
            case .grantGone:
                try? removeJob(job, onlyIfUnchanged: false)
                return .grantGone
            case .tooLarge:
                // Unlike `.notOwner`, a later change can help: it may shrink
                // the view. So a change folded in during the upload keeps the
                // job, and the next pass tries that newer state.
                try? removeJob(job, onlyIfUnchanged: true)
                return .tooLarge
            }
        }
        return .retryLater
    }

    private func recordUpload(_ job: OutboxJob, digest: Data) throws {
        try database.writer.write { db in
            try db.execute(sql: "UPDATE grant_upload SET uploaded_digest = ? WHERE grant_id = ?",
                           arguments: [digest, job.grantID.rawValue])
            try db.execute(sql: "DELETE FROM outbox WHERE grant_id = ? AND revision = ?",
                           arguments: [job.grantID.rawValue, job.revision])
        }
    }

    private func raiseSeq(for grant: GrantID, toAtLeast seq: UInt64) throws {
        try database.writer.write { db in
            try db.execute(sql: """
                INSERT INTO grant_upload (grant_id, last_seq) VALUES (?, ?)
                ON CONFLICT(grant_id) DO UPDATE SET last_seq = MAX(last_seq, excluded.last_seq)
                """, arguments: [grant.rawValue, Int64(clamping: seq)])
        }
    }

    /// With `onlyIfUnchanged`, a job that gained a change since it was read
    /// stays.
    private func removeJob(_ job: OutboxJob, onlyIfUnchanged: Bool) throws {
        try database.writer.write { db in
            if onlyIfUnchanged {
                try db.execute(sql: "DELETE FROM outbox WHERE grant_id = ? AND revision = ?",
                               arguments: [job.grantID.rawValue, job.revision])
            } else {
                try db.execute(sql: "DELETE FROM outbox WHERE grant_id = ?", arguments: [job.grantID.rawValue])
            }
        }
    }

    // MARK: One pass at a time

    private func acquirePass() async {
        if passRunning {
            await withCheckedContinuation { waitingPasses.append($0) }
        } else {
            passRunning = true
        }
    }

    /// Hands the pass over to the next waiter, if any, without letting a new
    /// caller in between.
    private func releasePass() {
        if waitingPasses.isEmpty {
            passRunning = false
        } else {
            waitingPasses.removeFirst().resume()
        }
    }
}

/// The retry timing for flushes that failed in a way a later pass can fix:
/// the same capped exponential backoff with jitter as delete everything
/// (about 2, 4, 8 … seconds, up to 5 minutes).
public typealias OutboxBackoff = DeleteBackoff

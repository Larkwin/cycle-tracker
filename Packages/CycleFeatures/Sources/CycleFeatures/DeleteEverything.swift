import CycleCore
import CycleStore
import Foundation
import Observation

// Delete everything, as Settings and the app root see it (task 8.10; design.md,
// "Delete everything" and the error handling table; Req 9.7, 9.8, 9.10).
//
// - Settings asks for confirmation and then calls a `DeleteEverythingPerforming`
//   that the app root (task 10.1) implements. Only the root can do the delete
//   safely, because everything that reads the database must be torn down before
//   `DeleteExecutor.confirm(closing:)` closes it (task 6.10).
// - From confirmation onwards the root shows the delete progress screen, built
//   on `DeleteProgressViewModel`, in place of everything else, until the user
//   starts again. It shows no user data at all.

/// The delete itself, which the app root implements (task 10.1).
@MainActor
public protocol DeleteEverythingPerforming: AnyObject {
    /// Confirms delete everything. Called once the user has confirmed on the
    /// screen that says it cannot be undone (Req 9.8), and has entered the app
    /// passcode when the app lock is on.
    ///
    /// The implementation must, in this order:
    /// 1. stop `ReminderCoordinator.run()`, the outbox and sync, and drop every
    ///    view model that reads the store (Today, Calendar, Insights, Circle,
    ///    Settings' own observation ends by itself when the store closes);
    /// 2. call `DeleteExecutor.confirm(closing:)` with the open `AppDatabase`;
    /// 3. show the delete progress screen at the root while
    ///    `executor.status.phase != .intact`.
    ///
    /// Settings removes every pending reminder before calling this and again
    /// after it returns (custom reminder text sits in pending iOS requests,
    /// outside the database).
    ///
    /// - Throws: only when nothing was deleted (`confirm` threw). The data is
    ///   then still there; rebuild what step 1 tore down.
    func deleteEverything() async throws
}

/// A `DeleteEverythingPerforming` made from a closure.
@MainActor
public final class DeleteEverythingAction: DeleteEverythingPerforming {
    private let perform: @MainActor () async throws -> Void

    public init(_ perform: @escaping @MainActor () async throws -> Void) {
        self.perform = perform
    }

    public func deleteEverything() async throws {
        try await perform()
    }
}

// MARK: - Progress

/// What the delete progress screen reads. `DeleteExecutor` is one; tests use
/// fakes.
@MainActor
public protocol DeleteProgressSource: AnyObject {
    var status: DeleteStatus { get }
    /// Cuts a waiting retry short.
    func retryNow()
    /// Back to `intact` once everything is erased.
    func startAgain()
}

extension DeleteExecutor: DeleteProgressSource {}

/// What the delete progress screen shows.
public enum DeleteProgressStage: Hashable, Sendable {
    /// The database key is destroyed, so nothing can be read, and the last
    /// files are being removed ("Finishing deletion…").
    case finishing
    /// The phone is erased, but the Sharing Service has not confirmed, so
    /// sharing has not ended. Retries go on by themselves; "Try again" cuts
    /// the wait short (Req 9.10).
    case awaitingServer
    /// Everything is gone. The user can start again.
    case erased

    /// The stage for `status`, or nil while nothing is deleted.
    ///
    /// The awaiting-server stage shows while `sharingHasNotEnded`, from the
    /// moment local cleanup is done. Before that the screen says it is
    /// finishing, because the files are not all gone yet.
    public init?(status: DeleteStatus) {
        switch status.phase {
        case .intact: return nil
        case .localErased: self = .finishing
        case .awaitingServer: self = status.sharingHasNotEnded ? .awaitingServer : .finishing
        case .erased: self = .erased
        }
    }

    /// The main message for the stage.
    public var message: Copy {
        switch self {
        case .finishing: .settingsDeleteFinishing
        case .awaitingServer: .settingsDeleteAwaitingServer
        case .erased: .settingsDeleteErasedTitle
        }
    }
}

/// The delete progress screen's state and actions.
@MainActor
@Observable
public final class DeleteProgressViewModel {
    @ObservationIgnored public let source: any DeleteProgressSource
    /// Each "Try again" tap, so the screen can give feedback.
    public private(set) var retryRequests = 0

    public init(source: any DeleteProgressSource) {
        self.source = source
    }

    /// nil while nothing is deleted; the root then shows the app as usual.
    public var stage: DeleteProgressStage? { DeleteProgressStage(status: source.status) }

    /// "Try again" is offered while the server step waits.
    public var showsTryAgain: Bool { stage == .awaitingServer }

    /// "Start again" is offered once everything is erased.
    public var canStartAgain: Bool { stage == .erased }

    /// "Try again".
    public func tryAgain() {
        guard showsTryAgain else { return }
        retryRequests += 1
        source.retryNow()
    }

    /// The app came back to the foreground: try at once rather than wait out
    /// the backoff. The root should also call `retryNow()` when the network
    /// path comes back.
    public func appBecameActive() {
        guard stage == .finishing || stage == .awaitingServer else { return }
        source.retryNow()
    }

    /// "Start again".
    public func startAgain() {
        guard canStartAgain else { return }
        source.startAgain()
    }
}

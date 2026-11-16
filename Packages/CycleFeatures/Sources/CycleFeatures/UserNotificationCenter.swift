import Foundation
import UserNotifications

// UserNotificationCenter: the parts of `UNUserNotificationCenter` that reminders use
// (task 8.12; Req 10.1). `ReminderScheduler` talks to this protocol, so its tests run
// with `InMemoryUserNotificationCenter` and never touch the real center, which needs an
// app bundle.
//
// - Permission asks for alerts and sounds only. Reminders never set a badge, so the app
//   does not ask for badge permission.
// - The protocol is MainActor because the scheduler is. The real center's completion
//   handlers run on a background queue, so they are `@Sendable` closures that only
//   resume a continuation with Sendable values.

/// Whether the app may show notifications, as iOS reports it.
public enum NotificationAuthorization: Hashable, Sendable {
    /// The user has not been asked yet.
    case notDetermined
    /// The user declined the prompt, or turned notifications off for the app in iOS
    /// Settings.
    case denied
    /// Notifications may be shown: authorized, provisional or ephemeral.
    case allowed

    /// Maps the system status. A status this version does not know counts as `.denied`,
    /// so nothing is scheduled on a guess.
    public init(_ status: UNAuthorizationStatus) {
        switch status {
        case .notDetermined: self = .notDetermined
        case .denied: self = .denied
        case .authorized, .provisional: self = .allowed
        #if os(iOS)
        case .ephemeral: self = .allowed
        #endif
        @unknown default: self = .denied
        }
    }
}

/// The calls `ReminderScheduler` makes on `UNUserNotificationCenter`.
@MainActor
public protocol UserNotificationCenter: AnyObject {
    /// The current permission, without asking the user.
    func authorization() async -> NotificationAuthorization

    /// Asks for permission to show alerts and play sounds. iOS shows its prompt only
    /// while the status is `.notDetermined`; after that it returns the earlier answer
    /// without a prompt.
    ///
    /// - Returns: whether notifications are allowed.
    func requestAuthorization() async throws -> Bool

    /// The identifiers of every pending request, the app's other requests included.
    func pendingRequestIdentifiers() async -> [String]

    /// Schedules `request`, replacing any pending request with the same identifier.
    func add(_ request: UNNotificationRequest) async throws

    /// Removes the pending requests with these identifiers. Unknown identifiers are
    /// ignored.
    func removePendingRequests(withIdentifiers identifiers: [String])
}

// MARK: - The real center

/// `UNUserNotificationCenter.current()` behind `UserNotificationCenter`.
///
/// Make it only inside the app: `UNUserNotificationCenter.current()` needs an app
/// bundle, and stops a process that has none, such as `swift test`.
@MainActor
public final class SystemUserNotificationCenter: UserNotificationCenter {
    private let center: UNUserNotificationCenter

    public init(center: UNUserNotificationCenter = .current()) {
        self.center = center
    }

    public func authorization() async -> NotificationAuthorization {
        await withCheckedContinuation { continuation in
            center.getNotificationSettings { @Sendable settings in
                continuation.resume(returning: NotificationAuthorization(settings.authorizationStatus))
            }
        }
    }

    public func requestAuthorization() async throws -> Bool {
        try await withCheckedThrowingContinuation { continuation in
            center.requestAuthorization(options: [.alert, .sound]) { @Sendable granted, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: granted)
                }
            }
        }
    }

    public func pendingRequestIdentifiers() async -> [String] {
        await withCheckedContinuation { continuation in
            center.getPendingNotificationRequests { @Sendable requests in
                continuation.resume(returning: requests.map(\.identifier))
            }
        }
    }

    public func add(_ request: UNNotificationRequest) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            center.add(request) { @Sendable error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    public func removePendingRequests(withIdentifiers identifiers: [String]) {
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
    }
}

// MARK: - In memory

/// A notification center held in memory, for tests and previews. It behaves like the
/// system's: the prompt is shown only while the status is `.notDetermined`, the answer
/// sticks, and adding a request replaces a pending one with the same identifier.
@MainActor
public final class InMemoryUserNotificationCenter: UserNotificationCenter {
    /// What `authorization()` reports. A test sets it to stand for a change the user
    /// made in iOS Settings.
    public var status: NotificationAuthorization
    /// How the user answers the prompt when `requestAuthorization()` shows it.
    public var promptAnswer: Bool
    /// How many times `requestAuthorization()` was called, prompt shown or not.
    public private(set) var authorizationRequests = 0
    /// How many times `add(_:)` was called.
    public private(set) var addCount = 0
    /// How many times `removePendingRequests(withIdentifiers:)` was called.
    public private(set) var removeCount = 0
    /// Pending requests, oldest first. A replaced request moves to the end.
    public private(set) var pending: [UNNotificationRequest] = []

    public init(status: NotificationAuthorization = .notDetermined, promptAnswer: Bool = true) {
        self.status = status
        self.promptAnswer = promptAnswer
    }

    /// The pending request with this identifier, if any.
    public func pendingRequest(withIdentifier identifier: String) -> UNNotificationRequest? {
        pending.first { $0.identifier == identifier }
    }

    public func authorization() async -> NotificationAuthorization {
        status
    }

    public func requestAuthorization() async throws -> Bool {
        authorizationRequests += 1
        if status == .notDetermined {
            status = promptAnswer ? .allowed : .denied
        }
        return status == .allowed
    }

    public func pendingRequestIdentifiers() async -> [String] {
        pending.map(\.identifier)
    }

    public func add(_ request: UNNotificationRequest) async throws {
        addCount += 1
        pending.removeAll { $0.identifier == request.identifier }
        pending.append(request)
    }

    public func removePendingRequests(withIdentifiers identifiers: [String]) {
        removeCount += 1
        let removed = Set(identifiers)
        pending.removeAll { removed.contains($0.identifier) }
    }
}

import Observation

/// Holds what may exist only while the app is unlocked: the view models and
/// anything else that has read log data, predictions or Circle details
/// (Req 9.5; design.md: "While locked, the view-model tree is torn down").
///
/// `make` runs only while `lock` is unlocked. When the lock shuts, `content`
/// becomes nil before `lock()` returns, which releases the scope's reference
/// to everything `make` built. Each unlock builds a fresh `content`, so no
/// screen state survives a lock.
///
/// The app root (task 10.1) builds its view models inside `make`, not outside
/// it, and hands `content` to the gate view. The `LogStore`, the outbox and
/// other services hold no screen state and stay alive while locked.
@MainActor
@Observable
public final class UnlockedScope<Content> {
    public let lock: AppLock
    /// nil while locked, the one fixed placeholder for "show nothing"
    /// (design.md, Property 31).
    public private(set) var content: Content?

    @ObservationIgnored private let make: @MainActor () -> Content

    public init(lock: AppLock, make: @escaping @MainActor () -> Content) {
        self.lock = lock
        self.make = make
        content = lock.state == .unlocked ? make() : nil
        lock.addObserver(self)
    }
}

extension UnlockedScope: AppLockObserver {
    func appLockStateDidChange(_ state: AppLock.State) {
        switch state {
        case .locked:
            content = nil
        case .unlocked:
            if content == nil {
                content = make()
            }
        }
    }
}

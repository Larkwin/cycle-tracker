import Foundation
import Network

// Network path changes for sharing (task 6.8; design.md, "LogStore and view
// models", the `SyncClient` and `Outbox` bullet: the outbox flushes "when
// `NWPathMonitor` reports a connection").
//
// The upload coordinator and the "Shared with me" view model read this
// protocol, so their tests drive path changes by hand with a fake.

/// Whether the device has a usable network path.
public protocol NetworkPathMonitoring: Sendable {
    /// `true` while the path is satisfied. Yields the current value at once,
    /// then each change, until the iterating task is cancelled.
    func pathUpdates() -> AsyncStream<Bool>
}

/// `NWPathMonitor`, one monitor per stream, cancelled when the stream ends.
///
/// A path that is not `.satisfied` (including `.requiresConnection`, such as
/// a VPN on demand that has not connected) counts as no path. Repeated equal
/// values are dropped.
public struct SystemNetworkPathMonitor: NetworkPathMonitoring {
    public init() {}

    public func pathUpdates() -> AsyncStream<Bool> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let monitor = PathMonitorBox()
            monitor.start { satisfied in continuation.yield(satisfied) }
            continuation.onTermination = { _ in monitor.cancel() }
        }
    }
}

/// Owns one `NWPathMonitor`. Its handler runs only on `queue`, which is the
/// only place `last` is read or written.
private final class PathMonitorBox: @unchecked Sendable {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "CycleFeatures.NetworkPath")
    private var last: Bool?

    func start(_ yield: @escaping @Sendable (Bool) -> Void) {
        monitor.pathUpdateHandler = { [self] path in
            let satisfied = path.status == .satisfied
            guard satisfied != last else { return }
            last = satisfied
            yield(satisfied)
        }
        monitor.start(queue: queue)
    }

    func cancel() {
        monitor.cancel()
    }
}

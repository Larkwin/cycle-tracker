import Foundation

// The escalating delay after wrong passcodes (design.md, error handling:
// "Passcode attempts fail repeatedly").
//
// The count of failures and the time of the last one are kept in the
// `SecretStore` under `SecretAccount.passcodeAttempts`, so killing and
// relaunching the app does not reset them, and nothing outside the Keychain
// can edit them.
//
// Time is measured so that changing the device clock does not shorten a wait.
// Each failure records the wall clock and, when it can, the boot session and
// the time since boot (which keeps counting while the phone sleeps). Within one
// boot session the wait is measured on the time since boot, which a user
// cannot change. Across a restart the wall clock is all there is. A wall clock
// that moved backwards counts as no time passed, so the wait starts again.

/// A moment, as the lock measures it.
public struct LockInstant: Sendable, Equatable {
    /// Wall-clock time.
    public var wall: Date
    /// Identifies the current boot of the device. nil when unknown.
    public var bootSession: UUID?
    /// Nanoseconds since boot, including time asleep. Only comparable within
    /// one `bootSession`.
    public var uptimeNanoseconds: UInt64

    public init(wall: Date, bootSession: UUID?, uptimeNanoseconds: UInt64) {
        self.wall = wall
        self.bootSession = bootSession
        self.uptimeNanoseconds = uptimeNanoseconds
    }

    /// Seconds from `earlier` to `self`, never negative.
    public func secondsElapsed(since earlier: LockInstant) -> TimeInterval {
        if let session = bootSession, session == earlier.bootSession {
            guard uptimeNanoseconds >= earlier.uptimeNanoseconds else { return 0 }
            return TimeInterval(uptimeNanoseconds - earlier.uptimeNanoseconds) / 1_000_000_000
        }
        return max(0, wall.timeIntervalSince(earlier.wall))
    }
}

/// The lock's source of time. Injected so tests can move time, restart the
/// "device" and change its wall clock.
public protocol LockClock: Sendable {
    func now() -> LockInstant
}

/// The device's clocks: `Date()`, the kernel's boot session id, and
/// `CLOCK_MONOTONIC_RAW`, which on Darwin counts from boot and keeps counting
/// while the device sleeps.
public struct SystemLockClock: LockClock {
    public init() {}

    public func now() -> LockInstant {
        LockInstant(wall: Date(),
                    bootSession: Self.bootSession,
                    uptimeNanoseconds: clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW))
    }

    /// `kern.bootsessionuuid`, read once. It changes on every restart and not
    /// when the wall clock is set.
    static let bootSession: UUID? = {
        var size = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.bootsessionuuid", &buffer, &size, nil, 0) == 0 else { return nil }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return UUID(uuidString: String(decoding: bytes, as: UTF8.self))
    }()
}

/// A clock that tests and previews move by hand.
public final class ManualLockClock: LockClock, @unchecked Sendable {
    private let lock = NSLock()
    private var current: LockInstant

    public init(start: Date = Date(timeIntervalSince1970: 1_800_000_000)) {
        current = LockInstant(wall: start, bootSession: UUID(), uptimeNanoseconds: 1_000_000_000)
    }

    public func now() -> LockInstant {
        lock.withLock { current }
    }

    /// Real time passing: both clocks move together.
    public func advance(by seconds: TimeInterval) {
        lock.withLock {
            current.wall += seconds
            current.uptimeNanoseconds += UInt64(seconds * 1_000_000_000)
        }
    }

    /// Someone changing the device's date and time. Time since boot does not move.
    public func setWallClock(by seconds: TimeInterval) {
        lock.withLock { current.wall += seconds }
    }

    /// The device restarting: a new boot session, time since boot from zero.
    public func restart() {
        lock.withLock {
            current.bootSession = UUID()
            current.uptimeNanoseconds = 0
        }
    }
}

/// How long to wait after a run of wrong passcodes.
///
/// The standard schedule follows the iPhone's own: four free tries, then
/// 1, 5 and 15 minutes, then an hour for every further failure. There is no
/// erase after too many failures and no recovery path (design.md, error
/// handling); biometrics stay available while waiting.
public struct EscalatingDelay: Sendable, Equatable {
    /// Failures allowed before any wait.
    public let freeAttempts: Int
    /// The wait after failure `freeAttempts + 1`, `+ 2`, and so on. The last
    /// value repeats.
    public let delays: [TimeInterval]

    public init(freeAttempts: Int, delays: [TimeInterval]) {
        precondition(freeAttempts >= 0 && !delays.isEmpty && delays.allSatisfy { $0 >= 0 })
        self.freeAttempts = freeAttempts
        self.delays = delays
    }

    public static let standard = EscalatingDelay(freeAttempts: 4, delays: [60, 5 * 60, 15 * 60, 60 * 60])

    /// The wait after `failures` wrong passcodes in a row.
    public func delay(afterFailures failures: Int) -> TimeInterval {
        guard failures > freeAttempts else { return 0 }
        return delays[min(failures - freeAttempts - 1, delays.count - 1)]
    }
}

/// The persisted run of wrong passcodes.
///
/// Encoded as 37 raw bytes: version (1), failures as a big-endian `UInt32`,
/// the wall clock as the big-endian bit pattern of a `Double` of seconds since
/// 1970, the 16-byte boot session (all zero when unknown), and the time since
/// boot as a big-endian `UInt64`.
struct AttemptRecord: Sendable, Equatable {
    static let version: UInt8 = 1
    static let encodedByteCount = 1 + 4 + 8 + 16 + 8

    var failures: Int
    var lastFailure: LockInstant

    init(failures: Int, lastFailure: LockInstant) {
        self.failures = failures
        self.lastFailure = lastFailure
    }

    init?(encoded data: Data) {
        let bytes = [UInt8](data)
        guard bytes.count == Self.encodedByteCount, bytes[0] == Self.version else { return nil }
        func integer(_ range: Range<Int>) -> UInt64 {
            bytes[range].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        }
        let wall = Double(bitPattern: integer(5..<13))
        guard wall.isFinite else { return nil }
        let session = Array(bytes[13..<29])
        let bootSession: UUID? = session.allSatisfy { $0 == 0 } ? nil : session.withUnsafeBytes {
            UUID(uuid: $0.loadUnaligned(as: uuid_t.self))
        }
        self.init(failures: Int(integer(1..<5)),
                  lastFailure: LockInstant(wall: Date(timeIntervalSince1970: wall),
                                           bootSession: bootSession,
                                           uptimeNanoseconds: integer(29..<37)))
    }

    var encoded: Data {
        var data = Data([Self.version])
        withUnsafeBytes(of: UInt32(clamping: failures).bigEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: lastFailure.wall.timeIntervalSince1970.bitPattern.bigEndian) { data.append(contentsOf: $0) }
        if let session = lastFailure.bootSession {
            withUnsafeBytes(of: session.uuid) { data.append(contentsOf: $0) }
        } else {
            data.append(Data(count: 16))
        }
        withUnsafeBytes(of: lastFailure.uptimeNanoseconds.bigEndian) { data.append(contentsOf: $0) }
        return data
    }
}

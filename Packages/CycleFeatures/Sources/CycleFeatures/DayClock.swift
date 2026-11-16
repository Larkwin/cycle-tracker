import CycleCore
import Foundation

/// Where a view model gets "today": the time now and the user's time zone.
///
/// CycleCore never reads the clock, so view models pass the day in. Tests
/// inject a fixed clock and time zone.
public struct DayClock: Sendable {
    public var now: @Sendable () -> Date
    public var timeZone: @Sendable () -> TimeZone

    public init(now: @escaping @Sendable () -> Date, timeZone: @escaping @Sendable () -> TimeZone) {
        self.now = now
        self.timeZone = timeZone
    }

    /// The device clock in the device's time zone, following time zone changes.
    public static let system = DayClock(now: { Date() }, timeZone: { TimeZone.autoupdatingCurrent })

    /// The user's local day right now. Days are civil dates (design.md, error
    /// handling: "Time zone or clock change").
    public func today() -> LocalDay {
        LocalDayCalendar.day(containing: now(), in: timeZone())
    }
}

import Foundation

/// The start-up animation's clock (docs/costume-launch/README.md, section 3,
/// "Timing"): 12 drawings a second, `frame = floor(seconds × 12)` from
/// wall-clock time. If the main thread hitches, frames are skipped and the
/// animation never slows down. Every lookup is clamped, so the end state
/// always lands.
public struct StartUpClock: Equatable, Sendable {
    public static let framesPerSecond: Double = 12

    public let start: Date
    public let lastFrame: Int

    public init(start: Date, lastFrame: Int) {
        self.start = start
        self.lastFrame = lastFrame
    }

    /// The drawing to show at `date`.
    public func frame(at date: Date) -> Int {
        Self.frame(elapsed: date.timeIntervalSince(start), lastFrame: lastFrame)
    }

    /// True once the last drawing has shown for one frame's time.
    public func isFinished(at date: Date) -> Bool {
        date.timeIntervalSince(start) * Self.framesPerSecond >= Double(lastFrame + 1) - Self.epsilon
    }

    /// The drawing for `elapsed` seconds, from 0 to `lastFrame`.
    public static func frame(elapsed: TimeInterval, lastFrame: Int) -> Int {
        guard elapsed > 0 else { return 0 }
        // A hair over the boundary counts as on it: k/12 × 12 can come out a
        // little under k.
        let frame = Int((elapsed * framesPerSecond + epsilon).rounded(.down))
        return min(max(frame, 0), lastFrame)
    }

    private static let epsilon = 1e-6
}

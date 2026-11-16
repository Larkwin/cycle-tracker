import Foundation
import SwiftUI

// Motion (Req 11.4, 11.5; design.md, "Motion"). Every animation lasts at most
// 0.6 s, and with Reduce Motion on every state change is instant. Screens get
// both from `MotionPolicy`, read with `@Environment(\.motionPolicy)`, or from
// `themedAnimation(_:value:)`. They should not call `withAnimation` or
// `.animation` with their own durations.
//
// Animations use ease-in-out timing, never springs, so the duration is exact.

/// What is moving. Each theme gives each one a duration.
public enum MotionToken: String, CaseIterable, Hashable, Sendable {
    /// Completing a log: the hero cross-fades to the "Day 1" state while the
    /// blob scales from 0.96 to 1.
    case logConfirmation
    /// The undo toast sliding in above the tab bar.
    case toast
    /// A bottom sheet sliding in.
    case sheet
    /// Small content changes, such as "Saved" appearing.
    case fade
    /// Option and switch taps. Instant, with haptic feedback.
    case tap
    /// A wrong passcode: the dots shake side to side. With Reduce Motion on
    /// they do not move, and the message and haptic carry the feedback.
    case shake
}

/// A theme's durations, each capped at `maximumDuration`.
public struct ThemeMotion: Hashable, Sendable {
    /// Req 11.4: no animation runs longer than 600 ms.
    public static let maximumDuration: TimeInterval = 0.6

    private let durations: [MotionToken: TimeInterval]

    /// Durations above `maximumDuration` are cut to it; a missing token is instant.
    public init(durations: [MotionToken: TimeInterval]) {
        self.durations = durations.mapValues { min(max($0, 0), Self.maximumDuration) }
    }

    /// The durations proposed in design.md, "Motion".
    public static let standard = ThemeMotion(durations: [
        .logConfirmation: 0.4,
        .toast: 0.25,
        .sheet: 0.25,
        .fade: 0.2,
        .tap: 0,
        .shake: 0.4,
    ])

    /// Seconds, from 0 (instant) to `maximumDuration`.
    public func duration(_ token: MotionToken) -> TimeInterval {
        durations[token] ?? 0
    }
}

/// The theme's motion combined with the Reduce Motion setting.
public struct MotionPolicy: Hashable, Sendable {
    public let motion: ThemeMotion
    public let reduceMotion: Bool

    public init(motion: ThemeMotion, reduceMotion: Bool) {
        self.motion = motion
        self.reduceMotion = reduceMotion
    }

    /// Seconds. Zero when Reduce Motion is on (Req 11.5).
    public func duration(_ token: MotionToken) -> TimeInterval {
        reduceMotion ? 0 : motion.duration(token)
    }

    /// The animation for a token, or nil for an instant change.
    public func animation(_ token: MotionToken) -> Animation? {
        let seconds = duration(token)
        return seconds > 0 ? .easeInOut(duration: seconds) : nil
    }

    /// Runs a state change with the token's animation. When the change is
    /// instant, it also turns off implicit animations below, so Reduce Motion
    /// wins over any `.animation` modifier.
    @MainActor
    public func perform<Result>(_ token: MotionToken, _ body: () throws -> Result) rethrows -> Result {
        if let animation = animation(token) {
            return try withAnimation(animation, body)
        }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        return try withTransaction(transaction, body)
    }
}

import CycleCore
import CycleStore
import Foundation
import SwiftUI

/// Copy for the lock screen and the passcode flows (task 8.11).
///
/// Everything here renders with the default `Lexicon`. No lock entry contains
/// `{bleed}`, and the user's word must not be needed: the lock screen shows
/// before anything is unlocked (Req 9.5).
enum LockText {
    static func string(_ copy: Copy, _ values: [CopyArgument: String] = [:]) -> String {
        render(copy, lexicon: Lexicon(), values: values)
    }

    /// "Try again in 0:45" on screen.
    static func tryAgainIn(_ seconds: TimeInterval) -> String {
        string(.lockTryAgainIn, [.time: LockWaitFormat.clock(seconds)])
    }

    /// "Try again in 45 seconds" for VoiceOver.
    static func tryAgainInSpoken(_ seconds: TimeInterval) -> String {
        string(.lockTryAgainIn, [.time: LockWaitFormat.spoken(seconds)])
    }

    /// "2 of 4 digits entered".
    static func digitsEntered(_ count: Int, of total: Int) -> String {
        string(.lockDigitsEntered, [.count: String(count), .total: String(total)])
    }

    /// "Unlock with Face ID", the biometric key's VoiceOver label.
    static func unlock(with kind: BiometryKind) -> String {
        switch kind {
        case .faceID: string(.lockUnlockFaceID)
        case .touchID: string(.lockUnlockTouchID)
        case .opticID: string(.lockUnlockOpticID)
        }
    }
}

/// How a passcode wait is written.
enum LockWaitFormat {
    /// Whole seconds, rounded up so a wait never shows "0:00" while it lasts.
    static func wholeSeconds(_ seconds: TimeInterval) -> Int {
        max(0, Int(seconds.rounded(.up)))
    }

    /// "0:45", "4:59", "1:00:00".
    static func clock(_ seconds: TimeInterval) -> String {
        let whole = wholeSeconds(seconds)
        let duration = Duration.seconds(whole)
        return whole >= 3600
            ? duration.formatted(.time(pattern: .hourMinuteSecond))
            : duration.formatted(.time(pattern: .minuteSecond))
    }

    /// "45 seconds", "4 minutes, 59 seconds", "1 hour".
    static func spoken(_ seconds: TimeInterval) -> String {
        Duration.seconds(wholeSeconds(seconds))
            .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
    }

    /// How long to sleep so the next refresh lands just after the shown
    /// whole-second value changes.
    static func tick(for remaining: TimeInterval) -> Duration {
        let fraction = remaining - remaining.rounded(.down)
        return .milliseconds(Int(((fraction > 0.01 ? fraction : 1) * 1000).rounded(.up)) + 10)
    }
}

/// Posts VoiceOver announcements. Models take the closure so tests can
/// capture what would be read.
enum LockAnnouncement {
    @MainActor
    static func post(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }
}

/// A line of feedback under the dots.
struct PasscodeMessage: Equatable {
    /// What is shown.
    var text: String
    /// What VoiceOver reads, when it differs (the countdown in words).
    var spokenText: String
    /// The countdown, which VoiceOver should treat as changing often.
    var isCountdown: Bool

    init(_ text: String, spoken: String? = nil, isCountdown: Bool = false) {
        self.text = text
        self.spokenText = spoken ?? text
        self.isCountdown = isCountdown
    }

    static func waiting(_ seconds: TimeInterval) -> PasscodeMessage {
        PasscodeMessage(LockText.tryAgainIn(seconds), spoken: LockText.tryAgainInSpoken(seconds), isCountdown: true)
    }
}

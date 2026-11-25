import CycleCore
import Observation
import UserNotifications

/// Taps on notifications (step 25f). A tap on a Viewer reminder asks the app
/// to show "Shared with me": in tracker mode the tabs switch to the Circle and
/// push it (`TrackerRootView`); in viewer-only mode it is already the one
/// screen. Behind the app lock when it is on, like everything else.
///
/// Only `didReceive` is implemented. Without `willPresent`, iOS still shows no
/// notification while the app is open, as before.
@MainActor
@Observable
final class NotificationTaps: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationTaps()

    /// True from a tap on a Viewer reminder until a screen takes it.
    private(set) var opensSharedWithMe = false

    /// Called by the screen that shows "Shared with me".
    func takeSharedWithMe() -> Bool {
        guard opensSharedWithMe else { return false }
        opensSharedWithMe = false
        return true
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        let identifier = response.notification.request.identifier
        guard identifier.hasPrefix(ViewerReminderRequest.identifierPrefix) else { return }
        await MainActor.run { opensSharedWithMe = true }
    }
}

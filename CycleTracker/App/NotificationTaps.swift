import CycleCore
import Foundation
import Observation
import UserNotifications

/// Taps on notifications (step 25f). A tap on a Viewer reminder asks the app
/// to show "Shared with me": in tracker mode the tabs switch to the Circle and
/// push it (`TrackerRootView`); in viewer-only mode it is already the one
/// screen. Behind the app lock when it is on, like everything else.
///
/// Only `didReceive` is implemented. Without `willPresent`, iOS still shows no
/// notification while the app is open, as before.
///
/// The completion-handler form is used, and the handler is called on the main
/// thread. UIKit asserts that it runs there: the `async` form returned from a
/// background thread and stopped the app on every tap (found in Diya's retest,
/// 25 November).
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

    /// Records a tap on the notification with `identifier`.
    func received(_ identifier: String) {
        if identifier.hasPrefix(ViewerReminderRequest.identifierPrefix) {
            opensSharedWithMe = true
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let identifier = response.notification.request.identifier
        nonisolated(unsafe) let done = completionHandler
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                NotificationTaps.shared.received(identifier)
            }
            done()
        }
    }
}

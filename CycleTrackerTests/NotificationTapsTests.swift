import CycleCore
import UserNotifications
import XCTest
@testable import CycleTracker

/// Taps on notifications (step 25f, and the fix from Diya's retest on 25
/// November: the tap handler used to finish off the main thread, which UIKit
/// stops the app for).
@MainActor
final class NotificationTapsTests: XCTestCase {
    func testOnlyAViewerReminderAsksForSharedWithMe() {
        let taps = NotificationTaps.shared
        _ = taps.takeSharedWithMe()

        taps.received("reminder.expectedSoon")
        XCTAssertFalse(taps.takeSharedWithMe(), "the owner's own reminder opens the app as usual")

        taps.received(ViewerReminderRequest.identifier(for: UUID()))
        XCTAssertTrue(taps.opensSharedWithMe)
        XCTAssertTrue(taps.takeSharedWithMe())
        XCTAssertFalse(taps.takeSharedWithMe(), "taken once")
    }

    /// The delegate answers through the completion handler, on the main
    /// thread, not through the `async` form.
    func testTheDelegateUsesTheCompletionHandlerForm() {
        let selector = #selector(UNUserNotificationCenterDelegate.userNotificationCenter(_:didReceive:withCompletionHandler:))
        XCTAssertTrue(NotificationTaps.shared.responds(to: selector))
    }
}

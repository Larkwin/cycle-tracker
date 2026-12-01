// UI smoke tests: the main flows, driven through the real app on a simulator
// (design.md, "Testing Strategy"; end-of-cycle-checks.md, "CI and repo
// settings"). The flows that need two phones or the SharingDev stack, such as
// invites, removal and viewer-only mode, stay in design.md's manual checks.

import CycleCore
import XCTest

@MainActor
final class SmokeUITests: XCTestCase {
    override func setUp() async throws {
        continueAfterFailure = false
    }

    /// Onboarding is four screens, each question can be skipped, and the
    /// end is Today with no prediction (Req 1.1 to 1.6).
    func testSkippingEveryQuestionEndsOnToday() {
        let app = CycleApp.launch()
        CycleApp.onboard(app)
        XCTAssertTrue(app.button(text(.tabToday)).isSelected, "onboarding didn't end on Today")
        app.label(text(.todayNoPredictionTitle))
    }

    /// One tap logs today, Undo takes it back, and logging again sticks
    /// (Req 2.1, 2.7).
    func testLoggingUndoingAndLoggingAgain() {
        let app = CycleApp.launchOnToday()

        app.button(text(.todayLogButton)).tap()
        app.button(text(.todayLogButtonDone))
        app.label(text(.todayLoggedToast))

        app.button(text(.commonUndo)).tap()
        app.button(text(.todayLogButton))
        XCTAssertFalse(app.buttons[text(.todayLogButtonDone)].exists, "Undo left today logged")

        app.button(text(.todayLogButton)).tap()
        app.button(text(.todayLogButtonDone))
    }

    /// The four tabs show their own screens, and Settings opens from Today
    /// (Req 8.14, 11.3).
    func testEveryTabAndSettingsOpen() {
        let app = CycleApp.launchOnToday()

        app.openTab(.tabCalendar)
        XCTAssertTrue(app.label(text(.calendarHint)).isHittable, "Calendar's screen isn't showing")

        app.openTab(.tabInsights)
        let insights = app.staticTexts.matching(NSPredicate(format: "label == %@ OR label == %@",
                                                            text(.insightsAverageCycleTitle), text(.insightsNotYetTitle)))
        XCTAssertTrue(insights.firstMatch.waitForExistence(timeout: appTimeout) && insights.firstMatch.isHittable,
                      "Insights' screen isn't showing")

        app.openTab(.tabCircle)
        XCTAssertTrue(app.button(text(.circleAddPerson)).isHittable, "Circle's screen isn't showing")

        app.openTab(.tabToday)
        app.button(text(.navSettings)).tap()
        XCTAssertTrue(app.switches[text(.settingsAppLockPasscode)].waitForExistence(timeout: appTimeout),
                      "Settings didn't open")
        app.button(text(.commonDone)).tap()
        XCTAssertTrue(app.button(text(.todayLogButton)).isHittable, "Done didn't return to Today")
    }

    /// With a passcode set, coming back to the app shows the lock and
    /// nothing behind it, and the passcode opens it again (Req 9.4, 9.5).
    func testTheLockCoversEverythingUntilThePasscode() {
        let app = CycleApp.launchOnToday()
        app.button(text(.navSettings)).tap()

        let lockSwitch = app.switches[text(.settingsAppLockPasscode)].firstMatch
        XCTAssertTrue(lockSwitch.waitForExistence(timeout: appTimeout))
        lockSwitch.tap()
        app.label(text(.passcodeSetTitle))
        app.enterPasscode("2580")
        app.label(text(.passcodeConfirmTitle))
        app.enterPasscode("2580")
        XCTAssertTrue(app.button(text(.settingsAppLockChange)).waitForExistence(timeout: appTimeout),
                      "the passcode wasn't set")

        app.backgroundAndReturn()

        app.label(text(.lockTitle))
        for hidden in [text(.todayLogButton), text(.navSettings), text(.tabCalendar), text(.circleAddPerson)] {
            XCTAssertFalse(app.buttons[hidden].exists, "\"\(hidden)\" shows behind the lock")
        }
        XCTAssertFalse(app.switches[text(.settingsAppLockPasscode)].exists, "Settings shows behind the lock")

        // Unlocking rebuilds the app from Today: the lock dropped everything
        // behind it, Settings included (docs/security-model.md, "App lock").
        app.enterPasscode("2580")
        app.button(text(.todayLogButton))
    }

    /// Delete everything asks once, says it can't be undone, and ends on the
    /// start screen of a new install (Req 9.7, 9.8).
    ///
    /// The test onboards and logs for real rather than starting from a sample
    /// history: "Start again" opens a new store, and `-SampleHistory` would
    /// seed that one too.
    func testDeleteEverythingEndsOnTheStartScreen() {
        let app = CycleApp.launch()
        CycleApp.onboard(app)
        app.button(text(.todayLogButton)).tap()
        app.button(text(.todayLogButtonDone))
        app.button(text(.navSettings)).tap()

        app.button(startingWith: text(.settingsDeleteRow)).tap()
        app.label(text(.settingsDeleteConfirmTitle))
        app.label(text(.settingsDeleteConfirmBody))
        app.button(text(.settingsDeleteRow)).tap()

        app.label(text(.settingsDeleteErasedTitle))
        app.button(text(.settingsDeleteStartAgain)).tap()

        app.label(text(.welcomeHeading))
        XCTAssertTrue(app.button(text(.welcomeGetStarted)).isHittable, "Start again didn't reach the start screen")
        XCTAssertFalse(app.buttons[text(.todayLogButton)].exists, "Today still shows after deleting everything")
    }
}

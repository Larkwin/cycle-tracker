// Helpers for the UI smoke tests (end-of-cycle-checks.md, "CI and repo
// settings"; design.md, "Testing Strategy").
//
// Every label comes from the copy catalogue, rendered with the default word,
// so a copy change moves the tests with it and the tests never repeat a
// sentence (tech.md, "Rules"). Every test starts the app as a new install
// with `-UITestReset` (SampleHistoryLaunch.swift), so no test depends on
// another or on what an earlier run left on the simulator.

import CycleCore
import XCTest

/// The text a label shows to a user who kept the default word, "bleed".
func text(_ copy: Copy, _ values: [CopyArgument: String] = [:]) -> String {
    render(copy, lexicon: Lexicon(), values: values)
}

/// How long to wait for the app to show something. Launch, unlock and a
/// write all finish well within this on a simulator, and a CI runner is slower.
let appTimeout: TimeInterval = 15

@MainActor
enum CycleApp {
    /// Starts the app as a new install. With `sample`, it starts from that
    /// `SampleHistory` scenario with onboarding done, on Today.
    static func launch(sample: String? = nil, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-UITestReset", "YES"]
            + (sample.map { ["-SampleHistory", $0] } ?? [])
            + extra
        app.launch()
        return app
    }

    /// Steps through onboarding, skipping every question, to Today.
    static func onboard(_ app: XCUIApplication) {
        app.label(text(.welcomeHeading))
        app.button(text(.welcomeGetStarted)).tap()
        app.label(text(.wordHeading))
        app.button(text(.wordSkip)).tap()
        app.label(text(.cycleHeading))
        app.button(text(.commonSkip)).tap()
        app.label(text(.aboutHeading))
        app.button(text(.aboutFinish)).tap()
        app.button(text(.todayLogButton))
    }

    /// Starts from the regular sample history and waits for Today.
    static func launchOnToday(extra: [String] = []) -> XCUIApplication {
        let app = launch(sample: "regular", extra: extra)
        XCTAssertTrue(app.buttons[text(.todayLogButton)].waitForExistence(timeout: appTimeout),
                      "Today never showed its log button")
        return app
    }
}

@MainActor
extension XCUIApplication {
    /// Waits for `element`. When it never shows, fails with `message` and
    /// attaches what was on screen, so a failure on CI can be read from the
    /// result bundle.
    @discardableResult
    func expect(_ element: XCUIElement, _ message: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        if !element.waitForExistence(timeout: appTimeout) {
            let tree = debugDescription
            XCTContext.runActivity(named: "Screen when \(message)") { activity in
                let attachment = XCTAttachment(string: tree)
                attachment.name = "accessibility-tree.txt"
                activity.add(attachment)
                activity.add(XCTAttachment(screenshot: screenshot()))
            }
            XCTFail(message, file: file, line: line)
        }
        return element
    }

    /// The button with exactly this label, after waiting for it.
    @discardableResult
    func button(_ label: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        expect(buttons[label].firstMatch, "no button \"\(label)\"", file: file, line: line)
    }

    /// The button whose label starts with `prefix`. Rows with help text read
    /// their title and help together, such as "Delete everything, Erases …".
    @discardableResult
    func button(startingWith prefix: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        expect(buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch,
               "no button starting \"\(prefix)\"", file: file, line: line)
    }

    /// Text with exactly this label, after waiting for it.
    @discardableResult
    func label(_ label: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        expect(staticTexts[label].firstMatch, "no text \"\(label)\"", file: file, line: line)
    }

    /// Taps a tab in the floating tab bar and checks that it is selected.
    func openTab(_ tab: Copy, file: StaticString = #filePath, line: UInt = #line) {
        let button = self.button(text(tab), file: file, line: line)
        button.tap()
        XCTAssertTrue(button.isSelected, "the \(text(tab)) tab isn't selected after a tap", file: file, line: line)
    }

    /// Taps four digits on the app's own keypad.
    func enterPasscode(_ digits: String, file: StaticString = #filePath, line: UInt = #line) {
        for digit in digits {
            button(String(digit), file: file, line: line).tap()
        }
    }

    /// Sends the app to the background and brings it back, as a person
    /// switching apps would.
    func backgroundAndReturn() {
        XCUIDevice.shared.press(.home)
        _ = wait(for: .runningBackground, timeout: appTimeout)
        activate()
        _ = wait(for: .runningForeground, timeout: appTimeout)
    }
}

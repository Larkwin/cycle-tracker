// Accessibility audit of the main screens, report only (Req 11.7; design.md,
// "Manual checks": the automated audits catch only part of WCAG 2.2 AA).
//
// `performAccessibilityAudit` checks contrast, hit regions, element
// descriptions, Dynamic Type, clipped text and traits on whatever is on
// screen. For now every issue is recorded and none fails the test, as Ian
// decided: the first report is the list for a tidy-up. Once the list is
// clean, return false from the handler so new issues fail the run.
//
// The report is a Markdown file attached to the test result. When the test
// runner has AUDIT_REPORT_PATH (xcodebuild passes TEST_RUNNER_AUDIT_REPORT_PATH
// on as that), it is also written there, which CI adds to the job summary.

import CycleCore
import XCTest

@MainActor
final class AccessibilityAuditUITests: XCTestCase {
    private struct Finding {
        let screen: String
        let type: String
        let summary: String
        let element: String
    }

    private var findings: [Finding] = []
    private var audited: [String] = []

    override func setUp() async throws {
        // One screen that can't be reached shouldn't stop the rest of the report.
        continueAfterFailure = true
    }

    func testAccessibilityAuditReport() throws {
        let start = CycleApp.launch()
        start.label(text(.welcomeHeading))
        audit(start, "Start screen")
        start.terminate()

        let app = CycleApp.launchOnToday()
        audit(app, "Today")
        for (tab, name) in [(Copy.tabCalendar, "Calendar"), (.tabInsights, "Insights"), (.tabCircle, "Circle")] {
            app.openTab(tab)
            audit(app, name)
        }
        app.openTab(.tabToday)
        app.button(text(.navSettings)).tap()
        XCTAssertTrue(app.switches[text(.settingsAppLockPasscode)].waitForExistence(timeout: appTimeout))
        audit(app, "Settings")

        let lockSwitch = app.switches[text(.settingsAppLockPasscode)].firstMatch
        lockSwitch.tap()
        app.label(text(.passcodeSetTitle))
        audit(app, "Choose a passcode")
        app.enterPasscode("2580")
        app.label(text(.passcodeConfirmTitle))
        app.enterPasscode("2580")
        XCTAssertTrue(app.button(text(.settingsAppLockChange)).waitForExistence(timeout: appTimeout))
        app.backgroundAndReturn()
        app.label(text(.lockTitle))
        audit(app, "Lock screen")
        app.terminate()

        let entry = CycleApp.launch(sample: "regular", extra: ["-OpenScreen", "entry"])
        entry.label(text(.entrySubtitle))
        audit(entry, "Daily entry")

        try report()
    }

    /// Runs the audit on what is on screen now and records every issue
    /// without failing on any.
    private func audit(_ app: XCUIApplication, _ screen: String) {
        audited.append(screen)
        do {
            try app.performAccessibilityAudit(for: .all) { issue in
                let element = issue.element.map { element in
                    let name = !element.label.isEmpty ? "\"\(element.label)\""
                        : !element.identifier.isEmpty ? "with identifier \"\(element.identifier)\""
                        : "with no label at \(Self.describe(element.frame))"
                    return "\(Self.describe(element.elementType)) \(name)"
                } ?? "(no element)"
                self.findings.append(Finding(screen: screen, type: Self.describe(issue.auditType),
                                             summary: issue.compactDescription, element: element))
                return true // Report only: true marks the issue as handled.
            }
        } catch {
            XCTFail("the audit of \(screen) couldn't run: \(error)")
        }
    }

    /// One Markdown report: a count per screen, then each distinct issue
    /// once, by type, with the screens it showed on. The four tabs stay in
    /// the accessibility tree while another tab is showing, so an issue in
    /// one tab is found on all four; listing it once keeps the report a list
    /// to fix rather than a count.
    private func report() throws {
        struct Issue: Hashable { let type: String; let summary: String; let element: String }
        var screensFor: [Issue: [String]] = [:]
        var order: [Issue] = []
        for finding in findings {
            let issue = Issue(type: finding.type, summary: finding.summary, element: finding.element)
            if screensFor[issue] == nil { order.append(issue) }
            if screensFor[issue]?.contains(finding.screen) != true { screensFor[issue, default: []].append(finding.screen) }
        }

        var lines = ["# Accessibility audit", "",
                     "Report only: these issues don't fail CI yet (`AccessibilityAuditUITests.swift`).", "",
                     "\(order.count) distinct issues (\(findings.count) findings) on \(audited.count) screens.", "",
                     "| Screen | Findings |", "|---|---|"]
        lines += audited.map { screen in "| \(screen) | \(findings.filter { $0.screen == screen }.count) |" }
        lines.append("")
        for type in Set(order.map(\.type)).sorted() {
            let issues = order.filter { $0.type == type }
            lines += ["## \(type) (\(issues.count))", ""]
            lines += issues.map { "- \($0.summary): \($0.element). On: \(screensFor[$0, default: []].joined(separator: ", "))." }
            lines.append("")
        }
        if order.isEmpty { lines.append("No issues.") }
        let markdown = lines.joined(separator: "\n")

        let attachment = XCTAttachment(string: markdown)
        attachment.name = "accessibility-audit.md"
        attachment.lifetime = .keepAlways
        add(attachment)
        print(markdown)

        if let path = ProcessInfo.processInfo.environment["AUDIT_REPORT_PATH"], !path.isEmpty {
            try markdown.write(toFile: path, atomically: true, encoding: .utf8)
        }
    }

    private static func describe(_ type: XCUIAccessibilityAuditType) -> String {
        let names: [(XCUIAccessibilityAuditType, String)] = [
            (.contrast, "Contrast"), (.elementDetection, "Element detection"), (.hitRegion, "Hit region"),
            (.sufficientElementDescription, "Element description"), (.dynamicType, "Dynamic Type"),
            (.textClipped, "Clipped text"), (.trait, "Trait"),
        ]
        let matched = names.filter { type.contains($0.0) }.map(\.1)
        return matched.isEmpty ? "Other (\(type.rawValue))" : matched.joined(separator: ", ")
    }

    private static func describe(_ frame: CGRect) -> String {
        "x \(Int(frame.minX)), y \(Int(frame.minY)), \(Int(frame.width)) × \(Int(frame.height)) pt"
    }

    private static func describe(_ type: XCUIElement.ElementType) -> String {
        switch type {
        case .button: "button"
        case .staticText: "text"
        case .image: "image"
        case .switch: "switch"
        case .textField: "text field"
        case .cell: "cell"
        default: "element"
        }
    }
}

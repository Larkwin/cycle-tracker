import CycleCore
import CycleFeatures
import CycleStore
import CycleTheme
import SwiftUI
import UIKit
import XCTest
@testable import CycleTracker

/// Renders Settings, the reminders page with permission declined, the delete
/// confirmation and the delete progress screen, in light, dark and an
/// accessibility text size, inside a real window (task 8.10). It also checks
/// that every control is labelled, at least 44 pt, and that switches are
/// switches to VoiceOver.
///
/// To keep the pictures, run with `TEST_RUNNER_SETTINGS_RENDERS_DIR=/tmp/settings-renders`
/// set for `xcodebuild`. Without it nothing is written.
@MainActor
final class SettingsRenderTests: XCTestCase {
    private var window: UIWindow?

    private var outputFolder: URL? {
        ProcessInfo.processInfo.environment["SETTINGS_RENDERS_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        try await super.tearDown()
    }

    private enum Look: CaseIterable {
        case light, dark, largeText

        var name: String {
            switch self {
            case .light: "light"
            case .dark: "dark"
            case .largeText: "ax3"
            }
        }

        var style: UIUserInterfaceStyle { self == .dark ? .dark : .light }
    }

    private func styled<V: View>(_ view: V, _ look: Look, theme: Theme = .default) -> some View {
        view
            .modifier(SettingsPreviewChrome(theme: theme))
            .environment(\.colorScheme, look == .dark ? .dark : .light)
            .environment(\.dynamicTypeSize, look == .largeText ? .accessibility3 : .large)
    }

    // MARK: Renders

    func testTheMainScreenRenders() async throws {
        for look in Look.allCases {
            try await snapshot(styled(SettingsPreviewHost(content: SettingsPreviewFixture.main), look),
                               name: "main-\(look.name)", style: look.style)
        }
        // The whole page, laid out without its scroll view in a tall window,
        // in parts at the largest size (one window that tall draws nothing).
        try await snapshot(styled(SettingsView(content: SettingsPreviewFixture.main, scrolls: false), .light),
                           name: "main-full-light", height: 2_300)
        try await snapshot(styled(SettingsView(content: SettingsPreviewFixture.main, scrolls: false), .dark),
                           name: "main-full-dark", style: .dark, height: 2_300)
        for part in 0..<3 {
            try await snapshot(styled(Self.part(SettingsView(content: SettingsPreviewFixture.main, scrolls: false),
                                                part, height: 2_000), .largeText),
                               name: "main-full-ax3-\(part + 1)", height: 2_000)
        }
        try await snapshot(styled(SettingsView(content: SettingsPreviewFixture.pausedOwnWord, scrolls: false), .light,
                                  theme: .lagoon),
                           name: "main-full-paused-lagoon", height: 2_300)
        try await snapshot(styled(SettingsView(content: SettingsPreviewFixture.viewerOnly, scrolls: false), .light),
                           name: "main-full-viewer-only", height: 1_400)
        try await snapshot(styled(SettingsView(content: SettingsPreviewFixture.exportFailed, scrolls: false), .light),
                           name: "main-full-export-failed", height: 2_400)
    }

    func testTheRemindersPageWithPermissionDeclinedRenders() async throws {
        for look in Look.allCases {
            try await snapshot(styled(SettingsPreviewHost(content: SettingsPreviewFixture.remindersDeclined,
                                                          page: .reminders), look),
                               name: "reminders-declined-\(look.name)", style: look.style)
        }
        try await snapshot(styled(SettingsRemindersPage(content: SettingsPreviewFixture.remindersOn, scrolls: false),
                                  .light),
                           name: "reminders-on-full", height: 1_900)
        try await snapshot(styled(SettingsRemindersPage(content: SettingsPreviewFixture.remindersOn, scrolls: false),
                                  .dark),
                           name: "reminders-on-full-dark", style: .dark, height: 1_900)
        try await snapshot(styled(SettingsPreviewHost(content: SettingsPreviewFixture.remindersOffInIOS,
                                                      page: .reminders), .light),
                           name: "reminders-off-in-ios")
    }

    func testTheOtherPagesRender() async throws {
        try await snapshot(styled(SettingsPreviewHost(content: SettingsPreviewFixture.main, page: .trackers), .light),
                           name: "trackers-light")
        try await snapshot(styled(SettingsPreviewHost(content: SettingsPreviewFixture.main, page: .trackers), .dark),
                           name: "trackers-dark", style: .dark)
        try await snapshot(styled(SettingsPreviewHost(content: SettingsPreviewFixture.reservedWord, page: .word),
                                  .light),
                           name: "word-reserved-light")
        try await snapshot(styled(SettingsPreviewHost(content: SettingsPreviewFixture.main, page: .privacySummary),
                                  .light),
                           name: "privacy-summary-light")
    }

    func testTheDeleteConfirmationRenders() async throws {
        for look in Look.allCases {
            try await snapshot(styled(SettingsDeleteConfirmPreview(), look),
                               name: "delete-confirm-\(look.name)", style: look.style)
        }
        try await snapshot(styled(SettingsDeleteConfirmPreview(atPasscode: true), .light),
                           name: "delete-confirm-passcode-light")
        try await snapshot(styled(SettingsDeleteConfirmPreview(needsPasscode: false), .light),
                           name: "delete-confirm-no-lock-light")
    }

    func testTheDeleteProgressScreenRenders() async throws {
        for stage in [DeleteProgressStage.finishing, .awaitingServer, .erased] {
            for look in Look.allCases {
                try await snapshot(styled(SettingsDeleteProgressView(stage: stage), look),
                                   name: "delete-\(stage)-\(look.name)", style: look.style)
            }
        }
    }

    // MARK: Behaviour

    /// The delete confirmation says it cannot be undone (Req 9.8), and the
    /// awaiting-server screen says sharing has not ended (Req 9.10).
    func testTheDeleteScreensSayWhatTheRequirementsAskFor() async throws {
        _ = Self.accessibilityAutomation
        try await show(styled(SettingsDeleteConfirmPreview(needsPasscode: false), .light))
        var labels = accessibilityElements(in: try XCTUnwrap(window)).compactMap(\.accessibilityLabel)
        guard !labels.isEmpty else { throw XCTSkip("SwiftUI exposed no accessibility elements in this run") }
        XCTAssertTrue(labels.contains { $0.contains("cannot be undone") }, "\(labels)")
        XCTAssertTrue(labels.contains("Delete everything"))

        try await show(styled(SettingsDeleteProgressView(stage: .awaitingServer), .light))
        labels = accessibilityElements(in: try XCTUnwrap(window)).compactMap(\.accessibilityLabel)
        XCTAssertTrue(labels.contains { $0.contains("Sharing has not ended yet") }, "\(labels)")
        XCTAssertTrue(labels.contains("Try again"))
        // No user data on the progress screen.
        XCTAssertFalse(labels.contains { $0.contains("Morgan") })
    }

    /// Every control on the main page and the reminders page is labelled and
    /// at least 44 × 44 pt, and the switches read as switches (Req 11.7).
    func testControlsAreLabelledLargeEnoughAndSwitchesAreToggles() async throws {
        _ = Self.accessibilityAutomation
        for (name, view) in [
            ("main", AnyView(SettingsView(content: SettingsPreviewFixture.main, scrolls: false))),
            ("reminders", AnyView(SettingsRemindersPage(content: SettingsPreviewFixture.remindersOn, scrolls: false))),
            ("trackers", AnyView(SettingsTrackersPage(content: SettingsPreviewFixture.main, scrolls: false))),
        ] {
            try await show(styled(view, .light), height: 2_300)
            let elements = accessibilityElements(in: try XCTUnwrap(window))
            guard !elements.isEmpty else { throw XCTSkip("SwiftUI exposed no accessibility elements in this run") }
            let controls = elements.filter {
                $0.accessibilityTraits.contains(.button) || $0.accessibilityTraits.contains(.toggleButton)
                    || $0.accessibilityTraits.contains(.adjustable)
            }
            XCTAssertFalse(controls.isEmpty, name)
            for control in controls {
                let label = control.accessibilityLabel ?? ""
                XCTAssertFalse(label.trimmingCharacters(in: .whitespaces).isEmpty, "\(name): an unlabelled control")
                // A hundredth of a point for rounding in the frames UIKit reports.
                XCTAssertGreaterThanOrEqual(control.accessibilityFrame.height, 43.99, "\(name): \(label)")
                XCTAssertGreaterThanOrEqual(control.accessibilityFrame.width, 43.99, "\(name): \(label)")
            }
            let switches = elements.filter { $0.accessibilityTraits.contains(.toggleButton) }.compactMap(\.accessibilityLabel)
            switch name {
            case "main":
                XCTAssertTrue(switches.contains("Lock with a passcode"), "\(switches)")
                XCTAssertTrue(switches.contains("Unlock with Face ID"), "\(switches)")
            case "reminders":
                XCTAssertTrue(switches.contains("Turn on reminders"), "\(switches)")
                XCTAssertTrue(switches.contains("Bleed expected soon"), "\(switches)")
            default:
                XCTAssertEqual(switches.count, BuiltinTracker.allCases.count, "\(switches)")
                XCTAssertTrue(switches.contains("Bleed flow"), "\(switches)")
            }
            // The selected theme carries the selected trait.
            if name == "main" {
                let dusk = try XCTUnwrap(elements.first { $0.accessibilityLabel == "Dusk" })
                XCTAssertTrue(dusk.accessibilityTraits.contains(.selected))
                let moss = try XCTUnwrap(elements.first { $0.accessibilityLabel == "Moss" })
                XCTAssertFalse(moss.accessibilityTraits.contains(.selected))
            }
        }
    }

    /// The connected screen on a real store, with permission declined at the
    /// prompt: the switch stays off and the reminders page explains.
    func testTheConnectedRemindersPageExplainsADeclinedPrompt() async throws {
        let center = InMemoryUserNotificationCenter(promptAnswer: false)
        let made = await SettingsLivePreview.makeModel(center: center)
        let model = try XCTUnwrap(made)
        try await snapshot(SettingsScreen(model: model, initialPage: .reminders, onClose: {})
            .modifier(SettingsPreviewChrome()), name: "live-reminders-before")
        try await waitFor { model.content != nil }
        await model.setRemindersOn(true)
        XCTAssertEqual(center.authorizationRequests, 1)
        XCTAssertEqual(model.content?.reminderNotice, .declined)
        XCTAssertEqual(model.content?.reminders.notificationsEnabled, false)
        try await snapshot(SettingsScreen(model: model, initialPage: .reminders, onClose: {})
            .modifier(SettingsPreviewChrome()), name: "live-reminders-declined")
    }

    // MARK: - Helpers

    /// Part `index` of a view taller than one window: the view at its full
    /// height, moved up by `index` windows.
    private static func part<V: View>(_ view: V, _ index: Int, height: CGFloat) -> some View {
        view
            .fixedSize(horizontal: false, vertical: true)
            .offset(y: -CGFloat(index) * height)
            .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
            .background(Color(Theme.default.palette.ground).ignoresSafeArea())
    }

    private func waitFor(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            guard ContinuousClock.now < deadline else { return XCTFail("timed out") }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    /// Asks the simulator to build SwiftUI's accessibility tree, as it does
    /// for UI automation. Test-only use of a private switch; when it is
    /// missing, the accessibility tests skip.
    private static let accessibilityAutomation: Void = {
        guard let handle = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW),
              let symbol = dlsym(handle, "_AXSSetAutomationEnabled") else { return }
        typealias SetEnabled = @convention(c) (Int32) -> Void
        unsafeBitCast(symbol, to: SetEnabled.self)(1)
    }()

    private func show<V: View>(_ view: V, style: UIUserInterfaceStyle = .light, height: CGFloat? = nil) async throws {
        window?.isHidden = true
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        if let height {
            window.frame = CGRect(origin: .zero, size: CGSize(width: scene.screen.bounds.width, height: height))
        }
        window.windowLevel = .alert + 1
        window.overrideUserInterfaceStyle = style
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        self.window = window
        // Let SwiftUI lay out, load fonts, run `.task`s and push pages.
        for _ in 0..<8 {
            try await Task.sleep(for: .milliseconds(60))
            window.layoutIfNeeded()
        }
    }

    private func snapshot<V: View>(_ view: V, name: String, style: UIUserInterfaceStyle = .light,
                                   height: CGFloat? = nil) async throws {
        try await show(view, style: style, height: height)
        let window = try XCTUnwrap(window)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        XCTAssertGreaterThan(image.size.height, 0)
        guard let folder = outputFolder else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try XCTUnwrap(image.pngData()).write(to: folder.appendingPathComponent("\(name).png"))
    }

    /// Every accessibility element under `root`, as UIKit sees them.
    private func accessibilityElements(in root: NSObject) -> [NSObject] {
        var found: [NSObject] = []
        var seen = Set<ObjectIdentifier>()
        func walk(_ object: NSObject, depth: Int) {
            guard depth < 40, seen.insert(ObjectIdentifier(object)).inserted else { return }
            if object.isAccessibilityElement { found.append(object) }
            if let elements = object.accessibilityElements as? [NSObject] {
                for element in elements { walk(element, depth: depth + 1) }
            } else {
                let count = object.accessibilityElementCount()
                if count != NSNotFound, count > 0 {
                    for index in 0..<count {
                        if let element = object.accessibilityElement(at: index) as? NSObject {
                            walk(element, depth: depth + 1)
                        }
                    }
                }
            }
            if let view = object as? UIView {
                for subview in view.subviews { walk(subview, depth: depth + 1) }
            }
        }
        walk(root, depth: 0)
        return found
    }
}

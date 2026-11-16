import CycleCore
import CycleFeatures
import CycleStore
import CycleTheme
import SwiftUI
import UIKit
import XCTest
@testable import CycleTracker

/// Renders the Calendar on this simulator's screen, inside a real window so
/// safe areas and the floating tab bar are as on a phone (task 8.6; Req 5.1
/// to 5.5), and checks its accessibility elements: one element per day, the
/// button trait only on today and earlier days, 44 × 44 pt targets, month
/// buttons named with their month, and history rows as single elements.
///
/// To keep the pictures, run with `TEST_RUNNER_CALENDAR_RENDERS_DIR=/tmp/calendar-renders`
/// set for `xcodebuild`; each render is written there as a PNG. Without it
/// nothing is written.
@MainActor
final class CalendarRenderTests: XCTestCase {
    private var window: UIWindow?

    private var outputFolder: URL? {
        ProcessInfo.processInfo.environment["CALENDAR_RENDERS_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        try await super.tearDown()
    }

    func testEveryFixtureRenders() async throws {
        for (name, content) in CalendarPreviewFixture.all {
            let image = try await snapshot(CalendarView(content: content).modifier(CalendarPreviewChrome()), name: name)
            XCTAssertGreaterThan(image.size.height, 0)
            // The whole screen, history included, without the scroll view.
            try writeWithImageRenderer(
                CalendarView(content: content, scrolls: false)
                    .safeAreaPadding(.top, 62)
                    .modifier(CalendarPreviewChrome())
                    .safeAreaPadding(.bottom, 34),
                name: name, height: name == "long-history" ? 4200 : 1500)
        }
    }

    func testAccessibilityTextSizeDarkAndOtherThemes() async throws {
        try await snapshot(CalendarView(content: CalendarPreviewFixture.sample).modifier(CalendarPreviewChrome())
            .environment(\.dynamicTypeSize, .accessibility3), name: "ax3-sample")
        try writeWithImageRenderer(
            CalendarView(content: CalendarPreviewFixture.sample, scrolls: false)
                .safeAreaPadding(.top, 62)
                .modifier(CalendarPreviewChrome())
                .environment(\.dynamicTypeSize, .accessibility3),
            name: "ax3-sample", height: 4600)
        try await snapshot(CalendarView(content: CalendarPreviewFixture.sample).modifier(CalendarPreviewChrome())
            .environment(\.dynamicTypeSize, .xxxLarge), name: "xxxl-sample")
        try await snapshot(CalendarView(content: CalendarPreviewFixture.sample).modifier(CalendarPreviewChrome())
            .environment(\.colorScheme, .dark), name: "dark-sample", style: .dark)
        try writeWithImageRenderer(
            CalendarView(content: CalendarPreviewFixture.longHistory, scrolls: false)
                .safeAreaPadding(.top, 62)
                .modifier(CalendarPreviewChrome())
                .environment(\.colorScheme, .dark),
            name: "dark-long-history", height: 4200)
        try await snapshot(CalendarView(content: CalendarPreviewFixture.predictedDecember)
            .modifier(CalendarPreviewChrome(theme: .saffron)), name: "saffron-december")
        try await snapshot(CalendarView(content: CalendarPreviewFixture.sample)
            .modifier(CalendarPreviewChrome(theme: .lagoon)).environment(\.colorScheme, .dark),
                           name: "lagoon-dark-sample", style: .dark)
    }

    /// Each day is one element labelled as the design says. Today and
    /// earlier days are buttons; later days are not (Req 2.5, 5.3). Every
    /// button is at least 44 × 44 pt (Req 11.7).
    func testDaysAreSingleElementsAndOnlyTodayAndEarlierAreButtons() async throws {
        _ = Self.accessibilityAutomation
        var opened: [LocalDay] = []
        let actions = CalendarActions(openDay: { opened.append($0) })
        try await show(CalendarView(content: CalendarPreviewFixture.sample, actions: actions).modifier(CalendarPreviewChrome()))
        let elements = accessibilityElements(in: try XCTUnwrap(window))
        guard !elements.isEmpty else { throw XCTSkip("SwiftUI exposed no accessibility elements in this run") }
        func element(_ label: String) throws -> NSObject {
            try XCTUnwrap(elements.first { $0.accessibilityLabel == label },
                          "no element labelled \(label) in \(elements.compactMap(\.accessibilityLabel))")
        }

        let today = try element("Today, 11 November, other entries")
        XCTAssertTrue(today.accessibilityTraits.contains(.button))
        let logged = try element("3 November, bleed logged, other entries")
        XCTAssertTrue(logged.accessibilityTraits.contains(.button))
        let plainPast = try element("10 November")
        XCTAssertTrue(plainPast.accessibilityTraits.contains(.button))
        let later = try element("12 November")
        XCTAssertFalse(later.accessibilityTraits.contains(.button))
        let predicted = try element("27 November, bleed predicted")
        XCTAssertFalse(predicted.accessibilityTraits.contains(.button))
        // Nothing else reads out a bare day number.
        XCTAssertFalse(elements.contains { $0.accessibilityLabel == "11" })

        let previous = try element("Previous month, October 2026")
        XCTAssertTrue(previous.accessibilityTraits.contains(.button))
        let next = try element("Next month, December 2026")
        XCTAssertTrue(next.accessibilityTraits.contains(.notEnabled), "November is the latest month in the sample")

        // 44 pt, allowing for rounding in the frames UIKit reports.
        for control in elements where control.accessibilityTraits.contains(.button) {
            XCTAssertGreaterThanOrEqual(control.accessibilityFrame.height, 44 - 0.01, control.accessibilityLabel ?? "")
            XCTAssertGreaterThanOrEqual(control.accessibilityFrame.width, 44 - 0.01, control.accessibilityLabel ?? "")
        }
        // Activating today calls `openDay` with today; a later day has no action.
        XCTAssertTrue(today.accessibilityActivate())
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(opened, [CalendarPreviewFixture.today])
    }

    /// History rows read as one element each (design.md, "Accessibility").
    func testHistoryRowsAreSingleElements() async throws {
        _ = Self.accessibilityAutomation
        try await show(CalendarView(content: CalendarPreviewFixture.sample).modifier(CalendarPreviewChrome()))
        let host = try XCTUnwrap(window)
        // Scroll the history into view.
        if let scroll = firstScrollView(in: host) {
            scroll.setContentOffset(CGPoint(x: 0, y: max(0, scroll.contentSize.height - scroll.bounds.height)), animated: false)
            for _ in 0..<4 {
                try await Task.sleep(for: .milliseconds(60))
                host.layoutIfNeeded()
            }
        }
        let elements = accessibilityElements(in: host)
        guard !elements.isEmpty else { throw XCTSkip("SwiftUI exposed no accessibility elements in this run") }
        let labels = elements.compactMap(\.accessibilityLabel)
        XCTAssertTrue(labels.contains("This cycle, started 1 November, day 11, bleed 5 days, next bleed predicted from 26 November"),
                      "\(labels)")
        XCTAssertTrue(labels.contains("Started 4 October, 28 days, bleed 5 days"), "\(labels)")
        XCTAssertFalse(labels.contains("28 days · bleed 5 days"), "the row's texts should not be separate elements")
    }

    /// At accessibility sizes the month is a list; each day is still one
    /// element with the same label.
    func testTheAccessibilitySizeListKeepsTheLabels() async throws {
        _ = Self.accessibilityAutomation
        try await show(CalendarView(content: CalendarPreviewFixture.sample).modifier(CalendarPreviewChrome())
            .environment(\.dynamicTypeSize, .accessibility3))
        let elements = accessibilityElements(in: try XCTUnwrap(window))
        guard !elements.isEmpty else { throw XCTSkip("SwiftUI exposed no accessibility elements in this run") }
        let first = try XCTUnwrap(elements.first { $0.accessibilityLabel == "1 November, bleed logged" })
        XCTAssertTrue(first.accessibilityTraits.contains(.button))
        XCTAssertGreaterThanOrEqual(first.accessibilityFrame.height, 44 - 0.01)
        XCTAssertFalse(elements.contains { $0.accessibilityLabel == "Sun 1" })
    }

    /// The connected screen on a real store shows the store's state.
    func testTheConnectedScreenShowsTheStoresState() async throws {
        let made = await CalendarLivePreview.makeModel()
        let model = try XCTUnwrap(made)
        try await snapshot(CalendarScreen(model: model, onOpenDay: { _ in }).modifier(CalendarPreviewChrome()),
                           name: "live-store")
        let deadline = ContinuousClock.now + .seconds(5)
        while model.content == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        let content = try XCTUnwrap(model.content)
        XCTAssertEqual(content.history.count, 4)
        XCTAssertEqual(content.history[0].cycleDay, 11)
        XCTAssertTrue(content.grid.days.contains { $0.isToday })
    }

    // MARK: - Helpers

    /// Asks the simulator to build SwiftUI's accessibility tree, as it does
    /// for UI automation, so the test can read element frames. Test-only use
    /// of a private switch; when it is missing, the accessibility tests skip.
    private static let accessibilityAutomation: Void = {
        guard let handle = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW),
              let symbol = dlsym(handle, "_AXSSetAutomationEnabled") else { return }
        typealias SetEnabled = @convention(c) (Int32) -> Void
        unsafeBitCast(symbol, to: SetEnabled.self)(1)
    }()

    @discardableResult
    private func show<V: View>(_ view: V, style: UIUserInterfaceStyle = .light) async throws -> UIHostingController<V> {
        window?.isHidden = true
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.overrideUserInterfaceStyle = style
        let host = UIHostingController(rootView: view)
        window.rootViewController = host
        window.makeKeyAndVisible()
        self.window = window
        // Let SwiftUI lay out, load fonts and run `.task`s.
        for _ in 0..<5 {
            try await Task.sleep(for: .milliseconds(60))
            window.layoutIfNeeded()
        }
        return host
    }

    @discardableResult
    private func snapshot<V: View>(_ view: V, name: String, style: UIUserInterfaceStyle = .light) async throws -> UIImage {
        try await show(view, style: style)
        let window = try XCTUnwrap(window)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        try write(image, name: "window-\(name)")
        return image
    }

    private func writeWithImageRenderer<V: View>(_ view: V, name: String, height: CGFloat) throws {
        guard outputFolder != nil else { return }
        let width = UIScreen.main.bounds.width
        let renderer = ImageRenderer(content: view.frame(width: width, height: height))
        // Keep tall renders under the 8192-pixel limit of the renderer.
        renderer.scale = min(2, 8000 / height)
        let image = try XCTUnwrap(renderer.uiImage, "ImageRenderer gave no image for \(name)")
        try write(image, name: "renderer-\(name)")
    }

    private func write(_ image: UIImage, name: String) throws {
        guard let folder = outputFolder else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = try XCTUnwrap(image.pngData())
        try data.write(to: folder.appendingPathComponent("\(name).png"))
    }

    private func firstScrollView(in view: UIView) -> UIScrollView? {
        if let scroll = view as? UIScrollView { return scroll }
        for subview in view.subviews {
            if let found = firstScrollView(in: subview) { return found }
        }
        return nil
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

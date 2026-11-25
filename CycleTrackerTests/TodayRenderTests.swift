import CycleCore
import CycleFeatures
import CycleStore
import CycleTheme
import SwiftUI
import UIKit
import XCTest
@testable import CycleTracker

/// Renders Today in each state on this simulator's screen, inside a real
/// window so safe areas and the floating tab bar are as on a phone
/// (task 8.4; Req 11.1). It also checks that the cycle day, the next range
/// and the log button sit above the tab bar without scrolling, and that
/// "Fill in today" scrolls fully clear of it.
///
/// To keep the pictures, create the folder `/tmp/cycletracker-renders` on the
/// Mac before the run: each state is written there as a PNG, from the window
/// and from `ImageRenderer`, with names starting `today-`. Without it nothing
/// is written. (A folder, not an environment variable, so the run needs no
/// setting on the command line.)
@MainActor
final class TodayRenderTests: XCTestCase {
    private var window: UIWindow?

    private var outputFolder: URL? {
        let folder = URL(fileURLWithPath: "/tmp/cycletracker-renders", isDirectory: true)
        return FileManager.default.fileExists(atPath: folder.path) ? folder : nil
    }

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        try await super.tearDown()
    }

    func testEveryStateRenders() async throws {
        for (name, content) in TodayPreviewFixture.all {
            let image = try await snapshot(TodayView(content: content).modifier(TodayPreviewChrome()), name: name)
            XCTAssertGreaterThan(image.size.height, 0)
            // ImageRenderer cannot draw scroll views, and has no safe areas,
            // so it gets the plain layout with the iPhone's insets added.
            try writeWithImageRenderer(
                TodayView(content: content, scrolls: false)
                    .safeAreaPadding(.top, 62)
                    .modifier(TodayPreviewChrome())
                    .safeAreaPadding(.bottom, 34),
                name: name)
        }
    }

    /// Req 11.1 at the default text size: the hero (cycle day or next range),
    /// the chips and the log button end above the tab bar.
    func testTheHomeScreenNeedsNoScrollingAtTheDefaultTextSize() async throws {
        let states: [(String, TodayContent, [String])] = [
            ("estimate", TodayPreviewFixture.estimate,
             ["Cycle day 11", "Log bleed today", "27–29 November", "Last bleed 1–5 Nov"]),
            ("irregular", TodayPreviewFixture.irregular, ["Cycle day 11", "Log bleed today"]),
            ("early-irregular", TodayPreviewFixture.earlyIrregular, ["Cycle day 11", "Log bleed today"]),
            // During a bleed the chip reads the same, with the bleed so far.
            ("just-logged", TodayPreviewFixture.justLogged,
             ["Cycle day 1", "Logged today", "Next bleed around", "Last bleed 11 Nov"]),
            ("later", TodayPreviewFixture.later, ["Cycle day 43", "Log bleed today"]),
            ("paused", TodayPreviewFixture.paused, ["Cycle day 11", "Log bleed today"]),
            ("pause-offer", TodayPreviewFixture.pauseOffer, ["Pause predictions?", "Log bleed today"]),
        ]
        _ = Self.accessibilityAutomation
        for (name, content, labels) in states {
            try await show(TodayView(content: content).modifier(TodayPreviewChrome()))
            let elements = try readElements()
            let tabBarTop = try selectedTabTop(in: elements, name)
            for label in labels {
                let element = try XCTUnwrap(elements.first { compact(labelText(of: $0)).contains(compact(label)) },
                                            "\(name): no element labelled \(label) in \(elements.map(labelText(of:)))")
                XCTAssertLessThanOrEqual(element.accessibilityFrame.maxY, tabBarTop,
                                         "\(name): \(label) ends at \(element.accessibilityFrame.maxY), below the tab bar at \(tabBarTop)")
            }
        }
    }

    /// "Fill in today", the last card, scrolls fully clear of the floating tab
    /// bar in every state, and wherever it starts behind the bar the screen
    /// can be scrolled (step 25c: Diya saw it partly behind the bar in the
    /// irregular state). At the default text size on this simulator the
    /// irregular state's card just fits above the bar, so each state also
    /// runs one text size up, where it starts behind it, as on a shorter
    /// screen.
    func testTheLastCardScrollsClearOfTheTabBarInEveryState() async throws {
        _ = Self.accessibilityAutomation
        var startedBehindTheBar: [String] = []
        for size in [DynamicTypeSize.large, .xLarge] {
            for (state, content) in TodayPreviewFixture.all {
                let name = "\(state) at \(size)"
                try await show(TodayView(content: content).modifier(TodayPreviewChrome())
                    .environment(\.dynamicTypeSize, size))
                if try await assertTheLastCardScrollsClear(name) { startedBehindTheBar.append(name) }
            }
        }
        XCTAssertTrue(startedBehindTheBar.contains("irregular at \(DynamicTypeSize.xLarge)"),
                      "the case Diya saw is covered: \(startedBehindTheBar)")
    }

    /// Checks the shown Today: wherever "Fill in today" starts behind the bar
    /// the screen can scroll, and scrolled to the end it is clear of the bar.
    /// - Returns: whether it started behind the bar.
    private func assertTheLastCardScrollsClear(_ name: String) async throws -> Bool {
        let window = try XCTUnwrap(window)
        let scroll = try XCTUnwrap(scrollView(in: window), "\(name): no scroll view")
        var elements = try readElements()
        // The bar's capsule is 6 pt taller than the selected tab's pill.
        let barTop = try selectedTabTop(in: elements, name) - 6
        let atRest = try fillInToday(in: elements, name).accessibilityFrame.maxY
        let inset = scroll.adjustedContentInset
        let scrollable = scroll.isScrollEnabled
            && scroll.contentSize.height + inset.top + inset.bottom > scroll.bounds.height + 0.5
        if atRest > barTop {
            XCTAssertTrue(scrollable, "\(name): Fill in today ends at \(atRest), behind the bar at \(barTop), "
                          + "and the screen can't scroll (content \(scroll.contentSize.height), insets \(inset), "
                          + "height \(scroll.bounds.height))")
        }

        let bottom = max(-inset.top, scroll.contentSize.height + inset.bottom - scroll.bounds.height)
        scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: bottom), animated: false)
        for _ in 0..<3 {
            try await Task.sleep(for: .milliseconds(60))
            window.layoutIfNeeded()
        }
        elements = try readElements()
        let scrolled = try fillInToday(in: elements, name).accessibilityFrame.maxY
        XCTAssertLessThanOrEqual(scrolled, barTop,
                                 "\(name): scrolled to the end, Fill in today ends at \(scrolled), "
                                 + "behind the bar at \(barTop)")
        return atRest > barTop
    }

    /// "More reasons" in the later-than-usual state is centred on the screen,
    /// under the centred hero, at its own width (step 25d). Up to the largest
    /// text size it stays centred and inside the screen's side padding. On
    /// this simulator's screen the label fits on one line at every size, so
    /// the largest sizes also run at an iPhone SE's width, 375 pt, where it
    /// wraps.
    func testMoreReasonsIsCentredOnTheScreenAtEveryTextSize() async throws {
        _ = Self.accessibilityAutomation
        let cases: [(DynamicTypeSize, CGFloat?)] = [
            (.large, nil), (.xxxLarge, nil), (.accessibility1, nil), (.accessibility3, nil), (.accessibility5, nil),
            (.large, 375), (.accessibility3, 375), (.accessibility5, 375),
        ]
        var frames: [String: CGRect] = [:]
        for (size, width) in cases {
            let name = "later at \(size)" + (width.map { ", \(Int($0)) pt wide" } ?? "")
            frames[name] = try await moreReasonsFrame(size: size, width: width, name: name)
        }
        // Its own width at the default size, not the column's.
        let defaultSize = try XCTUnwrap(frames["later at large"])
        let column = UIScreen.main.bounds.width - 2 * Theme.default.shapes.screenPadding
        XCTAssertLessThan(defaultSize.width, column - 40, "\(defaultSize)")
        // The narrow, largest case really wraps, so centring a wrapped label is checked.
        let oneLine = try XCTUnwrap(frames["later at accessibility5"]).height
        let narrow = try XCTUnwrap(frames["later at accessibility5, 375 pt wide"]).height
        XCTAssertGreaterThan(narrow, oneLine + 20, "the label wraps at 375 pt: \(narrow) against \(oneLine)")
    }

    /// Shows the later state at `size`, in a column `width` wide centred in
    /// the window (the whole window when nil), and checks "More reasons" is
    /// centred in it and inside its side padding.
    /// - Returns: the button's frame.
    private func moreReasonsFrame(size: DynamicTypeSize, width: CGFloat?, name: String,
                                  file: StaticString = #filePath, line: UInt = #line) async throws -> CGRect {
        let screen = UIScreen.main.bounds
        let width = width ?? screen.width
        let fileName = "later-more-reasons-\(size)-\(Int(width))"
        try await snapshot(TodayView(content: TodayPreviewFixture.later).modifier(TodayPreviewChrome())
            .environment(\.dynamicTypeSize, size)
            .frame(width: width), name: fileName)
        let elements = try readElements()
        let button = try XCTUnwrap(elements.first { labelText(of: $0) == "More reasons" },
                                   "\(name): no More reasons in \(elements.map(labelText(of:)))", file: file, line: line)
        XCTAssertTrue(button.accessibilityTraits.contains(.button), name, file: file, line: line)
        let frame = button.accessibilityFrame
        let left = (screen.width - width) / 2
        let padding = Theme.default.shapes.screenPadding
        XCTAssertEqual(frame.midX, screen.midX, accuracy: 1,
                       "\(name): centred at \(frame.midX), the screen's centre is \(screen.midX) (\(frame))",
                       file: file, line: line)
        XCTAssertGreaterThanOrEqual(frame.minX, left + padding - 0.5, "\(name): past the left padding (\(frame))",
                                    file: file, line: line)
        XCTAssertLessThanOrEqual(frame.maxX, left + width - padding + 0.5, "\(name): past the right padding (\(frame))",
                                 file: file, line: line)
        XCTAssertGreaterThanOrEqual(frame.height, 48, name, file: file, line: line)
        return frame
    }

    /// Option buttons carry the selected trait. Once today is logged, the log
    /// button stays in place, looks like the log button, stays enabled, and
    /// VoiceOver reads what a tap does (step 25c; design.md, "Accessibility").
    func testFlowOptionsAreSelectableButtonsAndTheLoggedButtonCanBeTapped() async throws {
        _ = Self.accessibilityAutomation
        try await show(TodayView(content: TodayPreviewFixture.loggedWithFlow).modifier(TodayPreviewChrome()))
        let elements = accessibilityElements(in: try XCTUnwrap(window))
        guard !elements.isEmpty else { throw XCTSkip("SwiftUI exposed no accessibility elements in this run") }
        func element(_ label: String) throws -> NSObject {
            try XCTUnwrap(elements.first { $0.accessibilityLabel == label }, "no element labelled \(label)")
        }
        let medium = try element("Medium")
        XCTAssertTrue(medium.accessibilityTraits.contains(.button))
        XCTAssertTrue(medium.accessibilityTraits.contains(.selected))
        for other in ["Spotting", "Light", "Heavy"] {
            let option = try element(other)
            XCTAssertTrue(option.accessibilityTraits.contains(.button))
            XCTAssertFalse(option.accessibilityTraits.contains(.selected), other)
        }
        let logged = try element("Logged today")
        XCTAssertTrue(logged.accessibilityTraits.contains(.button))
        XCTAssertFalse(logged.accessibilityTraits.contains(.notEnabled), "it stays tappable all day")
        XCTAssertEqual(logged.accessibilityHint, "Removes today’s bleed. You can undo it for a few seconds.")
        XCTAssertFalse(elements.contains { $0.accessibilityLabel == "Tap again to remove" },
                       "the smaller line is not read on its own")
        // Every control is at least 44 × 44 pt (Req 11.7).
        for control in elements where control.accessibilityTraits.contains(.button) {
            XCTAssertGreaterThanOrEqual(control.accessibilityFrame.height, 44, control.accessibilityLabel ?? "")
            XCTAssertGreaterThanOrEqual(control.accessibilityFrame.width, 44, control.accessibilityLabel ?? "")
        }
    }

    func testDarkAppearanceLargeTextAndTheMoreReasonsSheet() async throws {
        try await snapshot(TodayView(content: TodayPreviewFixture.justLogged).modifier(TodayPreviewChrome())
            .environment(\.colorScheme, .dark), name: "dark-just-logged", style: .dark)
        try await snapshot(TodayView(content: TodayPreviewFixture.early).modifier(TodayPreviewChrome(theme: .saffron)),
                           name: "saffron-early")
        try await snapshot(TodayView(content: TodayPreviewFixture.estimate).modifier(TodayPreviewChrome())
            .environment(\.dynamicTypeSize, .accessibility2), name: "large-text-estimate")
        try await snapshot(MoreReasonsSheet(lexicon: Lexicon()) {}.modifier(TodayPreviewChrome()), name: "more-reasons")
    }

    /// The connected screen on a real store shows the store's state.
    func testTheConnectedScreenShowsTheStoresState() async throws {
        let made = await TodayLivePreview.makeModel()
        let model = try XCTUnwrap(made)
        try await snapshot(TodayScreen(model: model, onOpenSettings: {}, onFillInToday: {}).modifier(TodayPreviewChrome()),
                           name: "live-store")
        let deadline = ContinuousClock.now + .seconds(5)
        while model.content == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        guard case .estimate(let estimate)? = model.content?.state else {
            return XCTFail("expected an estimate, got \(String(describing: model.content?.state))")
        }
        XCTAssertFalse(estimate.early)
        XCTAssertFalse(estimate.irregular)
        XCTAssertEqual(estimate.daysAway, 16...20)
        XCTAssertEqual(model.content?.chips?.cycleDay, 11)
    }

    // MARK: - Helpers

    /// Asks the simulator to build SwiftUI's accessibility tree, as it does
    /// for UI automation, so the test can read element frames. Test-only use
    /// of a private switch; when it is missing, the layout test skips.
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

    private func writeWithImageRenderer<V: View>(_ view: V, name: String) throws {
        guard outputFolder != nil else { return }
        let size = UIScreen.main.bounds.size
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height))
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.uiImage, "ImageRenderer gave no image for \(name)")
        try write(image, name: "renderer-\(name)")
    }

    private func write(_ image: UIImage, name: String) throws {
        guard let folder = outputFolder else { return }
        let data = try XCTUnwrap(image.pngData())
        try data.write(to: folder.appendingPathComponent("today-\(name).png"))
    }

    private func readElements() throws -> [NSObject] {
        let elements = accessibilityElements(in: try XCTUnwrap(window))
        guard !elements.isEmpty else { throw XCTSkip("SwiftUI exposed no accessibility elements in this run") }
        return elements
    }

    /// Labels without spaces, since dates use no-break and thin spaces.
    private func compact(_ string: String) -> String {
        let ignored = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\u{2060}"))
        return String(String.UnicodeScalarView(string.unicodeScalars.filter { !ignored.contains($0) }))
    }

    private func labelText(of element: NSObject) -> String {
        element.accessibilityLabel ?? ""
    }

    /// The top of the selected Today tab's pill, in screen coordinates.
    private func selectedTabTop(in elements: [NSObject], _ name: String) throws -> CGFloat {
        let tab = try XCTUnwrap(elements.first { labelText(of: $0) == "Today" && $0.accessibilityTraits.contains(.selected) },
                                "\(name): the selected Today tab")
        return tab.accessibilityFrame.minY
    }

    private func fillInToday(in elements: [NSObject], _ name: String) throws -> NSObject {
        try XCTUnwrap(elements.first { compact(labelText(of: $0)).contains("Fillintoday") },
                      "\(name): no Fill in today in \(elements.map(labelText(of:)))")
    }

    /// The tallest vertical scroll view under `root`: Today's.
    private func scrollView(in root: UIView) -> UIScrollView? {
        var found: [UIScrollView] = []
        func walk(_ view: UIView) {
            if let scroll = view as? UIScrollView { found.append(scroll) }
            for subview in view.subviews { walk(subview) }
        }
        walk(root)
        return found.max { $0.bounds.height < $1.bounds.height }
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

import CycleCore
import CycleFeatures
import CycleStore
import CycleTheme
import SwiftUI
import UIKit
import XCTest
@testable import CycleTracker

/// Renders Insights in each state on this simulator's screen, inside a real
/// window so safe areas and the floating tab bar are as on a phone, and
/// checks how VoiceOver reads the cards (task 8.7; Req 6.1, 6.5, 11.5 to 11.7).
///
/// To keep the pictures, run with `TEST_RUNNER_INSIGHTS_RENDERS_DIR=/tmp/insights-renders`
/// set for `xcodebuild`; each state is written there as a PNG, from the
/// window and, at full length, from `ImageRenderer`. Without it nothing is
/// written.
@MainActor
final class InsightsRenderTests: XCTestCase {
    private var window: UIWindow?

    private var outputFolder: URL? {
        ProcessInfo.processInfo.environment["INSIGHTS_RENDERS_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        try await super.tearDown()
    }

    func testEveryStateRenders() async throws {
        for (name, content) in InsightsPreviewFixture.all {
            let image = try await snapshot(InsightsView(content: content).modifier(InsightsPreviewChrome()), name: name)
            XCTAssertGreaterThan(image.size.height, 0)
            try writeWithImageRenderer(InsightsView(content: content, scrolls: false), name: name)
        }
    }

    func testDarkAppearanceLargeTextAndOtherThemes() async throws {
        let dark: [(String, InsightsContent)] = [
            ("dark-not-yet", InsightsPreviewFixture.twoCycles),
            ("dark-ready", InsightsPreviewFixture.threeCycles),
            ("dark-many", InsightsPreviewFixture.manyCycles),
        ]
        for (name, content) in dark {
            try await snapshot(InsightsView(content: content).modifier(InsightsPreviewChrome())
                .environment(\.colorScheme, .dark), name: name, style: .dark)
            try writeWithImageRenderer(InsightsView(content: content, scrolls: false)
                .environment(\.colorScheme, .dark), name: name)
        }
        let large: [(String, InsightsContent, DynamicTypeSize)] = [
            ("large-text-not-yet", InsightsPreviewFixture.oneCycle, .accessibility3),
            ("large-text-ready", InsightsPreviewFixture.threeCycles, .accessibility3),
            ("largest-text-ready", InsightsPreviewFixture.manyCycles, .accessibility5),
        ]
        for (name, content, size) in large {
            try await snapshot(InsightsView(content: content).modifier(InsightsPreviewChrome())
                .environment(\.dynamicTypeSize, size), name: name)
            try writeWithImageRenderer(InsightsView(content: content, scrolls: false)
                .environment(\.dynamicTypeSize, size), name: name)
        }
        try await snapshot(InsightsView(content: InsightsPreviewFixture.ownWord)
            .modifier(InsightsPreviewChrome(theme: .saffron)), name: "saffron-own-word")
        try await snapshot(InsightsView(content: InsightsPreviewFixture.ownWordNotYet)
            .modifier(InsightsPreviewChrome(theme: .lagoon))
            .environment(\.colorScheme, .dark), name: "lagoon-dark-not-yet", style: .dark)
    }

    /// Each statistic card is one element that reads its title and its
    /// sentence; the figure and the strip are not read on their own
    /// (design.md, "Accessibility").
    func testEachCardReadsAsOneElementWithAFullSentence() async throws {
        _ = Self.accessibilityAutomation
        try await show(InsightsView(content: InsightsPreviewFixture.threeCycles).modifier(InsightsPreviewChrome()))
        let labels = accessibilityElements(in: try XCTUnwrap(window)).compactMap(\.accessibilityLabel)
        guard !labels.isEmpty else { throw XCTSkip("SwiftUI exposed no accessibility elements in this run") }

        let cards = [
            ("Average cycle length", "Your cycles have averaged 28 days."),
            ("Shortest and longest cycle", "Your cycles ran 26 to 31 days."),
            ("Average bleed length", "Your bleed has lasted 5 days on average."),
        ]
        for (title, sentence) in cards {
            let matching = labels.filter { $0.contains(title) && $0.contains(sentence) }
            XCTAssertEqual(matching.count, 1, "one element reads \(title) and \(sentence); got \(labels)")
            XCTAssertFalse(labels.contains(title), "\(title) is read on its own")
            XCTAssertFalse(labels.contains(sentence), "\(sentence) is read on its own")
        }
        for figure in ["28 days", "26–31 days", "5 days", "26", "31", render(.insightsRangeStripCaption, lexicon: Lexicon())] {
            XCTAssertFalse(labels.contains { $0.contains(figure) && !$0.contains("Your ") },
                           "\(figure) is read outside its card's sentence: \(labels)")
        }
        XCTAssertTrue(labels.contains("Based on 3 full cycles."), "\(labels)")
        XCTAssertTrue(labels.contains { $0.contains("Insights count full cycles") }, "\(labels)")
    }

    func testTheNotYetCardReadsAsOneElement() async throws {
        _ = Self.accessibilityAutomation
        try await show(InsightsView(content: InsightsPreviewFixture.twoCycles).modifier(InsightsPreviewChrome()))
        let labels = accessibilityElements(in: try XCTUnwrap(window)).compactMap(\.accessibilityLabel)
        guard !labels.isEmpty else { throw XCTSkip("SwiftUI exposed no accessibility elements in this run") }

        let card = labels.filter {
            $0.contains("Insights appear after three full cycles") && $0.contains("1 more cycle needed")
                && $0.contains("A full cycle runs from the first day of one bleed")
        }
        XCTAssertEqual(card.count, 1, "\(labels)")
        XCTAssertFalse(labels.contains("1 more cycle needed"), "the pill is read on its own: \(labels)")
    }

    /// The connected screen on a real store shows the store's state.
    func testTheConnectedScreenShowsTheStoresState() async throws {
        let made = await InsightsLivePreview.makeModel()
        let model = try XCTUnwrap(made)
        try await snapshot(InsightsScreen(model: model).modifier(InsightsPreviewChrome()), name: "live-store")
        let deadline = ContinuousClock.now + .seconds(5)
        while model.content == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        let content = try XCTUnwrap(model.content)
        guard case .ready(let basis, let averageCycle, _, _, let averageBleed) = InsightsText(content: content).body else {
            return XCTFail("expected statistics, got \(content.summary)")
        }
        XCTAssertEqual(basis, "Based on 3 full cycles.")
        XCTAssertEqual(averageCycle.sentence, "Your cycles have averaged 28 days.")
        XCTAssertEqual(averageBleed.sentence, "Your bleed has lasted 5 days on average.")
    }

    /// The shortest-and-longest card with equal and different lengths
    /// (docs/end-of-cycle-checks.md, "Insights says 'Your cycles ran 28 to 28
    /// days'"): the length once when every counted cycle had it, with no strip.
    func testTheRangeCardNamesAnEqualLengthOnce() throws {
        guard case .ready(_, _, let same, let sameStrip, _) = InsightsText(content: InsightsPreviewFixture.sameLength).body,
              case .ready(_, _, let range, let rangeStrip, _) = InsightsText(content: InsightsPreviewFixture.threeCycles).body
        else { return XCTFail("expected statistics") }
        XCTAssertEqual(same.sentence, "Your cycles ran 28 days.")
        XCTAssertEqual(same.figure, "28 days")
        XCTAssertNil(sameStrip, "no strip for one length")
        XCTAssertEqual(range.sentence, "Your cycles ran 26 to 31 days.")
        XCTAssertEqual(range.figure, "26–31 days")
        XCTAssertEqual(rangeStrip?.shortest, "26")
        XCTAssertEqual(rangeStrip?.longest, "31")
    }

    // MARK: - Helpers

    /// Asks the simulator to build SwiftUI's accessibility tree, as it does
    /// for UI automation, so the test can read element labels. Test-only use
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

    /// The whole screen at its full height, which a window cannot show once
    /// the content scrolls. Light appearance unless the view sets another.
    private func writeWithImageRenderer<V: View>(_ view: V, name: String) throws {
        guard outputFolder != nil else { return }
        let width = UIScreen.main.bounds.width
        let renderer = ImageRenderer(content: view
            .safeAreaPadding(.top, 62)
            .environment(\.locale, Locale(identifier: "en_GB"))
            .cycleTheme(.default)
            .frame(width: width)
            .fixedSize(horizontal: false, vertical: true))
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.uiImage, "ImageRenderer gave no image for \(name)")
        try write(image, name: "full-\(name)")
    }

    private func write(_ image: UIImage, name: String) throws {
        guard let folder = outputFolder else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = try XCTUnwrap(image.pngData())
        try data.write(to: folder.appendingPathComponent("\(name).png"))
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

import CycleCore
import CycleFeatures
import CycleStore
import CycleTheme
import SwiftUI
import UIKit
import XCTest
@testable import CycleTracker

/// Renders "Shared with me" and the recipient's screens on this simulator's
/// screen, inside a real window, and checks what VoiceOver and the screens
/// say in each state (task 8.9; Req 8.10, 8.12, 8.17, 8.18, 12.3, 12.4).
///
/// To keep the pictures, create the folder `/tmp/cycletracker-renders` on the
/// Mac before the run: each screen is written there as a PNG. Without it
/// nothing is written. (A folder, not an environment variable, so the run
/// needs no setting on the command line.)
@MainActor
final class ViewerRenderTests: XCTestCase {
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

    func testSharedWithMeRendersEachState() async throws {
        for (name, cards) in ViewerPreviewFixture.all {
            let image = try await snapshot(SharedWithMeView(cards: cards).modifier(ViewerPreviewChrome()),
                                           name: "shared-\(name)")
            XCTAssertGreaterThan(image.size.height, 0)
            try writeWithImageRenderer(SharedWithMeView(cards: cards, scrolls: false), name: "shared-\(name)")
        }
        try await snapshot(SharedWithMeView(cards: [ViewerPreviewFixture.current, ViewerPreviewFixture.offline])
            .modifier(ViewerPreviewChrome()).environment(\.colorScheme, .dark), name: "shared-dark", style: .dark)
        try await snapshot(SharedWithMeView(cards: [ViewerPreviewFixture.current]).modifier(ViewerPreviewChrome())
            .environment(\.dynamicTypeSize, .accessibility3), name: "shared-large-text")
    }

    func testTheRecipientsScreensRenderEachStep() async throws {
        for (name, model) in RecipientPreviewFixture.all {
            let view = RecipientInviteView(model: model, actions: RecipientInviteActions(close: {}))
            let image = try await snapshot(view.modifier(ViewerPreviewChrome()), name: "recipient-\(name)")
            XCTAssertGreaterThan(image.size.height, 0)
        }
    }

    /// Pushed from the Circle in tracker mode (task 8.15): the same cards in
    /// the same states, with a back link to the Circle, and neither the
    /// Settings button nor "Start tracking".
    func testFromTheCircleTheScreenHasABackLinkAndNoSettingsOrStartTracking() async throws {
        let cards = [ViewerPreviewFixture.current, ViewerPreviewFixture.nothing]
        let image = try await snapshot(SharedWithMeView(cards: cards, placement: .circle(onBack: {}))
            .modifier(ViewerPreviewChrome()), name: "shared-from-circle")
        XCTAssertGreaterThan(image.size.height, 0)
        try writeWithImageRenderer(SharedWithMeView(cards: cards, placement: .circle(onBack: {}), scrolls: false),
                                   name: "shared-from-circle")
        try await snapshot(SharedWithMeView(cards: [ViewerPreviewFixture.current], placement: .circle(onBack: {}))
            .modifier(ViewerPreviewChrome()).environment(\.dynamicTypeSize, .accessibility3),
                           name: "shared-from-circle-large-text")

        _ = Self.accessibilityAutomation
        let states: [(card: SharedWithMeCard, says: String)] = [
            (ViewerPreviewFixture.checking, "Checking for changes…"),
            (ViewerPreviewFixture.offline, "You’re offline. This is what Alex last shared."),
            (ViewerPreviewFixture.nothing, "Nothing to show right now."),
        ]
        for (card, says) in states {
            try await show(SharedWithMeView(cards: [card], placement: .circle(onBack: {}))
                .modifier(ViewerPreviewChrome()))
            let labels = try readLabels()
            XCTAssertTrue(labels.contains { $0.contains(says) }, "\(says): \(labels)")
            XCTAssertTrue(labels.contains("Shared with me"), "\(labels)")
            XCTAssertTrue(labels.contains { $0.contains("Circle") }, "the back link: \(labels)")
            XCTAssertFalse(labels.contains { $0.contains("Settings") }, "Settings is on Today: \(labels)")
            XCTAssertFalse(labels.contains("Start tracking"), "\(labels)")
            XCTAssertFalse(labels.contains { $0.contains("track your own cycle") }, "\(labels)")
        }
    }

    /// The card says what state it is in, in words: checking with no data
    /// (Req 12.4), the offline banner with the last data (Req 12.3), and the
    /// same "Nothing to show right now." with its time for an empty card
    /// (Req 8.10, 8.16).
    func testTheCardsSayCheckingOfflineAndNothingToShow() async throws {
        _ = Self.accessibilityAutomation
        try await show(SharedWithMeView(cards: [ViewerPreviewFixture.checking]).modifier(ViewerPreviewChrome()))
        var labels = try readLabels()
        XCTAssertTrue(labels.contains { $0.contains("Checking for changes…") }, "\(labels)")
        XCTAssertFalse(labels.contains { $0.contains("Cycle day 11") }, "no data while checking: \(labels)")

        try await show(SharedWithMeView(cards: [ViewerPreviewFixture.offline]).modifier(ViewerPreviewChrome()))
        labels = try readLabels()
        XCTAssertTrue(labels.contains { $0.contains("You’re offline. This is what Alex last shared.") }, "\(labels)")
        XCTAssertTrue(labels.contains { $0.contains("Cycle day 11") }, "the last data stays: \(labels)")
        XCTAssertTrue(labels.contains { $0.contains("Last updated") }, "\(labels)")

        try await show(SharedWithMeView(cards: [ViewerPreviewFixture.nothing]).modifier(ViewerPreviewChrome()))
        labels = try readLabels()
        XCTAssertTrue(labels.contains("Nothing to show right now."), "\(labels)")
        XCTAssertTrue(labels.contains { $0.contains("Morgan") && $0.contains("Updated just now") }, "\(labels)")
        XCTAssertTrue(labels.contains("Start tracking"), "\(labels)")
    }

    /// The check code is one element read one character at a time, and both
    /// waiting screens offer "Remove this invite" (task 8.9).
    func testTheWaitingScreensReadTheCheckCodeAndOfferRemoveThisInvite() async throws {
        _ = Self.accessibilityAutomation
        try await show(RecipientInviteView(model: RecipientPreviewFixture.waiting).modifier(ViewerPreviewChrome()))
        var labels = try readLabels()
        XCTAssertTrue(labels.contains("Remove this invite"), "\(labels)")
        try assertSpelledOut("4815")

        try await show(RecipientInviteView(model: RecipientPreviewFixture.couldNotConnect)
            .modifier(ViewerPreviewChrome()))
        labels = try readLabels()
        XCTAssertTrue(labels.contains("Couldn’t connect yet"), "\(labels)")
        XCTAssertTrue(labels.contains { $0.contains("Check the code with the person who invited you") }, "\(labels)")
        XCTAssertTrue(labels.contains("Remove this invite"), "\(labels)")
        XCTAssertFalse(labels.contains { $0.lowercased().contains("wrong") }, "never says the code was wrong")
    }

    // MARK: - Helpers

    private func readLabels() throws -> [String] {
        let labels = accessibilityElements(in: try XCTUnwrap(window)).compactMap(\.accessibilityLabel)
        guard !labels.isEmpty else { throw XCTSkip("SwiftUI exposed no accessibility elements in this run") }
        return labels
    }

    private func assertSpelledOut(_ code: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let elements = accessibilityElements(in: try XCTUnwrap(window))
        let matching = elements.filter { $0.accessibilityLabel == code }
        XCTAssertEqual(matching.count, 1, "one element reads \(code)", file: file, line: line)
        guard let label = matching.first?.accessibilityAttributedLabel else {
            return XCTFail("no attributed label for \(code)", file: file, line: line)
        }
        let value = label.attribute(.accessibilitySpeechSpellOut, at: 0, effectiveRange: nil)
        let spelled = (value as? Bool) ?? (value as? NSNumber)?.boolValue
        XCTAssertEqual(spelled, true, "\(code) is spelled out", file: file, line: line)
    }

    /// Asks the simulator to build SwiftUI's accessibility tree, as it does
    /// for UI automation, so the test can read element labels. Test-only use
    /// of a private switch; when it is missing, the accessibility tests skip.
    private static let accessibilityAutomation: Void = {
        guard let handle = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW),
              let symbol = dlsym(handle, "_AXSSetAutomationEnabled") else { return }
        typealias SetEnabled = @convention(c) (Int32) -> Void
        unsafeBitCast(symbol, to: SetEnabled.self)(1)
    }()

    private func show<V: View>(_ view: V, style: UIUserInterfaceStyle = .light) async throws {
        window?.isHidden = true
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.overrideUserInterfaceStyle = style
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        self.window = window
        // Let SwiftUI lay out, load fonts and run `.task`s.
        for _ in 0..<5 {
            try await Task.sleep(for: .milliseconds(60))
            window.layoutIfNeeded()
        }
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
    /// the content scrolls.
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

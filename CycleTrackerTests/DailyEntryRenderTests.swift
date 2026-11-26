import CycleCore
import CycleFeatures
import CycleStore
import CycleTheme
import SwiftUI
import UIKit
import XCTest
@testable import CycleTracker

/// Renders the daily entry inside a real window, at its full scroll length,
/// and checks its accessibility: options carry the selected trait, switches
/// are switches, and every control is at least 44 × 44 pt (task 8.5;
/// design.md, "Daily entry" and "Accessibility"; Req 11.7).
///
/// To keep the pictures, run with `TEST_RUNNER_ENTRY_RENDERS_DIR=/tmp/entry-renders`
/// set for `xcodebuild`. Without it nothing is written.
@MainActor
final class DailyEntryRenderTests: XCTestCase {
    private var window: UIWindow?

    private var outputFolder: URL? {
        ProcessInfo.processInfo.environment["ENTRY_RENDERS_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        try await super.tearDown()
    }

    /// The screen laid out at full length, without its scroll view.
    private func entry(_ content: DailyEntryContent, backTitle: Copy = .tabToday) -> DailyEntryView {
        DailyEntryView(day: content.day, content: content, backTitle: backTitle, scrolls: false)
    }

    /// The screen as a phone shows it, with its scroll view.
    private func scrolling(_ content: DailyEntryContent) -> DailyEntryView {
        DailyEntryView(day: content.day, content: content)
    }

    func testEveryFixtureRendersAtFullLength() async throws {
        for (name, content) in DailyEntryPreviewFixture.all {
            let image = try await snapshotFullLength(entry(content), name: name)
            XCTAssertGreaterThan(image.size.height, UIScreen.main.bounds.height, "\(name) should be longer than one screen")
        }
        try await snapshotFullLength(entry(DailyEntryPreviewFixture.pastDay, backTitle: .tabCalendar), name: "past-day-from-calendar")
    }

    func testDarkAppearanceAndLargeText() async throws {
        try await snapshotFullLength(entry(DailyEntryPreviewFixture.filled).environment(\.colorScheme, .dark),
                                     name: "dark-filled", style: .dark)
        try await snapshotFullLength(entry(DailyEntryPreviewFixture.allOn).environment(\.colorScheme, .dark),
                                     name: "dark-all-on", style: .dark)
        try await snapshotFullLength(entry(DailyEntryPreviewFixture.filled).environment(\.dynamicTypeSize, .accessibility3),
                                     name: "large-text-filled")
        try await snapshotFullLength(entry(DailyEntryPreviewFixture.allOn).environment(\.dynamicTypeSize, .accessibility5),
                                     name: "largest-text-all-on")
        try await snapshotFullLength(entry(DailyEntryPreviewFixture.filled), name: "saffron-filled", theme: .saffron)
        // The screen as a phone shows it, scrolled to the top.
        try await snapshotScreen(scrolling(DailyEntryPreviewFixture.filled), name: "filled")
        try await snapshotScreen(scrolling(DailyEntryPreviewFixture.filled).environment(\.dynamicTypeSize, .accessibility3),
                                 name: "large-text")
    }

    /// Options are buttons with the selected trait, mood reads "Pick any",
    /// medication rows and the note switch are switches, and every control
    /// is at least 44 × 44 pt (design.md, "Accessibility"; Req 11.7).
    func testControlsAreLabelledSelectableAndLargeEnough() async throws {
        _ = Self.accessibilityAutomation
        try await showFullLength(entry(DailyEntryPreviewFixture.filled))
        let elements = accessibilityElements(in: try XCTUnwrap(window))
        guard !elements.isEmpty else { throw XCTSkip("SwiftUI exposed no accessibility elements in this run") }
        func label(_ element: NSObject) -> String { element.accessibilityLabel ?? "" }
        func element(_ text: String) throws -> NSObject {
            try XCTUnwrap(elements.first { label($0) == text }, "no element labelled \(text) in \(elements.map(label))")
        }

        let medium = try element("Medium")
        XCTAssertTrue(medium.accessibilityTraits.contains(.button))
        XCTAssertTrue(medium.accessibilityTraits.contains(.selected))
        XCTAssertFalse(try element("Heavy").accessibilityTraits.contains(.selected))
        XCTAssertTrue(try element("Calm").accessibilityTraits.contains(.selected))
        XCTAssertTrue(try element("Happy").accessibilityTraits.contains(.selected))
        XCTAssertFalse(try element("Anxious").accessibilityTraits.contains(.selected))
        XCTAssertNotNil(elements.first { label($0).contains("Mood") && label($0).contains("Pick any") },
                        "mood's heading reads Pick any")
        XCTAssertTrue(try element("Bleed flow").accessibilityTraits.contains(.header))

        // Switches: the bleed day, the note's share switch, and the medication rows.
        let switches = elements.filter { Self.isSwitch($0) }
        let switchLabels = switches.map(label)
        XCTAssertTrue(switchLabels.contains("Bleed on this day"), "switches: \(switchLabels)")
        XCTAssertTrue(switchLabels.contains { $0.hasPrefix("Share this note") }, "switches: \(switchLabels)")
        XCTAssertTrue(switchLabels.contains("Testosterone gel"), "switches: \(switchLabels)")
        XCTAssertTrue(switchLabels.contains("Iron tablet"), "switches: \(switchLabels)")
        let gel = try XCTUnwrap(switches.first { label($0) == "Testosterone gel" })
        let iron = try XCTUnwrap(switches.first { label($0) == "Iron tablet" })
        XCTAssertEqual(gel.accessibilityValue, "1")
        XCTAssertEqual(iron.accessibilityValue, "0")

        // Every control is at least 44 × 44 pt (Req 11.7), allowing for
        // rounding in the frames SwiftUI reports.
        for control in elements where control.accessibilityTraits.contains(.button) || Self.isSwitch(control) {
            let frame = control.accessibilityFrame
            let description = "\(label(control)) traits \(control.accessibilityTraits.rawValue) frame \(frame)"
            XCTAssertGreaterThanOrEqual(frame.height, 43.5, description)
            XCTAssertGreaterThanOrEqual(frame.width, 43.5, description)
        }
    }

    func testAllTrackersOnShowsTheSexualActivityAndSexDriveCards() async throws {
        _ = Self.accessibilityAutomation
        try await showFullLength(entry(DailyEntryPreviewFixture.allOn))
        let elements = accessibilityElements(in: try XCTUnwrap(window))
        guard !elements.isEmpty else { throw XCTSkip("SwiftUI exposed no accessibility elements in this run") }
        let labels = elements.map { $0.accessibilityLabel ?? "" }
        for expected in ["Sex drive", "Sexual activity", "Yes", "Solo", "Partnered", "Orgasm", "relaxed", "morning",
                         "Add a tag"] {
            XCTAssertTrue(labels.contains(expected), "no \(expected) in \(labels)")
        }
        let yes = try XCTUnwrap(elements.first { $0.accessibilityLabel == "Yes" })
        XCTAssertTrue(yes.accessibilityTraits.contains(.selected))
        let no = try XCTUnwrap(elements.first { $0.accessibilityLabel == "No" }, "No beside Yes (step 25c)")
        XCTAssertTrue(no.accessibilityTraits.contains(.button))
        XCTAssertFalse(no.accessibilityTraits.contains(.selected))
        // Step 25e: the built-in choices sit before the user's own tags, and
        // each reads as selected or not.
        for (label, selected) in [("Solo", true), ("Orgasm", true), ("relaxed", true),
                                  ("Partnered", false), ("No orgasm", false), ("morning", false)] {
            let element = try XCTUnwrap(elements.first { $0.accessibilityLabel == label }, label)
            XCTAssertTrue(element.accessibilityTraits.contains(.button), label)
            XCTAssertEqual(element.accessibilityTraits.contains(.selected), selected, label)
        }
        XCTAssertTrue(labels.contains("You can switch any tracker on or off in Settings."), "\(labels)")
        // No protection wording, and nothing about a partner beyond the
        // "Partnered" choice Diya chose on 25 November (Req 3.5).
        XCTAssertFalse(labels.contains { $0.lowercased().contains("protect") })
        XCTAssertEqual(labels.filter { $0.lowercased().contains("partner") }, ["Partnered"])
    }

    /// Step 25e: every choice on the new trackers, and the new mood,
    /// discharge and sexual activity choices, is a button that reads as
    /// selected exactly when chosen, stays inside the side padding and is at
    /// least 44 pt tall, at the default and the largest text size.
    func testTheNewChoicesAreSelectableAndFitAtTheDefaultAndLargestTextSize() async throws {
        _ = Self.accessibilityAutomation
        // From `DailyEntryPreviewFixture.allOn`. "None", "Other", "Low" and
        // "Okay" are left out because other cards use the same words.
        let expected: [(String, Bool)] = [
            ("Cramps", true), ("Fatigue", true), ("Headache", false), ("Backache", false), ("Tender chest", false),
            ("Acne", false), ("Cravings", false), ("Hot flushes", false), ("Brain fog", false), ("No symptoms", false),
            ("Sensitive", true), ("Stressed", true), ("Confident", false), ("Mood swings", false), ("Unmotivated", false),
            ("Walking", true), ("Yoga or stretching", true), ("Running", false), ("Cycling", false),
            ("Swimming", false), ("Strength training", false), ("Dancing", false), ("Team sports", false),
            ("Rest day", false),
            ("Creamy", true), ("Stretchy", true), ("Sticky", false), ("Watery", false), ("Clumpy", false),
            ("Unusual colour", false), ("Unusual smell", false),
            ("Bloating", true), ("Nausea", false), ("Gas", false), ("Constipation", false), ("Diarrhoea", false),
            ("Heartburn", false), ("Stomach ache", false), ("Loss of appetite", false), ("All normal", false),
            ("Solo", true), ("Orgasm", true), ("Partnered", false), ("Oral", false), ("Anal", false),
            ("Touch", false), ("Toys", false), ("No orgasm", false),
            ("Negative", true), ("Positive", false), ("Unclear", false),
        ]
        let padding = Theme.default.shapes.screenPadding
        let width = UIScreen.main.bounds.width
        for size in [DynamicTypeSize.large, .accessibility5] {
            try await showFullLength(entry(DailyEntryPreviewFixture.allOn).environment(\.dynamicTypeSize, size))
            let elements = accessibilityElements(in: try XCTUnwrap(window))
            guard !elements.isEmpty else { throw XCTSkip("SwiftUI exposed no accessibility elements in this run") }
            let labels = elements.map { $0.accessibilityLabel ?? "" }
            for header in ["Symptoms", "Physical activity", "Digestion and stool", "Pregnancy test",
                           "Only you can see this for now. Sharing is coming in a future update."] {
                XCTAssertTrue(labels.contains { $0.contains(header) }, "no \(header) at \(size) in \(labels)")
            }
            for (label, selected) in expected {
                let matches = elements.filter { $0.accessibilityLabel == label }
                XCTAssertEqual(matches.count, 1, "\(label) at \(size)")
                guard let element = matches.first else { continue }
                let frame = element.accessibilityFrame
                let description = "\(label) at \(size), frame \(frame)"
                XCTAssertTrue(element.accessibilityTraits.contains(.button), description)
                XCTAssertEqual(element.accessibilityTraits.contains(.selected), selected, description)
                XCTAssertGreaterThanOrEqual(frame.height, 43.5, description)
                XCTAssertGreaterThanOrEqual(frame.minX, padding - 0.5, description)
                XCTAssertLessThanOrEqual(frame.maxX, width - padding + 0.5, description)
            }
        }
    }

    /// "No" chosen (step 25c): No is selected, Yes and the offered tags are
    /// not.
    func testANoShowsAsTheChosenAnswer() async throws {
        _ = Self.accessibilityAutomation
        try await showFullLength(entry(DailyEntryPreviewFixture.allOnNo))
        let elements = accessibilityElements(in: try XCTUnwrap(window))
        guard !elements.isEmpty else { throw XCTSkip("SwiftUI exposed no accessibility elements in this run") }
        func element(_ label: String) throws -> NSObject {
            try XCTUnwrap(elements.first { $0.accessibilityLabel == label },
                          "no \(label) in \(elements.map { $0.accessibilityLabel ?? "" })")
        }
        XCTAssertTrue(try element("No").accessibilityTraits.contains(.selected))
        XCTAssertFalse(try element("Yes").accessibilityTraits.contains(.selected))
        for label in ["relaxed", "morning", "Solo", "Orgasm", "Partnered"] {
            XCTAssertFalse(try element(label).accessibilityTraits.contains(.selected), label)
        }
        // The stand-alone choices chosen in this fixture (step 25e).
        for label in ["No symptoms", "Rest day", "All normal"] {
            XCTAssertTrue(try element(label).accessibilityTraits.contains(.selected), label)
        }
    }

    /// The connected screen on a real store shows the store's state and
    /// saves a tap.
    func testTheConnectedScreenShowsAndSavesTheStoresState() async throws {
        let made = await DailyEntryLivePreview.makeModel()
        let model = try XCTUnwrap(made)
        try await snapshotScreen(DailyEntryScreen(model: model, onBack: {}, onManageTrackers: {}), name: "live-store")
        let deadline = ContinuousClock.now + .seconds(5)
        while model.content == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        let content = try XCTUnwrap(model.content)
        XCTAssertEqual(content.medications.map(\.name), ["Testosterone gel", "Iron tablet"])
        XCTAssertTrue(content.cards.contains(.sexualActivity))
        await model.toggleMood(.calm)
        XCTAssertEqual(model.content?.entry.mood, [.calm])
        XCTAssertEqual(model.savedCounts[.mood], 1)
    }

    // MARK: - Helpers

    /// SwiftUI switches carry UIKit's private switch trait.
    private static func isSwitch(_ element: NSObject) -> Bool {
        let switchTrait = UIAccessibilityTraits(rawValue: 1 << 53)
        return element.accessibilityTraits.contains(switchTrait)
            || element.accessibilityTraits.contains(.toggleButton)
    }

    /// Asks the simulator to build SwiftUI's accessibility tree, as it does
    /// for UI automation, so the test can read element frames. Test-only use
    /// of a private switch; when it is missing, the accessibility tests skip.
    private static let accessibilityAutomation: Void = {
        guard let handle = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW),
              let symbol = dlsym(handle, "_AXSSetAutomationEnabled") else { return }
        typealias SetEnabled = @convention(c) (Int32) -> Void
        unsafeBitCast(symbol, to: SetEnabled.self)(1)
    }()

    /// Shows `view` in a window of the phone's width and as tall as the
    /// whole screen's content, laid out without its scroll view.
    @discardableResult
    private func showFullLength<V: View>(_ view: V, style: UIUserInterfaceStyle = .light,
                                         theme: Theme = .default) async throws -> CGSize {
        let width = UIScreen.main.bounds.width
        let insets = UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0)
        let laidOut = view
            .environment(\.locale, Locale(identifier: "en_GB"))
            .cycleTheme(theme)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: width)
        let measure = UIHostingController(rootView: laidOut)
        let fitted = measure.sizeThatFits(in: CGSize(width: width, height: 20_000))
        let size = CGSize(width: width, height: max(UIScreen.main.bounds.height, fitted.height + insets.top + insets.bottom))
        try await show(
            laidOut.frame(maxHeight: .infinity, alignment: .top),
            frame: CGRect(origin: .zero, size: size), style: style)
        return size
    }

    @discardableResult
    private func snapshotFullLength<V: View>(_ view: V, name: String, style: UIUserInterfaceStyle = .light,
                                             theme: Theme = .default) async throws -> UIImage {
        try await showFullLength(view, style: style, theme: theme)
        return try capture(name: "full-\(name)")
    }

    /// The screen as a phone shows it: the phone's size, with its scroll view.
    @discardableResult
    private func snapshotScreen<V: View>(_ view: V, name: String, style: UIUserInterfaceStyle = .light) async throws -> UIImage {
        try await show(view.modifier(DailyEntryPreviewChrome()), frame: UIScreen.main.bounds, style: style)
        return try capture(name: "screen-\(name)")
    }

    private func show<V: View>(_ view: V, frame: CGRect, style: UIUserInterfaceStyle) async throws {
        window?.isHidden = true
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = frame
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

    private func capture(name: String) throws -> UIImage {
        let window = try XCTUnwrap(window)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { context in
            if !window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) {
                window.layer.render(in: context.cgContext)
            }
        }
        if let folder = outputFolder {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try XCTUnwrap(image.pngData()).write(to: folder.appendingPathComponent("\(name).png"))
        }
        return image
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

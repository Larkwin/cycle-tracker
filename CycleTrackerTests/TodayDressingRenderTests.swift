import CycleCore
import CycleFeatures
import CycleTheme
import SwiftUI
import UIKit
import XCTest
@testable import CycleTracker

/// Each costume variant's Today dressing on this simulator's screen, against
/// what the screen really shows (docs/costume-launch/<variant>/README.md,
/// "Acceptance checks": no drip, bat, ring or spatter covers text, icons or
/// touch targets at the largest Dynamic Type size).
///
/// The dressing is placed from the anchors Today publishes, read here the
/// same way the overlay reads them, and checked against the accessibility
/// frames of everything on screen, with two readings:
/// - the hero is one accessibility element the size of the blob, and its
///   drips and spatter belong on it, so it is checked by its text;
/// - the tab bar's buttons are checked by their icons and labels, because the
///   design puts drips in the gaps between them and the band over the bar's
///   top edge.
/// Anything behind the tab bar is hidden by it, so only what is above the bar
/// counts there.
///
/// Create `/tmp/cycletracker-renders` on the Mac before the run to keep the
/// pictures, named `dressing-…`.
@MainActor
final class TodayDressingRenderTests: XCTestCase {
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

    private let variants: [(CostumeVariant, Theme)] = [
        (.elevator, .costumeElevator), (.vampire, .costumeVampire), (.slasher, .costumeSlasher),
    ]

    func testAtTheLargestTextSizeNothingIsCovered() async throws {
        _ = Self.accessibilityAutomation
        for (variant, theme) in variants {
            for (state, content) in TodayPreviewFixture.all {
                let name = "\(variant.rawValue)-\(state)-ax5"
                let (input, elements) = try await render(content, theme: theme, size: .accessibility5, name: name)
                assertHeaderMeasuredAtRest(input, elements, name)
                let items = TodayDressing.items(for: variant, in: input)
                try assertClearOfTheStatusBar(items, input, name)
                for item in items {
                    for (label, obstacle) in obstacles(elements, input) where item.bounds.intersects(obstacle) {
                        XCTFail("\(name): \(item.part) at \(item.bounds) covers \(label) at \(obstacle)")
                    }
                }
            }
        }
    }

    /// The rule must not pass by drawing nothing: at the default text size,
    /// with the estimate on screen, every piece shows, below the status bar,
    /// and the elevator's top drips keep their designed length unless the
    /// header or Settings is under them.
    func testAtTheDefaultTextSizeEveryPieceShows() async throws {
        _ = Self.accessibilityAutomation
        for (variant, theme) in variants {
            let name = "\(variant.rawValue)-estimate-default"
            let (input, elements) = try await render(TodayPreviewFixture.estimate, theme: theme, size: .large, name: name)
            let items = TodayDressing.items(for: variant, in: input)
            try assertClearOfTheStatusBar(items, input, name)
            let parts = Set(items.map(\.part))
            switch variant {
            case .elevator:
                XCTAssertEqual(parts.count, 2 + 8 + 3 + 3 + 6 + 2, "\(name): \(parts)")
                let tops = [try XCTUnwrap(input.header), try XCTUnwrap(input.settingsButton)]
                for (index, drip) in CostumeTimelines.elevator.topDrips.enumerated() {
                    let x = drip.x * input.screen.width / 390
                    let under = tops.contains {
                        x + 0.8 * drip.width > $0.minX - 4 && x - 0.8 * drip.width < $0.maxX + 4
                    }
                    guard !under else { continue }
                    let item = try XCTUnwrap(items.first { $0.part == .topDrip(index) }, "\(name): drip \(index)")
                    XCTAssertEqual(try XCTUnwrap(item.length), drip.finalLength, accuracy: 0.01, "\(name): drip \(index)")
                }
            case .vampire:
                XCTAssertEqual(parts, [.hangingBat(0), .hangingBat(1), .perchedBat, .cobweb], name)
            case .slasher:
                XCTAssertEqual(parts.count, 1 + 3 + 5, "\(name): \(parts)")
            }
            for item in items {
                for (label, obstacle) in obstacles(elements, input) where item.bounds.intersects(obstacle) {
                    XCTFail("\(name): \(item.part) at \(item.bounds) covers \(label) at \(obstacle)")
                }
            }
        }
    }

    // MARK: - Checking

    /// The dressing knows where the status bar ends and draws nothing above
    /// it (Ian, 25 November 2026).
    private func assertClearOfTheStatusBar(_ items: [TodayDressingItem], _ input: TodayDressingInput, _ name: String,
                                           file: StaticString = #filePath, line: UInt = #line) throws {
        let statusBar = try XCTUnwrap(window).safeAreaInsets.top
        XCTAssertGreaterThan(statusBar, 0, "\(name): this simulator has a status bar", file: file, line: line)
        XCTAssertEqual(input.statusBarBottom, statusBar, accuracy: 0.5, "\(name): the status bar measured",
                       file: file, line: line)
        for item in items where item.bounds.minY < statusBar - 0.01 {
            XCTFail("\(name): \(item.part) at \(item.bounds) reaches into the status bar", file: file, line: line)
        }
    }

    /// The header anchor is where the caption and title rest: unscrolled, it
    /// holds both.
    private func assertHeaderMeasuredAtRest(_ input: TodayDressingInput, _ elements: [NSObject], _ name: String,
                                            file: StaticString = #filePath, line: UInt = #line) {
        guard let header = input.header,
              let title = elements.first(where: { $0.accessibilityLabel == "Today" && $0.accessibilityTraits.contains(.header) })
        else {
            return XCTFail("\(name): no header measured, or no Today title", file: file, line: line)
        }
        XCTAssertTrue(header.insetBy(dx: -1, dy: -1).contains(title.accessibilityFrame),
                      "\(name): the header \(header) does not hold the title \(title.accessibilityFrame)",
                      file: file, line: line)
    }

    /// What the dressing must not cover, in screen coordinates.
    private func obstacles(_ elements: [NSObject], _ input: TodayDressingInput) -> [(String, CGRect)] {
        let tabBar = input.tabBar ?? .null
        let aboveBar = CGRect(x: 0, y: 0, width: input.screen.width, height: tabBar.isNull ? input.screen.height : tabBar.minY)
        var list: [(String, CGRect)] = []
        for element in elements {
            let frame = element.accessibilityFrame
            let label = element.accessibilityLabel ?? "?"
            // The hero's one element: it starts where the hero does and spans
            // it. Its frame takes in the tilted back blob, so it is wider.
            if let hero = input.hero, abs(frame.minY - max(hero.minY, 0)) < 3,
               frame.intersection(hero).width > 0.9 * hero.width { continue }
            if !tabBar.isNull, tabBar.insetBy(dx: -1, dy: -1).contains(frame) { continue }
            let visible = frame.intersection(aboveBar)
            if !visible.isNull, visible.width > 0, visible.height > 0 { list.append((label, visible)) }
        }
        if let heroContent = input.heroContent?.intersection(aboveBar), !heroContent.isNull, heroContent.height > 0 {
            list.append(("the hero's text", heroContent))
        }
        list += input.tabContents.map { ("a tab's icon and label", $0) }
        return list
    }

    // MARK: - Rendering

    private func render(_ content: TodayContent, theme: Theme, size: DynamicTypeSize,
                        name: String) async throws -> (TodayDressingInput, [NSObject]) {
        let recorder = DressingInputRecorder()
        try await show(TodayView(content: content)
            .modifier(TodayPreviewChrome(theme: theme))
            .environment(\.dynamicTypeSize, size)
            .overlayPreferenceValue(TodayAnchorsKey.self) { anchors in
                TodayDressingReader(anchors: anchors) { input in
                    Color.clear
                        .onAppear { recorder.input = input }
                        .onChange(of: input) { _, new in recorder.input = new }
                }
            })
        try writeSnapshot(name: name)
        let input = try XCTUnwrap(recorder.input, "\(name): no anchors read")
        let elements = accessibilityElements(in: try XCTUnwrap(window))
        guard !elements.isEmpty else { throw XCTSkip("SwiftUI exposed no accessibility elements in this run") }
        return (input, elements)
    }

    /// Asks the simulator to build SwiftUI's accessibility tree, as it does
    /// for UI automation, so the test can read element frames.
    private static let accessibilityAutomation: Void = {
        guard let handle = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW),
              let symbol = dlsym(handle, "_AXSSetAutomationEnabled") else { return }
        typealias SetEnabled = @convention(c) (Int32) -> Void
        unsafeBitCast(symbol, to: SetEnabled.self)(1)
    }()

    private func show<V: View>(_ view: V) async throws {
        window?.isHidden = true
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        self.window = window
        for _ in 0..<6 {
            try await Task.sleep(for: .milliseconds(60))
            window.layoutIfNeeded()
        }
    }

    private func writeSnapshot(name: String) throws {
        guard let folder = outputFolder, let window else { return }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        try XCTUnwrap(image.pngData()).write(to: folder.appendingPathComponent("dressing-\(name).png"))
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

/// Holds the last dressing input the reader saw.
@MainActor
private final class DressingInputRecorder {
    var input: TodayDressingInput?
}

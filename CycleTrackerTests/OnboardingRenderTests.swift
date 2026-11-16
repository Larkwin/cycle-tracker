import CycleCore
import CycleFeatures
import CycleStore
import CycleTheme
import SwiftUI
import UIKit
import XCTest
@testable import CycleTracker

/// Renders the onboarding screens in a real window on this simulator, so
/// safe areas and scroll views are as on a phone (task 8.3), and checks
/// their accessibility: the step indicator, the word choices as selectable
/// buttons, and 44 × 44 pt targets (Req 11.7).
///
/// To keep the pictures, run with
/// `TEST_RUNNER_ONBOARDING_RENDERS_DIR=/tmp/onboarding-renders` set for
/// `xcodebuild`; each screen is written there as a PNG. Without it nothing
/// is written.
@MainActor
final class OnboardingRenderTests: XCTestCase {
    private typealias Fixture = OnboardingPreviewFixture
    private var window: UIWindow?

    private var outputFolder: URL? {
        ProcessInfo.processInfo.environment["ONBOARDING_RENDERS_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        try await super.tearDown()
    }

    private func model(_ scenario: Fixture.Scenario) throws -> OnboardingViewModel {
        let store = try XCTUnwrap(Fixture.makeStore(), "a temporary store")
        return Fixture.model(scenario, store: store)
    }

    private func flow(_ scenario: Fixture.Scenario, theme: Theme = .default) throws -> some View {
        OnboardingFlow(model: try model(scenario), onFinished: {})
            .modifier(OnboardingPreviewChrome(theme: theme))
    }

    // MARK: Renders

    func testEveryScreenRenders() async throws {
        for scenario in Fixture.Scenario.allCases {
            let image = try await snapshot(try flow(scenario), name: scenario.rawValue)
            XCTAssertGreaterThan(image.size.height, 0, scenario.rawValue)
        }
    }

    func testDarkAppearanceOtherThemesAndLargeText() async throws {
        try await snapshot(try flow(.welcome).environment(\.colorScheme, .dark), name: "dark-welcome", style: .dark)
        try await snapshot(try flow(.wordReserved).environment(\.colorScheme, .dark), name: "dark-word-reserved",
                           style: .dark)
        try await snapshot(try flow(.cycleAnswered, theme: .lagoon).environment(\.colorScheme, .dark),
                           name: "dark-lagoon-cycle-answered", style: .dark)
        try await snapshot(try flow(.aboutFilled, theme: .saffron), name: "saffron-about-filled")

        for size in [DynamicTypeSize.accessibility3, .accessibility5] {
            let suffix = size == .accessibility3 ? "ax3" : "ax5"
            for scenario in [Fixture.Scenario.welcome, .wordReserved, .cycleAnswered, .aboutFilled] {
                // A tall window shows the whole scrolling screen at once.
                try await snapshot(try flow(scenario).environment(\.dynamicTypeSize, size),
                                   name: "\(suffix)-\(scenario.rawValue)", height: 2400)
            }
        }
    }

    func testThePrivacySummaryAndTheDateSheetRender() async throws {
        try await snapshot(PrivacySummaryView {}.modifier(OnboardingPreviewChrome()), name: "privacy-summary")
        try await snapshot(PrivacySummaryView {}.modifier(OnboardingPreviewChrome())
            .environment(\.colorScheme, .dark), name: "dark-privacy-summary", style: .dark)
        try await snapshot(PrivacySummaryView {}.modifier(OnboardingPreviewChrome())
            .environment(\.dynamicTypeSize, .accessibility3), name: "ax3-privacy-summary", height: 2400)

        let text = OnboardingText(lexicon: Lexicon(periodWord: "period"), locale: Locale(identifier: "en_GB"),
                                  timeZone: Fixture.timeZone)
        let sheet = OnboardingDateSheet(
            title: text(.cycleLastStartQuestion), doneTitle: text(.commonDone),
            initial: text.date(LocalDayCalendar.day(year: 2026, month: 10, day: 20)),
            latest: text.endOfDay(Fixture.today)) { _ in }
        try await snapshot(sheet.modifier(OnboardingPreviewChrome()), name: "date-sheet")
    }

    // MARK: Content and accessibility

    func testTheWordScreenOffersThreeChoicesWithBleedSelected() async throws {
        _ = Self.accessibilityAutomation
        try await show(try flow(.word))
        let elements = try accessibleElements()
        let step = try element("Step 1 of 3", in: elements)
        XCTAssertFalse(step.accessibilityTraits.contains(.button))
        XCTAssertNotNil(elements.first { $0.accessibilityLabel == "Back" && $0.accessibilityTraits.contains(.button) })

        let bleed = try element("Bleed", in: elements)
        XCTAssertTrue(bleed.accessibilityTraits.contains(.button))
        XCTAssertTrue(bleed.accessibilityTraits.contains(.selected))
        for other in ["Period", "Your own word"] {
            let option = try element(other, in: elements)
            XCTAssertTrue(option.accessibilityTraits.contains(.button), other)
            XCTAssertFalse(option.accessibilityTraits.contains(.selected), other)
        }
        XCTAssertNil(elements.first { ($0.accessibilityLabel ?? "").localizedCaseInsensitiveContains("cycle") &&
                $0.accessibilityTraits.contains(.button) }, "Cycle is not offered (Req 1.11)")
        XCTAssertNotNil(elements.first { $0.accessibilityLabel == "How it reads: Next bleed in 16–18 days" })
        XCTAssertNotNil(elements.first { $0.accessibilityLabel == "Continue" })
        XCTAssertNotNil(elements.first { $0.accessibilityLabel == "Skip and use “bleed”" })
        assertTouchTargets(elements)
    }

    func testTheReservedWordIsExplained() async throws {
        _ = Self.accessibilityAutomation
        try await show(try flow(.wordReserved))
        let elements = try accessibleElements()
        let explanation = "The app already uses “Cycle” for something else, so it could get confusing. Try a different word."
        XCTAssertNotNil(elements.first { ($0.accessibilityLabel ?? "").contains(explanation) },
                        "no explanation in \(elements.compactMap(\.accessibilityLabel))")
        XCTAssertTrue(try element("Your own word", in: elements).accessibilityTraits.contains(.selected))
        XCTAssertNotNil(elements.first { $0.accessibilityLabel == "How it reads: Next bleed in 16–18 days" },
                        "the example keeps the default word")
    }

    func testTheCycleScreenUsesTheChosenWordAndLabelsTheStepper() async throws {
        _ = Self.accessibilityAutomation
        try await show(try flow(.cycleAnswered))
        let elements = try accessibleElements()
        XCTAssertNotNil(try? element("Step 2 of 3", in: elements))
        XCTAssertNotNil(elements.first { $0.accessibilityLabel == "When did your last period start?" })
        XCTAssertNotNil(elements.first { ($0.accessibilityLabel ?? "").contains("20 October 2026") })
        let value = try element("30 days", in: elements)
        XCTAssertTrue(value.accessibilityTraits.contains(.adjustable))
        XCTAssertTrue(try element("One day shorter", in: elements).accessibilityTraits.contains(.button))
        XCTAssertTrue(try element("One day longer", in: elements).accessibilityTraits.contains(.button))
        let toggles = elements.filter { $0.accessibilityLabel == "I’m not sure" }
        XCTAssertEqual(toggles.count, 2)
        assertTouchTargets(elements)
    }

    func testNotSureDimsTheAnswers() async throws {
        _ = Self.accessibilityAutomation
        try await show(try flow(.cycleNotSure))
        let elements = try accessibleElements()
        XCTAssertTrue(try element("One day longer", in: elements).accessibilityTraits.contains(.notEnabled))
        let date = try XCTUnwrap(elements.first { ($0.accessibilityLabel ?? "").contains("October") })
        XCTAssertTrue(date.accessibilityTraits.contains(.notEnabled))
    }

    func testAboutYouAsksOnlyForANameAndPronouns() async throws {
        _ = Self.accessibilityAutomation
        try await show(try flow(.about))
        let elements = try accessibleElements()
        XCTAssertNotNil(try? element("Step 3 of 3", in: elements))
        XCTAssertNotNil(elements.first { $0.accessibilityLabel == "Your name" }, "\(elements.compactMap(\.accessibilityLabel))")
        XCTAssertNotNil(elements.first { $0.accessibilityLabel == "Pronouns" })
        XCTAssertNotNil(elements.first { $0.accessibilityLabel == "Finish" })
        XCTAssertNotNil(elements.first { $0.accessibilityLabel == "Skip" })
        let labels = elements.compactMap(\.accessibilityLabel).joined(separator: " ").lowercased()
        for asked in ["gender", "sex", "orientation", "relationship", "partner"] {
            XCTAssertFalse(labels.contains(asked), "About you asks about \(asked) (Req 1.2)")
        }
        assertTouchTargets(elements)
    }

    func testWelcomeLinksToThePrivacySummaryAndAsksForNoAccount() async throws {
        _ = Self.accessibilityAutomation
        try await show(try flow(.welcome))
        let elements = try accessibleElements()
        XCTAssertTrue(try element("How we look after your data", in: elements).accessibilityTraits.contains(.button))
        XCTAssertTrue(try element("Get started", in: elements).accessibilityTraits.contains(.button))
        XCTAssertNotNil(elements.first { $0.accessibilityLabel == "Track your cycle, your way." })
        assertTouchTargets(elements)
    }

    // MARK: Finishing

    func testSkippingAboutYouFinishesAndCallsOnFinished() async throws {
        let store = try XCTUnwrap(Fixture.makeStore())
        let model = Fixture.model(.about, store: store)
        var finished = 0
        try await show(OnboardingFlow(model: model, onFinished: { finished += 1 }).modifier(OnboardingPreviewChrome()))
        try await model.skipAndFinish()
        let deadline = ContinuousClock.now + .seconds(3)
        while finished == 0, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(finished, 1)
        let log = try await store.snapshot()
        XCTAssertFalse(OnboardingViewModel.needsOnboarding(settings: log.settings))
        XCTAssertEqual(log.settings.onboardingCompletedDay, Fixture.today)
    }

    // MARK: - Helpers

    /// Asks the simulator to build SwiftUI's accessibility tree, as it does
    /// for UI automation, so the test can read elements. Test-only use of a
    /// private switch; when it is missing, the accessibility tests skip.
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
            window.frame = CGRect(x: 0, y: 0, width: scene.screen.bounds.width, height: height)
        }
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
    private func snapshot<V: View>(_ view: V, name: String, style: UIUserInterfaceStyle = .light,
                                   height: CGFloat? = nil) async throws -> UIImage {
        try await show(view, style: style, height: height)
        let window = try XCTUnwrap(window)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        try write(image, name: name)
        return image
    }

    private func write(_ image: UIImage, name: String) throws {
        guard let folder = outputFolder else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try XCTUnwrap(image.pngData()).write(to: folder.appendingPathComponent("\(name).png"))
    }

    private func accessibleElements() throws -> [NSObject] {
        let elements = accessibilityElements(in: try XCTUnwrap(window))
        guard !elements.isEmpty else { throw XCTSkip("SwiftUI exposed no accessibility elements in this run") }
        return elements
    }

    private func element(_ label: String, in elements: [NSObject], file: StaticString = #filePath,
                         line: UInt = #line) throws -> NSObject {
        try XCTUnwrap(elements.first { $0.accessibilityLabel == label },
                      "no element labelled \(label) in \(elements.compactMap(\.accessibilityLabel))",
                      file: file, line: line)
    }

    /// Every control is at least 44 × 44 pt (Req 11.7).
    private func assertTouchTargets(_ elements: [NSObject], file: StaticString = #filePath, line: UInt = #line) {
        let controls = elements.filter {
            $0.accessibilityTraits.contains(.button) || $0.accessibilityTraits.contains(.adjustable)
                || $0.accessibilityTraits.contains(.toggleButton)
        }
        XCTAssertFalse(controls.isEmpty, file: file, line: line)
        for control in controls {
            let frame = control.accessibilityFrame
            let name = "\(control.accessibilityLabel ?? "unlabelled") \(type(of: control)) \(frame)"
            XCTAssertGreaterThanOrEqual(frame.height, 44, name, file: file, line: line)
            XCTAssertGreaterThanOrEqual(frame.width, 44, name, file: file, line: line)
        }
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

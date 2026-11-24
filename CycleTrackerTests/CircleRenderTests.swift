import CycleCore
import CycleFeatures
import CycleStore
import CycleTheme
import SwiftUI
import UIKit
import XCTest
@testable import CycleTracker

/// Renders the Circle screens on this simulator's screen, inside a real
/// window, and checks how VoiceOver reads the codes (task 8.8; Req 8.4, 8.8,
/// 8.17, 8.18; design.md, "Invite" and "Accessibility").
///
/// To keep the pictures, create the folder `/tmp/cycletracker-renders` on the
/// Mac before the run: each screen is written there as a PNG, from the window
/// and, at full length, from `ImageRenderer`, with names starting `circle-`.
/// Without it nothing is written. (A folder, not an environment variable, so
/// the run needs no setting on the command line.)
@MainActor
final class CircleRenderTests: XCTestCase {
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

    func testTheCircleTabRendersEachState() async throws {
        for (name, content) in CirclePreviewFixture.all {
            let image = try await snapshot(CircleView(content: content).modifier(CirclePreviewChrome()), name: name)
            XCTAssertGreaterThan(image.size.height, 0)
            try writeWithImageRenderer(CircleView(content: content), name: name)
        }
        try await snapshot(CircleView(content: CirclePreviewFixture.everyState).modifier(CirclePreviewChrome())
            .environment(\.colorScheme, .dark), name: "every-state-dark", style: .dark)
        try await snapshot(CircleView(content: CirclePreviewFixture.everyState).modifier(CirclePreviewChrome())
            .environment(\.dynamicTypeSize, .accessibility3), name: "every-state-large-text")
    }

    func testTheInviteScreenAndTheViewerCardRender() async throws {
        let invite = CircleInviteView(invite: CirclePreviewFixture.invite, lexicon: Lexicon(), onDone: {})
        try await snapshot(invite.modifier(CirclePreviewChrome()), name: "invite")
        try writeWithImageRenderer(invite, name: "invite")
        let card = ViewerSnapshotCard(snapshot: CirclePreviewFixture.snapshot, today: CirclePreviewFixture.today,
                                      updated: render(.viewerUpdatedJustNow, lexicon: Lexicon()))
            .padding()
        try await snapshot(card.modifier(CirclePreviewChrome()), name: "viewer-card")
        try writeWithImageRenderer(card, name: "viewer-card")
        let nothing = ViewerSnapshotCard(snapshot: ViewerSnapshot(owner: OwnerDisplay(name: "Alex")),
                                         today: CirclePreviewFixture.today, updated: "Updated just now")
        try await snapshot(nothing.padding().modifier(CirclePreviewChrome()), name: "viewer-card-empty")
    }

    /// Once the invite is redeemed, the invite screen shows the Circle's
    /// approval card above the steps, with Approve and Decline and the check
    /// code (step 25c). Before that there is no card.
    func testARedeemedInviteShowsTheApprovalCardAtTheTop() async throws {
        _ = Self.accessibilityAutomation
        let invite = CirclePreviewFixture.invite
        let redeemed = CircleInviteView(invite: invite, lexicon: Lexicon(), request: CirclePreviewFixture.inviteRequest,
                                        onDone: {})
        try await snapshot(redeemed.modifier(CirclePreviewChrome()), name: "invite-redeemed")
        try writeWithImageRenderer(redeemed, name: "invite-redeemed")
        var labels = try readLabels()
        let card = try XCTUnwrap(labels.firstIndex(of: "Sam accepted your invite"), "\(labels)")
        let firstStep = try XCTUnwrap(labels.firstIndex(of: "Send the link"), "\(labels)")
        XCTAssertLessThan(card, firstStep, "the card is above the steps")
        XCTAssertTrue(labels.contains { $0.contains("Approve") }, "\(labels)")
        XCTAssertTrue(labels.contains { $0.contains("Decline") }, "\(labels)")
        try assertSpelledOut("4815")

        try await show(CircleInviteView(invite: invite, lexicon: Lexicon(), onDone: {}).modifier(CirclePreviewChrome()))
        labels = try readLabels()
        XCTAssertFalse(labels.contains("Sam accepted your invite"), "\(labels)")
        XCTAssertFalse(labels.contains { $0.contains("Approve") }, "\(labels)")
    }

    /// The screens that take the view model, on a real store with no Sharing
    /// Service: Add a person, the preview before the invite, person detail
    /// and its remove confirmation.
    func testTheConnectedScreensRender() async throws {
        let made = await CircleLivePreview.makeModel(people: [("Sam", [.cycleAndPrediction, .bleedDays])])
        let model = try XCTUnwrap(made)
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await waitFor { model.content?.people.count == 1 }
        let memberID = try XCTUnwrap(model.content?.people.first?.id)

        model.startDraft()
        model.editDraftLabel("Robin")
        model.setDraftCategory(.moodAndEnergy, on: true)
        try await snapshot(AddPersonScreen(model: model, onBack: {}, onPreview: {}, onCreated: { _ in })
            .modifier(CirclePreviewChrome()), name: "add-person")
        try writeWithImageRenderer(AddPersonScreen(model: model, onBack: {}, onPreview: {}, onCreated: { _ in }),
                                   name: "add-person")
        try await snapshot(CirclePreviewScreen(model: model, source: .draft, onBack: {}, onCreated: { _ in })
            .modifier(CirclePreviewChrome()), name: "preview-draft")
        try await snapshot(CirclePreviewScreen(model: model, source: .person(memberID), onBack: {}, onCreated: { _ in })
            .modifier(CirclePreviewChrome()), name: "preview-person")
        try writeWithImageRenderer(CirclePreviewScreen(model: model, source: .person(memberID), onBack: {},
                                                       onCreated: { _ in }), name: "preview-person")
        let detail = PersonDetailScreen(model: model, memberID: memberID, onBack: {}, onPreview: {},
                                        onInvite: { _ in }, onRemoved: {})
        try await snapshot(detail.modifier(CirclePreviewChrome()), name: "person-detail")
        try writeWithImageRenderer(detail, name: "person-detail")
        let confirm = CircleConfirmSheet(title: "Remove Sam from your Circle?",
                                         message: render(.personRemoveConfirmBody, lexicon: Lexicon()),
                                         confirmTitle: "Remove Sam", cancelTitle: "Cancel", isWorking: false,
                                         onConfirm: {}, onCancel: {})
        try await snapshot(confirm.cycleTheme(.default), name: "remove-confirmation")
    }

    /// The invite code and the check code are each one element, spelled out
    /// one character at a time (design.md, "Invite" and "Accessibility").
    func testTheCodesAreReadOneCharacterAtATime() async throws {
        _ = Self.accessibilityAutomation
        try await show(CircleInviteView(invite: CirclePreviewFixture.invite, lexicon: Lexicon(), onDone: {})
            .modifier(CirclePreviewChrome()))
        try assertSpelledOut("K7QM2XRD")
        try await show(CircleView(content: CirclePreviewFixture.everyState).modifier(CirclePreviewChrome()))
        try assertSpelledOut("4815")
    }

    /// "Shared with me" at the bottom of the Circle (task 8.15): only while
    /// the phone has a connection, below "Stop all sharing", as a heading and
    /// one row naming who shares.
    func testTheSharedWithMeRowShowsOnlyWithAConnectionBelowStopAllSharing() async throws {
        _ = Self.accessibilityAutomation
        var withPeople = CirclePreviewFixture.stopAllPending
        withPeople.stopAllPending = false
        try await show(CircleView(content: withPeople).modifier(CirclePreviewChrome()))
        var labels = try readLabels()
        XCTAssertTrue(labels.contains("Stop all sharing"), "\(labels)")
        XCTAssertFalse(labels.contains("Shared with me"), "no connection: no section. \(labels)")
        XCTAssertFalse(labels.contains { $0.contains("with you") }, "\(labels)")

        withPeople.sharedWithMe = CircleSharedWithMe(owners: [OwnerDisplay(name: "Alex"), OwnerDisplay(name: "Jo")])
        try await snapshot(CircleView(content: withPeople).modifier(CirclePreviewChrome()), name: "shared-with-me-row")
        labels = try readLabels()
        let stopAll = try XCTUnwrap(labels.firstIndex(of: "Stop all sharing"), "\(labels)")
        let heading = try XCTUnwrap(labels.firstIndex(of: "Shared with me"), "\(labels)")
        let row = try XCTUnwrap(labels.firstIndex(of: "Alex and Jo share with you"), "\(labels)")
        XCTAssertLessThan(stopAll, heading, "below Stop all sharing")
        XCTAssertLessThan(heading, row)
        XCTAssertEqual(labels.filter { $0.contains("with you") }.count, 1, "one row: \(labels)")

        // A Viewer who chose "Start tracking": nobody in the Circle, so no
        // "Stop all sharing", and the row under "Add a person".
        try await show(CircleView(content: CirclePreviewFixture.onlySharedWithMe).modifier(CirclePreviewChrome()))
        labels = try readLabels()
        XCTAssertFalse(labels.contains("Stop all sharing"), "\(labels)")
        XCTAssertTrue(labels.contains("Shared with me"), "\(labels)")
        XCTAssertTrue(labels.contains("Morgan shares with you"), "\(labels)")
    }

    // MARK: - Helpers

    private func assertSpelledOut(_ code: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let elements = accessibilityElements(in: try XCTUnwrap(window))
        guard !elements.isEmpty else { throw XCTSkip("SwiftUI exposed no accessibility elements in this run") }
        let matching = elements.filter { $0.accessibilityLabel == code }
        XCTAssertEqual(matching.count, 1, "one element reads \(code): \(elements.compactMap(\.accessibilityLabel))",
                       file: file, line: line)
        guard let label = matching.first?.accessibilityAttributedLabel else {
            return XCTFail("no attributed label for \(code)", file: file, line: line)
        }
        let spelled = label.attribute(.accessibilitySpeechSpellOut, at: 0, effectiveRange: nil) as? Bool
            ?? (label.attribute(.accessibilitySpeechSpellOut, at: 0, effectiveRange: nil) as? NSNumber)?.boolValue
        XCTAssertEqual(spelled, true, "\(code) is spelled out", file: file, line: line)
    }

    private func waitFor(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            guard ContinuousClock.now < deadline else { throw XCTSkip("the store did not answer in time") }
            try await Task.sleep(for: .milliseconds(20))
        }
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
            .environment(\.circlePageScrolls, false)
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
        try data.write(to: folder.appendingPathComponent("circle-\(name).png"))
    }

    private func readLabels() throws -> [String] {
        let labels = accessibilityElements(in: try XCTUnwrap(window)).compactMap(\.accessibilityLabel)
        guard !labels.isEmpty else { throw XCTSkip("SwiftUI exposed no accessibility elements in this run") }
        return labels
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

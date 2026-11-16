import CycleStore
import CycleTheme
import SwiftUI
import UIKit
import XCTest
@testable import CycleTracker

/// Renders the lock screen, shield and passcode flows with `ImageRenderer`
/// (task 8.11). Each must render at full phone size. With `LOCK_RENDER_DIR`
/// set (pass `TEST_RUNNER_LOCK_RENDER_DIR=/tmp/lock-renders` to xcodebuild),
/// the PNGs are written there for a visual check.
@MainActor
final class LockRenderTests: XCTestCase {
    private static let size = CGSize(width: 393, height: 852)

    func testTheLockScreenRendersInEachState() async throws {
        let states: [(String, LockPreviewFixture.Scenario)] = [
            ("lock-empty", .empty), ("lock-partly-entered", .partlyEntered),
            ("lock-wrong", .wrong), ("lock-waiting", .waiting),
        ]
        for (name, scenario) in states {
            let model = await LockPreviewFixture.lockScreenModel(scenario)
            try render(LockScreenView(model: model), name: name)
        }
        let touchID = await LockPreviewFixture.lockScreenModel(.empty, biometrics: .available(.touchID))
        try render(LockScreenView(model: touchID), name: "lock-touchid-dark", colorScheme: .dark)
        // At the largest text sizes the entry scrolls, and `ImageRenderer`
        // cannot draw a ScrollView, so this one is captured from a window.
        let noBiometrics = await LockPreviewFixture.lockScreenModel(.partlyEntered, biometrics: .unavailable)
        try await snapshot(LockScreenView(model: noBiometrics), name: "lock-largest-text", typeSize: .accessibility5)
    }

    func testTheShieldRenders() throws {
        try render(LockShieldView(), name: "shield")
        try render(LockShieldView(), name: "shield-dark", colorScheme: .dark)
    }

    func testThePasscodeFlowsRender() async throws {
        let empty = try await LockTestRig.make(passcode: nil)
        let choose = PasscodeFlowModel(lock: empty.lock, purpose: .set, announce: { _ in })
        try render(PasscodeFlowView(model: choose, onCancel: {}), name: "set-choose")

        await choose.type("1357")
        choose.enterDigit(1)
        try render(PasscodeFlowView(model: choose, onCancel: {}), name: "set-confirm")

        choose.enterDigit(3)
        choose.enterDigit(5)
        choose.enterDigit(9)
        await choose.pendingWork?.value
        XCTAssertEqual(choose.feedback, .mismatch)
        try render(PasscodeFlowView(model: choose, onCancel: {}), name: "set-mismatch")

        let existing = try await LockTestRig.make(locked: false)
        let change = PasscodeFlowModel(lock: existing.lock, purpose: .change, announce: { _ in })
        await change.type("1111")
        try render(PasscodeFlowView(model: change, onCancel: {}), name: "change-wrong-current")
    }

    // MARK: - Helpers

    private func render<V: View>(_ view: V, name: String, colorScheme: ColorScheme = .light,
                                 typeSize: DynamicTypeSize = .large) throws {
        let content = view
            .frame(width: Self.size.width, height: Self.size.height)
            .cycleTheme(.default)
            .environment(\.colorScheme, colorScheme)
            .environment(\.dynamicTypeSize, typeSize)
            // Keeps the lock screen from offering biometrics while rendering.
            .environment(\.scenePhase, .inactive)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        renderer.proposedSize = ProposedViewSize(Self.size)
        let image = try XCTUnwrap(renderer.uiImage, name)
        XCTAssertEqual(image.size, Self.size, name)

        try write(image, name: name)
    }

    /// Shows the view in a window and captures it, for views `ImageRenderer`
    /// cannot draw.
    private func snapshot<V: View>(_ view: V, name: String, typeSize: DynamicTypeSize) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = UIHostingController(rootView: view
            .cycleTheme(.default)
            .environment(\.dynamicTypeSize, typeSize)
            .environment(\.scenePhase, .inactive))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(200))

        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        XCTAssertGreaterThan(image.size.width, 0, name)
        try write(image, name: name)
    }

    private func write(_ image: UIImage, name: String) throws {
        guard let directory = ProcessInfo.processInfo.environment["LOCK_RENDER_DIR"] else { return }
        let folder = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try XCTUnwrap(image.pngData()).write(to: folder.appendingPathComponent("\(name).png"))
    }
}

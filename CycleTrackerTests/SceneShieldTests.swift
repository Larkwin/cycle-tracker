import CycleStore
import CycleTheme
import SwiftUI
import UIKit
import XCTest
@testable import CycleTracker

/// The window-level shield (SceneShield.swift; Req 9.5; docs/end-of-cycle-checks.md,
/// "The lock shield doesn't cover Settings' sheets"). The gate's content presents
/// a sheet, and that sheet presents another, as Settings presents its passcode
/// sheet. What the task switcher would show is every window of the scene drawn
/// in order, so the tests draw the app's window and then the shield's window.
@MainActor
final class SceneShieldTests: XCTestCase {
    private var window: UIWindow?
    private var host: UIHostingController<Harness>?

    override func tearDown() async throws {
        if let window { anchor(in: window)?.removeShield() }
        window?.isHidden = true
        window = nil
        host = nil
        try await super.tearDown()
    }

    /// While the scene is not active, the shield covers both sheets, edge to
    /// edge, and they stay presented underneath; back to active, they show
    /// again.
    func testWhileInactiveTheShieldCoversPresentedSheets() async throws {
        let rig = try await LockTestRig.make(locked: false)
        let scope = UnlockedScope(lock: rig.lock) { 1 }
        let host = try show(Harness(scope: scope, phase: .active))
        await waitUntil { host.presentedViewController?.presentedViewController != nil }
        let presented = try XCTUnwrap(host.presentedViewController?.presentedViewController,
                                      "both sheets are up")
        let window = try XCTUnwrap(window)
        let center = CGPoint(x: window.bounds.midX, y: window.bounds.midY)
        XCTAssertTrue(Self.isBlack(try composite(at: [center])[0]), "the sheet shows while active")
        XCTAssertFalse(shieldIsShowing())

        host.rootView = Harness(scope: scope, phase: .inactive)
        await waitUntil { rig.lock.isShielded && self.shieldIsShowing() }
        XCTAssertTrue(shieldIsShowing(), "the shield window shows")
        XCTAssertTrue(try composite(at: grid()).allSatisfy { Self.isClose($0, Self.duskGround) },
                      "everything, both sheets included, is blank ground")
        XCTAssertTrue(host.presentedViewController?.presentedViewController === presented,
                      "covered, not dismissed: the sheets keep their state")
        let shield = try XCTUnwrap(anchor(in: window)?.shieldWindow)
        XCTAssertGreaterThan(shield.windowLevel, window.windowLevel)
        XCTAssertFalse(shield.isKeyWindow, "the app's window stays key")

        host.rootView = Harness(scope: scope, phase: .active)
        await waitUntil { !rig.lock.isShielded && !self.shieldIsShowing() }
        XCTAssertFalse(shieldIsShowing())
        XCTAssertTrue(Self.isBlack(try composite(at: [center])[0]), "the sheet is back")
    }

    /// When the app locks, every presented sheet goes and the lock screen
    /// shows. Until the sheets are gone, the shield covers them, so none shows
    /// while locked, not even for a moment.
    func testLockingDismissesEveryPresentedSheet() async throws {
        let rig = try await LockTestRig.make(locked: false)
        let scope = UnlockedScope(lock: rig.lock) { 1 }
        let host = try show(Harness(scope: scope, phase: .active))
        await waitUntil { host.presentedViewController?.presentedViewController != nil }
        XCTAssertNotNil(host.presentedViewController)

        rig.lock.lock()

        // Straight after `lock()` returns, before any drawing.
        XCTAssertNil(scope.content)
        XCTAssertTrue(host.presentedViewController == nil || shieldIsShowing(),
                      "a sheet still being dismissed is covered")
        if host.presentedViewController != nil {
            XCTAssertTrue(try composite(at: grid()).allSatisfy { Self.isClose($0, Self.duskGround) },
                          "nothing of the sheets shows")
        }

        await waitUntil { host.presentedViewController == nil && !self.shieldIsShowing() }
        XCTAssertNil(host.presentedViewController, "nothing is presented while locked")
        XCTAssertFalse(shieldIsShowing(), "active and dismissed: the lock screen itself shows")
        let window = try XCTUnwrap(window)
        let center = CGPoint(x: window.bounds.midX, y: window.bounds.midY)
        XCTAssertFalse(Self.isBlack(try composite(at: [center])[0]), "the lock screen, not a sheet")
    }

    // MARK: - Harness

    private static let duskGround = Theme.dusk.palette.ground.light

    /// The gate with a fixed scene phase. Its content is white and presents a
    /// black sheet, which presents another black sheet.
    struct Harness: View {
        let scope: UnlockedScope<Int>
        let phase: ScenePhase

        var body: some View {
            AppLockGate(scope: scope) { _ in
                Color.white
                    .ignoresSafeArea()
                    .sheet(isPresented: .constant(true)) {
                        Color.black
                            .ignoresSafeArea()
                            .sheet(isPresented: .constant(true)) {
                                Color.black.ignoresSafeArea()
                            }
                    }
            }
            .cycleTheme(.dusk)
            .environment(\.colorScheme, .light)
            .environment(\.scenePhase, phase)
        }
    }

    // MARK: - Helpers

    private func show(_ view: Harness) throws -> UIHostingController<Harness> {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.overrideUserInterfaceStyle = .light
        let host = UIHostingController(rootView: view)
        window.rootViewController = host
        window.makeKeyAndVisible()
        self.window = window
        self.host = host
        return host
    }

    /// Waits for `condition`, then `settle` more, so a presentation or a
    /// change finishes drawing.
    private func waitUntil(timeout: Duration = .seconds(5), settle: Duration = .milliseconds(400),
                           _ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + timeout
        while !condition(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        try? await Task.sleep(for: settle)
    }

    /// The gate's anchor in the app's window, which owns the shield window.
    private func anchor(in view: UIView) -> SceneShieldAnchor? {
        if let anchor = view as? SceneShieldAnchor { return anchor }
        for subview in view.subviews {
            if let found = anchor(in: subview) { return found }
        }
        return nil
    }

    private func shieldIsShowing() -> Bool {
        guard let window, let shield = anchor(in: window)?.shieldWindow else { return false }
        return !shield.isHidden
    }

    /// A 7 × 9 grid over the window, edges included.
    private func grid() throws -> [CGPoint] {
        let bounds = try XCTUnwrap(window).bounds
        var points: [CGPoint] = []
        for row in 0..<9 {
            for column in 0..<7 {
                points.append(CGPoint(x: 1 + (bounds.width - 2) * CGFloat(column) / 6,
                                      y: 1 + (bounds.height - 2) * CGFloat(row) / 8))
            }
        }
        return points
    }

    /// The colours at `points` of the app's window, with everything it
    /// presents, and then the shield's window over it when that shows.
    private func composite(at points: [CGPoint]) throws -> [RGB] {
        let window = try XCTUnwrap(window)
        var layers = [window]
        if let shield = anchor(in: window)?.shieldWindow, !shield.isHidden { layers.append(shield) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            for layer in layers {
                _ = layer.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
        }
        let cgImage = try XCTUnwrap(image.cgImage)
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        return points.map { point in
            var pixel = [UInt8](repeating: 0, count: 4)
            pixel.withUnsafeMutableBytes { buffer in
                guard let context = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                              bytesPerRow: 4, space: space,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
                let height = CGFloat(cgImage.height)
                context.draw(cgImage, in: CGRect(x: -point.x.rounded(.down), y: point.y.rounded(.down) + 1 - height,
                                                 width: CGFloat(cgImage.width), height: height))
            }
            return RGB(red: pixel[0], green: pixel[1], blue: pixel[2])
        }
    }

    private static func isBlack(_ color: RGB) -> Bool {
        color.red < 20 && color.green < 20 && color.blue < 20
    }

    private static func isClose(_ a: RGB, _ b: RGB) -> Bool {
        abs(Int(a.red) - Int(b.red)) <= 3 && abs(Int(a.green) - Int(b.green)) <= 3 && abs(Int(a.blue) - Int(b.blue)) <= 3
    }
}

import CycleStore
import CycleTheme
import SwiftUI
import UIKit
import XCTest
@testable import CycleTracker

/// The app's lock screen and shield inside `AppLockGate` (task 8.11; Req 9.5,
/// design.md Property 31). The gate is built with the convenience initialiser
/// the app root uses, so these are the views the app shows.
@MainActor
final class LockShieldTests: XCTestCase {
    private var window: UIWindow?

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
    }

    /// While inactive (the task switcher, system prompts) the whole window is
    /// the theme's `ground` and nothing else, unlocked or locked.
    func testTheGateShowsABlankShieldWhileInactive() async throws {
        let rig = try await LockTestRig.make(locked: false)
        let sighting = Sighting()
        let scope = UnlockedScope(lock: rig.lock) { 1 }
        let host = try show(Harness(scope: scope, sighting: sighting, phase: .active))
        await waitUntil { sighting.seen }
        XCTAssertFalse(try isUniformGround(), "the app's content shows while active")

        host.rootView = Harness(scope: scope, sighting: sighting, phase: .inactive)
        await waitUntil { rig.lock.isShielded }
        XCTAssertNotNil(scope.content, "inactive only covers the screen")
        XCTAssertTrue(try isUniformGround(), "the shield is blank ground over the content")

        rig.lock.lock()
        await waitUntil { scope.content == nil }
        XCTAssertTrue(try isUniformGround(), "the shield is blank ground over the lock screen")
    }

    /// While locked and active, the lock screen shows and the app's screens
    /// are never built.
    func testTheLockedGateShowsTheLockScreenAndNotTheApp() async throws {
        let rig = try await LockTestRig.make(locked: true)
        let sighting = Sighting()
        let scope = UnlockedScope(lock: rig.lock) { 1 }
        try show(Harness(scope: scope, sighting: sighting, phase: .active))
        try await Task.sleep(for: .milliseconds(300))

        XCTAssertFalse(sighting.seen)
        XCTAssertNil(scope.content)
        let window = try XCTUnwrap(window)
        let corner = try XCTUnwrap(try pixels(at: [CGPoint(x: 4, y: 4)]).first)
        XCTAssertTrue(Self.isClose(corner, Self.duskGround), "lock screen background is ground, got \(corner)")
        XCTAssertNotEqual(try pixels(at: [CGPoint(x: window.bounds.midX, y: window.bounds.midY)]).first,
                          RGB(0x000000), "the black probe screen is not shown")
        XCTAssertFalse(try isUniformGround(), "the lock screen has its keypad on it")
    }

    // MARK: - Harness

    private static let duskGround = Theme.dusk.palette.ground.light

    /// Records whether the app's screen was ever built.
    @MainActor
    private final class Sighting {
        var seen = false
    }

    /// Stands in for the app's screens: black, with some "data" on it.
    private struct ProbeScreen: View {
        let sighting: Sighting
        var body: some View {
            ZStack {
                Color.black.ignoresSafeArea()
                Text("Day 11 · next in 16–18 days").foregroundStyle(.white)
            }
            .onAppear { sighting.seen = true }
        }
    }

    private struct Harness: View {
        let scope: UnlockedScope<Int>
        let sighting: Sighting
        let phase: ScenePhase

        var body: some View {
            AppLockGate(scope: scope) { _ in
                ProbeScreen(sighting: sighting)
            }
            .cycleTheme(.dusk)
            .environment(\.scenePhase, phase)
        }
    }

    // MARK: - Helpers

    @discardableResult
    private func show<V: View>(_ view: V) throws -> UIHostingController<V> {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.overrideUserInterfaceStyle = .light
        let host = UIHostingController(rootView: view)
        window.rootViewController = host
        window.makeKeyAndVisible()
        self.window = window
        return host
    }

    private func waitUntil(timeout: Duration = .seconds(3), _ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + timeout
        while !condition(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
        // One more frame so the change is drawn.
        try? await Task.sleep(for: .milliseconds(50))
    }

    /// Every point of a 7 × 9 grid over the window, edges included, is ground.
    private func isUniformGround() throws -> Bool {
        let bounds = try XCTUnwrap(window).bounds
        var points: [CGPoint] = []
        for row in 0..<9 {
            for column in 0..<7 {
                points.append(CGPoint(x: 1 + (bounds.width - 2) * CGFloat(column) / 6,
                                      y: 1 + (bounds.height - 2) * CGFloat(row) / 8))
            }
        }
        return try pixels(at: points).allSatisfy { Self.isClose($0, Self.duskGround) }
    }

    private static func isClose(_ a: RGB, _ b: RGB) -> Bool {
        abs(Int(a.red) - Int(b.red)) <= 3 && abs(Int(a.green) - Int(b.green)) <= 3 && abs(Int(a.blue) - Int(b.blue)) <= 3
    }

    /// The window's colour at each point, in sRGB.
    private func pixels(at points: [CGPoint]) throws -> [RGB] {
        let window = try XCTUnwrap(window)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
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
}

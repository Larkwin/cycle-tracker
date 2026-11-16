import CycleStore
import SwiftUI
import UIKit
import XCTest
@testable import CycleTracker

/// Stands in for the view models the app root builds inside the scope.
private final class ScreenModels {}

/// Stands in for a view model a screen keeps in `@State`.
private final class ViewStateProbe {}

/// Weak references to what the gate built, so a test can see it go.
@MainActor
private final class Probes {
    weak var models: ScreenModels?
    weak var viewState: ViewStateProbe?
}

private struct ProbeScreen: View {
    let models: ScreenModels
    let probes: Probes
    @State private var viewState = ViewStateProbe()

    var body: some View {
        ZStack {
            Color.white.ignoresSafeArea()
            Text("Day 11")
        }
        .onAppear {
            probes.models = models
            probes.viewState = viewState
        }
    }
}

/// The gate with a fixed scene phase, white content and lock screen, and a
/// black shield.
private struct GateHarness: View {
    let scope: UnlockedScope<ScreenModels>
    let probes: Probes
    let phase: ScenePhase

    var body: some View {
        AppLockGate(scope: scope) { models in
            ProbeScreen(models: models, probes: probes)
        } lockScreen: {
            Color.white.ignoresSafeArea()
        } shield: {
            Color.black
        }
        .environment(\.scenePhase, phase)
    }
}

@MainActor
final class AppLockGateTests: XCTestCase {
    private var window: UIWindow?

    func testLockingRemovesTheModelsAndTheViewState() async throws {
        let (lock, scope, probes) = try await makeUnlockedGate()
        defer { hideWindow() }
        try show(GateHarness(scope: scope, probes: probes, phase: .active))
        await waitUntil { probes.viewState != nil }
        XCTAssertNotNil(probes.models)
        XCTAssertNotNil(probes.viewState)

        lock.lock()
        await waitUntil { probes.models == nil && probes.viewState == nil }
        XCTAssertNil(probes.models, "view models are released while locked")
        XCTAssertNil(probes.viewState, "view-held state is released while locked")
        XCTAssertNil(scope.content)
    }

    func testTheBackgroundPhaseLocksTheApp() async throws {
        let (lock, scope, probes) = try await makeUnlockedGate()
        defer { hideWindow() }
        let host = try show(GateHarness(scope: scope, probes: probes, phase: .active))
        await waitUntil { probes.viewState != nil }
        XCTAssertEqual(lock.state, .unlocked)

        host.rootView = GateHarness(scope: scope, probes: probes, phase: .background)
        await waitUntil { lock.state == .locked && probes.viewState == nil }
        XCTAssertEqual(lock.state, .locked)
        XCTAssertTrue(lock.isShielded)
        XCTAssertNil(probes.viewState)
    }

    /// While inactive (the task switcher) the shield covers everything, the
    /// status bar area included, and the content stays underneath.
    func testTheShieldCoversTheWholeScreenWhileInactive() async throws {
        let (lock, scope, probes) = try await makeUnlockedGate()
        defer { hideWindow() }
        let host = try show(GateHarness(scope: scope, probes: probes, phase: .active))
        await waitUntil { probes.viewState != nil }
        let window = try XCTUnwrap(window)
        let center = CGPoint(x: window.bounds.midX, y: window.bounds.midY)
        let corner = CGPoint(x: 2, y: 2)
        XCTAssertFalse(isBlack(window, at: center))

        host.rootView = GateHarness(scope: scope, probes: probes, phase: .inactive)
        await waitUntil { lock.isShielded }
        XCTAssertTrue(isBlack(window, at: center))
        XCTAssertTrue(isBlack(window, at: corner))
        XCTAssertNotNil(scope.content, "inactive only shields")

        host.rootView = GateHarness(scope: scope, probes: probes, phase: .active)
        await waitUntil { !lock.isShielded }
        XCTAssertFalse(isBlack(window, at: center))
    }

    // MARK: - Helpers

    private func makeUnlockedGate() async throws -> (AppLock, UnlockedScope<ScreenModels>, Probes) {
        let lock = AppLock(secrets: InMemorySecretStore(), biometrics: StubBiometricAuthenticator(),
                           clock: ManualLockClock(), hasher: PasscodeHasher(iterations: 1_000))
        try await lock.setPasscode("2468")
        XCTAssertEqual(lock.state, .unlocked)
        return (lock, UnlockedScope(lock: lock) { ScreenModels() }, Probes())
    }

    private func hideWindow() {
        window?.isHidden = true
        window = nil
    }

    @discardableResult
    private func show<V: View>(_ view: V) throws -> UIHostingController<V> {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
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
    }

    private func isBlack(_ window: UIWindow, at point: CGPoint) -> Bool {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        guard let cgImage = image.cgImage else { return false }
        var pixel = [UInt8](repeating: 0, count: 4)
        pixel.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                          bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            let height = CGFloat(cgImage.height)
            context.draw(cgImage, in: CGRect(x: -point.x, y: point.y + 1 - height,
                                             width: CGFloat(cgImage.width), height: height))
        }
        return pixel[3] > 200 && pixel[0] < 20 && pixel[1] < 20 && pixel[2] < 20
    }
}

/// The lock against the real Keychain and system clocks on iOS.
final class AppLockKeychainTests: XCTestCase {
    @MainActor
    func testTheLockKeepsItsItemsInTheKeychain() async throws {
        let store = KeychainSecretStore(service: "CycleTrackerTests.\(UUID().uuidString)")
        addTeardownBlock { try? store.removeAll() }
        func launch() -> AppLock {
            AppLock(secrets: store, biometrics: StubBiometricAuthenticator(), clock: SystemLockClock(),
                    hasher: PasscodeHasher(iterations: 1_000))
        }
        try await launch().setPasscode("2468")
        XCTAssertEqual(try store.data(for: SecretAccount.passcodeHash)?.count, 53)

        let lock = launch()
        XCTAssertEqual(lock.state, .locked)
        let wrong = try await lock.unlock(passcode: "1111")
        XCTAssertEqual(wrong, .rejected(failedAttempts: 1, retryAfter: 0))
        XCTAssertNotNil(try store.data(for: SecretAccount.passcodeAttempts))
        XCTAssertEqual(launch().failedAttempts, 1)

        let right = try await lock.unlock(passcode: "2468")
        XCTAssertEqual(right, .accepted)
        XCTAssertNil(try store.data(for: SecretAccount.passcodeAttempts))
    }

    func testTheSystemClockKnowsTheBootSession() {
        let first = SystemLockClock().now()
        XCTAssertNotNil(first.bootSession)
        XCTAssertGreaterThan(first.uptimeNanoseconds, 0)
        XCTAssertGreaterThanOrEqual(SystemLockClock().now().secondsElapsed(since: first), 0)
    }
}

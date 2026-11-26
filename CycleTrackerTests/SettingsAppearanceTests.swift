import CycleFeatures
import CycleTheme
import SwiftUI
import UIKit
import XCTest
@testable import CycleTracker

/// Settings' light or dark appearance while the theme changes under it
/// (SettingsScreen.swift, `pinnedAppearance(_:otherwise:)`). Found by Diya on
/// 26 November: choosing Costume and then a neutral theme left the open
/// Settings sheet dark until it was closed and opened again. A sheet keeps the
/// last appearance asked of it, so Settings asks for the presenter's colour
/// scheme when the theme pins none, instead of asking for none.
///
/// The window's own override stands in for the device's setting. The
/// presenter applies the theme's pinned appearance to the window and passes
/// its colour scheme to Settings, as `TrackerRootView` does.
@MainActor
final class SettingsAppearanceTests: XCTestCase {
    private var window: UIWindow?

    override func tearDown() async throws {
        window?.rootViewController?.dismiss(animated: false)
        window?.isHidden = true
        window = nil
        try await super.tearDown()
    }

    /// On a light device: Coffin pins dark, then Dusk pins nothing, and the
    /// open sheet turns light at once.
    func testLeavingADarkCostumeTurnsTheOpenSheetLight() async throws {
        try await check(device: .light, costume: .costumeVampire, costumeStyle: .dark)
    }

    /// On a dark device: Elevator pins light, then Dusk pins nothing, and the
    /// open sheet turns dark at once.
    func testLeavingALightCostumeTurnsTheOpenSheetDark() async throws {
        try await check(device: .dark, costume: .costumeElevator, costumeStyle: .light)
    }

    private func check(device: UIUserInterfaceStyle, costume: ThemeID,
                       costumeStyle: UIUserInterfaceStyle) async throws {
        let made = await SettingsLivePreview.makeModel()
        let model = try XCTUnwrap(made)
        let host = try show(Presenter(model: model), device: device)
        await waitUntil { host.presentedViewController != nil && model.content != nil }
        let sheet = try XCTUnwrap(host.presentedViewController, "Settings is up")
        XCTAssertEqual(sheet.traitCollection.userInterfaceStyle, device, "Dusk follows the device")

        await model.selectTheme(costume.rawValue)
        await waitUntil { sheet.traitCollection.userInterfaceStyle == costumeStyle }
        XCTAssertEqual(sheet.traitCollection.userInterfaceStyle, costumeStyle, "the costume pins its appearance")

        await model.selectTheme(ThemeID.dusk.rawValue)
        await waitUntil { sheet.traitCollection.userInterfaceStyle == device }
        XCTAssertEqual(sheet.traitCollection.userInterfaceStyle, device,
                       "back on Dusk, the open sheet follows the device again without reopening")
        XCTAssertTrue(host.presentedViewController === sheet, "the same sheet, still open")
    }

    private func show(_ view: Presenter, device: UIUserInterfaceStyle) throws -> UIHostingController<Presenter> {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.overrideUserInterfaceStyle = device
        let host = UIHostingController(rootView: view)
        window.rootViewController = host
        window.makeKeyAndVisible()
        self.window = window
        return host
    }

    /// Waits for `condition`, then a little more, so a change finishes.
    private func waitUntil(timeout: Duration = .seconds(5), _ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + timeout
        while !condition(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        try? await Task.sleep(for: .milliseconds(300))
    }
}

/// Presents Settings the way the tabs do: the stored theme's pinned
/// appearance on the window, and the window's colour scheme passed in.
private struct Presenter: View {
    let model: SettingsViewModel
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let theme = Theme.resolved(themeId: model.content?.themeId, costumePick: model.content?.costumeLastPick)
        Color.clear
            .cycleTheme(theme)
            .pinnedAppearance(theme)
            .sheet(isPresented: .constant(true)) {
                SettingsScreen(model: model, presenterColorScheme: colorScheme, onClose: {})
            }
    }
}

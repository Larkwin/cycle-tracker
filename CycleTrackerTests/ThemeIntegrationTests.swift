import CycleTheme
import UIKit
import XCTest
@testable import CycleTracker

/// The theme package works inside the app on iOS: its font bundle is copied
/// into the app, the fonts load through UIKit, and every allow-listed symbol
/// exists on this iOS version.
final class ThemeIntegrationTests: XCTestCase {
    func testBundledFontsLoadInTheApp() {
        ThemeFonts.registerBundledFonts()
        for face in FontFace.bundled {
            XCTAssertNotNil(UIFont(name: face.postScriptName, size: 17), face.postScriptName)
        }
        XCTAssertEqual(FontFace.bundled.count, 7, "Fraunces, four DM Sans weights, Cormorant Garamond and Bebas Neue")
        XCTAssertEqual(ThemeFonts.licenceURLs.count, 4)
    }

    func testEveryAllowListedSymbolExistsOnIOS() {
        for symbol in AppSymbol.allCases {
            XCTAssertNotNil(UIImage(systemName: symbol.systemName), symbol.systemName)
        }
    }

    func testDarkTokensResolveInDarkAppearance() {
        let dark = UITraitCollection(userInterfaceStyle: .dark)
        let light = UITraitCollection(userInterfaceStyle: .light)
        let ground = UIColor(Theme.dusk.palette.ground)
        XCTAssertEqual(ground.resolvedColor(with: light), UIColor(Theme.dusk.palette.ground.light))
        XCTAssertEqual(ground.resolvedColor(with: dark), UIColor(Theme.dusk.palette.ground.dark))
    }
}

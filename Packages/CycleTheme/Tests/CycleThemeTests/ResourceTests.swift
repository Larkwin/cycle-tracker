import XCTest
@testable import CycleTheme
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// The bundled fonts register, their licences ship, and every allow-listed
/// symbol exists.
final class ResourceTests: XCTestCase {
    func testBundledFontsRegister() {
        XCTAssertEqual(ThemeFonts.unavailableFaces, [])
        XCTAssertEqual(FontFace.bundled.count, 7)
        for theme in Theme.all {
            for role in TypeRole.allCases {
                XCTAssertTrue(FontFace.bundled.contains(theme.typography.style(role).face), "\(theme.name): \(role)")
            }
        }
    }

    func testFontLicencesShipWithTheFonts() {
        let names = Set(ThemeFonts.licenceURLs.map(\.lastPathComponent))
        XCTAssertEqual(names, ["Fraunces-OFL.txt", "DMSans-OFL.txt", "BebasNeue-OFL.txt", "CormorantGaramond-OFL.txt"])
    }

    func testEveryAllowListedSymbolExists() {
        for symbol in AppSymbol.allCases {
            #if canImport(UIKit)
            let image = UIImage(systemName: symbol.systemName)
            #else
            let image = NSImage(systemSymbolName: symbol.systemName, accessibilityDescription: nil)
            #endif
            XCTAssertNotNil(image, "\(symbol) (\(symbol.systemName)) is not an SF Symbol here")
        }
    }
}

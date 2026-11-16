import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// Turns token data into SwiftUI colours. A `Swatch` becomes a dynamic colour
// that follows light and dark appearance by itself (Req 11.6), including
// `.environment(\.colorScheme, ...)` overrides.

extension Color {
    /// An sRGB colour, the same in both appearances.
    public init(_ rgb: RGB) {
        self.init(.sRGB, red: Double(rgb.red) / 255, green: Double(rgb.green) / 255, blue: Double(rgb.blue) / 255, opacity: 1)
    }

    /// A colour that resolves to the swatch's light or dark value.
    public init(_ swatch: Swatch) {
        if swatch.light == swatch.dark {
            self.init(swatch.light)
            return
        }
        #if canImport(UIKit)
        self.init(uiColor: UIColor(swatch))
        #elseif canImport(AppKit)
        self.init(nsColor: NSColor(swatch))
        #endif
    }
}

extension Appearance {
    public init(_ colorScheme: ColorScheme) {
        self = colorScheme == .dark ? .dark : .light
    }
}

#if canImport(UIKit)
extension UIColor {
    public convenience init(_ rgb: RGB) {
        self.init(red: CGFloat(rgb.red) / 255, green: CGFloat(rgb.green) / 255, blue: CGFloat(rgb.blue) / 255, alpha: 1)
    }

    /// A dynamic colour that follows the trait collection's interface style.
    public convenience init(_ swatch: Swatch) {
        self.init { traits in
            UIColor(traits.userInterfaceStyle == .dark ? swatch.dark : swatch.light)
        }
    }
}
#elseif canImport(AppKit)
extension NSColor {
    public convenience init(_ rgb: RGB) {
        self.init(srgbRed: CGFloat(rgb.red) / 255, green: CGFloat(rgb.green) / 255, blue: CGFloat(rgb.blue) / 255, alpha: 1)
    }

    /// A dynamic colour that follows the appearance it is drawn in.
    public convenience init(_ swatch: Swatch) {
        self.init(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(isDark ? swatch.dark : swatch.light)
        }
    }
}
#endif

/// A theme's palette as SwiftUI colours: `theme.colors.ink`.
@dynamicMemberLookup
public struct ThemeColors: Hashable, Sendable {
    public let palette: ThemePalette

    public init(palette: ThemePalette) {
        self.palette = palette
    }

    public subscript(dynamicMember keyPath: KeyPath<ThemePalette, Swatch>) -> Color {
        Color(palette[keyPath: keyPath])
    }
}

extension Theme {
    /// The palette as SwiftUI colours.
    public var colors: ThemeColors { ThemeColors(palette: palette) }
}

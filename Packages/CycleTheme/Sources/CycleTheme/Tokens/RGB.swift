// Colour values as plain data, so tokens can be checked without a UI framework.
// SwiftUI bridging lives in `SwiftUI/ColorBridge.swift`.

/// An opaque sRGB colour with 8-bit channels, written as `0xRRGGBB`.
public struct RGB: Hashable, Sendable, CustomStringConvertible {
    public let red: UInt8
    public let green: UInt8
    public let blue: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// A colour from `0xRRGGBB`, the same digits as the design's `#RRGGBB`.
    public init(_ hex: UInt32) {
        precondition(hex <= 0xFFFFFF, "RGB takes 0xRRGGBB")
        self.init(red: UInt8((hex >> 16) & 0xFF), green: UInt8((hex >> 8) & 0xFF), blue: UInt8(hex & 0xFF))
    }

    public static let white = RGB(0xFFFFFF)

    /// `#RRGGBB` in upper case, as written in design.md.
    public var hex: String {
        "#" + [red, green, blue].map { byte in
            let digits = String(byte, radix: 16, uppercase: true)
            return digits.count == 1 ? "0" + digits : digits
        }.joined()
    }

    public var description: String { hex }
}

/// Light or dark appearance. The app follows the device setting (Req 11.6).
public enum Appearance: String, CaseIterable, Hashable, Sendable {
    case light
    case dark
}

/// One token's colour in each appearance.
///
/// Dark values are provisional: dark appearance is not designed yet (design.md,
/// "Not designed yet"). They were derived from the light tokens so that every
/// contrast rule still holds, and should be replaced once the design exists.
public struct Swatch: Hashable, Sendable {
    public let light: RGB
    public let dark: RGB

    public init(light: RGB, dark: RGB) {
        self.light = light
        self.dark = dark
    }

    /// The same colour in both appearances.
    public init(_ both: RGB) {
        self.init(light: both, dark: both)
    }

    public subscript(appearance: Appearance) -> RGB {
        switch appearance {
        case .light: light
        case .dark: dark
        }
    }
}

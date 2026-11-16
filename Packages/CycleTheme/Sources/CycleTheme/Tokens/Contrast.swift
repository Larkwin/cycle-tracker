import Foundation

/// WCAG 2.2 contrast (Req 11.7). Pure maths, so tests can check every token pair.
public enum Contrast {
    /// Minimum ratio for text, SC 1.4.3 (level AA, normal-size text).
    public static let minimumForText = 4.5
    /// Minimum ratio for the visual boundary of a control or a meaningful
    /// graphic, SC 1.4.11.
    public static let minimumForNonText = 3.0

    /// Relative luminance as WCAG defines it, from 0 (black) to 1 (white).
    public static func relativeLuminance(of colour: RGB) -> Double {
        func linear(_ channel: UInt8) -> Double {
            let c = Double(channel) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(colour.red) + 0.7152 * linear(colour.green) + 0.0722 * linear(colour.blue)
    }

    /// The contrast ratio of two colours, from 1 (identical) to 21 (black on
    /// white). Order does not matter.
    public static func ratio(_ a: RGB, _ b: RGB) -> Double {
        let la = relativeLuminance(of: a)
        let lb = relativeLuminance(of: b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }
}

import SwiftUI

/// A rounded shape with a separate elliptical radius at each corner, like CSS
/// `border-radius: a b c d / e f g h` given as fractions of the size. The
/// hero blob is two of these (design.md, "Shape and spacing").
///
/// As in CSS, when two radii on one side add up to more than that side, all
/// radii shrink by the same factor.
///
/// Public so the costume start-up animations can draw the hero blob and land
/// exactly on it (docs/costume-launch/README.md, section 4).
public struct OrganicBlobShape: Shape, Equatable {
    /// Horizontal radii as fractions of the width: top left, top right,
    /// bottom right, bottom left.
    public var horizontal: [CGFloat]
    /// Vertical radii as fractions of the height, in the same order.
    public var vertical: [CGFloat]

    public init(horizontal: [CGFloat], vertical: [CGFloat]) {
        precondition(horizontal.count == 4 && vertical.count == 4, "four corners")
        self.horizontal = horizontal
        self.vertical = vertical
    }

    /// The hero's `accent` shape: `58% 42% 52% 48% / 46% 54% 46% 54%`.
    public static let heroFront = OrganicBlobShape(horizontal: [0.58, 0.42, 0.52, 0.48], vertical: [0.46, 0.54, 0.46, 0.54])
    /// The hero's `soft` shape behind it: `46% 54% 41% 59% / 55% 43% 57% 45%`,
    /// drawn rotated −8°.
    public static let heroBack = OrganicBlobShape(horizontal: [0.46, 0.54, 0.41, 0.59], vertical: [0.55, 0.43, 0.57, 0.45])

    public func path(in rect: CGRect) -> Path {
        let width = rect.width
        let height = rect.height
        var rx = horizontal.map { $0 * width }
        var ry = vertical.map { $0 * height }
        let fit = min(1,
                      width / max(rx[0] + rx[1], .ulpOfOne), width / max(rx[3] + rx[2], .ulpOfOne),
                      height / max(ry[0] + ry[3], .ulpOfOne), height / max(ry[1] + ry[2], .ulpOfOne))
        rx = rx.map { $0 * fit }
        ry = ry.map { $0 * fit }

        // Each corner is a quarter ellipse drawn as one cubic curve.
        let k: CGFloat = 0.552_284_749_8
        let (minX, minY, maxX, maxY) = (rect.minX, rect.minY, rect.maxX, rect.maxY)
        var path = Path()
        path.move(to: CGPoint(x: minX + rx[0], y: minY))
        path.addLine(to: CGPoint(x: maxX - rx[1], y: minY))
        path.addCurve(to: CGPoint(x: maxX, y: minY + ry[1]),
                      control1: CGPoint(x: maxX - rx[1] + k * rx[1], y: minY),
                      control2: CGPoint(x: maxX, y: minY + ry[1] - k * ry[1]))
        path.addLine(to: CGPoint(x: maxX, y: maxY - ry[2]))
        path.addCurve(to: CGPoint(x: maxX - rx[2], y: maxY),
                      control1: CGPoint(x: maxX, y: maxY - ry[2] + k * ry[2]),
                      control2: CGPoint(x: maxX - rx[2] + k * rx[2], y: maxY))
        path.addLine(to: CGPoint(x: minX + rx[3], y: maxY))
        path.addCurve(to: CGPoint(x: minX, y: maxY - ry[3]),
                      control1: CGPoint(x: minX + rx[3] - k * rx[3], y: maxY),
                      control2: CGPoint(x: minX, y: maxY - ry[3] + k * ry[3]))
        path.addLine(to: CGPoint(x: minX, y: minY + ry[0]))
        path.addCurve(to: CGPoint(x: minX + rx[0], y: minY),
                      control1: CGPoint(x: minX, y: minY + ry[0] - k * ry[0]),
                      control2: CGPoint(x: minX + rx[0] - k * rx[0], y: minY))
        path.closeSubpath()
        return path
    }
}

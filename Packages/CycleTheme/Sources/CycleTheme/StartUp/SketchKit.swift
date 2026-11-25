import Foundation
import SwiftUI

// What every costume scene draws with (docs/costume-launch/README.md, section
// 3, "Drawing"): sketchy lines from the timeline in three pre-jittered copies,
// shown as copy `frame % 3`, drawn in with a trim, in a 390 × 844 design space
// scaled to fit the screen and centred. No gradients, blur, shadows or filters.

/// A number the timeline writes either as a number or as a string ("5").
public struct FlexibleNumber: Decodable, Hashable, Sendable {
    public let value: Double

    public init(_ value: Double) {
        self.value = value
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let number = try? container.decode(Double.self) {
            value = number
        } else if let text = try? container.decode(String.self), let number = Double(text) {
            value = number
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "not a number")
        }
    }
}

/// One stroke of a sketched line group.
public struct SketchStroke: Decodable, Sendable {
    public let d: String
    /// Overrides the group's width.
    public let strokeWidth: FlexibleNumber?
    public let transform: String?

    /// The stroke's path with its transform applied, parsed once.
    public var path: Path { SVGPathCache.shared.path(d, transform: transform) }
}

/// A group of sketched strokes in three pre-jittered copies.
public struct SketchGroup: Decodable, Sendable {
    public let strokeWidth: FlexibleNumber
    public let opacity: FlexibleNumber?
    public let variants: [[SketchStroke]]

    /// The copy to show on `frame`.
    public func strokes(frame: Int) -> [SketchStroke] {
        guard !variants.isEmpty else { return [] }
        return variants[((frame % variants.count) + variants.count) % variants.count]
    }
}

/// Parsed SVG paths, keyed by their data and transform, so nothing is parsed
/// twice: scenes and the dressing draw up to 12 times a second.
public final class SVGPathCache: @unchecked Sendable {
    public static let shared = SVGPathCache()

    private let lock = NSLock()
    private var paths: [String: Path] = [:]
    private var markups: [String: [Path]] = [:]

    /// The path for `data`, with `transform` applied. Malformed data, which
    /// the tests rule out for every bundled shape, gives an empty path.
    public func path(_ data: String, transform: String? = nil) -> Path {
        let key = transform.map { "\(data)|\($0)" } ?? data
        lock.lock()
        defer { lock.unlock() }
        if let path = paths[key] { return path }
        var path = (try? SVGPath.parse(data)) ?? Path()
        if let transform, let matrix = try? SVGTransform.parse(transform) { path = path.applying(matrix) }
        paths[key] = path
        return path
    }

    /// The paths for a run of SVG markup (`SVGMarkup`), one per element.
    public func markup(_ text: String) -> [Path] {
        lock.lock()
        defer { lock.unlock() }
        if let parts = markups[text] { return parts }
        let parts = (try? SVGMarkup.parse(text)) ?? []
        markups[text] = parts
        return parts
    }
}

/// The 390 × 844 design space, scaled to fit a screen and centred
/// (`min(width / 390, height / 844)`).
public struct DesignSpace: Sendable {
    public static let width: CGFloat = 390
    public static let height: CGFloat = 844

    public let screen: CGSize
    public let scale: CGFloat
    public let offset: CGPoint

    public init(screen: CGSize) {
        self.screen = screen
        scale = min(screen.width / Self.width, screen.height / Self.height)
        offset = CGPoint(x: (screen.width - Self.width * scale) / 2, y: (screen.height - Self.height * scale) / 2)
    }

    /// Design points to screen points.
    public var transform: CGAffineTransform {
        CGAffineTransform(scaleX: scale, y: scale).concatenating(CGAffineTransform(translationX: offset.x, y: offset.y))
    }

    public func point(_ point: CGPoint) -> CGPoint { point.applying(transform) }

    public func rect(_ rect: CGRect) -> CGRect { rect.applying(transform) }

    /// The whole screen in design points, which is wider or taller than the
    /// design space when the screen's shape differs.
    public var screenInDesign: CGRect {
        CGRect(x: -offset.x / scale, y: -offset.y / scale, width: screen.width / scale, height: screen.height / scale)
    }

    /// `path` in screen points, with points on the design space's edges moved
    /// out to the screen's: for lines that run to the edges (a floor, the
    /// perspective lines), so they still do on a wider or taller screen.
    public func pinnedToEdges(_ path: Path, tolerance: CGFloat = 1.5) -> Path {
        let transform = self.transform
        let screen = self.screen
        func map(_ p: CGPoint) -> CGPoint {
            var q = p.applying(transform)
            if p.x <= tolerance { q.x = min(q.x, 0) }
            if p.x >= Self.width - tolerance { q.x = max(q.x, screen.width) }
            if p.y <= tolerance { q.y = min(q.y, 0) }
            if p.y >= Self.height - tolerance { q.y = max(q.y, screen.height) }
            return q
        }
        var out = Path()
        path.forEach { element in
            switch element {
            case .move(let p): out.move(to: map(p))
            case .line(let p): out.addLine(to: map(p))
            case .quadCurve(let p, let c): out.addQuadCurve(to: map(p), control: c.applying(transform))
            case .curve(let p, let c1, let c2):
                out.addCurve(to: map(p), control1: c1.applying(transform), control2: c2.applying(transform))
            case .closeSubpath: out.closeSubpath()
            }
        }
        return out
    }
}

/// Per-component interpolation between two rects, for mapping a reference
/// rect onto a measured one: a value `v` of the reference, between `from` and
/// `to` there, lands as far between `onFrom` and `onTo`.
public enum RectMapping {
    public static func map(_ value: CGRect, from: CGRect, to: CGRect, onFrom: CGRect, onTo: CGRect) -> CGRect {
        func component(_ v: CGFloat, _ a: CGFloat, _ b: CGFloat, _ a2: CGFloat, _ b2: CGFloat) -> CGFloat {
            let span = b - a
            let t = abs(span) < 0.0001 ? 0 : (v - a) / span
            return a2 + t * (b2 - a2)
        }
        return CGRect(x: component(value.minX, from.minX, to.minX, onFrom.minX, onTo.minX),
                      y: component(value.minY, from.minY, to.minY, onFrom.minY, onTo.minY),
                      width: component(value.width, from.width, to.width, onFrom.width, onTo.width),
                      height: component(value.height, from.height, to.height, onFrom.height, onTo.height))
    }
}

extension GraphicsContext {
    /// Strokes `path` with round caps and joins.
    public func sketch(_ path: Path, color: Color, width: CGFloat) {
        stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }
}

extension Color {
    /// A timeline colour by name; magenta if it is missing, which the tests
    /// rule out.
    public init(_ colors: TimelineColors, _ name: String) {
        self.init(colors[name] ?? RGB(0xFF00FF))
    }
}

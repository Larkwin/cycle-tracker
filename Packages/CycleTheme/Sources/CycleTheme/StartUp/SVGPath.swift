import Foundation
import SwiftUI

// SVG path data, transforms and elements, for the shapes in the costume
// timelines (docs/costume-launch/<variant>/timeline.json, `shapes`). Only what
// those files use is supported:
// - path commands M L H V Q C S A Z, absolute and relative, with repeated
//   coordinates repeating the command (after M, they are lines), compact
//   numbers such as "-.5", "10-5", "1e-3" and "1.5.5", and arc flags written
//   together, as in "0 01";
// - transforms `translate(x [y])` and `rotate(a [cx cy])`, applied right to
//   left as SVG lists them;
// - `<path d>` and `<ellipse cx cy rx ry>` elements, each with an optional
//   `transform`.
// Coordinates are SVG's: y grows downwards, as in SwiftUI.

/// Why some SVG could not be read.
public enum SVGError: Error, Equatable {
    /// Path data must start with M or m.
    case expectedMove
    /// A number or flag was missing or malformed at this offset in the data.
    case expectedNumber(at: Int)
    case unknownCommand(Character)
    case unknownTransform(String)
    case unknownElement(String)
    case missingAttribute(String)
}

/// Parses SVG path data.
public enum SVGPath {
    /// The path the data describes. Throws `SVGError` for anything malformed.
    public static func parse(_ data: String) throws -> Path {
        var parser = PathParser(data)
        return try parser.parse()
    }
}

/// Parses an SVG `transform` attribute.
public enum SVGTransform {
    public static func parse(_ text: String) throws -> CGAffineTransform {
        var total = CGAffineTransform.identity
        let pattern = try NSRegularExpression(pattern: #"([A-Za-z]+)\s*\(([^)]*)\)"#)
        let range = NSRange(text.startIndex..., in: text)
        var consumed = text.startIndex
        for match in pattern.matches(in: text, range: range) {
            guard let nameRange = Range(match.range(at: 1), in: text),
                  let argumentsRange = Range(match.range(at: 2), in: text),
                  let whole = Range(match.range, in: text)
            else { continue }
            guard text[consumed..<whole.lowerBound].allSatisfy({ $0.isWhitespace || $0 == "," }) else {
                throw SVGError.unknownTransform(text)
            }
            consumed = whole.upperBound
            let name = String(text[nameRange])
            var scanner = Scanner(String(text[argumentsRange]))
            var numbers: [CGFloat] = []
            while let number = try scanner.optionalNumber() { numbers.append(number) }
            let transform: CGAffineTransform
            switch (name, numbers.count) {
            case ("translate", 1): transform = CGAffineTransform(translationX: numbers[0], y: 0)
            case ("translate", 2): transform = CGAffineTransform(translationX: numbers[0], y: numbers[1])
            case ("rotate", 1): transform = CGAffineTransform(rotationAngle: numbers[0] * .pi / 180)
            case ("rotate", 3):
                let (cx, cy) = (numbers[1], numbers[2])
                transform = CGAffineTransform(translationX: -cx, y: -cy)
                    .concatenating(CGAffineTransform(rotationAngle: numbers[0] * .pi / 180))
                    .concatenating(CGAffineTransform(translationX: cx, y: cy))
            default: throw SVGError.unknownTransform(name)
            }
            // "A B" applies B first, then A.
            total = transform.concatenating(total)
        }
        guard text[consumed...].allSatisfy({ $0.isWhitespace || $0 == "," }) else {
            throw SVGError.unknownTransform(text)
        }
        return total
    }
}

/// Parses a run of SVG `<path>` and `<ellipse>` elements.
public enum SVGMarkup {
    /// One path per element, in order, each with its transform applied.
    public static func parse(_ markup: String) throws -> [Path] {
        let elements = try NSRegularExpression(pattern: #"<\s*([A-Za-z]+)([^>]*?)/?>"#)
        let attributes = try NSRegularExpression(pattern: #"([A-Za-z-]+)\s*=\s*"([^"]*)""#)
        var paths: [Path] = []
        for match in elements.matches(in: markup, range: NSRange(markup.startIndex..., in: markup)) {
            guard let nameRange = Range(match.range(at: 1), in: markup),
                  let attributesRange = Range(match.range(at: 2), in: markup)
            else { continue }
            let text = String(markup[attributesRange])
            var values: [String: String] = [:]
            for attribute in attributes.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let key = Range(attribute.range(at: 1), in: text),
                      let value = Range(attribute.range(at: 2), in: text)
                else { continue }
                values[String(text[key])] = String(text[value])
            }
            func number(_ name: String) throws -> CGFloat {
                var scanner = Scanner(values[name] ?? "")
                guard let value = try scanner.optionalNumber() else { throw SVGError.missingAttribute(name) }
                return value
            }
            var path: Path
            switch String(markup[nameRange]) {
            case "path":
                guard let data = values["d"] else { throw SVGError.missingAttribute("d") }
                path = try SVGPath.parse(data)
            case "ellipse":
                let (cx, cy, rx, ry) = (try number("cx"), try number("cy"), try number("rx"), try number("ry"))
                path = Path(ellipseIn: CGRect(x: cx - rx, y: cy - ry, width: 2 * rx, height: 2 * ry))
            case let other:
                throw SVGError.unknownElement(other)
            }
            if let transform = values["transform"] {
                path = path.applying(try SVGTransform.parse(transform))
            }
            paths.append(path)
        }
        return paths
    }
}

// MARK: - Scanning

/// Reads numbers and flags from SVG text, skipping whitespace and commas.
private struct Scanner {
    private let bytes: [UInt8]
    private(set) var offset = 0

    init(_ text: String) {
        bytes = Array(text.utf8)
    }

    var isAtEnd: Bool {
        mutating get {
            skipSeparators()
            return offset >= bytes.count
        }
    }

    mutating func skipSeparators() {
        while offset < bytes.count, [0x20, 0x09, 0x0A, 0x0D, 0x2C].contains(bytes[offset]) { offset += 1 }
    }

    /// The next byte as a command letter, without consuming it.
    mutating func peekLetter() -> Character? {
        skipSeparators()
        guard offset < bytes.count else { return nil }
        let byte = bytes[offset]
        guard (0x41...0x5A).contains(byte) || (0x61...0x7A).contains(byte), byte != 0x65, byte != 0x45 else {
            return nil
        }
        return Character(UnicodeScalar(byte))
    }

    mutating func advance() {
        offset += 1
    }

    /// The next number, or nil when the next thing is not a number.
    mutating func optionalNumber() throws -> CGFloat? {
        skipSeparators()
        let start = offset
        var end = offset
        func digits() -> Bool {
            let from = end
            while end < bytes.count, (0x30...0x39).contains(bytes[end]) { end += 1 }
            return end > from
        }
        if end < bytes.count, bytes[end] == 0x2B || bytes[end] == 0x2D { end += 1 }
        var sawDigits = digits()
        if end < bytes.count, bytes[end] == 0x2E {
            end += 1
            sawDigits = digits() || sawDigits
        }
        guard sawDigits else {
            if end > start { throw SVGError.expectedNumber(at: start) }
            return nil
        }
        if end < bytes.count, bytes[end] == 0x65 || bytes[end] == 0x45 {
            var exponentEnd = end + 1
            if exponentEnd < bytes.count, bytes[exponentEnd] == 0x2B || bytes[exponentEnd] == 0x2D { exponentEnd += 1 }
            let mantissaEnd = end
            end = exponentEnd
            if !digits() { end = mantissaEnd }
        }
        offset = end
        guard let text = String(bytes: bytes[start..<end], encoding: .ascii), let value = Double(text) else {
            throw SVGError.expectedNumber(at: start)
        }
        return CGFloat(value)
    }

    mutating func number() throws -> CGFloat {
        guard let value = try optionalNumber() else { throw SVGError.expectedNumber(at: offset) }
        return value
    }

    /// An arc flag: a single 0 or 1, which may be written with no separator.
    mutating func flag() throws -> Bool {
        skipSeparators()
        guard offset < bytes.count, bytes[offset] == 0x30 || bytes[offset] == 0x31 else {
            throw SVGError.expectedNumber(at: offset)
        }
        defer { offset += 1 }
        return bytes[offset] == 0x31
    }
}

// MARK: - Path data

private struct PathParser {
    private var scanner: Scanner
    private var path = Path()
    private var current = CGPoint.zero
    private var subpathStart = CGPoint.zero
    /// The second control point of the last C or S, for S.
    private var lastCubicControl: CGPoint?

    init(_ data: String) {
        scanner = Scanner(data)
    }

    mutating func parse() throws -> Path {
        var command: Character?
        while !scanner.isAtEnd {
            if let letter = scanner.peekLetter() {
                scanner.advance()
                command = letter
            } else {
                // Repeated coordinates repeat the command; after a move they
                // are lines.
                switch command {
                case "M": command = "L"
                case "m": command = "l"
                case "Z", "z", nil: throw SVGError.expectedNumber(at: scanner.offset)
                default: break
                }
            }
            guard let command else { throw SVGError.expectedMove }
            if path.isEmpty, command != "M", command != "m" { throw SVGError.expectedMove }
            try perform(command)
        }
        if path.isEmpty { throw SVGError.expectedMove }
        return path
    }

    private mutating func point(relative: Bool) throws -> CGPoint {
        let x = try scanner.number()
        let y = try scanner.number()
        return relative ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
    }

    private mutating func perform(_ command: Character) throws {
        let relative = command.isLowercase
        var cubicControl: CGPoint?
        switch command {
        case "M", "m":
            current = try point(relative: relative)
            subpathStart = current
            path.move(to: current)
        case "L", "l":
            current = try point(relative: relative)
            path.addLine(to: current)
        case "H", "h":
            let x = try scanner.number()
            current = CGPoint(x: relative ? current.x + x : x, y: current.y)
            path.addLine(to: current)
        case "V", "v":
            let y = try scanner.number()
            current = CGPoint(x: current.x, y: relative ? current.y + y : y)
            path.addLine(to: current)
        case "Q", "q":
            let control = try point(relative: relative)
            let end = try point(relative: relative)
            path.addQuadCurve(to: end, control: control)
            current = end
        case "C", "c":
            let control1 = try point(relative: relative)
            let control2 = try point(relative: relative)
            let end = try point(relative: relative)
            path.addCurve(to: end, control1: control1, control2: control2)
            current = end
            cubicControl = control2
        case "S", "s":
            let control1 = lastCubicControl.map { CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y) } ?? current
            let control2 = try point(relative: relative)
            let end = try point(relative: relative)
            path.addCurve(to: end, control1: control1, control2: control2)
            current = end
            cubicControl = control2
        case "A", "a":
            let rx = try scanner.number()
            let ry = try scanner.number()
            let rotation = try scanner.number()
            let largeArc = try scanner.flag()
            let sweep = try scanner.flag()
            let end = try point(relative: relative)
            addArc(to: end, rx: rx, ry: ry, rotation: rotation, largeArc: largeArc, sweep: sweep)
            current = end
        case "Z", "z":
            path.closeSubpath()
            current = subpathStart
        default:
            throw SVGError.unknownCommand(command)
        }
        lastCubicControl = cubicControl
    }

    /// An elliptical arc from the current point, converted from SVG's endpoint
    /// form to its centre (SVG 1.1, appendix F.6.5) and drawn as cubic curves
    /// of at most 90° each.
    private mutating func addArc(to end: CGPoint, rx: CGFloat, ry: CGFloat, rotation: CGFloat,
                                 largeArc: Bool, sweep: Bool) {
        let start = current
        guard start != end else { return }
        var rx = abs(rx)
        var ry = abs(ry)
        guard rx > 0, ry > 0 else {
            path.addLine(to: end)
            return
        }
        let phi = rotation * .pi / 180
        let (cosPhi, sinPhi) = (cos(phi), sin(phi))
        let dx = (start.x - end.x) / 2
        let dy = (start.y - end.y) / 2
        let x1 = cosPhi * dx + sinPhi * dy
        let y1 = -sinPhi * dx + cosPhi * dy
        let lambda = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry)
        if lambda > 1 {
            rx *= sqrt(lambda)
            ry *= sqrt(lambda)
        }
        let numerator = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        let denominator = rx * rx * y1 * y1 + ry * ry * x1 * x1
        let coefficient = (largeArc == sweep ? -1 : 1) * sqrt(max(0, numerator / denominator))
        let cx1 = coefficient * rx * y1 / ry
        let cy1 = -coefficient * ry * x1 / rx
        let centre = CGPoint(x: cosPhi * cx1 - sinPhi * cy1 + (start.x + end.x) / 2,
                             y: sinPhi * cx1 + cosPhi * cy1 + (start.y + end.y) / 2)

        func angle(_ u: CGVector, _ v: CGVector) -> CGFloat {
            atan2(u.dx * v.dy - u.dy * v.dx, u.dx * v.dx + u.dy * v.dy)
        }
        let u = CGVector(dx: (x1 - cx1) / rx, dy: (y1 - cy1) / ry)
        let v = CGVector(dx: (-x1 - cx1) / rx, dy: (-y1 - cy1) / ry)
        let theta = angle(CGVector(dx: 1, dy: 0), u)
        var delta = angle(u, v)
        if !sweep, delta > 0 { delta -= 2 * .pi }
        if sweep, delta < 0 { delta += 2 * .pi }

        func map(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: centre.x + rx * x * cosPhi - ry * y * sinPhi,
                    y: centre.y + rx * x * sinPhi + ry * y * cosPhi)
        }
        let segments = max(1, Int((abs(delta) / (.pi / 2)).rounded(.up)))
        let step = delta / CGFloat(segments)
        let handle = 4 / 3 * tan(step / 4)
        for index in 0..<segments {
            let a1 = theta + CGFloat(index) * step
            let a2 = a1 + step
            let control1 = map(cos(a1) - handle * sin(a1), sin(a1) + handle * cos(a1))
            let control2 = map(cos(a2) + handle * sin(a2), sin(a2) - handle * cos(a2))
            let point = index == segments - 1 ? end : map(cos(a2), sin(a2))
            path.addCurve(to: point, control1: control1, control2: control2)
        }
    }
}

import SwiftUI
import XCTest
@testable import CycleTheme

/// SVG path data, transforms and the few elements the costume timelines use
/// (implementation plan, phase 3: M L H V Q C S A Z, absolute and relative,
/// plus `translate` and `rotate`, and `<ellipse>`).
final class SVGPathTests: XCTestCase {
    // MARK: Path data

    func testAbsoluteLinesAndClose() throws {
        let path = try SVGPath.parse("M10 20 L30 20 L30 40 Z")
        XCTAssertEqual(elements(path), [.move(10, 20), .line(30, 20), .line(30, 40), .close])
    }

    func testRelativeCommandsAndHorizontalAndVertical() throws {
        let path = try SVGPath.parse("m10 20 l20 0 v20 h-20 V20 H40 z")
        XCTAssertEqual(elements(path), [
            .move(10, 20), .line(30, 20), .line(30, 40), .line(10, 40), .line(10, 20), .line(40, 20), .close,
        ])
    }

    func testRepeatedCoordinatesRepeatTheCommandAndAMoveBecomesALine() throws {
        XCTAssertEqual(elements(try SVGPath.parse("M0 0 10 10 20 0")), [.move(0, 0), .line(10, 10), .line(20, 0)])
        XCTAssertEqual(elements(try SVGPath.parse("m1 1 2 2 l1 0 1 0")),
                       [.move(1, 1), .line(3, 3), .line(4, 3), .line(5, 3)])
    }

    func testCompactNumbers() throws {
        // "-.5", "10-5" (10 then -5), "1e-3", "1.5.5" (1.5 then .5) and commas.
        XCTAssertEqual(elements(try SVGPath.parse("M-.5,10-5 1e-3L1.5.5")),
                       [.move(-0.5, 10), .line(-5, 0.001), .line(1.5, 0.5)])
    }

    func testCurves() throws {
        XCTAssertEqual(elements(try SVGPath.parse("M0 0 Q10 0 10 10 q0 10 -10 10")), [
            .move(0, 0), .quad(10, 10, control: (10, 0)), .quad(0, 20, control: (10, 20)),
        ])
        XCTAssertEqual(elements(try SVGPath.parse("M0 0 C1 2 3 4 5 6 c1 1 2 2 3 3")), [
            .move(0, 0), .curve(5, 6, (1, 2), (3, 4)), .curve(8, 9, (6, 7), (7, 8)),
        ])
    }

    /// S reflects the previous curve's second control point, or uses the
    /// current point after anything that is not a C or S.
    func testSmoothCurvesReflectThePreviousControl() throws {
        XCTAssertEqual(elements(try SVGPath.parse("M0 0 C0 10 10 10 10 0 S20 -10 20 0")), [
            .move(0, 0), .curve(10, 0, (0, 10), (10, 10)), .curve(20, 0, (10, -10), (20, -10)),
        ])
        XCTAssertEqual(elements(try SVGPath.parse("M0 0 L5 5 s5 5 10 0")), [
            .move(0, 0), .line(5, 5), .curve(15, 5, (5, 5), (10, 10)),
        ])
    }

    func testArcsEndWhereTheySayAndBulgeTheWayTheFlagsSay() throws {
        // The iris hole: two half circles of radius 100 about (195, 430).
        let circle = try SVGPath.parse("M95 430 A100 100 0 1 0 295 430 A100 100 0 1 0 95 430 Z")
        assertRect(circle.boundingRect, CGRect(x: 95, y: 330, width: 200, height: 200))
        // A lower half circle (sweep 0 from left to right goes below in y-down).
        let lower = try SVGPath.parse("M0 0 A10 10 0 0 0 20 0")
        assertRect(lower.boundingRect, CGRect(x: 0, y: 0, width: 20, height: 10))
        let upper = try SVGPath.parse("M0 0 A10 10 0 0 1 20 0")
        assertRect(upper.boundingRect, CGRect(x: 0, y: -10, width: 20, height: 10))
        // Flags written together, and a relative arc.
        let flags = try SVGPath.parse("M0 0 a10 10 0 0020 0")
        assertRect(flags.boundingRect, CGRect(x: 0, y: 0, width: 20, height: 10))
        // A radius too small for the endpoints is scaled up to fit.
        let scaled = try SVGPath.parse("M0 0 A1 1 0 0 0 20 0")
        assertRect(scaled.boundingRect, CGRect(x: 0, y: 0, width: 20, height: 10))
        // The ring: most of a circle of radius 8.
        let ring = try SVGPath.parse("M8 0 A8 8 0 1 1 5.7 -5.7")
        XCTAssertEqual(ring.boundingRect.width, 16, accuracy: 0.05)
        XCTAssertEqual(ring.currentPoint?.x ?? 0, 5.7, accuracy: 0.001)
    }

    func testRotatedEllipticalArc() throws {
        // An ellipse rx 10, ry 5 rotated 90°: taller than it is wide.
        let path = try SVGPath.parse("M0 -10 A10 5 90 1 0 0 10 A10 5 90 1 0 0 -10 Z")
        assertRect(path.boundingRect, CGRect(x: -5, y: -10, width: 10, height: 20))
    }

    func testMalformedDataThrows() {
        XCTAssertThrowsError(try SVGPath.parse("L10 10"), "must start with a move")
        XCTAssertThrowsError(try SVGPath.parse("M10"), "missing a number")
        XCTAssertThrowsError(try SVGPath.parse("M0 0 X10 10"), "unknown command")
        XCTAssertThrowsError(try SVGPath.parse("M0 0 A10 10 0 2 0 20 0"), "flags are 0 or 1")
    }

    // MARK: Transforms

    func testTransforms() throws {
        XCTAssertEqual(try SVGTransform.parse("translate(328 756)"), CGAffineTransform(translationX: 328, y: 756))
        XCTAssertEqual(try SVGTransform.parse("translate(10)"), CGAffineTransform(translationX: 10, y: 0))
        let point = CGPoint(x: 10, y: 0)
        assertPoint(point.applying(try SVGTransform.parse("rotate(90)")), CGPoint(x: 0, y: 10))
        assertPoint(CGPoint(x: 112, y: 316).applying(try SVGTransform.parse("rotate(180 112 326)")),
                    CGPoint(x: 112, y: 336))
        // Applied right to left, as SVG lists them.
        assertPoint(point.applying(try SVGTransform.parse("translate(5,5) rotate(90)")), CGPoint(x: 5, y: 15))
        XCTAssertEqual(try SVGTransform.parse(""), .identity)
        XCTAssertThrowsError(try SVGTransform.parse("skewX(10)"))
    }

    // MARK: Elements

    func testPathAndEllipseElements() throws {
        let markup = """
            <path d="M0 0 L10 0"></path><ellipse cx="122" cy="338" rx="14" ry="17"></ellipse>\
            <ellipse cx="112.0" cy="316" rx="3.6" ry="10" transform="rotate(-12.0 112.0 326)"></ellipse>
            """
        let shapes = try SVGMarkup.parse(markup)
        XCTAssertEqual(shapes.count, 3)
        assertRect(shapes[1].boundingRect, CGRect(x: 108, y: 321, width: 28, height: 34))
        // The rotated finger leans left of its upright box.
        XCTAssertLessThan(shapes[2].boundingRect.minX, 112 - 3.6)
        XCTAssertThrowsError(try SVGMarkup.parse("<rect x=\"0\"></rect>"))
    }

    // MARK: Every shape in the timelines

    /// Every path string and every piece of markup in the three bundled
    /// timelines parses.
    func testEveryShapeInTheTimelinesParses() throws {
        var paths = 0
        var markup = 0
        for variant in CostumeVariant.allCases {
            let json = try JSONSerialization.jsonObject(with: CostumeTimelines.data(variant))
            for (where_, value) in strings(in: json, at: variant.rawValue) {
                if value.hasPrefix("<") {
                    XCTAssertNoThrow(try SVGMarkup.parse(value), where_)
                    markup += 1
                } else if value.range(of: #"^[Mm]\s*[-+.0-9][MmLlHhVvCcSsQqTtAaZz0-9\s,.eE+-]*$"#, options: .regularExpression) != nil {
                    XCTAssertNoThrow(try SVGPath.parse(value), where_)
                    paths += 1
                }
            }
        }
        XCTAssertGreaterThan(paths, 500)
        XCTAssertEqual(markup, 2)
    }

    // MARK: Helpers

    private func strings(in value: Any, at path: String) -> [(String, String)] {
        switch value {
        case let dict as [String: Any]: dict.flatMap { strings(in: $0.value, at: "\(path).\($0.key)") }
        case let array as [Any]: array.enumerated().flatMap { strings(in: $0.element, at: "\(path)[\($0.offset)]") }
        case let string as String: [(path, string)]
        default: []
        }
    }

    enum Element: Equatable {
        case move(CGFloat, CGFloat)
        case line(CGFloat, CGFloat)
        case quad(CGFloat, CGFloat, control: CGPoint)
        case curve(CGFloat, CGFloat, CGPoint, CGPoint)
        case close

        static func quad(_ x: CGFloat, _ y: CGFloat, control: (CGFloat, CGFloat)) -> Element {
            .quad(x, y, control: CGPoint(x: control.0, y: control.1))
        }

        static func curve(_ x: CGFloat, _ y: CGFloat, _ c1: (CGFloat, CGFloat), _ c2: (CGFloat, CGFloat)) -> Element {
            .curve(x, y, CGPoint(x: c1.0, y: c1.1), CGPoint(x: c2.0, y: c2.1))
        }

        static func == (lhs: Element, rhs: Element) -> Bool {
            func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 0.0001 }
            func near(_ a: CGPoint, _ b: CGPoint) -> Bool { near(a.x, b.x) && near(a.y, b.y) }
            switch (lhs, rhs) {
            case let (.move(a, b), .move(c, d)), let (.line(a, b), .line(c, d)): return near(a, c) && near(b, d)
            case let (.quad(a, b, p), .quad(c, d, q)): return near(a, c) && near(b, d) && near(p, q)
            case let (.curve(a, b, p1, p2), .curve(c, d, q1, q2)):
                return near(a, c) && near(b, d) && near(p1, q1) && near(p2, q2)
            case (.close, .close): return true
            default: return false
            }
        }
    }

    private func elements(_ path: Path) -> [Element] {
        var out: [Element] = []
        path.forEach { element in
            switch element {
            case .move(let p): out.append(.move(p.x, p.y))
            case .line(let p): out.append(.line(p.x, p.y))
            case .quadCurve(let p, let c): out.append(.quad(p.x, p.y, control: c))
            case .curve(let p, let c1, let c2): out.append(.curve(p.x, p.y, c1, c2))
            case .closeSubpath: out.append(.close)
            }
        }
        return out
    }

    private func assertRect(_ actual: CGRect, _ expected: CGRect, accuracy: CGFloat = 0.05,
                            file: StaticString = #filePath, line: UInt = #line) {
        for (a, e, name) in [(actual.minX, expected.minX, "minX"), (actual.minY, expected.minY, "minY"),
                             (actual.width, expected.width, "width"), (actual.height, expected.height, "height")] {
            XCTAssertEqual(a, e, accuracy: accuracy, "\(name) of \(actual)", file: file, line: line)
        }
    }

    private func assertPoint(_ actual: CGPoint, _ expected: CGPoint, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.x, expected.x, accuracy: 0.0001, "x of \(actual)", file: file, line: line)
        XCTAssertEqual(actual.y, expected.y, accuracy: 0.0001, "y of \(actual)", file: file, line: line)
    }
}

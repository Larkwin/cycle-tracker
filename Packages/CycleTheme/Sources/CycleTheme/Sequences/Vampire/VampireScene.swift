import Foundation
import SwiftUI

// The gothic vampire's scene tracks and shapes (docs/costume-launch/vampire/
// timeline.json), decoded once from the bundled copy. In this timeline a
// track holds its first value before it starts ("opacity 0 where that
// matters"); appearances have their own frames.

struct VampireScene: Decodable, Sendable {
    let lastFrame: Int
    let todayInteractiveFrame: Int
    let todayAppearFrame: Int
    let sceneRemovedFrame: Int
    let floorAppearFrame: Int
    let coffinAppearFrame: Int
    let seamGlowAppearFrame: Int
    let colors: TimelineColors
    let lineDrawOn: LineDrawOn
    let lid: Lid
    let flash1: Opacity
    let strike1: Opacity
    let flash2: Opacity
    let strike2: Opacity
    let burstBats: [Bat]
    let scatterBats: [Bat]
    let hero: HeroPop
    let backBlob: Opacity
    let heroText: TextFade
    let hangingBats: [VampireTimeline.HangingBat]
    let hangingBatMotion: [Swing]
    let perchFlight: PerchFlight
    let perch: Perch
    let cobweb: Cobweb
    let sounds: [String: [Int]]
    let haptics: [String: [Int]]
    let shapes: Shapes

    struct LineDrawOn: Decodable, Sendable {
        let progress: [Double]
        let groups: [String: Int]
    }

    struct Lid: Decodable, Sendable {
        let startFrame: Int
        let pivot: [Double]
        let transform: [Move]

        struct Move: Decodable, Sendable {
            let x: Double
            let y: Double
            let rotationDeg: Double
        }
    }

    struct Opacity: Decodable, Sendable {
        let startFrame: Int
        let opacity: [Double]
    }

    struct Bat: Decodable, Sendable {
        let startFrame: Int
        let wingPhase: Int
        let frames: [Flight]
    }

    struct Flight: Decodable, Sendable {
        let x: Double
        let y: Double
        let rotationDeg: Double?
        let scale: Double
    }

    struct HeroPop: Decodable, Sendable {
        let startFrame: Int
        let scale: [Double]
    }

    struct TextFade: Decodable, Sendable {
        let startFrame: Int
        let opacity: [Double]
        let offsetY: [Double]
    }

    struct Swing: Decodable, Sendable {
        let offsetY: Double
        let rotationDeg: Double
    }

    struct PerchFlight: Decodable, Sendable {
        let startFrame: Int
        let frames: [Flight]
    }

    struct Perch: Decodable, Sendable {
        let startFrame: Int
        let at: [Double]
        /// [x, y] per frame, about the feet.
        let scale: [[Double]]
    }

    struct Cobweb: Decodable, Sendable {
        let startFrame: Int
        let drawOn: [Double]
    }

    struct Shapes: Decodable, Sendable {
        let coffin: Coffin
        let floorLines: Lines
        let bat: BatShape
        let strike1: Strike
        let strike2: Strike
    }

    struct Coffin: Decodable, Sendable {
        let outline: [[Double]]
        let lid: [[Double]]
        let interior: [[Double]]
        let outlineSketch: [[String]]
        let lidSketch: [[String]]
        let trimSketch: [[String]]
        let handles: [[[Double]]]
        let plaque: String
        let plaqueEngraving: String
        let studs: [[Double]]
        let studRadius: Double
        let grain: [String]
        let pillow: String
        let tufts: [[Double]]
        let tuftRadius: Double
        let creases: [String]
        let lineWidths: [String: Double]
    }

    struct Lines: Decodable, Sendable {
        let stroke: String
        let width: Double
        let variants: [[String]]
    }

    struct BatShape: Decodable, Sendable {
        let wingsUp: String
        let wingsDown: String
        let head: String
        let eyes: [[Double]]
        let eyeRadius: Double
        let fill: String
        let outline: String
        let outlineWidth: Double
    }

    struct Strike: Decodable, Sendable {
        let variants: [[String]]
        let fill: String
        let edge: String
        let edgeWidth: Double
    }

    static let shared: VampireScene = {
        do {
            return try JSONDecoder().decode(VampireScene.self, from: CostumeTimelines.data(.vampire))
        } catch {
            preconditionFailure("Timelines/vampire.json: \(error)")
        }
    }()
}

/// A polygon from the timeline's points.
func polygon(_ points: [[Double]]) -> Path {
    var path = Path()
    for (index, point) in points.enumerated() where point.count == 2 {
        let p = CGPoint(x: point[0], y: point[1])
        if index == 0 { path.move(to: p) } else { path.addLine(to: p) }
    }
    path.closeSubpath()
    return path
}

/// A flying bat, centred on its body, in one of its two wing poses: wings,
/// head and glowing eyes. Its outline keeps its width at any scale.
struct FlyingBat {
    let shape: VampireScene.BatShape
    let colors: TimelineColors

    /// Wings up on even steps for phase 0, down for phase 1, alternating every
    /// frame (timeline.json, `wingFlap`).
    static func wingsUp(frame: Int, startFrame: Int, phase: Int) -> Bool {
        (frame - startFrame + phase) % 2 == 0
    }

    /// The bat's layers, placed by `transform` (scale, turn and position).
    func layers(wingsUp: Bool, transform: CGAffineTransform, outlineScale: CGFloat) -> [TodayDressingItem.Layer] {
        let fill = colors[shape.fill] ?? RGB(0x07050A)
        let outline = colors[shape.outline] ?? RGB(0xEFE6D8)
        let glow = colors["glow"] ?? RGB(0xFF2E4D)
        let wings = SVGPathCache.shared.path(wingsUp ? shape.wingsUp : shape.wingsDown).applying(transform)
        let head = SVGPathCache.shared.path(shape.head).applying(transform)
        var layers: [TodayDressingItem.Layer] = []
        for part in [wings, head] {
            layers.append(.init(path: part, paint: .fill(fill)))
            layers.append(.init(path: part, paint: .stroke(outline, width: shape.outlineWidth * outlineScale)))
        }
        for eye in shape.eyes where eye.count == 2 {
            let r = shape.eyeRadius
            let dot = Path(ellipseIn: CGRect(x: eye[0] - r, y: eye[1] - r, width: 2 * r, height: 2 * r))
            layers.append(.init(path: dot.applying(transform), paint: .fill(glow)))
        }
        return layers
    }
}

import Foundation
import SwiftUI

// The slasher's scene tracks and shapes (docs/costume-launch/slasher/
// timeline.json), decoded once from the bundled copy. In this timeline a track
// holds its first value before it starts; appearances have their own frames.

struct SlasherScene: Decodable, Sendable {
    let lastFrame: Int
    let todayInteractiveFrame: Int
    let todayAppearFrame: Int
    let shot12RemovedFrame: Int
    let colors: TimelineColors
    let shot1: Shot1
    let victim: Victim
    let knife: Knife
    let speedLines: SpeedLines
    let cutFlash: Opacity
    let drain: Drain
    let irisOut: IrisOut
    let dot: Dot
    let backBlob: Opacity
    let heroText: TextFade
    let dressing: Dressing
    let sounds: [String: [Int]]
    let haptics: [String: [Int]]
    let shapes: Shapes

    struct Shot1: Decodable, Sendable {
        let appearFrame: Int
        let drawOn: [Double]
        let drawOnStart: [String: Int]
        let rodY: Double
        let curtainTop: Double
        let ringX: [Double]
        let ringCentreY: Double
        let slide: Slide

        struct Slide: Decodable, Sendable {
            let startFrame: Int
            let scaleX: [Double]
        }
    }

    struct Victim: Decodable, Sendable {
        let appearFrame: Int
        let scaleStart: Int
        let scale: [Double]
        let scaleOrigin: [Double]
        let armsStart: Int
        let armsScaleY: [Double]
        let armsOrigin: [Double]
        let layers: [Layer]

        struct Layer: Decodable, Sendable {
            let opacity: Double
            let scaleAbout: [Double]?
            let scale: Double?
        }
    }

    struct Knife: Decodable, Sendable {
        let appearFrame: Int
        let startFrame: Int
        let pivot: [Double]
        let scale: Double
        let rotationDeg: [Double]
    }

    struct SpeedLines: Decodable, Sendable {
        /// Each set shows for one frame only.
        let frames: [String: [String]]
        let stroke: String
        let width: Double
    }

    struct Opacity: Decodable, Sendable {
        let startFrame: Int
        let opacity: [Double]
    }

    struct Drain: Decodable, Sendable {
        let appearFrame: Int
        let removedFrame: Int
        let centre: [Double]
        let push: Scale
        let streaks: Streaks
        let water: Spin
        let iris: Iris

        struct Scale: Decodable, Sendable {
            let startFrame: Int
            let scale: [Double]
        }

        struct Streaks: Decodable, Sendable {
            let startFrame: Int
            let rotationDeg: [Double]
            let scale: [Double]
        }

        struct Spin: Decodable, Sendable {
            let startFrame: Int
            let rotationDeg: [Double]
        }

        struct Iris: Decodable, Sendable {
            let startFrame: Int
            let scale: [Double]
            let holeRadiusAtScale1: Double
        }
    }

    struct IrisOut: Decodable, Sendable {
        let startFrame: Int
        let scale: [Double]
        let removedFrame: Int
    }

    struct Dot: Decodable, Sendable {
        let appearFrame: Int
        let pop: Pop
        let grow: Grow

        struct Pop: Decodable, Sendable {
            let startFrame: Int
            let scale: [Double]
        }

        struct Grow: Decodable, Sendable {
            let startFrame: Int
            let frames: [SlasherTimeline.Dot.Frame]
        }
    }

    struct TextFade: Decodable, Sendable {
        let startFrame: Int
        let opacity: [Double]
        let offsetY: [Double]
    }

    struct Dressing: Decodable, Sendable {
        let rod: Rod
        let rings: [SlasherTimeline.Ring]
        let ringMotion: [Swing]
        let spatter: [TimelineSpatter]
        let spatterScale: [Double]

        struct Rod: Decodable, Sendable {
            let y: Double
            let drawOnStart: Int
            let drawOn: [Double]
        }

        struct Swing: Decodable, Sendable {
            let offsetY: Double
            let rotationDeg: Double
        }
    }

    struct Shapes: Decodable, Sendable {
        let wallAboveRod: Tiles
        let subwayTiles: Tiles
        let curtain: Curtain
        let rod: TimelineStroke
        let ring: TimelineStroke
        let victim: VictimShape
        let knife: KnifeShape
        let drain: DrainShape
        let water: Lines
        let streaks: Ribbons
        let iris: IrisShape
    }

    struct Tiles: Decodable, Sendable {
        let fill: String
        let rect: [Double]
        let grout: [String]
        let groutColour: String
        let groutWidth: Double
    }

    struct Curtain: Decodable, Sendable {
        let fill: String
        let rect: [Double]
        let bands: [String]
        let bandFill: String
        let folds: [String]
        let foldColour: String
        let foldWidth: Double
    }

    struct VictimShape: Decodable, Sendable {
        let fill: String
        let body: String
        let arms: String
    }

    struct KnifeShape: Decodable, Sendable {
        let blade: String
        let bladeFill: String
        let bladeEdge: String
        let bladeEdgeWidth: Double
        let fuller: String
        let fullerStroke: String
        let fullerWidth: Double
        let handle: String
        let handleFill: String
        let handleEdge: String
        let handleEdgeWidth: Double
        let rivets: [[Double]]
        let rivetRadius: Double
        let rivetFill: String
    }

    struct DrainShape: Decodable, Sendable {
        let plate: Circle
        let rings: [Double]
        let ringStroke: String
        let ringWidth: Double
        let slots: [String]
        let slotStroke: String
        let slotWidth: Double
        let plughole: Plughole

        struct Circle: Decodable, Sendable {
            let cx: Double
            let cy: Double
            let r: Double
            let fill: String
        }

        struct Plughole: Decodable, Sendable {
            let r: Double
            let fill: String
        }
    }

    struct Lines: Decodable, Sendable {
        let paths: [String]
        let stroke: String
        let width: Double
    }

    struct Ribbons: Decodable, Sendable {
        let paths: [String]
        let fill: String
        let edge: String
        let edgeWidth: Double
    }

    struct IrisShape: Decodable, Sendable {
        let fill: String
        let edge: String
        let edgeWidth: Double
    }

    static let shared: SlasherScene = {
        do {
            return try JSONDecoder().decode(SlasherScene.self, from: CostumeTimelines.data(.slasher))
        } catch {
            preconditionFailure("Timelines/slasher.json: \(error)")
        }
    }()

    /// The pre-jittered copies of a line group (timeline.json, `lineBoil`:
    /// copy 0 is the path as given, copies 1 and 2 the same path shifted by a
    /// small fixed offset, up to 0.9 pt, rings 0.5 pt). The JSON gives only
    /// the limit, so these offsets are chosen within it.
    static func boil(_ frame: Int, ring: Bool = false) -> CGAffineTransform {
        let offsets: [CGPoint] = ring
            ? [.zero, CGPoint(x: 0.3, y: -0.3), CGPoint(x: -0.3, y: 0.4)]
            : [.zero, CGPoint(x: 0.6, y: -0.4), CGPoint(x: -0.5, y: 0.6)]
        let offset = offsets[((frame % 3) + 3) % 3]
        return CGAffineTransform(translationX: offset.x, y: offset.y)
    }
}

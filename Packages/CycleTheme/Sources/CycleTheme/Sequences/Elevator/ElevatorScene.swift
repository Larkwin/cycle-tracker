import Foundation
import SwiftUI

// The elevator's scene tracks and shapes (docs/costume-launch/elevator/
// timeline.json), decoded once from the bundled copy. Every value is the
// JSON's; the beat sheet is in elevator/README.md, section 2.

struct ElevatorScene: Decodable, Sendable {
    let lastFrame: Int
    let todayInteractiveFrame: Int
    let todayAppearFrame: Int
    let sceneRemovedFrame: Int
    let leftoversAppearFrame: Int
    let colors: TimelineColors
    let lineDrawOn: LineDrawOn
    let needle: Needle
    let lamp: Lamp
    let ding: Ding
    let shudder: Shudder
    let trickle: Trickle
    let pool: Pool
    let doors: Doors
    let bloodWallChurn: Churn
    let wave: Wave
    let drops: [Drop]
    let drain: ElevatorTimeline.Drain
    let backBlob: Fade
    let heroText: TextFade
    let shapes: Shapes

    struct LineDrawOn: Decodable, Sendable {
        let progress: [Double]
        /// The frame each group of lines starts drawing in.
        let groups: [String: Int]
    }

    struct Needle: Decodable, Sendable {
        let appearFrame: Int
        let startFrame: Int
        let pivot: [Double]
        let rotationDeg: [Double]
    }

    struct Lamp: Decodable, Sendable {
        let litFrame: Int
    }

    struct Ding: Decodable, Sendable {
        let startFrame: Int
        let scale: [Double]
        let rotationDeg: [Double]
        let soundMarksOffset: [[Double]]
    }

    struct Shudder: Decodable, Sendable {
        let startFrame: Int
        let offset: [[Double]]
    }

    struct Trickle: Decodable, Sendable {
        let startFrame: Int
        let removedFrame: Int
        let progress: [Double]
    }

    struct Pool: Decodable, Sendable {
        let startFrame: Int
        /// [x, y] per frame, about the pool's centre.
        let scale: [[Double]]
    }

    struct Doors: Decodable, Sendable {
        let startFrame: Int
        let openFraction: [Double]
    }

    struct Churn: Decodable, Sendable {
        /// Alternates every frame from frame 0.
        let offsets: [[Double]]
    }

    struct Wave: Decodable, Sendable {
        let startFrame: Int
        let origin: [Double]
        let scale: [Double]
    }

    struct Drop: Decodable, Sendable {
        let startFrame: Int
        let frames: [Frame]

        struct Frame: Decodable, Sendable {
            let x: Double
            let y: Double
            let rotationDeg: Double
            let scale: Double
        }
    }

    struct Fade: Decodable, Sendable {
        let startFrame: Int
        let opacity: [Double]
    }

    struct TextFade: Decodable, Sendable {
        let startFrame: Int
        let opacity: [Double]
        let offsetY: [Double]
    }

    struct Shapes: Decodable, Sendable {
        let elevator: ElevatorShapes
        let doorOpening: Box
        let bloodWallRipples: Ripples
        let doorLeaves: DoorLeaves
        let trickle: Stroke
        let pool: Stroke
        let ding: DingShapes
        let wave: WaveShapes
        let drop: Stroke
    }

    struct ElevatorShapes: Decodable, Sendable {
        let outerFrame: SketchGroup
        let innerFrame: SketchGroup
        let details: SketchGroup
        let perspective: SketchGroup
        let needle: Stroke
        let lampLit: LampLit
    }

    struct LampLit: Decodable, Sendable {
        let circle: Circle

        struct Circle: Decodable, Sendable {
            let cx: Double
            let cy: Double
            let r: Double
        }
    }

    struct Box: Decodable, Sendable {
        let x: Double
        let y: Double
        let w: Double
        let h: Double

        var rect: CGRect { CGRect(x: x, y: y, width: w, height: h) }
    }

    struct Ripples: Decodable, Sendable {
        let strokeWidth: Double
        let opacity: Double
        let paths: [String]
    }

    struct DoorLeaves: Decodable, Sendable {
        let left: Leaf
        let right: Leaf

        struct Leaf: Decodable, Sendable {
            let w: Double
            let h: Double
            let lines: SketchGroup
        }
    }

    struct Stroke: Decodable, Sendable {
        let d: String
        let strokeWidth: FlexibleNumber
    }

    struct DingShapes: Decodable, Sendable {
        let box: Box
        let soundMarks: SoundMarks

        struct SoundMarks: Decodable, Sendable {
            let d: String
            let strokeWidth: Double
        }
    }

    struct WaveShapes: Decodable, Sendable {
        let outlineVariants: [String]
        let outlineWidth: Double
        let innerLines: [InnerLine]

        struct InnerLine: Decodable, Sendable {
            let d: String
            let stroke: String
            let strokeWidth: Double
        }
    }

    static let shared: ElevatorScene = {
        do {
            return try JSONDecoder().decode(ElevatorScene.self, from: CostumeTimelines.data(.elevator))
        } catch {
            preconditionFailure("Timelines/elevator.json: \(error)")
        }
    }()
}

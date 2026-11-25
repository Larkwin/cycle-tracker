import Foundation
import SwiftUI

// The costume timelines (docs/costume-launch/<variant>/timeline.json), bundled
// as byte-identical copies in Timelines/ and decoded into typed values. Every
// value comes from the JSON, never from the reference HTML (implementation
// plan, "Ground rules"). Each track uses `startFrame` plus values: `values[i]`
// applies on frame `startFrame + i`, and the last value holds after the list
// ends.
//
// Only what the app reads so far is modelled: the frame counts, the colours
// and the Today dressing. The sequences add their own tracks (implementation
// plan, phase 5); decoding ignores the keys a model leaves out.

/// One costume variant, named as its docs folder is.
public enum CostumeVariant: String, CaseIterable, Hashable, Sendable {
    case elevator
    case vampire
    case slasher

    /// The variant whose theme this is, or nil for a neutral theme.
    public init?(themeID: ThemeID) {
        switch themeID {
        case .costumeElevator: self = .elevator
        case .costumeVampire: self = .vampire
        case .costumeSlasher: self = .slasher
        case .dusk, .lagoon, .moss, .saffron, .sky, .plum: return nil
        }
    }

    public var themeID: ThemeID {
        switch self {
        case .elevator: .costumeElevator
        case .vampire: .costumeVampire
        case .slasher: .costumeSlasher
        }
    }
}

/// The bundled timelines.
public enum CostumeTimelines {
    public static let elevator: ElevatorTimeline = decode(.elevator)
    public static let vampire: VampireTimeline = decode(.vampire)
    public static let slasher: SlasherTimeline = decode(.slasher)

    /// The bundled file, exactly as designed.
    public static func data(_ variant: CostumeVariant) throws -> Data {
        guard let url = Bundle.module.url(forResource: variant.rawValue, withExtension: "json",
                                          subdirectory: "Timelines")
        else { throw CocoaError(.fileNoSuchFile) }
        return try Data(contentsOf: url)
    }

    /// A bundled timeline. The tests decode every one, so a failure here is a
    /// build that shipped a broken resource.
    private static func decode<T: Decodable>(_ variant: CostumeVariant) -> T {
        do {
            return try JSONDecoder().decode(T.self, from: data(variant))
        } catch {
            preconditionFailure("Timelines/\(variant.rawValue).json: \(error)")
        }
    }
}

/// A timeline's named colours, from `#RRGGBB` strings.
public struct TimelineColors: Decodable, Sendable {
    private let values: [String: RGB]

    public init(from decoder: Decoder) throws {
        let strings = try decoder.singleValueContainer().decode([String: String].self)
        var values: [String: RGB] = [:]
        for (name, text) in strings {
            guard text.hasPrefix("#"), text.count == 7, let hex = UInt32(text.dropFirst(), radix: 16) else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                        debugDescription: "\(name) is not #RRGGBB: \(text)"))
            }
            values[name] = RGB(hex)
        }
        self.values = values
    }

    public subscript(name: String) -> RGB? { values[name] }
}

/// SVG path data in a timeline's `shapes`.
public struct TimelinePath: Decodable, Sendable {
    public let d: String
}

/// A stroked SVG path in a timeline's `shapes`.
public struct TimelineStroke: Decodable, Sendable {
    public let d: String
    public let width: Double
}

/// A dot of spatter, in reference points.
public struct TimelineSpatter: Decodable, Sendable {
    public let x: Double
    public let y: Double
    public let radius: Double
    public let startFrame: Int
}

// MARK: - The elevator

public struct ElevatorTimeline: Decodable, Sendable {
    public let fps: Int
    public let lastFrame: Int
    public let todayInteractiveFrame: Int
    public let colors: TimelineColors
    /// Hanging from the screen's top edge.
    public let topDrips: [Drip]
    /// Hanging from 4 pt below the tab bar's top edge.
    public let tabBarDrips: [Drip]
    /// Coming out from 13 pt above the hero's lower edge.
    public let heroDrips: [Drip]
    /// The first six sit round the hero, the last two above the tab bar.
    public let spatter: [TimelineSpatter]
    /// Each spatter dot's pop from its start frame.
    public let spatterScale: [Double]
    /// The dressing appears under the red on this frame.
    public let leftoversAppearFrame: Int
    /// The red layer draining into the hero. Its last frame is the hero blob
    /// in the reference.
    public let drain: Drain
    public let shapes: Shapes

    public struct Drain: Decodable, Sendable {
        public let startFrame: Int
        public let frames: [Frame]

        public struct Frame: Decodable, Sendable {
            public let x: Double
            public let y: Double
            public let w: Double
            public let h: Double
            /// `OrganicBlobShape` radii fractions.
            public let horizontal: [Double]
            public let vertical: [Double]

            public var rect: CGRect { CGRect(x: x, y: y, width: w, height: h) }
            public var shape: OrganicBlobShape {
                OrganicBlobShape(horizontal: horizontal.map { CGFloat($0) }, vertical: vertical.map { CGFloat($0) })
            }
        }
    }

    /// The Today hero's frame in the reference: the drain's last frame.
    public var referenceHero: CGRect {
        guard let last = drain.frames.last else { return .zero }
        return CGRect(x: last.x, y: last.y, width: last.w, height: last.h)
    }

    public struct Drip: Decodable, Sendable {
        /// The drip's centre, in reference points.
        public let x: Double
        public let width: Double
        /// From its anchor edge to the bottom of its bead.
        public let finalLength: Double
        public let startFrame: Int
        /// How far it is slid up, per frame; 0 at full length.
        public let offsetY: [Double]
    }

    public struct Shapes: Decodable, Sendable {
        /// The band along the screen's top edge.
        public let topBand: TimelinePath
        /// The band over the tab bar's top edge, in reference points (the tab
        /// bar is 16...374 × 756...820 in the reference).
        public let tabBarBand: TimelinePath
    }
}

/// A drip of blood (timeline.json, `shapes.drip`): a stem from 40 pt above its
/// anchor edge flaring into a bead, for a drip at `x` with width `w` and length
/// `L` measured from the anchor edge, which is y = 0 here. The bead is a circle
/// of radius 0.8 w centred at (x, L − 0.6 w).
public enum DripShape {
    public static func path(x: CGFloat, width w: CGFloat, length l: CGFloat) -> Path {
        let left = x - w / 2
        let right = x + w / 2
        let beadY = l - 0.6 * w
        var path = Path()
        path.move(to: CGPoint(x: left, y: -40))
        path.addLine(to: CGPoint(x: left, y: l - 1.6 * w))
        path.addCurve(to: CGPoint(x: x - 0.8 * w, y: beadY),
                      control1: CGPoint(x: left, y: l - 1.2 * w),
                      control2: CGPoint(x: x - 0.8 * w, y: l - 1.1 * w))
        path.addArc(center: CGPoint(x: x, y: beadY), radius: 0.8 * w,
                    startAngle: .degrees(180), endAngle: .degrees(0), clockwise: true)
        path.addCurve(to: CGPoint(x: right, y: l - 1.6 * w),
                      control1: CGPoint(x: x + 0.8 * w, y: l - 1.1 * w),
                      control2: CGPoint(x: right, y: l - 1.2 * w))
        path.addLine(to: CGPoint(x: right, y: -40))
        path.closeSubpath()
        return path
    }
}

// MARK: - The gothic vampire

public struct VampireTimeline: Decodable, Sendable {
    public let fps: Int
    public let lastFrame: Int
    public let todayInteractiveFrame: Int
    public let colors: TimelineColors
    /// Hanging from the screen's top edge, at reference x.
    public let hangingBats: [HangingBat]
    /// Sitting on the tab bar's top edge.
    public let perch: Perch
    public let shapes: Shapes

    public struct HangingBat: Decodable, Sendable {
        public let x: Double
        public let startFrame: Int
    }

    public struct Perch: Decodable, Sendable {
        /// The feet, in reference points: on the tab bar's top edge.
        public let at: [Double]
        public let startFrame: Int
    }

    public struct Shapes: Decodable, Sendable {
        public let bat: Bat
        public let hangingBat: HangingBatShape
        public let perchedBat: PerchedBatShape
        public let cobweb: Cobweb
    }

    /// The flying bat's styling, shared by every bat.
    public struct Bat: Decodable, Sendable {
        public let fill: String
        public let outline: String
        public let outlineWidth: Double
        public let eyeRadius: Double
    }

    /// Feet at (0, 0), hanging down.
    public struct HangingBatShape: Decodable, Sendable {
        public let body: String
        public let feet: String
        public let foldLines: String
        public let eyes: [[Double]]
    }

    /// Feet at (0, 0), sitting up.
    public struct PerchedBatShape: Decodable, Sendable {
        public let body: String
        public let foldLines: String
        public let eyes: [[Double]]
    }

    /// Anchored to the screen's top-right corner at (390, 0).
    public struct Cobweb: Decodable, Sendable {
        public let paths: [String]
        public let stroke: String
        public let width: Double
    }
}

// MARK: - The slasher

public struct SlasherTimeline: Decodable, Sendable {
    public let fps: Int
    public let lastFrame: Int
    public let todayInteractiveFrame: Int
    public let colors: TimelineColors
    /// The first shot: the curtain on its rod.
    public let shot1: Shot1
    /// The plughole that becomes the hero. Its last frame is the hero blob in
    /// the reference.
    public let dot: Dot
    public let dressing: Dressing
    public let shapes: Shapes

    public struct Shot1: Decodable, Sendable {
        public let rodY: Double
        /// Where the rings' centres hang, below the rod.
        public let ringCentreY: Double
    }

    public struct Dot: Decodable, Sendable {
        public let grow: Grow

        public struct Grow: Decodable, Sendable {
            public let frames: [Frame]
        }

        public struct Frame: Decodable, Sendable {
            public let cx: Double
            public let cy: Double
            public let w: Double
            public let h: Double
            /// `OrganicBlobShape` radii fractions.
            public let horizontal: [Double]
            public let vertical: [Double]

            public var rect: CGRect { CGRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h) }
            public var shape: OrganicBlobShape {
                OrganicBlobShape(horizontal: horizontal.map { CGFloat($0) }, vertical: vertical.map { CGFloat($0) })
            }
        }
    }

    /// The Today hero's frame in the reference: the dot's last frame.
    public var referenceHero: CGRect { dot.grow.frames.last?.rect ?? .zero }

    public struct Dressing: Decodable, Sendable {
        public let rod: Rod
        public let rings: [Ring]
        /// Round the hero, re-anchored to its frame.
        public let spatter: [TimelineSpatter]
    }

    /// Along the screen's top edge.
    public struct Rod: Decodable, Sendable {
        public let y: Double
    }

    public struct Ring: Decodable, Sendable {
        public let x: Double
        public let startFrame: Int
    }

    public struct Shapes: Decodable, Sendable {
        /// Ring-local, centred.
        public let ring: TimelineStroke
        public let rod: TimelineStroke
    }
}

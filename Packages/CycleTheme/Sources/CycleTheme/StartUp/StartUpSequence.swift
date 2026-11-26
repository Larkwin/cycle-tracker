import SwiftUI

// A costume variant's start-up animation (Req 11.10; docs/costume-launch/
// README.md, sections 3 and 4). One player plays any sequence (the app's
// StartUpPlayer.swift): it owns the clock, skipping, the Reduce Motion and
// VoiceOver paths and the once-per-launch flag. Each sequence provides only
// its frames: what to draw over Today, how the dressing and the hero look on
// each frame, and its cues.
//
// Frames, from 0 to `lastFrame`, are drawings on twos (`StartUpClock`):
// - before `todayAppearFrame`, Today is laid out but hidden, so its anchors
//   are measured from the first frame;
// - from `todayAppearFrame` it shows under the scene;
// - from `interactiveFrame` it takes taps and VoiceOver: at most frame 30 (2.5
//   s), 48 for the slasher (4 s, Req 11.10);
// - at `lastFrame` the dressing and hero are in their final static state,
//   which is the real view with no animation: `dressing(frame: lastFrame)` is
//   `TodayDressing.items(...)` and `hero(frame: lastFrame)` is nil or settled.

/// One variant's start-up animation.
public protocol StartUpSequence: Sendable {
    /// A stable name for the sequence. Two `StartUp` values are equal when
    /// their sequences' ids are.
    var id: String { get }
    /// The costume whose Today dressing this ends in; nil for none.
    var variant: CostumeVariant? { get }
    var lastFrame: Int { get }
    /// Today takes taps and VoiceOver from this frame.
    var interactiveFrame: Int { get }
    /// Today shows under the scene from this frame.
    var todayAppearFrame: Int { get }
    /// Sounds and haptics, by frame.
    var cues: [StartUpCue] { get }

    /// Draws everything over Today at `frame`, in a context the size of the
    /// screen. `anchors` is what Today measured; anything anchored waits for
    /// its anchor.
    func drawScene(frame: Int, context: inout GraphicsContext, size: CGSize, anchors: TodayDressingInput)

    /// Today's dressing at `frame`. By default, the variant's final state.
    func dressing(frame: Int, in input: TodayDressingInput) -> [TodayDressingItem]

    /// The hero at `frame`, for the handover. nil leaves it as it is.
    func hero(frame: Int) -> HeroOverride?
}

extension StartUpSequence {
    public func dressing(frame: Int, in input: TodayDressingInput) -> [TodayDressingItem] {
        variant.map { TodayDressing.items(for: $0, in: input) } ?? []
    }

    public func hero(frame: Int) -> HeroOverride? {
        nil
    }

    /// Where Today stands at `frame`.
    public func state(at frame: Int) -> StartUpFrameState {
        StartUpFrameState(todayVisible: frame >= todayAppearFrame, todayInteractive: frame >= interactiveFrame,
                          isLast: frame >= lastFrame)
    }
}

/// Today at one frame of a start-up animation.
public struct StartUpFrameState: Equatable, Sendable {
    /// Today shows under the scene.
    public let todayVisible: Bool
    /// Today takes taps and VoiceOver; a tap still finishes the animation.
    public let todayInteractive: Bool
    public let isLast: Bool

    /// Before Today is usable, the scene takes every tap, and a tap skips to
    /// the end.
    public var sceneCatchesTaps: Bool { !todayInteractive }
}

/// A theme's start-up animation, as a value `Theme` can hold and compare.
public struct StartUp: Hashable, Sendable {
    public let sequence: any StartUpSequence

    public init(_ sequence: some StartUpSequence) {
        self.sequence = sequence
    }

    public static func == (lhs: StartUp, rhs: StartUp) -> Bool {
        lhs.sequence.id == rhs.sequence.id
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(sequence.id)
    }
}

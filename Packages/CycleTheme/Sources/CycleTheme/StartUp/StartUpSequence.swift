// A costume variant's start-up animation (Req 11.10; docs/costume-launch/
// README.md, sections 3 and 4). One player plays any sequence; each variant
// provides its frames, cues and Today dressing.
//
// PLACEHOLDER: only the identity exists so far. The frame timing, cues,
// drawing and dressing requirements arrive with the shared player
// (implementation plan, phase 4).

/// One variant's start-up animation.
public protocol StartUpSequence: Sendable {
    /// A stable name for the sequence. Two `StartUp` values are equal when
    /// their sequences' ids are.
    var id: String { get }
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

/// A sound or haptic on a given frame of a start-up animation (README,
/// section 3, "Sound and haptics"). Sounds use the `.ambient` audio session,
/// so they respect the silent switch.
public struct StartUpCue: Hashable, Sendable {
    public enum Haptic: String, Hashable, Sendable {
        case light, heavy, rigid, soft
    }

    public enum Kind: Hashable, Sendable {
        /// A sound resource by name (`StartUpSounds`), from its start.
        case sound(String)
        case haptic(Haptic)
        /// A playing sound fades to silence by frame `silentBy`, over
        /// whatever time is left when the cue fires, so a hitch never makes
        /// it late.
        case fadeOut(String, silentBy: Int)
        /// A playing sound stops.
        case stop(String)
    }

    public let frame: Int
    public let kind: Kind

    public init(frame: Int, kind: Kind) {
        self.frame = frame
        self.kind = kind
    }

    /// The cues of every frame after `previous` up to and including `frame`,
    /// in order. Each frame crossed fires its cues once, so a hitch that skips
    /// frames never drops a cue. `previous` is nil before the first drawing.
    public static func due(_ cues: [StartUpCue], after previous: Int?, through frame: Int) -> [StartUpCue] {
        let from = (previous ?? -1) + 1
        guard frame >= from else { return [] }
        return cues.enumerated()
            .filter { (from...frame).contains($0.element.frame) }
            .sorted { ($0.element.frame, $0.offset) < ($1.element.frame, $1.offset) }
            .map(\.element)
    }
}

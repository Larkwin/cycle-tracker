/// A per-frame track from a timeline (timeline.json: `startFrame` plus
/// values). `values[i]` applies on frame `startFrame + i`; after the list ends
/// the last value holds, and before it starts the first one does. Values are
/// held, never tweened. Whether the thing a track moves is drawn yet is up to
/// the sequence's appear frames.
public struct Track<Value: Sendable>: Sendable {
    public let startFrame: Int
    public let values: [Value]

    public init(startFrame: Int, values: [Value]) {
        precondition(!values.isEmpty, "a track has at least one value")
        self.startFrame = startFrame
        self.values = values
    }

    /// The frame after which the value no longer changes.
    public var endFrame: Int { startFrame + values.count - 1 }

    public subscript(frame: Int) -> Value {
        values[min(max(frame - startFrame, 0), values.count - 1)]
    }
}

extension Track: Equatable where Value: Equatable {}

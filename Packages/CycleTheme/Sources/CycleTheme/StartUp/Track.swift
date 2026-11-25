/// A per-frame track from a timeline (timeline.json: `startFrame` plus
/// values). `values[i]` applies on frame `startFrame + i`, and after the list
/// ends the last value holds. Values are held, never tweened.
///
/// Before its start, the timeline says the element is hidden unless noted:
/// `value(at:)` is nil there. The subscript holds the first value instead, for
/// the noted cases where the element shows before it moves.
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

    /// The value at `frame`, or nil before the track starts (hidden).
    public func value(at frame: Int) -> Value? {
        frame < startFrame ? nil : self[frame]
    }

    public subscript(frame: Int) -> Value {
        values[min(max(frame - startFrame, 0), values.count - 1)]
    }
}

extension Track: Equatable where Value: Equatable {}

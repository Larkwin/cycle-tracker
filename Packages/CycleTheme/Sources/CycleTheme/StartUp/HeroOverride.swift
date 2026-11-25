import CoreGraphics

/// How the Today hero looks at one frame of a start-up animation, for the
/// handover from the scene to the real hero (implementation plan, "Hero
/// handover"). The overlay draws the red or the dot until it lands on the
/// measured hero; then the hero itself takes over, with the sequence's
/// per-frame radii and scale. The default value is the settled hero, so the
/// end state is the real view and nothing can jump.
public struct HeroOverride: Equatable, Sendable {
    /// The front blob's shape; nil is `OrganicBlobShape.heroFront`.
    public var front: OrganicBlobShape?
    /// The front blob's scale about its centre.
    public var frontScale: CGSize
    /// 0 while the scene draws the blob itself.
    public var frontOpacity: Double
    /// The back blob.
    public var backOpacity: Double
    /// The hero's text.
    public var contentOpacity: Double
    /// The hero's text, moved down while it rises in.
    public var contentOffsetY: CGFloat

    public init(front: OrganicBlobShape? = nil, frontScale: CGSize = CGSize(width: 1, height: 1),
                frontOpacity: Double = 1, backOpacity: Double = 1, contentOpacity: Double = 1,
                contentOffsetY: CGFloat = 0) {
        self.front = front
        self.frontScale = frontScale
        self.frontOpacity = frontOpacity
        self.backOpacity = backOpacity
        self.contentOpacity = contentOpacity
        self.contentOffsetY = contentOffsetY
    }

    /// The hero as it is without any start-up animation.
    public static let settled = HeroOverride()

    public var isSettled: Bool {
        (front == nil || front == .heroFront) && frontScale == CGSize(width: 1, height: 1)
            && frontOpacity == 1 && backOpacity == 1 && contentOpacity == 1 && contentOffsetY == 0
    }
}

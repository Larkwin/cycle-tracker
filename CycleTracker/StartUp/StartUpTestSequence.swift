#if DEBUG
import CycleTheme
import SwiftUI

/// A small start-up sequence for trying the player before the costumes'
/// own exist (implementation plan, phase 4). Two seconds:
/// - frames 0–5: a dark ground with a dot in the middle, growing;
/// - frame 6: Today shows under it and the ground fades;
/// - frames 6–17: the dot moves onto the measured hero and becomes its shape;
/// - frame 12: Today is usable;
/// - frame 18: the real hero takes over, jiggles and settles, and its text
///   comes in;
/// - frame 24: the end, which is the real view.
/// Cues: the elevator's ding at 3 (any bundled sound would do) and a light
/// haptic at 6.
struct StartUpTestSequence: StartUpSequence {
    let variant: CostumeVariant?

    var id: String { "test-\(variant?.rawValue ?? "none")" }
    let lastFrame = 24
    let interactiveFrame = 12
    let todayAppearFrame = 6
    let cues = [StartUpCue(frame: 3, kind: .sound("ding")), StartUpCue(frame: 6, kind: .haptic(.light))]

    /// The real hero takes over here.
    static let handoverFrame = 18
    private static let groundOpacity = Track(startFrame: 6, values: [1, 0.83, 0.67, 0.5, 0.33, 0.17, 0.0])
    private static let jiggle = Track(startFrame: 18, values: [1.04, 0.97, 1.02, 0.99, 1.01, 1.0])
    private static let backOpacity = Track(startFrame: 18, values: [0, 0.5, 1.0])
    private static let textOpacity = Track(startFrame: 19, values: [0, 0.6, 1.0])
    private static let textOffset = Track(startFrame: 19, values: [8, 3, 0.0])

    private var accent: Color {
        Color((variant?.themeID.theme ?? .default).palette.accent.light)
    }

    func drawScene(frame: Int, context: inout GraphicsContext, size: CGSize, anchors: TodayDressingInput) {
        let screen = CGRect(origin: .zero, size: size)
        context.fill(Path(screen.insetBy(dx: -12, dy: -12)),
                     with: .color(Color(RGB(0x1C1A17)).opacity(Self.groundOpacity[frame])))
        guard frame < Self.handoverFrame else { return }
        let start = CGRect(x: size.width / 2 - 30 - 6 * Double(min(frame, 5)), y: size.height / 2 - 30 - 6 * Double(min(frame, 5)),
                           width: 60 + 12 * Double(min(frame, 5)), height: 60 + 12 * Double(min(frame, 5)))
        guard frame > 5, let hero = anchors.hero else {
            context.fill(Path(ellipseIn: start), with: .color(accent))
            return
        }
        // Per component, from the dot to the hero, landing on it at 17.
        let p = min(1, Double(frame - 5) / 12)
        let rect = CGRect(x: start.minX + (hero.minX - start.minX) * p, y: start.minY + (hero.minY - start.minY) * p,
                          width: start.width + (hero.width - start.width) * p,
                          height: start.height + (hero.height - start.height) * p)
        context.fill(OrganicBlobShape.heroFront.path(in: rect), with: .color(accent))
    }

    func hero(frame: Int) -> HeroOverride? {
        if frame >= lastFrame { return nil }
        if frame < Self.handoverFrame {
            return HeroOverride(frontOpacity: 0, backOpacity: 0, contentOpacity: 0)
        }
        let scale = Self.jiggle[frame]
        return HeroOverride(frontScale: CGSize(width: scale, height: scale), backOpacity: Self.backOpacity[frame],
                            contentOpacity: frame < 19 ? 0 : Self.textOpacity[frame],
                            contentOffsetY: Self.textOffset[frame])
    }
}
#endif

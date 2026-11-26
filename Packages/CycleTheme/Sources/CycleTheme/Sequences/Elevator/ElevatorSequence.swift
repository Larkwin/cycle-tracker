import SwiftUI

/// The elevator's start-up animation (docs/costume-launch/elevator/README.md):
/// a sketchy elevator draws itself in on white paper and dings, blood trickles
/// down the seam, the doors open and a wave of blood rushes the screen, and
/// the red drains into the Today hero, leaving drips.
///
/// Layers, bottom to top (README section 3): Today and its dressing under the
/// scene; then the elevator line art, the blood wall behind the doors, the
/// doors, the trickle and the pool, "DING!", the wave and the drops, frames
/// 0–28; then the red layer, full screen at 28 and draining into the measured
/// hero until 38, where the hero itself takes over.
public struct ElevatorSequence: StartUpSequence {
    public init() {}

    public var id: String { "elevator" }
    public var variant: CostumeVariant? { .elevator }

    private var scene: ElevatorScene { ElevatorScene.shared }

    public var lastFrame: Int { scene.lastFrame }
    public var interactiveFrame: Int { scene.todayInteractiveFrame }
    public var todayAppearFrame: Int { scene.todayAppearFrame }

    /// The ding sound and a light haptic on the ding (README section 4,
    /// "Cues"; timeline.json `ding.sound`).
    public var cues: [StartUpCue] {
        [StartUpCue(frame: scene.ding.startFrame, kind: .sound("ding")),
         StartUpCue(frame: scene.ding.startFrame, kind: .haptic(.light))]
    }

    // MARK: Tracks

    /// How far a group of lines has drawn in, or nil before it starts.
    func drawOn(_ group: String, at frame: Int) -> Double? {
        guard let start = scene.lineDrawOn.groups[group] else { return nil }
        return Track(startFrame: start, values: scene.lineDrawOn.progress).value(at: frame)
    }

    /// The needle's angle, or nil before it appears.
    func needleRotation(at frame: Int) -> Double? {
        guard frame >= scene.needle.appearFrame else { return nil }
        return Track(startFrame: scene.needle.startFrame, values: scene.needle.rotationDeg)[frame]
    }

    func lampLit(at frame: Int) -> Bool { frame >= scene.lamp.litFrame }

    /// "DING!"'s scale and angle, or nil before the ding.
    func ding(at frame: Int) -> (scale: Double, rotation: Double, marks: CGPoint)? {
        let ding = scene.ding
        guard let scale = Track(startFrame: ding.startFrame, values: ding.scale).value(at: frame) else { return nil }
        let rotation = Track(startFrame: ding.startFrame, values: ding.rotationDeg)[frame]
        let marks = Track(startFrame: ding.startFrame, values: ding.soundMarksOffset)[frame]
        return (scale, rotation, CGPoint(x: marks[0], y: marks[1]))
    }

    /// The elevator's shake on the ding.
    func shudder(at frame: Int) -> CGPoint {
        guard let offset = Track(startFrame: scene.shudder.startFrame, values: scene.shudder.offset).value(at: frame)
        else { return .zero }
        return CGPoint(x: offset[0], y: offset[1])
    }

    /// How far the trickle has run, or nil when it isn't there.
    func trickleProgress(at frame: Int) -> Double? {
        guard frame < scene.trickle.removedFrame else { return nil }
        return Track(startFrame: scene.trickle.startFrame, values: scene.trickle.progress).value(at: frame)
    }

    /// The pool's scale, or nil before it spreads.
    func poolScale(at frame: Int) -> CGSize? {
        Track(startFrame: scene.pool.startFrame, values: scene.pool.scale).value(at: frame)
            .map { CGSize(width: $0[0], height: $0[1]) }
    }

    /// How far the doors have opened: closed until they start.
    func doorsOpen(at frame: Int) -> Double {
        Track(startFrame: scene.doors.startFrame, values: scene.doors.openFraction).value(at: frame) ?? 0
    }

    /// The blood wall behind the doors, once they start to open: frames 0–3
    /// are blank white, and the closed doors' edges would show a hairline of
    /// it.
    func bloodWallShows(at frame: Int) -> Bool { sceneShows(at: frame) && doorsOpen(at: frame) > 0 }

    /// The door leaves' left edges in design points, sliding apart. Closed,
    /// they overlap by 1 pt, as in the reference (the right leaf's origin is
    /// 195), so no seam shows.
    func doorLeafX(at frame: Int) -> (left: Double, right: Double) {
        let open = doorsOpen(at: frame)
        let opening = scene.shapes.doorOpening
        let leaves = scene.shapes.doorLeaves
        return (opening.x - open * leaves.left.w, opening.x + opening.w - leaves.right.w + open * leaves.right.w)
    }

    /// A line that runs to the design space's edges, in screen points: pinned
    /// to the screen's edges first, then shaken by `shake` design points, so a
    /// shaken end never comes loose from the edge on a wider screen.
    func edgeLine(_ path: Path, shake: CGPoint, space: DesignSpace) -> Path {
        space.pinnedToEdges(path)
            .applying(CGAffineTransform(translationX: shake.x * space.scale, y: shake.y * space.scale))
    }

    /// The wave's scale, or nil before it rises.
    func waveScale(at frame: Int) -> Double? {
        Track(startFrame: scene.wave.startFrame, values: scene.wave.scale).value(at: frame)
    }

    /// Each drop in flight at `frame`: its index and where it is.
    func drops(at frame: Int) -> [(index: Int, frame: ElevatorScene.Drop.Frame)] {
        scene.drops.enumerated().compactMap { index, drop in
            let step = frame - drop.startFrame
            guard step >= 0, step < drop.frames.count else { return nil }
            return (index, drop.frames[step])
        }
    }

    /// Whether the elevator scene (everything but the red layer) shows.
    func sceneShows(at frame: Int) -> Bool { frame < scene.sceneRemovedFrame }

    /// The red layer's frame in the reference, or nil when it isn't drawn by
    /// the scene: before it appears, and from the handover on.
    func drain(at frame: Int) -> ElevatorTimeline.Drain.Frame? {
        guard frame < handoverFrame else { return nil }
        let drain = scene.drain
        let step = frame - drain.startFrame
        guard step >= 0 else { return nil }
        return drain.frames[min(step, drain.frames.count - 1)]
    }

    /// The reference hero: the drain's last frame.
    var referenceHero: CGRect { scene.drain.frames.last?.rect ?? .zero }

    /// The first frame where the red layer is the hero's own frame: from here
    /// the hero draws it (frame 38).
    var handoverFrame: Int {
        let drain = scene.drain
        let index = drain.frames.firstIndex { $0.rect == referenceHero } ?? drain.frames.count - 1
        return drain.startFrame + index
    }

    // MARK: The hero

    public func hero(frame: Int) -> HeroOverride? {
        let back = Track(startFrame: scene.backBlob.startFrame, values: scene.backBlob.opacity).value(at: frame) ?? 0
        let text = Track(startFrame: scene.heroText.startFrame, values: scene.heroText.opacity).value(at: frame) ?? 0
        let offset = Track(startFrame: scene.heroText.startFrame, values: scene.heroText.offsetY)
            .value(at: frame) ?? scene.heroText.offsetY.first ?? 0
        guard frame >= handoverFrame else {
            return HeroOverride(frontOpacity: 0, backOpacity: back, contentOpacity: text, contentOffsetY: offset)
        }
        // From the handover the hero draws the drain's last frames: a jiggle
        // about its centre with the per-frame radii.
        let drain = scene.drain
        let step = min(frame - drain.startFrame, drain.frames.count - 1)
        let jiggle = drain.frames[step]
        let override = HeroOverride(front: jiggle.shape,
                                    frontScale: CGSize(width: jiggle.w / referenceHero.width,
                                                       height: jiggle.h / referenceHero.height),
                                    backOpacity: back, contentOpacity: text, contentOffsetY: offset)
        return override.isSettled ? nil : override
    }

    // MARK: The dressing

    public func dressing(frame: Int, in input: TodayDressingInput) -> [TodayDressingItem] {
        TodayDressing.items(for: .elevator, in: input, frame: frame)
    }

    // MARK: Drawing

    public func drawScene(frame: Int, context: inout GraphicsContext, size: CGSize, anchors: TodayDressingInput) {
        let space = DesignSpace(screen: size)
        let colors = scene.colors
        let ink = Color(colors, "ink")
        let blood = Color(colors, "blood")
        let paper = Color(colors, "paper")
        let screen = CGRect(origin: .zero, size: size)

        if sceneShows(at: frame) {
            context.fill(Path(screen), with: .color(paper))
            let shake = shudder(at: frame)
            let shaken = CGAffineTransform(translationX: shake.x, y: shake.y)

            // The elevator's line art, drawn in group by group; the floor and
            // perspective lines run to the screen's edges.
            let shapes = scene.shapes.elevator
            for (name, group) in [("outerFrame", shapes.outerFrame), ("innerFrame", shapes.innerFrame),
                                  ("details", shapes.details), ("perspective", shapes.perspective)] {
                guard let progress = drawOn(name, at: frame) else { continue }
                let opacity = group.opacity?.value ?? 1
                for stroke in group.strokes(frame: frame) {
                    let line = edgeLine(stroke.path, shake: shake, space: space).trimmedPath(from: 0, to: progress)
                    let width = (stroke.strokeWidth ?? group.strokeWidth).value * space.scale
                    context.sketch(line, color: ink.opacity(opacity), width: width)
                }
            }
            if let angle = needleRotation(at: frame) {
                let pivot = CGPoint(x: scene.needle.pivot[0], y: scene.needle.pivot[1])
                let turn = CGAffineTransform(translationX: -pivot.x, y: -pivot.y)
                    .concatenating(CGAffineTransform(rotationAngle: angle * .pi / 180))
                    .concatenating(CGAffineTransform(translationX: pivot.x, y: pivot.y))
                let needle = SVGPathCache.shared.path(shapes.needle.d)
                    .applying(turn.concatenating(shaken).concatenating(space.transform))
                context.sketch(needle, color: blood, width: shapes.needle.strokeWidth.value * space.scale)
            }
            if lampLit(at: frame) {
                let lamp = shapes.lampLit.circle
                let rect = CGRect(x: lamp.cx - lamp.r, y: lamp.cy - lamp.r, width: 2 * lamp.r, height: 2 * lamp.r)
                context.fill(Path(ellipseIn: rect).applying(shaken.concatenating(space.transform)), with: .color(blood))
            }

            // Behind the doors: the blood wall, churning every frame.
            let opening = Path(scene.shapes.doorOpening.rect).applying(shaken.concatenating(space.transform))
            context.drawLayer { layer in
                layer.clip(to: opening)
                if bloodWallShows(at: frame) {
                    layer.fill(opening, with: .color(blood))
                    let ripples = scene.shapes.bloodWallRipples
                    let churn = scene.bloodWallChurn.offsets[frame % scene.bloodWallChurn.offsets.count]
                    let place = CGAffineTransform(translationX: scene.shapes.doorOpening.x + churn[0],
                                                  y: scene.shapes.doorOpening.y + churn[1])
                    for data in ripples.paths {
                        let ripple = SVGPathCache.shared.path(data)
                            .applying(place.concatenating(shaken).concatenating(space.transform))
                        layer.sketch(ripple, color: Color(colors, "bloodShadow").opacity(ripples.opacity),
                                     width: ripples.strokeWidth * space.scale)
                    }
                }

                // The doors: paper leaves sliding apart inside the opening.
                let leaves = scene.shapes.doorLeaves
                let doorsDrawn = drawOn("doors", at: frame)
                let x = doorLeafX(at: frame)
                for (leaf, x) in [(leaves.left, x.left), (leaves.right, x.right)] {
                    let place = CGAffineTransform(translationX: x, y: scene.shapes.doorOpening.y)
                        .concatenating(shaken).concatenating(space.transform)
                    layer.fill(Path(CGRect(x: 0, y: 0, width: leaf.w, height: leaf.h)).applying(place),
                               with: .color(paper))
                    guard let progress = doorsDrawn else { continue }
                    for stroke in leaf.lines.strokes(frame: frame) {
                        let line = stroke.path.applying(place).trimmedPath(from: 0, to: progress)
                        layer.sketch(line, color: ink, width: (stroke.strokeWidth ?? leaf.lines.strokeWidth).value * space.scale)
                    }
                }
            }

            // The trickle down the seam, then the pool on the floor.
            if let progress = trickleProgress(at: frame) {
                let trickle = SVGPathCache.shared.path(scene.shapes.trickle.d)
                    .applying(shaken.concatenating(space.transform)).trimmedPath(from: 0, to: progress)
                context.sketch(trickle, color: blood, width: scene.shapes.trickle.strokeWidth.value * space.scale)
            }
            if let scale = poolScale(at: frame) {
                let base = SVGPathCache.shared.path(scene.shapes.pool.d)
                let centre = CGPoint(x: base.boundingRect.midX, y: base.boundingRect.midY)
                let grow = CGAffineTransform(translationX: -centre.x, y: -centre.y)
                    .concatenating(CGAffineTransform(scaleX: scale.width, y: scale.height))
                    .concatenating(CGAffineTransform(translationX: centre.x, y: centre.y))
                let pool = base.applying(grow.concatenating(shaken).concatenating(space.transform))
                context.fill(pool, with: .color(blood))
                context.sketch(pool, color: ink, width: scene.shapes.pool.strokeWidth.value * space.scale)
            }

            // "DING!", popping about 30 % / 60 % of its box.
            if let ding = ding(at: frame), ding.scale > 0 {
                let box = scene.shapes.ding.box
                let origin = CGPoint(x: box.w * 0.3, y: box.h * 0.6)
                let pop = CGAffineTransform(translationX: -origin.x, y: -origin.y)
                    .concatenating(CGAffineTransform(scaleX: ding.scale, y: ding.scale))
                    .concatenating(CGAffineTransform(rotationAngle: ding.rotation * .pi / 180))
                    .concatenating(CGAffineTransform(translationX: origin.x + box.x, y: origin.y + box.y))
                    .concatenating(space.transform)
                let marks = SVGPathCache.shared.path(scene.shapes.ding.soundMarks.d)
                    .applying(CGAffineTransform(translationX: ding.marks.x, y: ding.marks.y).concatenating(pop))
                context.sketch(marks, color: ink, width: scene.shapes.ding.soundMarks.strokeWidth * space.scale)
                context.fill(SVGPathCache.shared.path(DingLettering.path).applying(pop), with: .color(ink))
            }

            // The wave rushing the camera, then the drops flying off it. Each
            // is scaled before it is stroked, so outlines keep their width.
            if let scale = waveScale(at: frame) {
                let wave = scene.shapes.wave
                let origin = CGPoint(x: scene.wave.origin[0], y: scene.wave.origin[1])
                let grow = CGAffineTransform(translationX: -origin.x, y: -origin.y)
                    .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                    .concatenating(CGAffineTransform(translationX: origin.x, y: origin.y))
                    .concatenating(space.transform)
                let outline = SVGPathCache.shared.path(wave.outlineVariants[frame % wave.outlineVariants.count])
                    .applying(grow)
                context.fill(outline, with: .color(blood))
                for line in wave.innerLines {
                    context.sketch(SVGPathCache.shared.path(line.d).applying(grow), color: Color(colors, line.stroke),
                                   width: line.strokeWidth * space.scale)
                }
                context.sketch(outline, color: ink, width: wave.outlineWidth * space.scale)
            }
            let drop = SVGPathCache.shared.path(scene.shapes.drop.d)
            for (_, flight) in drops(at: frame) {
                let place = CGAffineTransform(scaleX: flight.scale, y: flight.scale)
                    .concatenating(CGAffineTransform(rotationAngle: flight.rotationDeg * .pi / 180))
                    .concatenating(CGAffineTransform(translationX: flight.x, y: flight.y))
                    .concatenating(space.transform)
                let shape = drop.applying(place)
                context.fill(shape, with: .color(blood))
                context.sketch(shape, color: ink, width: scene.shapes.drop.strokeWidth.value * space.scale)
            }
        }

        // The red layer: the whole screen grown by 12 pt, draining into the
        // measured hero, component by component. Until the hero is measured
        // it stays full screen.
        if let drain = drain(at: frame) {
            let grown = screen.insetBy(dx: -12, dy: -12)
            var rect = grown
            if let hero = anchors.hero, let first = scene.drain.frames.first {
                rect = RectMapping.map(drain.rect, from: first.rect, to: referenceHero, onFrom: grown, onTo: hero)
            }
            context.fill(drain.shape.path(in: rect), with: .color(blood))
        }
    }
}

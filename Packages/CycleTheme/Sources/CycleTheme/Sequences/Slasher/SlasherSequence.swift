import SwiftUI

/// The slasher's start-up animation (docs/costume-launch/slasher/README.md),
/// in the greys of an old film: a shower curtain sketches in and slides aside
/// onto subway tiles and a shadow raising its hands, a knife swings down, a
/// pale flash cuts to the drain, the camera pushes in as dark streaks swirl
/// down, an iris closes on the plughole and opens again on Today, and the
/// plughole grows into the hero.
///
/// Layers, bottom to top (README section 3): Today and its dressing; the drain
/// shot (frames 20–45), pushed in, with the iris over it; shots 1 and 2 until
/// frame 20; the cut flash; the iris opening out (46–51); the dot that
/// becomes the hero.
public struct SlasherSequence: StartUpSequence {
    public init() {}

    public var id: String { "slasher" }
    public var variant: CostumeVariant? { .slasher }

    private var scene: SlasherScene { SlasherScene.shared }

    public var lastFrame: Int { scene.lastFrame }
    public var interactiveFrame: Int { scene.todayInteractiveFrame }
    public var todayAppearFrame: Int { scene.todayAppearFrame }

    /// The ring scrape, the knife's swish, a string stab and the drain's
    /// gurgle, with light, rigid and soft haptics (timeline.json). The gurgle
    /// fades over the drain's last second and stops as the drain is removed,
    /// "fades out by 46" (README section 4): the timeline gives the end, the
    /// one-second fade is this port's choice.
    public var cues: [StartUpCue] {
        let gurgleEnd = scene.drain.removedFrame
        let sounds = scene.sounds.flatMap { name, frames in frames.map { StartUpCue(frame: $0, kind: .sound(name)) } }
            + [StartUpCue(frame: gurgleEnd - 12, kind: .fadeOut("drainGurgle", silentBy: gurgleEnd)),
               StartUpCue(frame: gurgleEnd, kind: .stop("drainGurgle"))]
        let haptics = scene.haptics.flatMap { name, frames in
            frames.compactMap { frame in StartUpCue.Haptic(rawValue: name).map { StartUpCue(frame: frame, kind: .haptic($0)) } }
        }
        func order(_ cue: StartUpCue) -> (Int, Int, String) {
            switch cue.kind {
            case .sound(let name), .fadeOut(let name, _), .stop(let name): (cue.frame, 0, name)
            case .haptic(let haptic): (cue.frame, 1, haptic.rawValue)
            }
        }
        return (sounds + haptics).sorted { order($0) < order($1) }
    }

    // MARK: Tracks

    /// Shots 1 and 2: the curtain, the shadow and the knife.
    func shot12Shows(at frame: Int) -> Bool { frame >= scene.shot1.appearFrame && frame < scene.shot12RemovedFrame }

    /// How far a shot-1 line group has drawn in, or nil before it starts.
    func drawOn(_ group: String, at frame: Int) -> Double? {
        guard let start = scene.shot1.drawOnStart[group], frame >= start else { return nil }
        return Track(startFrame: start, values: scene.shot1.drawOn)[frame]
    }

    /// The curtain's width as it bunches to the left.
    func curtainScale(at frame: Int) -> Double {
        Track(startFrame: scene.shot1.slide.startFrame, values: scene.shot1.slide.scaleX)[frame]
    }

    func victimShows(at frame: Int) -> Bool { shot12Shows(at: frame) && frame >= scene.victim.appearFrame }

    func victimScale(at frame: Int) -> Double {
        Track(startFrame: scene.victim.scaleStart, values: scene.victim.scale)[frame]
    }

    func armsScaleY(at frame: Int) -> Double {
        Track(startFrame: scene.victim.armsStart, values: scene.victim.armsScaleY)[frame]
    }

    /// The knife's angle, or nil before it appears.
    func knifeRotation(at frame: Int) -> Double? {
        guard shot12Shows(at: frame), frame >= scene.knife.appearFrame else { return nil }
        return Track(startFrame: scene.knife.startFrame, values: scene.knife.rotationDeg)[frame]
    }

    /// The speed lines shown on `frame`: each set for one frame only.
    func speedLines(at frame: Int) -> [String] { scene.speedLines.frames["\(frame)"] ?? [] }

    func cutFlash(at frame: Int) -> Double { Track(startFrame: scene.cutFlash.startFrame, values: scene.cutFlash.opacity)[frame] }

    func drainShows(at frame: Int) -> Bool { frame >= scene.drain.appearFrame && frame < scene.drain.removedFrame }

    func push(at frame: Int) -> Double { Track(startFrame: scene.drain.push.startFrame, values: scene.drain.push.scale)[frame] }

    func streaks(at frame: Int) -> (rotation: Double, scale: Double) {
        let streaks = scene.drain.streaks
        return (Track(startFrame: streaks.startFrame, values: streaks.rotationDeg)[frame],
                Track(startFrame: streaks.startFrame, values: streaks.scale)[frame])
    }

    func waterRotation(at frame: Int) -> Double {
        Track(startFrame: scene.drain.water.startFrame, values: scene.drain.water.rotationDeg)[frame]
    }

    /// The iris's scale while it closes on the plughole, or nil when it isn't
    /// drawn. The iris opens out again over Today from 46.
    func iris(at frame: Int) -> Double? {
        let iris = scene.drain.iris
        if frame >= iris.startFrame, frame < scene.drain.removedFrame { return Track(startFrame: iris.startFrame, values: iris.scale)[frame] }
        let out = scene.irisOut
        if frame >= out.startFrame, frame < out.removedFrame { return Track(startFrame: out.startFrame, values: out.scale)[frame] }
        return nil
    }

    /// The dot's frame in the reference, or nil when the scene doesn't draw
    /// it: before it appears, and from the handover on.
    func dot(at frame: Int) -> SlasherTimeline.Dot.Frame? {
        let dot = scene.dot
        guard frame >= dot.appearFrame, frame < handoverFrame, let first = dot.grow.frames.first else { return nil }
        if frame < dot.grow.startFrame {
            let pop = Track(startFrame: dot.pop.startFrame, values: dot.pop.scale)[frame]
            return SlasherTimeline.Dot.Frame(cx: first.cx, cy: first.cy, w: first.w * pop, h: first.h * pop,
                                             horizontal: first.horizontal, vertical: first.vertical)
        }
        return dot.grow.frames[min(frame - dot.grow.startFrame, dot.grow.frames.count - 1)]
    }

    var referenceHero: CGRect { scene.dot.grow.frames.last?.rect ?? .zero }

    /// The first frame where the dot is the hero's own frame: from here the
    /// hero draws it (frame 55).
    var handoverFrame: Int {
        let grow = scene.dot.grow
        let index = grow.frames.firstIndex { $0.rect == referenceHero } ?? grow.frames.count - 1
        return grow.startFrame + index
    }

    // MARK: The hero

    public func hero(frame: Int) -> HeroOverride? {
        let back = Track(startFrame: scene.backBlob.startFrame, values: scene.backBlob.opacity)[frame]
        let text = Track(startFrame: scene.heroText.startFrame, values: scene.heroText.opacity)[frame]
        let offset = Track(startFrame: scene.heroText.startFrame, values: scene.heroText.offsetY)[frame]
        guard frame >= handoverFrame else {
            return HeroOverride(frontOpacity: 0, backOpacity: back, contentOpacity: text, contentOffsetY: offset)
        }
        let grow = scene.dot.grow
        let jiggle = grow.frames[min(frame - grow.startFrame, grow.frames.count - 1)]
        let override = HeroOverride(front: jiggle.shape,
                                    frontScale: CGSize(width: jiggle.w / referenceHero.width,
                                                       height: jiggle.h / referenceHero.height),
                                    backOpacity: back, contentOpacity: text, contentOffsetY: offset)
        return override.isSettled ? nil : override
    }

    // MARK: The dressing

    public func dressing(frame: Int, in input: TodayDressingInput) -> [TodayDressingItem] {
        TodayDressing.items(for: .slasher, in: input, frame: frame)
    }

    // MARK: Drawing

    public func drawScene(frame: Int, context: inout GraphicsContext, size: CGSize, anchors: TodayDressingInput) {
        let space = DesignSpace(screen: size)
        let colors = scene.colors
        let screen = CGRect(origin: .zero, size: size)

        if frame < scene.shot12RemovedFrame {
            // Blank paper, then the wall, the tiles and the curtain.
            context.fill(Path(screen), with: .color(Color(colors, "paper")))
            if shot12Shows(at: frame) { drawShots12(frame: frame, context: &context, space: space) }
        }
        if drainShows(at: frame) { drawDrain(frame: frame, context: &context, space: space) }
        let flash = cutFlash(at: frame)
        if flash > 0 { context.fill(Path(screen), with: .color(Color(colors, "flash").opacity(flash))) }

        // The iris: a dark screen with a round hole on the plughole, not
        // pushed. It closes on the drain and opens out again over Today.
        if let scale = iris(at: frame) {
            let centre = space.point(CGPoint(x: scene.drain.centre[0], y: scene.drain.centre[1]))
            let radius = scene.drain.iris.holeRadiusAtScale1 * scale * space.scale
            let hole = Path(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius, width: 2 * radius, height: 2 * radius))
            var dark = Path(screen.insetBy(dx: -12, dy: -12))
            dark.addPath(hole)
            context.fill(dark, with: .color(Color(colors, scene.shapes.iris.fill)), style: FillStyle(eoFill: true))
            context.stroke(hole, with: .color(Color(colors, scene.shapes.iris.edge)),
                           lineWidth: scene.shapes.iris.edgeWidth * space.scale)
        }

        // The plughole that becomes the dot, then grows onto the measured hero.
        if let dot = dot(at: frame), let rect = dotRect(at: frame, space: space, hero: anchors.hero) {
            context.fill(dot.shape.path(in: rect), with: .color(Color(colors, "hero")))
        }
    }

    /// Where the dot is on screen: popping on the plughole, then growing onto
    /// the measured hero. Only the growth is mapped onto the hero: mapping the
    /// pop would extrapolate each edge towards it and pull the dot off the
    /// iris's hole.
    func dotRect(at frame: Int, space: DesignSpace, hero: CGRect?) -> CGRect? {
        guard let dot = dot(at: frame), let first = scene.dot.grow.frames.first else { return nil }
        let start = space.rect(first.rect)
        guard frame >= scene.dot.grow.startFrame else {
            let pop = dot.w / first.w
            return start.insetBy(dx: start.width * (1 - pop) / 2, dy: start.height * (1 - pop) / 2)
        }
        guard let hero else { return space.rect(dot.rect) }
        return RectMapping.map(dot.rect, from: first.rect, to: referenceHero, onFrom: start, onTo: hero)
    }

    /// One layer of the shadow's figure in design points: its body and its
    /// raised arms, wobbling and shrinking back. Each part is filled on its
    /// own: merged into one path, the head and neck wind opposite ways and
    /// cancel out under the chin.
    func victimShapes(at frame: Int, layer: SlasherScene.Victim.Layer) -> [Path] {
        let victim = scene.victim
        let scale = victimScale(at: frame)
        let origin = CGPoint(x: victim.scaleOrigin[0], y: victim.scaleOrigin[1])
        let whole = CGAffineTransform(translationX: -origin.x, y: -origin.y)
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: origin.x, y: origin.y))
        let shoulders = CGPoint(x: victim.armsOrigin[0], y: victim.armsOrigin[1])
        let raise = CGAffineTransform(translationX: -shoulders.x, y: -shoulders.y)
            .concatenating(CGAffineTransform(scaleX: 1, y: armsScaleY(at: frame)))
            .concatenating(CGAffineTransform(translationX: shoulders.x, y: shoulders.y))
        var extra = CGAffineTransform.identity
        if let about = layer.scaleAbout, let by = layer.scale {
            extra = CGAffineTransform(translationX: -about[0], y: -about[1])
                .concatenating(CGAffineTransform(scaleX: by, y: by))
                .concatenating(CGAffineTransform(translationX: about[0], y: about[1]))
        }
        let place = SlasherScene.boil(frame).concatenating(extra).concatenating(whole)
        let body = SVGPathCache.shared.markup(scene.shapes.victim.body).map { $0.applying(place) }
        let arms = SVGPathCache.shared.markup(scene.shapes.victim.arms).map { $0.applying(raise.concatenating(place)) }
        return body + arms
    }

    private func drawShots12(frame: Int, context: inout GraphicsContext, space: DesignSpace) {
        let colors = scene.colors
        let shapes = scene.shapes
        let design = space.transform
        let s = space.scale
        let wide = space.screenInDesign
        let boil = SlasherScene.boil(frame)

        // The tiled wall above the rod and the subway tiles, to the screen's
        // edges on a wider screen.
        for tiles in [shapes.wallAboveRod, shapes.subwayTiles] {
            let r = tiles.rect
            let rect = CGRect(x: min(r[0], wide.minX - 10), y: r[1], width: max(r[2], wide.width + 20), height: r[3])
            context.fill(Path(rect).applying(design), with: .color(Color(colors, tiles.fill)))
            for data in tiles.grout {
                context.sketch(space.pinnedToEdges(SVGPathCache.shared.path(data).applying(boil)),
                               color: Color(colors, tiles.groutColour), width: tiles.groutWidth * s)
            }
        }

        // The shadow on the tiles: two flat layers of the same figure, the
        // back one 5 % larger and fainter, its arms rising from the shoulders.
        if victimShows(at: frame) {
            // Each layer's parts are filled solid in a layer at the layer's
            // opacity, so where they overlap is no darker (the reference's
            // group opacity).
            let shadow = Color(colors, shapes.victim.fill)
            for layer in scene.victim.layers {
                context.drawLayer { figure in
                    figure.opacity = layer.opacity
                    for part in victimShapes(at: frame, layer: layer) {
                        figure.fill(part.applying(design), with: .color(shadow))
                    }
                }
            }
        }

        // The curtain, bunching to the left from its left edge: its fill,
        // bands and folds scale in x; the rings move but stay round.
        let squeeze = curtainScale(at: frame)
        let left = wide.minX
        let bunch = CGAffineTransform(translationX: -left, y: 0)
            .concatenating(CGAffineTransform(scaleX: squeeze, y: 1))
            .concatenating(CGAffineTransform(translationX: left, y: 0))
        let curtain = shapes.curtain
        let r = curtain.rect
        let curtainRect = CGRect(x: wide.minX - 10, y: r[1], width: wide.width + 20, height: r[3])
        context.fill(Path(curtainRect).applying(bunch.concatenating(design)), with: .color(Color(colors, curtain.fill)))
        for data in curtain.bands {
            context.fill(SVGPathCache.shared.path(data).applying(bunch.concatenating(design)),
                         with: .color(Color(colors, curtain.bandFill)))
        }
        if let progress = drawOn("folds", at: frame) {
            for data in curtain.folds {
                let fold = SVGPathCache.shared.path(data).applying(boil.concatenating(bunch).concatenating(design))
                context.sketch(fold.trimmedPath(from: 0, to: progress), color: Color(colors, curtain.foldColour),
                               width: curtain.foldWidth * s)
            }
        }
        if let progress = drawOn("rod", at: frame) {
            let rod = space.pinnedToEdges(SVGPathCache.shared.path(shapes.rod.d).applying(boil))
            context.sketch(rod.trimmedPath(from: 0, to: progress), color: Color(colors, "metal"),
                           width: shapes.rod.width * s)
        }
        if let progress = drawOn("rings", at: frame) {
            let ring = SVGPathCache.shared.path(shapes.ring.d)
            for x in scene.shot1.ringX {
                let place = SlasherScene.boil(frame, ring: true)
                    .concatenating(CGAffineTransform(translationX: left + (x - left) * squeeze, y: scene.shot1.ringCentreY))
                    .concatenating(design)
                context.sketch(ring.applying(place).trimmedPath(from: 0, to: progress), color: Color(colors, "metal"),
                               width: shapes.ring.width * s)
            }
        }

        // The speed lines, one set a frame, and the knife swinging down from
        // its handle at the pivot, scaled 2.2.
        for data in speedLines(at: frame) {
            context.sketch(SVGPathCache.shared.path(data).applying(design), color: Color(colors, scene.speedLines.stroke),
                           width: scene.speedLines.width * s)
        }
        if let angle = knifeRotation(at: frame) {
            let knife = scene.knife
            let k = knife.scale
            let shape = shapes.knife
            let place = boil
                .concatenating(CGAffineTransform(scaleX: k, y: k))
                .concatenating(CGAffineTransform(rotationAngle: angle * .pi / 180))
                .concatenating(CGAffineTransform(translationX: knife.pivot[0], y: knife.pivot[1]))
                .concatenating(design)
            let blade = SVGPathCache.shared.path(shape.blade).applying(place)
            context.fill(blade, with: .color(Color(colors, shape.bladeFill)))
            context.sketch(blade, color: Color(colors, shape.bladeEdge), width: shape.bladeEdgeWidth * k * s)
            context.sketch(SVGPathCache.shared.path(shape.fuller).applying(place), color: Color(colors, shape.fullerStroke),
                           width: shape.fullerWidth * k * s)
            let handle = SVGPathCache.shared.path(shape.handle).applying(place)
            context.fill(handle, with: .color(Color(colors, shape.handleFill)))
            context.sketch(handle, color: Color(colors, shape.handleEdge), width: shape.handleEdgeWidth * k * s)
            for rivet in shape.rivets where rivet.count == 2 {
                let rr = shape.rivetRadius
                context.fill(Path(ellipseIn: CGRect(x: rivet[0] - rr, y: rivet[1] - rr, width: 2 * rr, height: 2 * rr))
                    .applying(place), with: .color(Color(colors, shape.rivetFill)))
            }
        }
    }

    private func drawDrain(frame: Int, context: inout GraphicsContext, space: DesignSpace) {
        let colors = scene.colors
        let shapes = scene.shapes
        let s = space.scale
        let centre = CGPoint(x: scene.drain.centre[0], y: scene.drain.centre[1])
        func about(_ transform: CGAffineTransform) -> CGAffineTransform {
            CGAffineTransform(translationX: -centre.x, y: -centre.y).concatenating(transform)
                .concatenating(CGAffineTransform(translationX: centre.x, y: centre.y))
        }
        let pushed = about(CGAffineTransform(scaleX: push(at: frame), y: push(at: frame))).concatenating(space.transform)
        let boil = SlasherScene.boil(frame)

        context.fill(Path(CGRect(origin: .zero, size: space.screen)), with: .color(Color(colors, "tub")))
        let water = about(CGAffineTransform(rotationAngle: waterRotation(at: frame) * .pi / 180))
        for data in shapes.water.paths {
            context.sketch(SVGPathCache.shared.path(data).applying(boil.concatenating(water).concatenating(pushed)),
                           color: Color(colors, shapes.water.stroke), width: shapes.water.width * s)
        }
        let drain = shapes.drain
        let plate = drain.plate
        func circle(_ r: Double) -> Path {
            Path(ellipseIn: CGRect(x: plate.cx - r, y: plate.cy - r, width: 2 * r, height: 2 * r))
        }
        context.fill(circle(plate.r).applying(pushed), with: .color(Color(colors, plate.fill)))
        for r in drain.rings {
            context.stroke(circle(r).applying(boil.concatenating(pushed)), with: .color(Color(colors, drain.ringStroke)),
                           lineWidth: drain.ringWidth * s)
        }
        for data in drain.slots {
            context.sketch(SVGPathCache.shared.path(data).applying(boil.concatenating(pushed)),
                           color: Color(colors, drain.slotStroke), width: drain.slotWidth * s)
        }
        context.fill(circle(drain.plughole.r).applying(pushed), with: .color(Color(colors, drain.plughole.fill)))

        // The streaks spin faster and tighten into the plughole.
        let swirl = streaks(at: frame)
        let spin = about(CGAffineTransform(scaleX: swirl.scale, y: swirl.scale)
            .concatenating(CGAffineTransform(rotationAngle: swirl.rotation * .pi / 180)))
        for data in shapes.streaks.paths {
            let ribbon = SVGPathCache.shared.path(data).applying(boil.concatenating(spin).concatenating(pushed))
            context.fill(ribbon, with: .color(Color(colors, shapes.streaks.fill)))
            context.stroke(ribbon, with: .color(Color(colors, shapes.streaks.edge)),
                           style: StrokeStyle(lineWidth: shapes.streaks.edgeWidth * s, lineJoin: .round))
        }
    }
}

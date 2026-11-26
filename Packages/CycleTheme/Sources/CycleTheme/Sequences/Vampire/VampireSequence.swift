import SwiftUI

/// The gothic vampire's start-up animation (docs/costume-launch/vampire/
/// README.md): a strike shows a coffin from above on a stone floor, its gold
/// lines sketch in, the lid creaks twice over a red glow and slides off,
/// bats burst out and rush the screen, and a second strike's flash hides the
/// cut to Today, where the last bats scatter.
///
/// Layers, bottom to top (README section 3): Today and its dressing; the
/// scene until frame 28 (night, the floor, the coffin with its velvet, glow
/// and lid group); the burst bats until 28; the scatter bats from 28; the
/// two flashes; the strikes over the flashes.
public struct VampireSequence: StartUpSequence {
    public init() {}

    public var id: String { "vampire" }
    public var variant: CostumeVariant? { .vampire }

    private var scene: VampireScene { VampireScene.shared }

    public var lastFrame: Int { scene.lastFrame }
    public var interactiveFrame: Int { scene.todayInteractiveFrame }
    public var todayAppearFrame: Int { scene.todayAppearFrame }

    /// Thunder, the creaks, the lid scrape and the wing flutter, with heavy,
    /// light and rigid haptics (timeline.json, `sounds` and `haptics`).
    public var cues: [StartUpCue] {
        let sounds = scene.sounds.flatMap { name, frames in frames.map { StartUpCue(frame: $0, kind: .sound(name)) } }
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

    func drawOn(_ group: String, at frame: Int) -> Double? {
        guard let start = scene.lineDrawOn.groups[group] else { return nil }
        return Track(startFrame: start, values: scene.lineDrawOn.progress).value(at: frame)
    }

    func sceneShows(at frame: Int) -> Bool { frame < scene.sceneRemovedFrame }
    func floorShows(at frame: Int) -> Bool { sceneShows(at: frame) && frame >= scene.floorAppearFrame }
    func coffinShows(at frame: Int) -> Bool { sceneShows(at: frame) && frame >= scene.coffinAppearFrame }
    func glowShows(at frame: Int) -> Bool { coffinShows(at: frame) && frame >= scene.seamGlowAppearFrame }

    /// Where the lid is: moved and turned about (195, 400).
    func lid(at frame: Int) -> VampireScene.Lid.Move {
        Track(startFrame: scene.lid.startFrame, values: scene.lid.transform)[frame]
    }

    func flash1(at frame: Int) -> Double { Track(startFrame: scene.flash1.startFrame, values: scene.flash1.opacity)[frame] }
    func strike1(at frame: Int) -> Double { Track(startFrame: scene.strike1.startFrame, values: scene.strike1.opacity)[frame] }
    func flash2(at frame: Int) -> Double { Track(startFrame: scene.flash2.startFrame, values: scene.flash2.opacity)[frame] }
    func strike2(at frame: Int) -> Double { Track(startFrame: scene.strike2.startFrame, values: scene.strike2.opacity)[frame] }

    /// The bats in flight at `frame`, with their wing pose. Burst bats fly
    /// until the scene is removed; scatter bats from Today's appearance.
    func bats(_ bats: [VampireScene.Bat], at frame: Int,
              within frames: ClosedRange<Int>) -> [(index: Int, flight: VampireScene.Flight, wingsUp: Bool)] {
        guard frames.contains(frame) else { return [] }
        return bats.enumerated().compactMap { index, bat in
            let step = frame - bat.startFrame
            guard step >= 0, step < bat.frames.count else { return nil }
            return (index, bat.frames[step], FlyingBat.wingsUp(frame: frame, startFrame: bat.startFrame, phase: bat.wingPhase))
        }
    }

    func burstBats(at frame: Int) -> [(index: Int, flight: VampireScene.Flight, wingsUp: Bool)] {
        bats(scene.burstBats, at: frame, within: 0...(scene.sceneRemovedFrame - 1))
    }

    func scatterBats(at frame: Int) -> [(index: Int, flight: VampireScene.Flight, wingsUp: Bool)] {
        bats(scene.scatterBats, at: frame, within: scene.todayAppearFrame...Int.max)
    }

    // MARK: The hero

    /// Today's hero pops in under the second flash: it scales about its centre
    /// while the back blob and its text come in.
    public func hero(frame: Int) -> HeroOverride? {
        let scale = Track(startFrame: scene.hero.startFrame, values: scene.hero.scale)[frame]
        let override = HeroOverride(
            frontScale: CGSize(width: scale, height: scale),
            backOpacity: Track(startFrame: scene.backBlob.startFrame, values: scene.backBlob.opacity)[frame],
            contentOpacity: Track(startFrame: scene.heroText.startFrame, values: scene.heroText.opacity)[frame],
            contentOffsetY: Track(startFrame: scene.heroText.startFrame, values: scene.heroText.offsetY)[frame])
        return override.isSettled ? nil : override
    }

    // MARK: The dressing

    public func dressing(frame: Int, in input: TodayDressingInput) -> [TodayDressingItem] {
        TodayDressing.items(for: .vampire, in: input, frame: frame)
    }

    // MARK: Drawing

    public func drawScene(frame: Int, context: inout GraphicsContext, size: CGSize, anchors: TodayDressingInput) {
        let space = DesignSpace(screen: size)
        let colors = scene.colors
        let screen = CGRect(origin: .zero, size: size)
        let s = space.scale

        if sceneShows(at: frame) {
            context.fill(Path(screen), with: .color(Color(colors, "night")))
            if floorShows(at: frame) {
                let floor = scene.shapes.floorLines
                for data in floor.variants[frame % floor.variants.count] {
                    context.sketch(space.pinnedToEdges(SVGPathCache.shared.path(data)),
                                   color: Color(colors, floor.stroke), width: floor.width * s)
                }
            }
            if coffinShows(at: frame) { drawCoffin(frame: frame, context: &context, space: space) }
            for bat in burstBats(at: frame) { drawBat(bat.flight, wingsUp: bat.wingsUp, context: &context, space: space) }
        }
        for bat in scatterBats(at: frame) { drawBat(bat.flight, wingsUp: bat.wingsUp, context: &context, space: space) }

        // The flashes fill the screen; the strikes run from above its top to
        // below its bottom, stretched to its height, over the flashes.
        for opacity in [flash1(at: frame), flash2(at: frame)] where opacity > 0 {
            context.fill(Path(screen), with: .color(Color(colors, "flash").opacity(opacity)))
        }
        let stretch = CGAffineTransform(scaleX: s, y: size.height / DesignSpace.height)
            .concatenating(CGAffineTransform(translationX: space.offset.x, y: 0))
        for (strike, opacity) in [(scene.shapes.strike1, strike1(at: frame)), (scene.shapes.strike2, strike2(at: frame))]
        where opacity > 0 {
            for data in strike.variants[frame % strike.variants.count] {
                let ribbon = SVGPathCache.shared.path(data).applying(stretch)
                context.fill(ribbon, with: .color(Color(colors, strike.fill).opacity(opacity)))
                context.stroke(ribbon, with: .color(Color(colors, strike.edge).opacity(opacity)),
                               style: StrokeStyle(lineWidth: strike.edgeWidth * s, lineJoin: .round))
            }
        }
    }

    private func drawCoffin(frame: Int, context: inout GraphicsContext, space: DesignSpace) {
        let coffin = scene.shapes.coffin
        let colors = scene.colors
        let design = space.transform
        let s = space.scale
        let gold = Color(colors, "gold")
        let widths = coffin.lineWidths

        // The base, the velvet with its tufts and creases, and the pillow.
        context.fill(polygon(coffin.outline).applying(design), with: .color(Color(colors, "base")))
        let interior = polygon(coffin.interior).applying(design)
        context.fill(interior, with: .color(Color(colors, "velvet")))
        context.drawLayer { velvet in
            velvet.clip(to: interior)
            for data in coffin.creases {
                velvet.stroke(SVGPathCache.shared.path(data).applying(design), with: .color(Color(colors, "crease")),
                              lineWidth: (widths["creases"] ?? 1.1) * s)
            }
            for tuft in coffin.tufts where tuft.count == 2 {
                let r = coffin.tuftRadius
                velvet.fill(Path(ellipseIn: CGRect(x: tuft[0] - r, y: tuft[1] - r, width: 2 * r, height: 2 * r))
                    .applying(design), with: .color(Color(colors, "tuft")))
            }
        }
        let pillow = SVGPathCache.shared.path(coffin.pillow).applying(design)
        context.fill(pillow, with: .color(Color(colors, "pillow")))
        context.stroke(pillow, with: .color(Color(colors, "tuft")), lineWidth: (widths["pillowEdge"] ?? 1.2) * s)

        // The gold outline and handles drawing in.
        if let progress = drawOn("coffinOutlineAndHandles", at: frame) {
            for data in coffin.outlineSketch[frame % coffin.outlineSketch.count] {
                context.sketch(SVGPathCache.shared.path(data).applying(design).trimmedPath(from: 0, to: progress),
                               color: gold, width: (widths["outline"] ?? 2) * s)
            }
            for handle in coffin.handles where handle.count == 2 {
                var line = Path()
                line.move(to: CGPoint(x: handle[0][0], y: handle[0][1]))
                line.addLine(to: CGPoint(x: handle[1][0], y: handle[1][1]))
                context.sketch(line.applying(design).trimmedPath(from: 0, to: progress), color: gold,
                               width: (widths["handles"] ?? 2.6) * s)
            }
        }

        // The red glow round the lid's resting outline, under the lid: it
        // peeks out only when the lid moves.
        if glowShows(at: frame) {
            context.stroke(polygon(coffin.lid).applying(design), with: .color(Color(colors, "glow")),
                           style: StrokeStyle(lineWidth: (widths["seamGlow"] ?? 3) * s, lineJoin: .round))
        }

        // The lid group: wood, grain, studs, plaque and its gold lines, moved
        // and turned about (195, 400).
        let move = lid(at: frame)
        let pivot = CGPoint(x: scene.lid.pivot[0], y: scene.lid.pivot[1])
        let lidTransform = CGAffineTransform(translationX: -pivot.x, y: -pivot.y)
            .concatenating(CGAffineTransform(rotationAngle: move.rotationDeg * .pi / 180))
            .concatenating(CGAffineTransform(translationX: pivot.x + move.x, y: pivot.y + move.y))
            .concatenating(design)
        context.fill(polygon(coffin.lid).applying(lidTransform), with: .color(Color(colors, "lid")))
        for data in coffin.grain {
            context.sketch(SVGPathCache.shared.path(data).applying(lidTransform), color: Color(colors, "grain"),
                           width: (widths["grain"] ?? 1.3) * s)
        }
        for stud in coffin.studs where stud.count == 2 {
            let r = coffin.studRadius
            context.fill(Path(ellipseIn: CGRect(x: stud[0] - r, y: stud[1] - r, width: 2 * r, height: 2 * r))
                .applying(lidTransform), with: .color(gold))
        }
        context.fill(SVGPathCache.shared.path(coffin.plaque).applying(lidTransform), with: .color(gold))
        context.sketch(SVGPathCache.shared.path(coffin.plaqueEngraving).applying(lidTransform),
                       color: Color(colors, "lid"), width: (widths["grain"] ?? 1.3) * s)
        if let progress = drawOn("lidOutline", at: frame) {
            for data in coffin.lidSketch[frame % coffin.lidSketch.count] {
                context.sketch(SVGPathCache.shared.path(data).applying(lidTransform).trimmedPath(from: 0, to: progress),
                               color: gold, width: (widths["lid"] ?? 1.8) * s)
            }
        }
        if let progress = drawOn("lidTrim", at: frame) {
            for data in coffin.trimSketch[frame % coffin.trimSketch.count] {
                context.sketch(SVGPathCache.shared.path(data).applying(lidTransform).trimmedPath(from: 0, to: progress),
                               color: gold, width: (widths["trim"] ?? 1.2) * s)
            }
        }
    }

    /// A bat scaled before it is stroked, so its outline keeps its width.
    private func drawBat(_ flight: VampireScene.Flight, wingsUp: Bool, context: inout GraphicsContext,
                         space: DesignSpace) {
        let place = CGAffineTransform(scaleX: flight.scale, y: flight.scale)
            .concatenating(CGAffineTransform(rotationAngle: (flight.rotationDeg ?? 0) * .pi / 180))
            .concatenating(CGAffineTransform(translationX: flight.x, y: flight.y))
            .concatenating(space.transform)
        let bat = FlyingBat(shape: scene.shapes.bat, colors: scene.colors)
        for layer in bat.layers(wingsUp: wingsUp, transform: place, outlineScale: space.scale) {
            switch layer.paint {
            case .fill(let rgb): context.fill(layer.path, with: .color(Color(rgb)))
            case .stroke(let rgb, let width):
                context.stroke(layer.path, with: .color(Color(rgb)), style: StrokeStyle(lineWidth: width, lineJoin: .round))
            }
        }
    }
}

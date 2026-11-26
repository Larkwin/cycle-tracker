import SwiftUI

// Each costume variant's Today dressing in its final, static state
// (docs/costume-launch/<variant>/README.md, section 4): the elevator's blood
// band, drips and spatter, the vampire's bats and cobweb, and the slasher's
// rod, rings and spatter. The start-up animation is the only time they move
// (implementation plan, phase 5); this is where they come to rest.
//
// Positions come from the timeline, in the 390 pt wide reference, re-anchored
// to what the app measured:
// - the screen's top edge: x scales with the screen's width / 390;
// - the hero: per component, from the reference hero (the timeline's last
//   drain or dot frame) to the measured one;
// - the tab bar: per component, from the reference tab bar (16...374 ×
//   756...820, the timeline's `tabBarBand` note) to the measured one.
//
// The rule every item keeps (README section 3, "Today dressing"): it never
// covers text, icons or touch targets. Each item is kept `clearance` away
// from what is under it, and when there is no room it gives way: a drip
// stops short, the cobweb shrinks, anything else drops out.
// - Along the top edge: the header text and the Settings button, at their
//   resting positions, so nothing changes as Today scrolls.
// - Round the hero: the hero's text.
// - On the tab bar: its icons and labels. The design puts drips in the gaps
//   between tabs and the band over the bar's top edge, so the tab buttons'
//   frames themselves are not obstacles; their contents are.
// - Just above the tab bar: Today's content at rest and the undo toast. The
//   elevator's band over the bar's top edge keeps only its part on the bar
//   when either rests there.
// Nothing is drawn until the header is measured, and each group waits for
// its own anchor.

/// What the dressing is placed against, in the dressing's own coordinates:
/// the whole screen, origin at its top-left corner.
public struct TodayDressingInput: Equatable, Sendable {
    public var screen: CGSize
    /// The header's caption and title, at rest.
    public var header: CGRect?
    /// The Settings button, at rest.
    public var settingsButton: CGRect?
    /// The hero blob, where it is now: hero-attached items scroll with it.
    public var hero: CGRect?
    /// The hero's text, where it is now.
    public var heroContent: CGRect?
    public var tabBar: CGRect?
    /// Each tab's icon and label.
    public var tabContents: [CGRect]
    /// Where Today's content ends when it is not scrolled.
    public var contentRestingBottom: CGFloat?
    /// The undo toast, while it shows.
    public var toast: CGRect?
    /// Where the status bar ends: the screen's top safe-area inset. Nothing
    /// is drawn above it.
    public var statusBarBottom: CGFloat

    public init(screen: CGSize, header: CGRect? = nil, settingsButton: CGRect? = nil, hero: CGRect? = nil,
                heroContent: CGRect? = nil, tabBar: CGRect? = nil, tabContents: [CGRect] = [],
                contentRestingBottom: CGFloat? = nil, toast: CGRect? = nil, statusBarBottom: CGFloat = 0) {
        self.screen = screen
        self.header = header
        self.settingsButton = settingsButton
        self.hero = hero
        self.heroContent = heroContent
        self.tabBar = tabBar
        self.tabContents = tabContents
        self.contentRestingBottom = contentRestingBottom
        self.toast = toast
        self.statusBarBottom = statusBarBottom
    }
}

/// One piece of dressing, ready to draw.
public struct TodayDressingItem: @unchecked Sendable {
    public enum Part: Hashable, Sendable {
        case topBand
        case topDrip(Int)
        case heroDrip(Int)
        case heroSpatter(Int)
        case tabBarBand
        case tabBarDrip(Int)
        case tabBarSpatter(Int)
        case hangingBat(Int)
        case perchedBat
        case cobweb
        case rod
        case ring(Int)
    }

    public enum Paint: Sendable {
        case fill(RGB)
        /// Round caps and joins.
        case stroke(RGB, width: CGFloat)
    }

    public struct Layer: @unchecked Sendable {
        public let path: Path
        public let paint: Paint
    }

    public let part: Part
    /// Drawn in order.
    public let layers: [Layer]
    /// Drawn only inside this rect, when set: a drip grows from its anchor
    /// edge, and nothing attached to the hero draws over the tab bar.
    public let clip: CGRect?
    /// A drip's length from its anchor edge.
    public let length: CGFloat?

    /// What it covers on screen: its layers, strokes included, inside its clip.
    public var bounds: CGRect {
        let union = layers.map { layer -> CGRect in
            switch layer.paint {
            case .fill: layer.path.boundingRect
            case .stroke(_, let width): layer.path.boundingRect.insetBy(dx: -width / 2, dy: -width / 2)
            }
        }.reduce(CGRect.null) { $0.union($1) }
        return clip.map { union.intersection($0) } ?? union
    }
}

public enum TodayDressing {
    /// How far an item keeps from what it must not cover.
    public static let clearance: CGFloat = 4

    /// The reference tab bar (timeline.json, `shapes.tabBarBand`): 16...374 ×
    /// 756...820 on the 390 pt wide reference.
    static let referenceTabBar = CGRect(x: 16, y: 756, width: 358, height: 64)
    /// The reference screen width.
    static let referenceWidth: CGFloat = 390
    /// The elevator's tab-bar drips hang from 4 pt below the bar's top edge
    /// (timeline.json, `shapes.drip.anchors`: y 760 against a top at 756).
    static let tabBarDripDrop: CGFloat = 4
    /// The elevator's hero drips come out from 13 pt above the hero's lower
    /// edge (README section 4; the timeline's y 430 against its hero's 443).
    static let heroDripRise: CGFloat = 13
    /// The vampire's fold lines (the mockup draws them at 0.8 pt; the README
    /// and timeline give the other line weights).
    static let foldLineWidth: CGFloat = 0.8

    /// How much room under the status bar the variant keeps for its top
    /// pieces, clearance included; Today's content starts below it (Ian,
    /// 25 November 2026: nothing covers the status bar or Today's header).
    /// Zero for a neutral theme.
    public static func reservedTop(for variant: CostumeVariant?) -> CGFloat {
        variant.flatMap { reservedTops[$0] } ?? 0
    }

    private static let reservedTops: [CostumeVariant: CGFloat] = Dictionary(
        uniqueKeysWithValues: CostumeVariant.allCases.map { ($0, (topReach(of: $0) + clearance).rounded(.up)) })

    /// How far below the status bar a variant's top pieces reach:
    /// - the elevator: its band, and its shortest drip at full length (the
    ///   longer ones stop short over the header and Settings);
    /// - the vampire: a hanging bat (the cobweb shrinks to fit);
    /// - the slasher: the rod, clear of the status bar, and the rings below it.
    private static func topReach(of variant: CostumeVariant) -> CGFloat {
        let cache = SVGPathCache.shared
        switch variant {
        case .elevator:
            let timeline = CostumeTimelines.elevator
            let band = cache.path(timeline.shapes.topBand.d).boundingRect.maxY
            // The bead's circle reaches 0.2 w past a drip's length.
            let shortest = timeline.topDrips.map { CGFloat($0.finalLength) + 0.2 * $0.width }.min() ?? 0
            return max(band, shortest)
        case .vampire:
            let shapes = CostumeTimelines.vampire.shapes
            return cache.path(shapes.hangingBat.body).boundingRect.maxY + CGFloat(shapes.bat.outlineWidth) / 2
        case .slasher:
            let timeline = CostumeTimelines.slasher
            let ring = cache.path(timeline.shapes.ring.d).boundingRect.maxY
            return rodDrop(timeline) + CGFloat(timeline.shot1.ringCentreY - timeline.shot1.rodY) + ring
                + CGFloat(timeline.shapes.ring.width) / 2
        }
    }

    /// The slasher's rod hangs this far below the status bar: its stroke
    /// clears it by the clearance.
    static func rodDrop(_ timeline: SlasherTimeline) -> CGFloat {
        clearance + CGFloat(timeline.shapes.rod.width) / 2
    }

    /// The variant's dressing for this layout: its final state, or how it
    /// stands at `frame` of the start-up animation. Empty until the header is
    /// measured.
    ///
    /// The animation is a layer over the final layout: what fits, what is
    /// shortened and what drops out is decided once, and each frame only
    /// slides, scales or draws in what is there, so the last frame is the
    /// final state exactly.
    public static func items(for variant: CostumeVariant, in input: TodayDressingInput,
                             frame: Int? = nil) -> [TodayDressingItem] {
        guard input.header != nil else { return [] }
        let layout = Layout(input: input)
        let final: [TodayDressingItem]
        switch variant {
        case .elevator: final = layout.elevator(CostumeTimelines.elevator)
        case .vampire: final = layout.vampire(CostumeTimelines.vampire)
        case .slasher: final = layout.slasher(CostumeTimelines.slasher)
        }
        guard let frame else { return final }
        switch variant {
        case .elevator: return DressingMotion.elevator(final, at: frame, CostumeTimelines.elevator)
        case .vampire: return DressingMotion.vampire(final, at: frame, in: input)
        case .slasher: return DressingMotion.slasher(final, at: frame)
        }
    }
}

/// How the dressing moves during a start-up animation.
enum DressingMotion {
    /// The elevator's leftovers appear under the red; the drips creep down to
    /// full length and the spatter pops (elevator/README.md, section 2).
    static func elevator(_ items: [TodayDressingItem], at frame: Int,
                         _ timeline: ElevatorTimeline) -> [TodayDressingItem] {
        guard frame >= timeline.leftoversAppearFrame else { return [] }
        func slide(_ drip: ElevatorTimeline.Drip) -> CGFloat? {
            Track(startFrame: drip.startFrame, values: drip.offsetY).value(at: frame).map { CGFloat($0) }
        }
        func pop(_ dot: TimelineSpatter) -> CGFloat? {
            Track(startFrame: dot.startFrame, values: timeline.spatterScale).value(at: frame).map { CGFloat($0) }
        }
        return items.compactMap { item in
            switch item.part {
            case .topDrip(let i): slide(timeline.topDrips[i]).map { item.moved(dy: $0) }
            case .heroDrip(let i): slide(timeline.heroDrips[i]).map { item.moved(dy: $0) }
            case .tabBarDrip(let i): slide(timeline.tabBarDrips[i]).map { item.moved(dy: $0) }
            case .heroSpatter(let i): pop(timeline.spatter[i]).map { item.scaled($0) }
            case .tabBarSpatter(let i): pop(timeline.spatter[6 + i]).map { item.scaled($0) }
            default: item
            }
        }.filter { !$0.bounds.isNull && $0.bounds.width > 0 && $0.bounds.height > 0 }
    }
}

extension DressingMotion {
    /// The vampire's dressing comes in once Today shows under the second
    /// flash: the cobweb draws itself in, two bats drop in from above and
    /// sway, and one flies in and lands on the tab bar (vampire/README.md,
    /// section 2).
    static func vampire(_ items: [TodayDressingItem], at frame: Int, in input: TodayDressingInput) -> [TodayDressingItem] {
        let scene = VampireScene.shared
        guard frame >= scene.todayAppearFrame else { return [] }
        return items.compactMap { item -> TodayDressingItem? in
            switch item.part {
            case .cobweb:
                guard let progress = Track(startFrame: scene.cobweb.startFrame, values: scene.cobweb.drawOn)
                    .value(at: frame) else { return nil }
                return item.drawnIn(to: progress)
            case .hangingBat(let i):
                let step = frame - scene.hangingBats[i].startFrame
                guard step >= 0, !scene.hangingBatMotion.isEmpty else { return nil }
                let swing = scene.hangingBatMotion[min(step, scene.hangingBatMotion.count - 1)]
                // Turned about its feet on the top edge, then dropped by offsetY.
                let feet = CGPoint(x: item.bounds.midX, y: 0)
                return item.transformed(CGAffineTransform(translationX: -feet.x, y: -feet.y)
                    .concatenating(CGAffineTransform(rotationAngle: swing.rotationDeg * .pi / 180))
                    .concatenating(CGAffineTransform(translationX: feet.x, y: feet.y + swing.offsetY)))
            case .perchedBat:
                if frame >= scene.perch.startFrame {
                    let squash = Track(startFrame: scene.perch.startFrame, values: scene.perch.scale)[frame]
                    let feet = CGPoint(x: item.bounds.midX, y: item.bounds.maxY)
                    return item.transformed(CGAffineTransform(translationX: -feet.x, y: -feet.y)
                        .concatenating(CGAffineTransform(scaleX: squash[0], y: squash[1]))
                        .concatenating(CGAffineTransform(translationX: feet.x, y: feet.y)))
                }
                // Before it lands it flies in, in its flying pose, along the
                // timeline's path mapped onto the measured tab bar.
                let flight = scene.perchFlight
                let step = frame - flight.startFrame
                guard step >= 0, let tabBar = input.tabBar, !flight.frames.isEmpty else { return nil }
                let at = flight.frames[min(step, flight.frames.count - 1)]
                let reference = TodayDressing.referenceTabBar
                let x = tabBar.minX + (at.x - reference.minX) * tabBar.width / reference.width
                let y = tabBar.minY + (at.y - reference.minY)
                let place = CGAffineTransform(scaleX: at.scale, y: at.scale)
                    .concatenating(CGAffineTransform(translationX: x, y: y))
                let bat = FlyingBat(shape: scene.shapes.bat, colors: scene.colors)
                let up = FlyingBat.wingsUp(frame: frame, startFrame: flight.startFrame, phase: 0)
                return TodayDressingItem(part: .perchedBat, layers: bat.layers(wingsUp: up, transform: place, outlineScale: 1),
                                         clip: nil, length: nil)
            default:
                return item
            }
        }.filter { !$0.bounds.isNull && $0.bounds.width > 0 && $0.bounds.height > 0 }
    }
}

extension TodayDressingItem {
    /// Each stroked layer drawn in from its start to `progress`.
    func drawnIn(to progress: Double) -> TodayDressingItem {
        TodayDressingItem(part: part, layers: layers.map { layer in
            switch layer.paint {
            case .stroke: Layer(path: layer.path.trimmedPath(from: 0, to: progress), paint: layer.paint)
            case .fill: layer
            }
        }, clip: clip, length: length)
    }

    /// Slid down by `dy` (up when negative), inside the same clip.
    func moved(dy: CGFloat) -> TodayDressingItem {
        transformed(CGAffineTransform(translationX: 0, y: dy))
    }

    /// Scaled about its own centre.
    func scaled(_ scale: CGFloat) -> TodayDressingItem {
        let centre = CGPoint(x: bounds.midX, y: bounds.midY)
        return transformed(CGAffineTransform(translationX: -centre.x, y: -centre.y)
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: centre.x, y: centre.y)))
    }

    func transformed(_ transform: CGAffineTransform) -> TodayDressingItem {
        TodayDressingItem(part: part, layers: layers.map { Layer(path: $0.path.applying(transform), paint: $0.paint) },
                          clip: clip, length: length)
    }
}

private struct Layout {
    let input: TodayDressingInput
    let gap = TodayDressing.clearance

    private var width: CGFloat { input.screen.width }
    private var screen: CGRect { CGRect(origin: .zero, size: input.screen) }
    private var scaleX: CGFloat { width / TodayDressing.referenceWidth }
    private var topObstacles: [CGRect] { [input.header, input.settingsButton].compactMap { $0 } }
    /// The top pieces hang from where the status bar ends, and are drawn
    /// only below it.
    private var top: CGFloat { input.statusBarBottom }
    private var belowStatusBar: CGRect {
        CGRect(x: 0, y: top, width: width, height: max(0, input.screen.height - top))
    }

    /// Everything above the tab bar must also clear Today's content at rest,
    /// the toast and the tabs' contents. Nil while the content is unmeasured.
    private var tabBarTopObstacles: [CGRect]? {
        guard let bottom = input.contentRestingBottom else { return nil }
        let content = CGRect(x: 0, y: -input.screen.height, width: width, height: bottom + input.screen.height)
        return [content] + [input.toast].compactMap { $0 } + input.tabContents
    }

    private func isClear(_ rect: CGRect, of obstacles: [CGRect]) -> Bool {
        !obstacles.contains { rect.intersects($0.insetBy(dx: -gap, dy: -gap)) }
    }

    /// The highest top among `obstacles` that sit under the x range, less the
    /// clearance; nil when nothing is under it.
    private func limit(under minX: CGFloat, _ maxX: CGFloat, of obstacles: [CGRect]) -> CGFloat? {
        obstacles.filter { $0.maxX + gap > minX && $0.minX - gap < maxX }.map { $0.minY - gap }.min()
    }

    /// The item, unless it covers an obstacle or its clip leaves nothing to
    /// draw.
    private func keep(_ item: TodayDressingItem, clearOf obstacles: [CGRect]) -> TodayDressingItem? {
        let bounds = item.bounds
        guard !bounds.isNull, bounds.width > 0, bounds.height > 0 else { return nil }
        return isClear(bounds, of: obstacles) ? item : nil
    }

    private func path(_ data: String) -> Path {
        SVGPathCache.shared.path(data)
    }

    private func circle(_ centre: CGPoint, radius: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius, width: 2 * radius, height: 2 * radius))
    }

    /// Reference hero coordinates onto the measured hero.
    private func onHero(_ x: Double, _ y: Double, reference: CGRect, hero: CGRect) -> CGPoint {
        CGPoint(x: hero.minX + (x - reference.minX) * hero.width / reference.width,
                y: hero.minY + (y - reference.minY) * hero.height / reference.height)
    }

    /// Reference tab bar coordinates onto the measured tab bar. y keeps its
    /// distance from the bar's top edge.
    private func onTabBar(_ x: Double, _ y: Double, tabBar: CGRect) -> CGPoint {
        let reference = TodayDressing.referenceTabBar
        return CGPoint(x: tabBar.minX + (x - reference.minX) * tabBar.width / reference.width,
                       y: tabBar.minY + (y - reference.minY))
    }

    /// Above the tab bar and the undo toast, so hero-attached items never draw
    /// over either when Today is scrolled.
    private var aboveTabBar: CGRect {
        var bottom = input.tabBar?.minY ?? input.screen.height
        if let toast = input.toast { bottom = min(bottom, toast.minY - gap) }
        return CGRect(x: 0, y: 0, width: width, height: max(0, bottom))
    }

    private func heroSpatter(_ spatter: ArraySlice<TimelineSpatter>, reference: CGRect,
                             color: RGB) -> [TodayDressingItem] {
        guard let hero = input.hero else { return [] }
        let obstacles = [input.heroContent].compactMap { $0 }
        return spatter.enumerated().compactMap { index, dot in
            let centre = onHero(dot.x, dot.y, reference: reference, hero: hero)
            let item = TodayDressingItem(part: .heroSpatter(index),
                                         layers: [.init(path: circle(centre, radius: dot.radius), paint: .fill(color))],
                                         clip: aboveTabBar, length: nil)
            return keep(item, clearOf: obstacles)
        }
    }

    // MARK: The elevator

    func elevator(_ timeline: ElevatorTimeline) -> [TodayDressingItem] {
        let blood = timeline.colors["blood"] ?? RGB(0xD0021B)
        var items: [TodayDressingItem] = []

        // The band under the status bar, and the drips hanging from it.
        let band = path(timeline.shapes.topBand.d)
            .applying(CGAffineTransform(scaleX: scaleX, y: 1).translatedBy(x: 0, y: top))
        items += [keep(TodayDressingItem(part: .topBand, layers: [.init(path: band, paint: .fill(blood))],
                                         clip: belowStatusBar, length: nil),
                       clearOf: topObstacles)].compactMap { $0 }
        for (index, drip) in timeline.topDrips.enumerated() {
            let x = drip.x * scaleX
            let w = drip.width
            var length = CGFloat(drip.finalLength)
            // The bead's circle reaches 0.2 w past the drip's length.
            if let limit = limit(under: x - 0.8 * w, x + 0.8 * w, of: topObstacles) {
                length = min(length, limit - top - 0.2 * w)
            }
            // Shorter than its own bead, a drip is not worth drawing.
            guard length >= 2 * w else { continue }
            let shape = DripShape.path(x: x, width: w, length: length)
                .applying(CGAffineTransform(translationX: 0, y: top))
            items.append(TodayDressingItem(part: .topDrip(index), layers: [.init(path: shape, paint: .fill(blood))],
                                           clip: belowStatusBar, length: length))
        }

        // Round the hero.
        if let hero = input.hero {
            let reference = timeline.referenceHero
            let anchorY = hero.maxY - TodayDressing.heroDripRise
            let below = CGRect(x: 0, y: anchorY, width: width, height: max(0, aboveTabBar.maxY - anchorY))
            for (index, drip) in timeline.heroDrips.enumerated() {
                let x = hero.minX + (drip.x - reference.minX) * hero.width / reference.width
                let shape = DripShape.path(x: x, width: drip.width, length: drip.finalLength)
                    .applying(CGAffineTransform(translationX: 0, y: anchorY))
                let item = TodayDressingItem(part: .heroDrip(index), layers: [.init(path: shape, paint: .fill(blood))],
                                             clip: below, length: drip.finalLength)
                if let kept = keep(item, clearOf: [input.heroContent].compactMap { $0 }) { items.append(kept) }
            }
        }
        items += heroSpatter(timeline.spatter.prefix(6), reference: timeline.referenceHero, color: blood)

        // On and above the tab bar.
        guard let tabBar = input.tabBar else { return items }
        let anchorY = tabBar.minY + TodayDressing.tabBarDripDrop
        let underBar = CGRect(x: 0, y: anchorY, width: width, height: input.screen.height - anchorY)
        for (index, drip) in timeline.tabBarDrips.enumerated() {
            let x = onTabBar(drip.x, 0, tabBar: tabBar).x
            let shape = DripShape.path(x: x, width: drip.width, length: drip.finalLength)
                .applying(CGAffineTransform(translationX: 0, y: anchorY))
            let item = TodayDressingItem(part: .tabBarDrip(index), layers: [.init(path: shape, paint: .fill(blood))],
                                         clip: underBar, length: drip.finalLength)
            if let kept = keep(item, clearOf: input.tabContents) { items.append(kept) }
        }
        let reference = TodayDressing.referenceTabBar
        let tabBand = path(timeline.shapes.tabBarBand.d).applying(
            CGAffineTransform(translationX: -reference.minX, y: -reference.minY)
                .concatenating(CGAffineTransform(scaleX: tabBar.width / reference.width, y: 1))
                .concatenating(CGAffineTransform(translationX: tabBar.minX, y: tabBar.minY)))
        // The band stops short of the tabs' icons and labels. It rises above
        // the bar's top edge only where nothing rests there; otherwise just
        // the part on the bar is drawn. Unmeasured content counts as there.
        let contentTop = input.tabContents.map(\.minY).min() ?? tabBar.maxY
        let rising = tabBand.boundingRect
        let roomAbove = tabBarTopObstacles.map { isClear(rising.intersection(CGRect(x: 0, y: 0, width: width,
                                                                                     height: tabBar.minY)),
                                                         of: $0.filter { !input.tabContents.contains($0) }) } ?? false
        let bandTop = roomAbove ? 0 : tabBar.minY
        let bandClip = CGRect(x: 0, y: bandTop, width: width, height: max(0, contentTop - gap - bandTop))
        items.append(TodayDressingItem(part: .tabBarBand, layers: [.init(path: tabBand, paint: .fill(blood))],
                                       clip: bandClip, length: nil))
        if let obstacles = tabBarTopObstacles {
            for (index, dot) in timeline.spatter.dropFirst(6).enumerated() {
                let centre = onTabBar(dot.x, dot.y, tabBar: tabBar)
                let item = TodayDressingItem(part: .tabBarSpatter(index),
                                             layers: [.init(path: circle(centre, radius: dot.radius),
                                                            paint: .fill(blood))],
                                             clip: nil, length: nil)
                if let kept = keep(item, clearOf: obstacles) { items.append(kept) }
            }
        }
        return items
    }

    // MARK: The gothic vampire

    func vampire(_ timeline: VampireTimeline) -> [TodayDressingItem] {
        let colors = timeline.colors
        let shapes = timeline.shapes
        let fill = colors[shapes.bat.fill] ?? RGB(0x07050A)
        let outline = colors[shapes.bat.outline] ?? RGB(0xEFE6D8)
        let glow = colors["glow"] ?? RGB(0xFF2E4D)
        let outlineWidth = CGFloat(shapes.bat.outlineWidth)
        let eyeRadius = CGFloat(shapes.bat.eyeRadius)
        var items: [TodayDressingItem] = []

        func eyes(_ points: [[Double]], at offset: CGAffineTransform) -> [TodayDressingItem.Layer] {
            points.filter { $0.count == 2 }.map { point in
                .init(path: circle(CGPoint(x: point[0], y: point[1]), radius: eyeRadius).applying(offset),
                      paint: .fill(glow))
            }
        }

        // Hanging from where the status bar ends, their feet behind it.
        for (index, bat) in timeline.hangingBats.enumerated() {
            let offset = CGAffineTransform(translationX: bat.x * scaleX, y: top)
            let body = path(shapes.hangingBat.body).applying(offset)
            let layers: [TodayDressingItem.Layer] = [
                .init(path: body, paint: .fill(fill)),
                .init(path: body, paint: .stroke(outline, width: outlineWidth)),
                .init(path: path(shapes.hangingBat.foldLines).applying(offset),
                      paint: .stroke(outline, width: TodayDressing.foldLineWidth)),
                .init(path: path(shapes.hangingBat.feet).applying(offset), paint: .stroke(outline, width: outlineWidth)),
            ] + eyes(shapes.hangingBat.eyes, at: offset)
            let item = TodayDressingItem(part: .hangingBat(index), layers: layers, clip: belowStatusBar, length: nil)
            if let kept = keep(item, clearOf: topObstacles) { items.append(kept) }
        }

        // The cobweb in the top-right corner under the status bar, shrunk
        // towards the corner if something is under it.
        let web = shapes.cobweb
        let webColor = colors[web.stroke] ?? RGB(0xB8AEC0)
        let corner = CGAffineTransform(translationX: width - TodayDressing.referenceWidth, y: top)
        let strands = web.paths.map { path($0).applying(corner) }
        let webBounds = strands.map(\.boundingRect).reduce(CGRect.null) { $0.union($1) }
        let depth = webBounds.maxY - top
        var scale: CGFloat = 1
        // The strands' round caps reach half a stroke past their paths.
        let reach = webBounds.maxY + web.width / 2
        if let limit = limit(under: webBounds.minX, webBounds.maxX, of: topObstacles), reach > limit {
            scale = max(0, limit - top - web.width / 2) / depth
        }
        if scale >= 0.5 {
            let shrink = CGAffineTransform(translationX: -width, y: -top)
                .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                .concatenating(CGAffineTransform(translationX: width, y: top))
            let layers = strands.map {
                TodayDressingItem.Layer(path: $0.applying(shrink), paint: .stroke(webColor, width: web.width))
            }
            let item = TodayDressingItem(part: .cobweb, layers: layers, clip: belowStatusBar, length: nil)
            if let kept = keep(item, clearOf: topObstacles) { items.append(kept) }
        }

        // Perched on the tab bar, above the Circle tab.
        if let tabBar = input.tabBar, let obstacles = tabBarTopObstacles, timeline.perch.at.count == 2 {
            let feet = onTabBar(timeline.perch.at[0], timeline.perch.at[1], tabBar: tabBar)
            let offset = CGAffineTransform(translationX: feet.x, y: feet.y)
            let body = path(shapes.perchedBat.body).applying(offset)
            let layers: [TodayDressingItem.Layer] = [
                .init(path: body, paint: .fill(fill)),
                .init(path: body, paint: .stroke(outline, width: outlineWidth)),
                .init(path: path(shapes.perchedBat.foldLines).applying(offset),
                      paint: .stroke(outline, width: TodayDressing.foldLineWidth)),
            ] + eyes(shapes.perchedBat.eyes, at: offset)
            // The feet sit on the bar's edge; only the part above it counts
            // against the content.
            let item = TodayDressingItem(part: .perchedBat, layers: layers,
                                         clip: CGRect(x: 0, y: 0, width: width, height: tabBar.minY), length: nil)
            if let kept = keep(item, clearOf: obstacles) { items.append(kept) }
        }
        return items
    }

    // MARK: The slasher

    func slasher(_ timeline: SlasherTimeline) -> [TodayDressingItem] {
        let metal = timeline.colors["metal"] ?? RGB(0x5C5A57)
        let blood = timeline.colors["blood"] ?? RGB(0x3B3937)
        var items: [TodayDressingItem] = []

        // The rod just under the status bar, with its rings hanging from it
        // as in the first shot (ring centres 8 pt below the rod there). The
        // README puts the rod at y 22, across the status bar; Ian moved it
        // below (25 November 2026).
        let y = top + TodayDressing.rodDrop(timeline)
        let hang = CGFloat(timeline.shot1.ringCentreY - timeline.shot1.rodY)
        var rod = Path()
        rod.move(to: CGPoint(x: -10, y: y))
        rod.addLine(to: CGPoint(x: width + 10, y: y))
        let rodItem = TodayDressingItem(part: .rod,
                                        layers: [.init(path: rod, paint: .stroke(metal, width: timeline.shapes.rod.width))],
                                        clip: belowStatusBar, length: nil)
        if let kept = keep(rodItem, clearOf: topObstacles) {
            items.append(kept)
            let ring = path(timeline.shapes.ring.d)
            for (index, hook) in timeline.dressing.rings.enumerated() {
                let shape = ring.applying(CGAffineTransform(translationX: hook.x * scaleX, y: y + hang))
                let item = TodayDressingItem(part: .ring(index),
                                             layers: [.init(path: shape,
                                                            paint: .stroke(metal, width: timeline.shapes.ring.width))],
                                             clip: belowStatusBar, length: nil)
                if let kept = keep(item, clearOf: topObstacles) { items.append(kept) }
            }
        }

        items += heroSpatter(timeline.dressing.spatter[...], reference: timeline.referenceHero, color: blood)
        return items
    }
}

extension DressingMotion {
    /// The slasher's dressing comes in once the dot has started to grow: the
    /// rod draws in along the top edge, three rings drop onto it and swing to
    /// rest about where they hang, and the spatter pops (slasher/README.md,
    /// section 2).
    static func slasher(_ items: [TodayDressingItem], at frame: Int) -> [TodayDressingItem] {
        let scene = SlasherScene.shared
        guard frame >= scene.todayAppearFrame else { return [] }
        let dressing = scene.dressing
        return items.compactMap { item -> TodayDressingItem? in
            switch item.part {
            case .rod:
                return Track(startFrame: dressing.rod.drawOnStart, values: dressing.rod.drawOn)
                    .value(at: frame).map { item.drawnIn(to: $0) }
            case .ring(let i):
                let step = frame - dressing.rings[i].startFrame
                guard step >= 0, !dressing.ringMotion.isEmpty else { return nil }
                let swing = dressing.ringMotion[min(step, dressing.ringMotion.count - 1)]
                // Turned about where it hangs on the rod, then dropped by offsetY.
                let hook = CGPoint(x: item.bounds.midX, y: dressing.rod.y)
                return item.transformed(CGAffineTransform(translationX: -hook.x, y: -hook.y)
                    .concatenating(CGAffineTransform(rotationAngle: swing.rotationDeg * .pi / 180))
                    .concatenating(CGAffineTransform(translationX: hook.x, y: hook.y + swing.offsetY)))
            case .heroSpatter(let i):
                return Track(startFrame: dressing.spatter[i].startFrame, values: dressing.spatterScale)
                    .value(at: frame).map { item.scaled($0) }
            default:
                return item
            }
        }.filter { !$0.bounds.isNull && $0.bounds.width > 0 && $0.bounds.height > 0 }
    }
}

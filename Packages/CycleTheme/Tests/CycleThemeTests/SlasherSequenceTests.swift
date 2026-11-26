import SwiftUI
import XCTest
@testable import CycleTheme

/// The slasher's timeline lookups at the README's frames (slasher/README.md,
/// section 6: 0, 8, 14, 20, 34, 46, 48 and 61), with values copied from
/// timeline.json.
final class SlasherSequenceTests: XCTestCase {
    private let sequence = SlasherSequence()

    private let input = TodayDressingInput(
        screen: CGSize(width: 402, height: 874),
        header: CGRect(x: 20, y: 76, width: 160, height: 50),
        settingsButton: CGRect(x: 272, y: 76, width: 110, height: 44),
        hero: CGRect(x: 20, y: 148, width: 362, height: 300),
        heroContent: CGRect(x: 56, y: 188, width: 290, height: 220),
        tabBar: CGRect(x: 16, y: 773, width: 370, height: 62),
        tabContents: [CGRect(x: 40, y: 785, width: 46, height: 38)],
        contentRestingBottom: 684)

    func testTheFrameCountsAndCues() {
        XCTAssertEqual(sequence.lastFrame, 61)
        XCTAssertEqual(sequence.interactiveFrame, 47)
        XCTAssertEqual(sequence.todayAppearFrame, 46)
        XCTAssertEqual(sequence.cues, [
            StartUpCue(frame: 8, kind: .sound("ringScrape")), StartUpCue(frame: 8, kind: .haptic(.light)),
            StartUpCue(frame: 15, kind: .sound("knifeSwish")),
            StartUpCue(frame: 16, kind: .sound("stringStab")), StartUpCue(frame: 16, kind: .haptic(.rigid)),
            StartUpCue(frame: 20, kind: .sound("drainGurgle")),
            // The gurgle fades over the last second of the drain and is
            // silent by 46 (README section 4).
            StartUpCue(frame: 34, kind: .fadeOut("drainGurgle", silentBy: 46)),
            StartUpCue(frame: 46, kind: .stop("drainGurgle")), StartUpCue(frame: 46, kind: .haptic(.soft)),
        ])
        XCTAssertEqual(Theme.costumeSlasher.startUp, StartUp(SlasherSequence()))
    }

    func testFrame0IsBlankPaper() {
        XCTAssertFalse(sequence.shot12Shows(at: 0))
        XCTAssertFalse(sequence.shot12Shows(at: 1))
        XCTAssertTrue(sequence.shot12Shows(at: 2))
        XCTAssertNil(sequence.drawOn("rod", at: 0))
        XCTAssertFalse(sequence.drainShows(at: 0))
        XCTAssertEqual(sequence.cutFlash(at: 0), 0)
        XCTAssertNil(sequence.iris(at: 0))
        XCTAssertNil(sequence.dot(at: 0))
        XCTAssertTrue(sequence.dressing(frame: 0, in: input).isEmpty)
    }

    func testFrame8TheCurtainSlides() {
        XCTAssertEqual(sequence.drawOn("rod", at: 2), 0)
        XCTAssertEqual(sequence.drawOn("rod", at: 3), 0.488)
        XCTAssertNil(sequence.drawOn("folds", at: 2), "the folds and rings start at 3")
        XCTAssertEqual(sequence.drawOn("rings", at: 4), 0.488)
        XCTAssertEqual(sequence.drawOn("rod", at: 8), 1)
        XCTAssertEqual(sequence.curtainScale(at: 7), 1)
        XCTAssertEqual(sequence.curtainScale(at: 8), 1)
        XCTAssertEqual(sequence.curtainScale(at: 9), 0.96)
        XCTAssertEqual(sequence.curtainScale(at: 14), 0.12)
        XCTAssertFalse(sequence.victimShows(at: 8))
        XCTAssertTrue(sequence.victimShows(at: 9))
        XCTAssertEqual(sequence.armsScaleY(at: 9), 0.4, "held before the arms start")
        XCTAssertEqual(sequence.armsScaleY(at: 11), 0.55)
    }

    /// The figure is one solid silhouette: where the head and neck overlap
    /// is shadow too, as in the reference, which fills each part on its own.
    func testTheShadowIsSolidWhereTheHeadMeetsTheNeck() {
        let front = SlasherScene.shared.victim.layers[1]
        let parts = sequence.victimShapes(at: 9, layer: front)
        XCTAssertTrue(parts.contains { $0.contains(CGPoint(x: 212, y: 456)) })
    }

    func testFrame14TheKnife() {
        XCTAssertNil(sequence.knifeRotation(at: 13))
        XCTAssertEqual(sequence.knifeRotation(at: 14), 150)
        XCTAssertEqual(sequence.knifeRotation(at: 19), 84)
        XCTAssertEqual(sequence.victimScale(at: 14), 0.97)
        XCTAssertTrue(sequence.speedLines(at: 15).isEmpty)
        XCTAssertEqual(sequence.speedLines(at: 16).count, 3)
        XCTAssertEqual(sequence.speedLines(at: 18).first, "M169.2 300.6 A583.2 583.2 0 0 0 309.6 322.8")
        XCTAssertTrue(sequence.speedLines(at: 19).isEmpty)
    }

    func testFrame20TheCutToTheDrain() {
        XCTAssertEqual(sequence.cutFlash(at: 19), 1)
        XCTAssertEqual(sequence.cutFlash(at: 20), 0)
        XCTAssertTrue(sequence.shot12Shows(at: 19))
        XCTAssertFalse(sequence.shot12Shows(at: 20))
        XCTAssertFalse(sequence.drainShows(at: 19))
        XCTAssertTrue(sequence.drainShows(at: 20))
        XCTAssertEqual(sequence.push(at: 20), 0.85)
        XCTAssertEqual(sequence.streaks(at: 20).rotation, 0)
        XCTAssertEqual(sequence.streaks(at: 20).scale, 1.15)
        XCTAssertEqual(sequence.waterRotation(at: 21), 4)
    }

    func testFrame34TheIrisCloses() {
        XCTAssertNil(sequence.iris(at: 33))
        XCTAssertEqual(sequence.iris(at: 34), 5.2)
        XCTAssertEqual(sequence.push(at: 34), 1.487)
        XCTAssertEqual(sequence.streaks(at: 34).rotation, 181)
        XCTAssertEqual(sequence.streaks(at: 34).scale, 0.525)
        XCTAssertEqual(sequence.waterRotation(at: 34), 90)
        XCTAssertEqual(sequence.iris(at: 45), 1.045)
    }

    func testFrame46TodayAppearsUnderTheClosedIris() throws {
        XCTAssertTrue(sequence.drainShows(at: 45))
        XCTAssertFalse(sequence.drainShows(at: 46))
        XCTAssertEqual(sequence.iris(at: 46), 0.34)
        XCTAssertEqual(sequence.iris(at: 51), 7.5)
        XCTAssertNil(sequence.iris(at: 52))
        XCTAssertNil(sequence.dot(at: 45))
        let dot = try XCTUnwrap(sequence.dot(at: 46))
        XCTAssertEqual(dot.w, 54, accuracy: 1e-9, "60 pt, popped 0.9")
        XCTAssertEqual(dot.cx, 195)
        XCTAssertEqual(dot.cy, 430)
        XCTAssertEqual(try XCTUnwrap(sequence.dot(at: 47)).w, 69, accuracy: 1e-9)
        XCTAssertTrue(sequence.state(at: 46).todayVisible)
        XCTAssertFalse(sequence.state(at: 46).todayInteractive)
        XCTAssertTrue(sequence.state(at: 47).todayInteractive)
        let hero = try XCTUnwrap(sequence.hero(frame: 46))
        XCTAssertEqual(hero.frontOpacity, 0)
        XCTAssertEqual(hero.backOpacity, 0)
        XCTAssertEqual(hero.contentOpacity, 0)
        XCTAssertEqual(hero.contentOffsetY, 8)
    }

    func testFrame48TheDotGrowsOntoTheHero() throws {
        XCTAssertEqual(try XCTUnwrap(sequence.dot(at: 48)).w, 60)
        let grown = try XCTUnwrap(sequence.dot(at: 49))
        XCTAssertEqual([grown.cx, grown.cy, grown.w, grown.h], [195, 395, 130.5, 121.5])
        XCTAssertEqual(grown.horizontal, [0.52, 0.48, 0.505, 0.495])
        XCTAssertEqual(sequence.handoverFrame, 55)
        XCTAssertEqual(sequence.referenceHero, CGRect(x: 24, y: 137, width: 342, height: 306))
        XCTAssertNotNil(sequence.dot(at: 54))
        XCTAssertNil(sequence.dot(at: 55), "the hero draws it from the handover")
        let landed = try XCTUnwrap(sequence.hero(frame: 55))
        XCTAssertEqual(landed.frontOpacity, 1)
        XCTAssertEqual(landed.frontScale, CGSize(width: 1, height: 1))
        XCTAssertEqual(landed.backOpacity, 0)
        let jiggle = try XCTUnwrap(sequence.hero(frame: 56))
        XCTAssertEqual(jiggle.frontScale, CGSize(width: 354.0 / 342, height: 296.0 / 306))
        XCTAssertEqual(jiggle.backOpacity, 0.5)
        XCTAssertEqual(jiggle.contentOpacity, 0)
        XCTAssertEqual(sequence.hero(frame: 57)?.contentOpacity, 0.6)
        XCTAssertEqual(sequence.hero(frame: 57)?.contentOffsetY, 3)
    }

    /// The pop happens on the plughole, where the iris opens, wherever the
    /// measured hero is: only the growth heads for the hero.
    func testThePopStaysOnThePlughole() throws {
        let space = DesignSpace(screen: CGSize(width: 440, height: 956))
        let hero = CGRect(x: 20, y: 148, width: 400, height: 300)
        let plughole = space.point(CGPoint(x: 195, y: 430))
        for (frame, size) in [(46, 54.0), (47, 69.0), (48, 60.0)] {
            let rect = try XCTUnwrap(sequence.dotRect(at: frame, space: space, hero: hero))
            XCTAssertEqual(rect.midX, plughole.x, accuracy: 1e-6, "frame \(frame)")
            XCTAssertEqual(rect.midY, plughole.y, accuracy: 1e-6, "frame \(frame)")
            XCTAssertEqual(rect.width, size * space.scale, accuracy: 1e-6, "frame \(frame)")
            XCTAssertEqual(rect.height, size * space.scale, accuracy: 1e-6, "frame \(frame)")
        }
    }

    func testTheDressingComesIn() throws {
        XCTAssertTrue(sequence.dressing(frame: 49, in: input).isEmpty, "the rod draws in from 50")
        let at51 = Set(sequence.dressing(frame: 51, in: input).map(\.part))
        XCTAssertTrue(at51.contains(.rod))
        // Each ring starts 40 pt up, above the screen, and drops into view a
        // frame later.
        XCTAssertFalse(at51.contains(.ring(0)))
        XCTAssertFalse(Set(sequence.dressing(frame: 52, in: input).map(\.part)).contains(.ring(0)))
        let at53 = sequence.dressing(frame: 53, in: input)
        XCTAssertFalse(Set(at53.map(\.part)).contains(.ring(1)), "starts at 53, above the screen")
        let settled = TodayDressing.items(for: .slasher, in: input)
        let dropping = try XCTUnwrap(at53.first { $0.part == .ring(0) })
        let hanging = try XCTUnwrap(settled.first { $0.part == .ring(0) })
        // Compared by path: the ring drops from behind the status bar, which
        // clips its drawn bounds.
        XCTAssertEqual(dropping.layers[0].path.boundingRect.midY - hanging.layers[0].path.boundingRect.midY, -8,
                       accuracy: 1e-6, "8 pt above the rod")
        // The spatter pops from each dot's own frame: 0 at 54, 1.4 at 55.
        XCTAssertFalse(Set(sequence.dressing(frame: 54, in: input).map(\.part)).contains(.heroSpatter(0)))
        let popped = try XCTUnwrap(sequence.dressing(frame: 55, in: input).first { $0.part == .heroSpatter(0) })
        let resting = try XCTUnwrap(settled.first { $0.part == .heroSpatter(0) })
        XCTAssertEqual(popped.bounds.width, resting.bounds.width * 1.4, accuracy: 1e-6)
        XCTAssertFalse(Set(sequence.dressing(frame: 55, in: input).map(\.part)).contains(.heroSpatter(4)), "pops at 57")
    }

    func testFrame61IsTheRealView() {
        XCTAssertNil(sequence.hero(frame: 61))
        XCTAssertNil(sequence.hero(frame: 59), "settled once the jiggle and fades end")
        XCTAssertNil(sequence.dot(at: 61))
        XCTAssertNil(sequence.iris(at: 61))
        XCTAssertEqual(sequence.dressing(frame: 61, in: input).map(\.part),
                       TodayDressing.items(for: .slasher, in: input).map(\.part))
    }
}

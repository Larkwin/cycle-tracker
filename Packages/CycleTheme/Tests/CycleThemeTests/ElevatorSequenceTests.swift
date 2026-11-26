import SwiftUI
import XCTest
@testable import CycleTheme

/// The elevator's timeline lookups at the README's frames (elevator/README.md,
/// section 6: 0, 13, 22, 28, 31, 44 and 61), with values copied from
/// timeline.json.
final class ElevatorSequenceTests: XCTestCase {
    private let sequence = ElevatorSequence()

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
        XCTAssertEqual(sequence.interactiveFrame, 30)
        XCTAssertEqual(sequence.todayAppearFrame, 30)
        XCTAssertEqual(sequence.cues, [StartUpCue(frame: 13, kind: .sound("ding")),
                                       StartUpCue(frame: 13, kind: .haptic(.light))])
        XCTAssertEqual(Theme.costumeElevator.startUp, StartUp(ElevatorSequence()))
    }

    func testFrame0IsBlankPaper() {
        XCTAssertTrue(sequence.sceneShows(at: 0))
        for group in ["outerFrame", "innerFrame", "doors", "details", "perspective"] {
            XCTAssertNil(sequence.drawOn(group, at: 0), group)
        }
        XCTAssertNil(sequence.needleRotation(at: 0))
        XCTAssertFalse(sequence.lampLit(at: 0))
        XCTAssertNil(sequence.ding(at: 0))
        XCTAssertNil(sequence.trickleProgress(at: 0))
        XCTAssertNil(sequence.poolScale(at: 0))
        XCTAssertNil(sequence.waveScale(at: 0))
        XCTAssertTrue(sequence.drops(at: 0).isEmpty)
        XCTAssertNil(sequence.drain(at: 0))
        XCTAssertEqual(sequence.doorsOpen(at: 0), 0)
        XCTAssertEqual(sequence.hero(frame: 0)?.frontOpacity, 0)
        XCTAssertTrue(sequence.dressing(frame: 0, in: input).isEmpty)
    }

    func testFrame13IsTheDing() {
        XCTAssertEqual(sequence.drawOn("outerFrame", at: 13), 1)
        XCTAssertEqual(sequence.drawOn("perspective", at: 13), 0.995)
        XCTAssertEqual(sequence.needleRotation(at: 13), 68, "overshooting on the ding")
        XCTAssertTrue(sequence.lampLit(at: 13))
        XCTAssertFalse(sequence.lampLit(at: 12))
        let ding = try! XCTUnwrap(sequence.ding(at: 13))
        XCTAssertEqual(ding.scale, 0)
        XCTAssertEqual(sequence.ding(at: 14)?.scale, 1.35)
        XCTAssertEqual(sequence.ding(at: 14)?.rotation, -6)
        XCTAssertEqual(sequence.ding(at: 14)?.marks, CGPoint(x: -3, y: -2))
        XCTAssertEqual(sequence.shudder(at: 13), .zero)
        XCTAssertEqual(sequence.shudder(at: 14), CGPoint(x: 2, y: -1))
        XCTAssertNil(sequence.trickleProgress(at: 13))
        XCTAssertEqual(sequence.doorsOpen(at: 13), 0)
    }

    func testFrame22TheDoorsOpenAndTheWaveRises() {
        XCTAssertNil(sequence.trickleProgress(at: 22), "the trickle is removed at 22")
        XCTAssertEqual(sequence.trickleProgress(at: 21), 1)
        XCTAssertEqual(sequence.poolScale(at: 22), CGSize(width: 0.3, height: 0.7))
        XCTAssertEqual(sequence.doorsOpen(at: 22), 0.38)
        XCTAssertEqual(sequence.waveScale(at: 22), 0.35)
        XCTAssertTrue(sequence.drops(at: 22).isEmpty)
        XCTAssertEqual(sequence.ding(at: 22)?.scale, 1)
        XCTAssertEqual(sequence.shudder(at: 22), .zero)
    }

    func testFrame28TheRedLayerFillsTheScreen() throws {
        XCTAssertTrue(sequence.sceneShows(at: 28))
        XCTAssertEqual(sequence.waveScale(at: 28), 3.2)
        let drops = sequence.drops(at: 28)
        XCTAssertEqual(drops.count, 8)
        let first = try XCTUnwrap(drops.first)
        XCTAssertEqual([first.frame.x, first.frame.y, first.frame.rotationDeg, first.frame.scale],
                       [-130, -306, -118.2, 2.4])
        XCTAssertEqual(sequence.drain(at: 28)?.rect, CGRect(x: -12, y: -12, width: 414, height: 868))
        XCTAssertTrue(sequence.dressing(frame: 28, in: input).isEmpty, "the leftovers appear at 29")
    }

    func testFrame31TheRedDrainsAndTodayIsThere() {
        XCTAssertFalse(sequence.sceneShows(at: 31))
        XCTAssertEqual(sequence.drain(at: 31)?.rect, CGRect(x: -5.5, y: 14.8, width: 401, height: 766.8))
        XCTAssertTrue(sequence.state(at: 31).todayVisible)
        XCTAssertTrue(sequence.state(at: 31).todayInteractive)
        XCTAssertEqual(sequence.hero(frame: 31)?.frontOpacity, 0)
        let parts = Set(sequence.dressing(frame: 31, in: input).map(\.part))
        XCTAssertTrue(parts.contains(.topBand))
        XCTAssertTrue(parts.contains(.topDrip(0)), "starts at 31")
        XCTAssertFalse(parts.contains(.topDrip(1)), "starts at 32")
        XCTAssertFalse(parts.contains(.heroSpatter(0)), "pops at 38")
    }

    /// The drips start slid up and creep down to full length.
    func testADripCreepsDown() throws {
        let sliding = try XCTUnwrap(sequence.dressing(frame: 31, in: input).first { $0.part == .topDrip(0) })
        let final = try XCTUnwrap(TodayDressing.items(for: .elevator, in: input).first { $0.part == .topDrip(0) })
        XCTAssertEqual(sliding.bounds.maxY, final.bounds.maxY - 30.2, accuracy: 0.01)
    }

    /// At 38 the red layer is the hero's own frame, so the hero takes over
    /// there, drawing the timeline's per-frame radii (already wobbling at 38)
    /// at its own size; the jiggle settles by 44.
    func testTheHandover() throws {
        XCTAssertEqual(sequence.handoverFrame, 38)
        XCTAssertEqual(sequence.drain(at: 37)?.rect.width, 342.7)
        XCTAssertNil(sequence.drain(at: 38))
        let handover = try XCTUnwrap(sequence.hero(frame: 38))
        XCTAssertEqual(handover.front, OrganicBlobShape(horizontal: [0.61, 0.39, 0.55, 0.45],
                                                        vertical: [0.49, 0.57, 0.49, 0.57]))
        XCTAssertEqual(handover.frontScale, CGSize(width: 1, height: 1))
        XCTAssertEqual(handover.frontOpacity, 1)
        XCTAssertEqual(handover.backOpacity, 0)
        let jiggle = try XCTUnwrap(sequence.hero(frame: 39))
        XCTAssertEqual(jiggle.frontScale.width, 354.0 / 342, accuracy: 0.0001)
        XCTAssertEqual(jiggle.frontScale.height, 296.0 / 306, accuracy: 0.0001)
        XCTAssertNil(sequence.hero(frame: 44), "settled")
        XCTAssertNil(sequence.hero(frame: 61))
    }

    /// The red layer maps from the screen onto the measured hero, component
    /// by component, landing on it exactly.
    func testTheRedLandsOnTheMeasuredHero() {
        let screen = CGRect(x: -12, y: -12, width: 426, height: 898)
        let hero = CGRect(x: 20, y: 148, width: 362, height: 300)
        let first = CGRect(x: -12, y: -12, width: 414, height: 868)
        let reference = CGRect(x: 24, y: 137, width: 342, height: 306)
        XCTAssertEqual(RectMapping.map(first, from: first, to: reference, onFrom: screen, onTo: hero), screen)
        XCTAssertEqual(RectMapping.map(reference, from: first, to: reference, onFrom: screen, onTo: hero), hero)
    }

    func testFrame61IsTheRealView() {
        XCTAssertNil(sequence.hero(frame: 61))
        XCTAssertEqual(sequence.dressing(frame: 61, in: input).map(\.part),
                       TodayDressing.items(for: .elevator, in: input).map(\.part))
    }

    /// Frames 0–3 are blank white: the closed doors overlap by 1 pt as in the
    /// reference, and the blood wall behind them waits until they open.
    func testTheClosedDoorsHideTheWall() {
        let x = sequence.doorLeafX(at: 0)
        XCTAssertEqual(x.left, 85)
        XCTAssertEqual(x.right, 195, "the right leaf's origin in the reference")
        XCTAssertFalse(sequence.bloodWallShows(at: 0))
        XCTAssertFalse(sequence.bloodWallShows(at: 19), "the doors start opening at 20")
        XCTAssertTrue(sequence.bloodWallShows(at: 20))
        XCTAssertEqual(sequence.doorLeafX(at: 26).right, 195 + 111)
    }

    /// On the smallest iPhone, a line that runs to the design space's edges
    /// still reaches the screen's while the elevator shudders.
    func testEdgeLinesStayOnTheEdgesThroughTheShudder() {
        let space = DesignSpace(screen: CGSize(width: 375, height: 667))
        var floor = Path()
        floor.move(to: CGPoint(x: 0, y: 700))
        floor.addLine(to: CGPoint(x: 390, y: 700))
        for frame in 13...18 {
            let shake = sequence.shudder(at: frame)
            let line = sequence.edgeLine(floor, shake: shake, space: space).boundingRect
            XCTAssertEqual(line.minX, shake.x * space.scale, accuracy: 1e-6, "frame \(frame)")
            XCTAssertEqual(line.maxX, 375 + shake.x * space.scale, accuracy: 1e-6, "frame \(frame)")
        }
    }
}

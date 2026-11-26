import SwiftUI
import XCTest
@testable import CycleTheme

/// The gothic vampire's timeline lookups at the README's frames
/// (vampire/README.md, section 6: 0, 3, 11, 24, 28 and 40), with values copied
/// from timeline.json.
final class VampireSequenceTests: XCTestCase {
    private let sequence = VampireSequence()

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
        XCTAssertEqual(sequence.lastFrame, 40)
        XCTAssertEqual(sequence.interactiveFrame, 28)
        XCTAssertEqual(sequence.todayAppearFrame, 28)
        XCTAssertEqual(sequence.cues, [
            StartUpCue(frame: 4, kind: .sound("thunder")), StartUpCue(frame: 4, kind: .haptic(.heavy)),
            StartUpCue(frame: 11, kind: .sound("creak")), StartUpCue(frame: 11, kind: .haptic(.light)),
            StartUpCue(frame: 14, kind: .sound("creak")), StartUpCue(frame: 14, kind: .haptic(.light)),
            StartUpCue(frame: 17, kind: .sound("lidScrape")), StartUpCue(frame: 19, kind: .sound("wingFlutter")),
            StartUpCue(frame: 28, kind: .sound("thunder")), StartUpCue(frame: 28, kind: .haptic(.rigid)),
        ])
        XCTAssertEqual(Theme.costumeVampire.startUp, StartUp(VampireSequence()))
    }

    func testFrame0IsDark() {
        XCTAssertTrue(sequence.sceneShows(at: 0))
        XCTAssertFalse(sequence.floorShows(at: 0))
        XCTAssertFalse(sequence.coffinShows(at: 0))
        XCTAssertEqual(sequence.flash1(at: 0), 0)
        XCTAssertEqual(sequence.strike1(at: 0), 0)
        XCTAssertTrue(sequence.burstBats(at: 0).isEmpty)
        XCTAssertTrue(sequence.dressing(frame: 0, in: input).isEmpty)
    }

    func testFrame3TheFirstStrikeShowsTheCoffin() {
        XCTAssertTrue(sequence.floorShows(at: 3))
        XCTAssertTrue(sequence.coffinShows(at: 3))
        XCTAssertEqual(sequence.strike1(at: 3), 1)
        XCTAssertEqual(sequence.flash1(at: 3), 0.1)
        XCTAssertEqual(sequence.flash1(at: 4), 0.85)
        XCTAssertNil(sequence.drawOn("coffinOutlineAndHandles", at: 3), "the gold lines start at 4")
        XCTAssertEqual(sequence.drawOn("coffinOutlineAndHandles", at: 4), 0)
    }

    func testFrame11TheFirstCreak() {
        let lid = sequence.lid(at: 11)
        XCTAssertEqual([lid.x, lid.y, lid.rotationDeg], [2, -3, 1])
        XCTAssertTrue(sequence.glowShows(at: 11))
        XCTAssertFalse(sequence.glowShows(at: 9))
        XCTAssertEqual(sequence.drawOn("lidTrim", at: 11), 0.995)
    }

    func testFrame24TheLidIsOffAndBatsBurstOut() {
        let lid = sequence.lid(at: 24)
        XCTAssertEqual([lid.x, lid.y, lid.rotationDeg], [150, 110, 20])
        XCTAssertEqual(sequence.burstBats(at: 24).count, 12)
        let first = sequence.burstBats(at: 19).first
        XCTAssertEqual(first?.flight.x, 192.4)
        XCTAssertEqual(first?.flight.scale, 0.3)
        XCTAssertEqual(first?.wingsUp, true, "phase 0 starts wings up")
        XCTAssertEqual(sequence.burstBats(at: 20).first?.wingsUp, false, "and alternates every frame")
    }

    func testFrame28TheSecondFlashHidesTheCut() throws {
        XCTAssertFalse(sequence.sceneShows(at: 28))
        XCTAssertEqual(sequence.flash2(at: 28), 0.92)
        XCTAssertEqual(sequence.strike2(at: 28), 1)
        XCTAssertTrue(sequence.burstBats(at: 28).isEmpty)
        XCTAssertEqual(sequence.scatterBats(at: 28).count, 6)
        XCTAssertTrue(sequence.state(at: 28).todayVisible)
        XCTAssertTrue(sequence.state(at: 28).todayInteractive)
        let hero = try XCTUnwrap(sequence.hero(frame: 28))
        XCTAssertEqual(hero.frontScale, CGSize(width: 0.9, height: 0.9))
        XCTAssertEqual(hero.backOpacity, 0)
        XCTAssertEqual(hero.contentOpacity, 0)
        XCTAssertEqual(sequence.hero(frame: 29)?.frontScale.width, 1.05)
    }

    func testTheDressingComesIn() {
        XCTAssertTrue(sequence.dressing(frame: 27, in: input).isEmpty)
        let at31 = Set(sequence.dressing(frame: 31, in: input).map(\.part))
        XCTAssertTrue(at31.contains(.cobweb), "drawing in from 30")
        XCTAssertTrue(at31.contains(.perchedBat), "flying in from 31")
        XCTAssertFalse(at31.contains(.hangingBat(0)), "drops in at 33")
        // It starts 70 pt above the screen at 33 and drops into view at 34.
        XCTAssertFalse(Set(sequence.dressing(frame: 33, in: input).map(\.part)).contains(.hangingBat(0)))
        let at34 = Set(sequence.dressing(frame: 34, in: input).map(\.part))
        XCTAssertTrue(at34.contains(.hangingBat(0)))
        XCTAssertFalse(at34.contains(.hangingBat(1)), "drops in at 35")
    }

    func testFrame40IsTheRealView() {
        XCTAssertNil(sequence.hero(frame: 40))
        XCTAssertNil(sequence.hero(frame: 33), "settled once the pop and fades end")
        XCTAssertEqual(sequence.dressing(frame: 40, in: input).map(\.part),
                       TodayDressing.items(for: .vampire, in: input).map(\.part))
    }
}

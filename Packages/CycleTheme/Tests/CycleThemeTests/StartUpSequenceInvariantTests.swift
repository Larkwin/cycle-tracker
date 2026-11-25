import SwiftUI
import XCTest
@testable import CycleTheme

/// Every costume's start-up animation keeps the rules all sequences share
/// (docs/costume-launch/README.md, section 3; Req 11.10): Today shows, then is
/// usable within its cap, everything ends within 6 s, and the last frame is the
/// real view, so the overlay can go without a jump.
final class StartUpSequenceInvariantTests: XCTestCase {
    private var sequences: [(Theme, any StartUpSequence)] {
        Theme.costumes.compactMap { theme in theme.startUp.map { (theme, $0.sequence) } }
    }

    private let input = TodayDressingInput(
        screen: CGSize(width: 402, height: 874),
        header: CGRect(x: 20, y: 76, width: 160, height: 50),
        settingsButton: CGRect(x: 272, y: 76, width: 110, height: 44),
        hero: CGRect(x: 20, y: 148, width: 362, height: 300),
        heroContent: CGRect(x: 56, y: 188, width: 290, height: 220),
        tabBar: CGRect(x: 16, y: 773, width: 370, height: 62),
        tabContents: [CGRect(x: 40, y: 785, width: 46, height: 38), CGRect(x: 131, y: 785, width: 52, height: 38),
                      CGRect(x: 222, y: 785, width: 48, height: 38), CGRect(x: 314, y: 785, width: 40, height: 38)],
        contentRestingBottom: 684)

    func testEveryCostumeThatHasAnAnimationKeepsTheRules() {
        for (theme, sequence) in sequences {
            let name = theme.name
            XCTAssertEqual(sequence.variant?.themeID, theme.id, name)
            XCTAssertLessThanOrEqual(sequence.todayAppearFrame, sequence.interactiveFrame, name)
            XCTAssertLessThanOrEqual(sequence.interactiveFrame, sequence.lastFrame, name)
            // Usable by 2.5 s; the slasher's slow drain shot is the agreed
            // exception, at 4 s (Req 11.10).
            let cap = theme.id == .costumeSlasher ? 48 : 30
            XCTAssertLessThanOrEqual(sequence.interactiveFrame, cap, name)
            XCTAssertLessThanOrEqual(Double(sequence.lastFrame) / 12, 6, "\(name) ends within 6 s")
            XCTAssertNil(sequence.hero(frame: sequence.lastFrame), "\(name): the end is the real hero")
            let last = sequence.dressing(frame: sequence.lastFrame, in: input)
            let final = TodayDressing.items(for: sequence.variant!, in: input)
            XCTAssertEqual(last.map(\.part), final.map(\.part), name)
            for (a, b) in zip(last, final) {
                XCTAssertEqual(a.bounds.minX, b.bounds.minX, accuracy: 0.01, "\(name): \(a.part)")
                XCTAssertEqual(a.bounds.minY, b.bounds.minY, accuracy: 0.01, "\(name): \(a.part)")
                XCTAssertEqual(a.bounds.width, b.bounds.width, accuracy: 0.01, "\(name): \(a.part)")
                XCTAssertEqual(a.bounds.height, b.bounds.height, accuracy: 0.01, "\(name): \(a.part)")
            }
            for frame in 0...sequence.lastFrame {
                if let hero = sequence.hero(frame: frame), frame >= sequence.lastFrame {
                    XCTFail("\(name): a hero override at \(frame): \(hero)")
                }
            }
            let cueFrames = sequence.cues.map(\.frame)
            XCTAssertEqual(cueFrames, cueFrames.sorted(), "\(name): cues in order")
            XCTAssertTrue(cueFrames.allSatisfy { (0...sequence.lastFrame).contains($0) }, name)
        }
    }

    /// The dressing moves during the animation: it is not just the final state
    /// from the first frame.
    func testTheDressingIsAnimated() {
        for (theme, sequence) in sequences {
            let early = sequence.dressing(frame: sequence.todayAppearFrame - 1, in: input)
            let final = TodayDressing.items(for: sequence.variant!, in: input)
            XCTAssertNotEqual(early.map(\.part), final.map(\.part), "\(theme.name): nothing is there yet")
        }
    }
}

/// Before its start a track's element is hidden (timeline.json, `about`).
final class TrackVisibilityTests: XCTestCase {
    func testAnOptionalLookupIsNilBeforeTheStart() {
        let track = Track(startFrame: 24, values: [0.9, 1.27])
        XCTAssertNil(track.value(at: 23))
        XCTAssertEqual(track.value(at: 24), 0.9)
        XCTAssertEqual(track.value(at: 99), 1.27)
    }
}

/// A frame-0 cue fires on the first drawing.
final class StartUpCueFrameZeroTests: XCTestCase {
    func testAFrameZeroCueFiresFirst() {
        let cue = StartUpCue(frame: 0, kind: .haptic(.light))
        XCTAssertEqual(StartUpCue.due([cue], after: nil, through: 0), [cue])
        XCTAssertEqual(StartUpCue.due([cue], after: 0, through: 5), [])
    }
}

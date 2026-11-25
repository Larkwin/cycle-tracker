import SwiftUI
import XCTest
@testable import CycleTheme

/// The start-up player's timing and rules (docs/costume-launch/README.md,
/// section 3): drawings on twos from wall-clock time, values held per frame
/// and clamped, cues fired once per frame crossed, and when it plays at all.
final class StartUpClockTests: XCTestCase {
    func testFramesAreFlooredAt12ASecond() {
        XCTAssertEqual(StartUpClock.frame(elapsed: 0, lastFrame: 61), 0)
        XCTAssertEqual(StartUpClock.frame(elapsed: 0.083, lastFrame: 61), 0)
        XCTAssertEqual(StartUpClock.frame(elapsed: 0.084, lastFrame: 61), 1)
        XCTAssertEqual(StartUpClock.frame(elapsed: 2.5, lastFrame: 61), 30)
    }

    /// Every k/12 lands on frame k, never one short: the mockup got stuck one
    /// frame short through floating-point rounding.
    func testEveryFrameBoundaryLandsOnItsFrame() {
        for k in 0...61 {
            XCTAssertEqual(StartUpClock.frame(elapsed: Double(k) / 12, lastFrame: 61), k, "k = \(k)")
            XCTAssertEqual(StartUpClock.frame(elapsed: Double(k) * (1.0 / 12.0), lastFrame: 61), k, "k = \(k)")
        }
    }

    func testFramesClampToTheStartAndTheEnd() {
        XCTAssertEqual(StartUpClock.frame(elapsed: -1, lastFrame: 61), 0)
        XCTAssertEqual(StartUpClock.frame(elapsed: 5.17, lastFrame: 61), 62 - 1)
        XCTAssertEqual(StartUpClock.frame(elapsed: 60, lastFrame: 61), 61)
    }

    /// A hitch skips frames: the animation never slows down.
    func testAHitchSkipsFramesWithoutSlowing() {
        let start = Date(timeIntervalSinceReferenceDate: 1000)
        let clock = StartUpClock(start: start, lastFrame: 61)
        XCTAssertEqual(clock.frame(at: start.addingTimeInterval(1.0)), 12)
        // The main thread stalls for 0.7 s: the next drawing is frame 20.
        XCTAssertEqual(clock.frame(at: start.addingTimeInterval(1.7)), 20)
    }

    /// The last drawing shows for one frame's time, then it is finished.
    func testItFinishesOneFrameAfterTheLastDrawing() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let clock = StartUpClock(start: start, lastFrame: 61)
        XCTAssertFalse(clock.isFinished(at: start.addingTimeInterval(61.0 / 12)))
        XCTAssertFalse(clock.isFinished(at: start.addingTimeInterval(61.9 / 12)))
        XCTAssertTrue(clock.isFinished(at: start.addingTimeInterval(62.0 / 12)))
    }
}

final class TrackTests: XCTestCase {
    func testValuesApplyFromTheirFrameAndHold() {
        let track = Track(startFrame: 13, values: [0, 1.35, 0.86, 1.08, 0.97, 1])
        XCTAssertEqual(track[13], 0)
        XCTAssertEqual(track[14], 1.35)
        XCTAssertEqual(track[18], 1)
        XCTAssertEqual(track[19], 1, "the last value holds")
        XCTAssertEqual(track[200], 1)
    }

    /// Before its start a track holds its first value. Whether the thing it
    /// moves is drawn yet is up to the sequence's appear frames.
    func testBeforeItsStartATrackHoldsItsFirstValue() {
        let track = Track(startFrame: 22, values: [0.35, 0.5])
        XCTAssertEqual(track[0], 0.35)
        XCTAssertEqual(track[21], 0.35)
    }
}

final class StartUpCueTests: XCTestCase {
    private let cues = [
        StartUpCue(frame: 4, kind: .sound("thunder")), StartUpCue(frame: 4, kind: .haptic(.heavy)),
        StartUpCue(frame: 11, kind: .sound("creak")), StartUpCue(frame: 14, kind: .sound("creak")),
        StartUpCue(frame: 28, kind: .sound("thunder")),
    ]

    func testEveryFrameCrossedFiresItsCuesOnceInOrder() {
        XCTAssertEqual(StartUpCue.due(cues, after: nil, through: 0), [])
        XCTAssertEqual(StartUpCue.due(cues, after: nil, through: 4), Array(cues[0...1]))
        XCTAssertEqual(StartUpCue.due(cues, after: 4, through: 4), [], "a frame drawn twice fires nothing again")
        // A hitch from 5 to 15 still fires both creaks, in order.
        XCTAssertEqual(StartUpCue.due(cues, after: 5, through: 15), Array(cues[2...3]))
        XCTAssertEqual(StartUpCue.due(cues, after: 15, through: 61), [cues[4]])
    }
}

final class StartUpGateTests: XCTestCase {
    private func conditions(_ change: (inout StartUpGate.Conditions) -> Void = { _ in }) -> StartUpGate.Conditions {
        var conditions = StartUpGate.Conditions(
            theme: Theme.costumeElevator, startUp: StartUp(TinySequence()), isTrackerMode: true,
            destinationIsToday: true, isUnlocked: true, isFirstTimeThisLaunch: true,
            reduceMotion: false, voiceOver: false)
        change(&conditions)
        return conditions
    }

    func testItPlaysOnlyWhenEverythingHolds() {
        XCTAssertTrue(StartUpGate.shouldPlay(conditions()))
        XCTAssertFalse(StartUpGate.shouldPlay(conditions { $0.theme = .dusk }), "a neutral theme")
        XCTAssertFalse(StartUpGate.shouldPlay(conditions { $0.startUp = nil }), "a costume with no animation")
        XCTAssertFalse(StartUpGate.shouldPlay(conditions { $0.isTrackerMode = false }), "onboarding or viewer-only")
        XCTAssertFalse(StartUpGate.shouldPlay(conditions { $0.destinationIsToday = false }), "another tab or an invite")
        XCTAssertFalse(StartUpGate.shouldPlay(conditions { $0.isUnlocked = false }), "never over the lock")
        XCTAssertFalse(StartUpGate.shouldPlay(conditions { $0.isFirstTimeThisLaunch = false }), "once per cold launch")
        XCTAssertFalse(StartUpGate.shouldPlay(conditions { $0.reduceMotion = true }), "Reduce Motion: none")
        XCTAssertFalse(StartUpGate.shouldPlay(conditions { $0.voiceOver = true }), "VoiceOver: skipped")
    }

    /// "Play start-up" in Settings plays again after the launch took its flag,
    /// under every other condition still.
    func testAReplayPlaysAfterTheLaunchTookItsFlag() {
        func replay(_ change: (inout StartUpGate.Conditions) -> Void = { _ in }) -> StartUpGate.Conditions {
            conditions {
                $0.isFirstTimeThisLaunch = false
                $0.isReplay = true
                change(&$0)
            }
        }
        XCTAssertTrue(StartUpGate.shouldPlay(replay()))
        XCTAssertFalse(StartUpGate.shouldPlay(replay { $0.theme = .dusk }), "a neutral theme")
        XCTAssertFalse(StartUpGate.shouldPlay(replay { $0.startUp = nil }), "a costume with no animation")
        XCTAssertFalse(StartUpGate.shouldPlay(replay { $0.isTrackerMode = false }), "viewer-only")
        XCTAssertFalse(StartUpGate.shouldPlay(replay { $0.destinationIsToday = false }), "an invite over Today")
        XCTAssertFalse(StartUpGate.shouldPlay(replay { $0.isUnlocked = false }), "never over the lock")
        XCTAssertFalse(StartUpGate.shouldPlay(replay { $0.reduceMotion = true }), "Reduce Motion: none")
        XCTAssertFalse(StartUpGate.shouldPlay(replay { $0.voiceOver = true }), "VoiceOver: skipped")
    }
}

/// Where Today stands at each frame: hidden, then visible, then usable.
final class StartUpSequenceStateTests: XCTestCase {
    func testTodayIsHiddenThenShownThenUsable() {
        let sequence = TinySequence()
        for frame in 0..<6 {
            let state = sequence.state(at: frame)
            XCTAssertFalse(state.todayVisible, "\(frame)")
            XCTAssertFalse(state.todayInteractive, "\(frame)")
            XCTAssertTrue(state.sceneCatchesTaps, "before the interactive frame a tap skips")
        }
        XCTAssertTrue(sequence.state(at: 6).todayVisible)
        XCTAssertFalse(sequence.state(at: 11).todayInteractive)
        for frame in 12...24 {
            let state = sequence.state(at: frame)
            XCTAssertTrue(state.todayVisible)
            XCTAssertTrue(state.todayInteractive, "Today takes taps and VoiceOver from frame 12")
            XCTAssertFalse(state.sceneCatchesTaps, "\(frame)")
        }
        XCTAssertFalse(sequence.state(at: 23).isLast)
        XCTAssertTrue(sequence.state(at: 24).isLast)
    }

    /// By default a sequence leaves the hero alone and dresses Today in its
    /// variant's final state, so the end state is the real view.
    func testTheDefaultsAreTheFinalStaticState() {
        let input = TodayDressingInput(screen: CGSize(width: 402, height: 874),
                                       header: CGRect(x: 20, y: 76, width: 160, height: 50),
                                       settingsButton: CGRect(x: 272, y: 76, width: 110, height: 44))
        var elevator = TinySequence()
        elevator.variant = .elevator
        XCTAssertNil(elevator.hero(frame: 0))
        XCTAssertEqual(elevator.dressing(frame: 24, in: input).map(\.part),
                       TodayDressing.items(for: .elevator, in: input).map(\.part))
        XCTAssertEqual(TinySequence().dressing(frame: 24, in: input).count, 0, "no variant, no dressing")
    }

    func testAnUnchangedHeroOverrideIsTheSettledHero() {
        XCTAssertEqual(HeroOverride(), .settled)
        XCTAssertTrue(HeroOverride.settled.isSettled)
        XCTAssertFalse(HeroOverride(frontOpacity: 0).isSettled)
        XCTAssertFalse(HeroOverride(front: OrganicBlobShape(horizontal: [0.5, 0.5, 0.5, 0.5],
                                                            vertical: [0.5, 0.5, 0.5, 0.5])).isSettled)
    }
}

/// A minimal sequence: shown at 6, usable at 12, done at 24.
struct TinySequence: StartUpSequence {
    var id = "tiny"
    var variant: CostumeVariant?
    var lastFrame = 24
    var interactiveFrame = 12
    var todayAppearFrame = 6
    var cues: [StartUpCue] = []

    func drawScene(frame: Int, context: inout GraphicsContext, size: CGSize, anchors: TodayDressingInput) {}
}

import AVFoundation
import CycleTheme
import XCTest
@testable import CycleTracker

/// Sound and haptics for a start-up animation (implementation plan,
/// phase 7), driven through `StartUpPlayback` the way the tabs drive it:
/// every cue fires once and in order, a hitch included; a skip stops every
/// sound once and nothing fires after it; the natural end lets sounds ring
/// out; the gurgle is silent by frame 46 however late its fade fires.
@MainActor
final class StartUpCuePlayerTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }
    private func frame(_ n: Int) -> Date { at(Double(n) / 12 + 0.001) }

    /// The Shower's playback with a cue player on a recording output, wired
    /// as the tabs wire it.
    private func shower() -> (StartUpPlayback, StartUpCuePlayer, RecordingCueOutput) {
        let output = RecordingCueOutput()
        let player = StartUpCuePlayer(output: output)
        let playback = StartUpPlayback(StartUp(SlasherSequence()), start: start)
        player.start(playback.sequence)
        playback.onCues = { cues, frame in player.perform(cues, at: frame) }
        playback.onSkip = { player.stop() }
        return (playback, player, output)
    }

    func testEachCuePlaysOnceInOrderAcrossAHitch() {
        let (playback, _, output) = shower()
        playback.advance(to: frame(0))
        playback.advance(to: frame(9))
        // The main thread stalls from 9 to 40: everything crossed still fires,
        // and the gurgle's fade takes only the half second left before 46.
        playback.advance(to: frame(40))
        playback.advance(to: frame(47))
        playback.advance(to: frame(80))
        XCTAssertTrue(playback.isFinished)
        XCTAssertEqual(output.events, [
            .prepare(["ringScrape", "knifeSwish", "stringStab", "drainGurgle"], [.light, .rigid, .soft]),
            .play("ringScrape"), .impact(.light),
            .play("knifeSwish"),
            .play("stringStab"), .impact(.rigid),
            .play("drainGurgle"),
            .fade("drainGurgle", 0.5),
            .stop("drainGurgle"), .impact(.soft),
        ], "and no stop at the natural end: sounds ring out")
    }

    /// Reached only after frame 46, the fade is a stop: the gurgle is never
    /// heard past the drain.
    func testAFadeReachedTooLateStopsTheSoundAtOnce() {
        let (playback, _, output) = shower()
        playback.advance(to: frame(30))
        playback.advance(to: frame(50))
        XCTAssertFalse(output.events.contains { if case .fade = $0 { true } else { false } }, "\(output.events)")
        XCTAssertEqual(Array(output.events.suffix(3)), [.stop("drainGurgle"), .stop("drainGurgle"), .impact(.soft)])
    }

    func testASkipStopsEverySoundOnceAndNothingFiresAfter() {
        let (playback, _, output) = shower()
        playback.advance(to: frame(21))
        let before = output.events.count
        playback.finish()
        playback.finish()
        playback.advance(to: frame(50))
        XCTAssertEqual(Array(output.events.dropFirst(before)), [.stopAll])
    }

    func testGoingToTheBackgroundStopsTheSounds() {
        let (playback, _, output) = shower()
        playback.advance(to: frame(21))
        playback.sceneEnteredBackground()
        playback.advance(to: frame(60))
        XCTAssertEqual(output.events.last, .stopAll)
        XCTAssertEqual(output.events.filter { $0 == .stopAll }.count, 1)
    }

    /// A wall clock stepping backwards replays no cue (phase 4's M6).
    func testABackwardsClockStepFiresNoCueTwice() {
        let (playback, _, output) = shower()
        playback.advance(to: frame(10))
        playback.advance(to: frame(5))
        playback.advance(to: frame(12))
        XCTAssertEqual(output.events.filter { $0 == .play("ringScrape") }.count, 1)
        XCTAssertEqual(output.events.filter { $0 == .impact(.light) }.count, 1)
    }

    /// "Play start-up" replacing a playback: the last one's sounds stop
    /// before the next is prepared, and a stopped player ignores late cues.
    func testStartingAgainStopsTheLastSounds() {
        let output = RecordingCueOutput()
        let player = StartUpCuePlayer(output: output)
        player.start(SlasherSequence())
        player.perform([StartUpCue(frame: 20, kind: .sound("drainGurgle"))], at: 20)
        player.start(ElevatorSequence())
        XCTAssertEqual(Array(output.events.suffix(2)), [.stopAll, .prepare(["ding"], [.light])])
        player.stop()
        player.perform([StartUpCue(frame: 13, kind: .sound("ding"))], at: 13)
        XCTAssertEqual(output.events.last, .stopAll, "nothing after a stop until the next start")
    }

    // MARK: The real output

    /// The system output plays each sound from its start at full volume
    /// every time: thunder and creaks play twice, and a Shower replay comes
    /// after a fade left the gurgle at volume 0.
    func testTheSystemOutputPlaysFromTheStartAtFullVolumeEveryTime() async throws {
        let output = SystemStartUpCueOutput()
        output.prepare(sounds: ["drainGurgle"], haptics: [.soft])
        XCTAssertEqual(AVAudioSession.sharedInstance().category, .ambient,
                       "respects the silent switch and the user's music")
        let player = try XCTUnwrap(output.player(named: "drainGurgle"))
        output.play("drainGurgle")
        output.fadeOut("drainGurgle", over: 0.05)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(player.volume, 0, accuracy: 0.01, "faded")
        output.play("drainGurgle")
        XCTAssertEqual(player.volume, 1, accuracy: 0.001)
        XCTAssertLessThan(player.currentTime, 0.1)
        output.stopAll()
        XCTAssertFalse(player.isPlaying)
    }

    func testTheSystemOutputSkipsAnUnknownSound() {
        let output = SystemStartUpCueOutput()
        output.prepare(sounds: ["noSuchSound"], haptics: [])
        XCTAssertNil(output.player(named: "noSuchSound"))
        output.play("noSuchSound")
    }
}

/// Records what the cue player asks of the device.
@MainActor
final class RecordingCueOutput: StartUpCueOutput {
    enum Event: Equatable {
        case prepare(Set<String>, Set<StartUpCue.Haptic>)
        case play(String)
        case fade(String, TimeInterval)
        case stop(String)
        case stopAll
        case impact(StartUpCue.Haptic)
    }

    private(set) var events: [Event] = []

    func prepare(sounds: Set<String>, haptics: Set<StartUpCue.Haptic>) { events.append(.prepare(sounds, haptics)) }
    func play(_ sound: String) { events.append(.play(sound)) }
    func fadeOut(_ sound: String, over seconds: TimeInterval) {
        events.append(.fade(sound, (seconds * 1000).rounded() / 1000))
    }
    func stop(_ sound: String) { events.append(.stop(sound)) }
    func stopAll() { events.append(.stopAll) }
    func impact(_ haptic: StartUpCue.Haptic) { events.append(.impact(haptic)) }
}

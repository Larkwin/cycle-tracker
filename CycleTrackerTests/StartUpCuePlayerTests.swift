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

    /// The Shower's playback with a cue player on a recording output,
    /// attached as the tabs attach it.
    private func shower() -> (StartUpPlayback, StartUpCuePlayer, RecordingCueOutput) {
        let output = RecordingCueOutput()
        let player = StartUpCuePlayer(output: output)
        let playback = StartUpPlayback(StartUp(SlasherSequence()), start: start)
        player.attach(playback, replacing: nil)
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
            .prepare(["ringScrape": 1, "knifeSwish": 1, "stringStab": 1, "drainGurgle": 1], [.light, .rigid, .soft]),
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

    /// "Play start-up" replacing a playback still running: that one is
    /// skipped, so its sounds stop before the next is prepared, and it cues
    /// nothing more.
    func testAReplaySkipsThePlaybackItReplaces() {
        let (shower, player, output) = shower()
        shower.advance(to: frame(21))
        let elevator = StartUpPlayback(StartUp(ElevatorSequence()), start: start)
        player.attach(elevator, replacing: shower)
        XCTAssertTrue(shower.isFinished)
        XCTAssertEqual(Array(output.events.suffix(2)), [.stopAll, .prepare(["ding": 1], [.light])])
        shower.advance(to: frame(50))
        XCTAssertEqual(output.events.last, .prepare(["ding": 1], [.light]), "the old one cues nothing more")
    }

    /// After its natural end a playback's sounds ring out; the next one
    /// stops them before it starts.
    func testTheNextPlaybackStopsWhatTheLastLeftRingingOut() {
        let (shower, player, output) = shower()
        shower.advance(to: frame(80))
        XCTAssertTrue(shower.isFinished)
        player.attach(StartUpPlayback(StartUp(ElevatorSequence()), start: start), replacing: shower)
        XCTAssertEqual(Array(output.events.suffix(2)), [.stopAll, .prepare(["ding": 1], [.light])])
    }

    /// The Coffin cues its thunder twice and its creak twice: each cue gets
    /// a player of its own, so a repeat never cuts the one before.
    func testASoundCuedTwiceIsPreparedTwice() {
        let output = RecordingCueOutput()
        StartUpCuePlayer(output: output).attach(StartUpPlayback(StartUp(VampireSequence()), start: start),
                                                replacing: nil)
        XCTAssertEqual(output.events.first,
                       .prepare(["thunder": 2, "creak": 2, "lidScrape": 1, "wingFlutter": 1], [.heavy, .light, .rigid]))
    }

    // MARK: The system output, with stand-in players

    /// Preloaded players stay preloaded: `AVAudioPlayer.stop()` undoes
    /// `prepareToPlay()`, so playing never stops first and stopping pauses
    /// and rewinds. Each cue has its own player, so repeats overlap.
    func testPlayersStayPreloadedAndRepeatsOverlap() throws {
        var made: [StandInSoundPlayer] = []
        let output = SystemStartUpCueOutput { url in
            let player = StandInSoundPlayer(name: url.deletingPathExtension().lastPathComponent)
            made.append(player)
            return player
        }
        output.prepare(sounds: ["creak": 2, "ding": 1], haptics: [])
        XCTAssertEqual(made.map(\.name).sorted(), ["creak", "creak", "ding"])
        XCTAssertTrue(made.allSatisfy { $0.log == ["prepare"] }, "\(made.map(\.log))")
        output.play("creak")
        output.play("creak")
        let creaks = made.filter { $0.name == "creak" }
        XCTAssertTrue(creaks.allSatisfy(\.isPlaying), "the second creak does not cut the first")
        output.stopAll()
        XCTAssertFalse(made.contains { $0.log.contains("stop") }, "never undoes the preload: \(made.map(\.log))")
        XCTAssertFalse(made.contains(where: \.isPlaying))
        XCTAssertTrue(creaks.allSatisfy { $0.currentTime == 0 }, "rewound")
        output.prepare(sounds: ["creak": 2, "ding": 1], haptics: [])
        XCTAssertEqual(made.count, 3, "kept for the next playback")
        XCTAssertTrue(made.allSatisfy { $0.log.last == "prepare" }, "and preloaded again")
    }

    // MARK: The real output

    /// The system output plays each sound from its start at full volume
    /// every time: thunder and creaks play twice, and a Shower replay comes
    /// after a fade left the gurgle at volume 0.
    func testTheSystemOutputPlaysFromTheStartAtFullVolumeEveryTime() async throws {
        let output = SystemStartUpCueOutput()
        output.prepare(sounds: ["drainGurgle": 1], haptics: [.soft])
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
        output.prepare(sounds: ["noSuchSound": 1], haptics: [])
        XCTAssertNil(output.player(named: "noSuchSound"))
        output.play("noSuchSound")
    }
}

/// Records what the cue player asks of the device.
@MainActor
final class RecordingCueOutput: StartUpCueOutput {
    enum Event: Equatable {
        case prepare([String: Int], Set<StartUpCue.Haptic>)
        case play(String)
        case fade(String, TimeInterval)
        case stop(String)
        case stopAll
        case impact(StartUpCue.Haptic)
    }

    private(set) var events: [Event] = []

    func prepare(sounds: [String: Int], haptics: Set<StartUpCue.Haptic>) { events.append(.prepare(sounds, haptics)) }
    func play(_ sound: String) { events.append(.play(sound)) }
    func fadeOut(_ sound: String, over seconds: TimeInterval) {
        events.append(.fade(sound, (seconds * 1000).rounded() / 1000))
    }
    func stop(_ sound: String) { events.append(.stop(sound)) }
    func stopAll() { events.append(.stopAll) }
    func impact(_ haptic: StartUpCue.Haptic) { events.append(.impact(haptic)) }
}

/// Stands in for `AVAudioPlayer`, recording what is asked of it.
final class StandInSoundPlayer: StartUpSoundPlayer {
    let name: String
    private(set) var log: [String] = []
    private(set) var isPlaying = false
    var currentTime: TimeInterval = 0
    private(set) var volume: Float = 1

    init(name: String) {
        self.name = name
    }

    func prepareToPlay() -> Bool {
        log.append("prepare")
        return true
    }

    func play() -> Bool {
        log.append("play")
        isPlaying = true
        return true
    }

    func pause() {
        log.append("pause")
        isPlaying = false
    }

    func stop() {
        log.append("stop")
        isPlaying = false
    }

    func setVolume(_ volume: Float, fadeDuration duration: TimeInterval) {
        self.volume = volume
    }
}

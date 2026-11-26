import AVFoundation
import CycleTheme
import os
import UIKit

// Sound and haptics for the costume start-up animations (README section 3,
// "Sound and haptics"; implementation plan, phase 7).
//
// - Sounds use the `.ambient` audio session: they respect the silent switch
//   and mix with whatever else is playing, so the user's music never stops.
// - Each sound cue has its own preloaded player, so a sound cued twice (the
//   Coffin's thunder and creaks) never cuts itself off, and each plays from
//   its start at full volume. Players pause rather than stop:
//   `AVAudioPlayer.stop()` undoes `prepareToPlay()`.
// - A skip (a tap, Reduce Motion or VoiceOver turning on, the app leaving
//   the foreground) stops every sound; the natural end lets them ring out.
// - The cue player lives on the tabs, apart from the playback, so the
//   playback going away at its natural end never cuts a sound off. The next
//   playback stops whatever the last one left.

/// What playing a start-up's cues needs from the device.
/// `SystemStartUpCueOutput` is the real one; tests record.
@MainActor
protocol StartUpCueOutput: AnyObject {
    /// Loads the sounds, each as many times as it is cued, and readies the
    /// haptics a playback will use.
    func prepare(sounds: [String: Int], haptics: Set<StartUpCue.Haptic>)
    /// Plays a sound from its start at full volume.
    func play(_ sound: String)
    /// Fades a playing sound to silence over `seconds`.
    func fadeOut(_ sound: String, over seconds: TimeInterval)
    func stop(_ sound: String)
    func stopAll()
    func impact(_ haptic: StartUpCue.Haptic)
}

/// Turns a start-up animation's cues into sounds and haptics.
@MainActor
final class StartUpCuePlayer {
    private let output: any StartUpCueOutput
    /// Between `start` and `stop`: cues play.
    private var isActive = false

    init(output: any StartUpCueOutput = SystemStartUpCueOutput()) {
        self.output = output
    }

    /// Plays `playback`'s cues: skips `previous` if it still plays, so its
    /// sounds stop, then readies this one's sounds and haptics. The tabs
    /// call this for every playback, the first and each replay.
    func attach(_ playback: StartUpPlayback, replacing previous: StartUpPlayback?) {
        previous?.finish()
        start(playback.sequence)
        playback.onCues = { [self] cues, frame in perform(cues, at: frame) }
        playback.onSkip = { [self] in stop() }
    }

    /// Readies a playback's sounds and haptics, stopping any sound the last
    /// one left.
    private func start(_ sequence: any StartUpSequence) {
        if isActive { output.stopAll() }
        var sounds: [String: Int] = [:]
        var haptics = Set<StartUpCue.Haptic>()
        for cue in sequence.cues {
            switch cue.kind {
            case .sound(let name): sounds[name, default: 0] += 1
            case .haptic(let haptic): haptics.insert(haptic)
            case .fadeOut, .stop: break
            }
        }
        output.prepare(sounds: sounds, haptics: haptics)
        isActive = true
    }

    /// Plays the cues of the frames just crossed. `frame` is the drawing
    /// reached: a fade takes only the time left before its sound must be
    /// silent, and one reached too late stops the sound at once.
    func perform(_ cues: [StartUpCue], at frame: Int) {
        guard isActive else { return }
        for cue in cues {
            switch cue.kind {
            case .sound(let name):
                output.play(name)
            case .haptic(let haptic):
                output.impact(haptic)
            case .fadeOut(let name, let silentBy):
                let left = Double(silentBy - frame) / StartUpClock.framesPerSecond
                if left > 0 { output.fadeOut(name, over: left) } else { output.stop(name) }
            case .stop(let name):
                output.stop(name)
            }
        }
    }

    /// A skip: every sound stops, and no cue plays until the next `start`.
    func stop() {
        guard isActive else { return }
        isActive = false
        output.stopAll()
    }
}

/// What `SystemStartUpCueOutput` needs of a sound: `AVAudioPlayer`, or a
/// stand-in in tests.
protocol StartUpSoundPlayer: AnyObject {
    var isPlaying: Bool { get }
    var currentTime: TimeInterval { get set }
    @discardableResult func prepareToPlay() -> Bool
    @discardableResult func play() -> Bool
    func pause()
    func stop()
    func setVolume(_ volume: Float, fadeDuration duration: TimeInterval)
}

extension AVAudioPlayer: StartUpSoundPlayer {}

/// The device's speaker and Taptic Engine.
@MainActor
final class SystemStartUpCueOutput: StartUpCueOutput {
    /// Every sound's players, one per time it is cued.
    private var players: [String: [any StartUpSoundPlayer]] = [:]
    private let makePlayer: (URL) throws -> any StartUpSoundPlayer
    private var generators: [StartUpCue.Haptic: UIImpactFeedbackGenerator] = [:]
    private var sessionIsAmbient = false
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "CycleTracker",
                                       category: "StartUpCues")

    init(makePlayer: @escaping (URL) throws -> any StartUpSoundPlayer = { try AVAudioPlayer(contentsOf: $0) }) {
        self.makePlayer = makePlayer
    }

    func prepare(sounds: [String: Int], haptics: Set<StartUpCue.Haptic>) {
        if !sounds.isEmpty, !sessionIsAmbient {
            do {
                try AVAudioSession.sharedInstance().setCategory(.ambient)
                try AVAudioSession.sharedInstance().setActive(true)
                sessionIsAmbient = true
            } catch {
                Self.logger.error("The ambient audio session failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        for (name, count) in sounds {
            var kept = players[name] ?? []
            if kept.count < count {
                guard let url = StartUpSounds.url(named: name) else {
                    Self.logger.error("No start-up sound named \(name, privacy: .public)")
                    continue
                }
                do {
                    while kept.count < count { kept.append(try makePlayer(url)) }
                } catch {
                    Self.logger.error("Start-up sound \(name, privacy: .public): \(error.localizedDescription, privacy: .public)")
                }
            }
            // Kept players too: a replay comes after a stop.
            for player in kept { player.prepareToPlay() }
            players[name] = kept
        }
        for haptic in haptics {
            let generator = generators[haptic] ?? UIImpactFeedbackGenerator(style: haptic.style)
            generator.prepare()
            generators[haptic] = generator
        }
    }

    /// On a player of its own that is free, from the start at full volume
    /// (a fade leaves the volume at 0). With none free, the first restarts.
    func play(_ sound: String) {
        guard let all = players[sound], let player = all.first(where: { !$0.isPlaying }) ?? all.first else { return }
        player.currentTime = 0
        player.setVolume(1, fadeDuration: 0)
        player.play()
    }

    func fadeOut(_ sound: String, over seconds: TimeInterval) {
        for player in players[sound] ?? [] where player.isPlaying {
            player.setVolume(0, fadeDuration: seconds)
        }
    }

    func stop(_ sound: String) {
        for player in players[sound] ?? [] { halt(player) }
    }

    func stopAll() {
        for player in players.values.joined() { halt(player) }
    }

    /// Paused and rewound, still preloaded: `stop()` would undo
    /// `prepareToPlay()`.
    private func halt(_ player: any StartUpSoundPlayer) {
        player.pause()
        player.currentTime = 0
    }

    func impact(_ haptic: StartUpCue.Haptic) {
        let generator = generators[haptic] ?? UIImpactFeedbackGenerator(style: haptic.style)
        generators[haptic] = generator
        generator.impactOccurred()
    }

    /// For tests: the sound's first player.
    func player(named name: String) -> AVAudioPlayer? {
        players[name]?.first as? AVAudioPlayer
    }
}

private extension StartUpCue.Haptic {
    var style: UIImpactFeedbackGenerator.FeedbackStyle {
        switch self {
        case .light: .light
        case .heavy: .heavy
        case .rigid: .rigid
        case .soft: .soft
        }
    }
}

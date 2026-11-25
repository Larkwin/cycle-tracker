import AVFoundation
import CycleTheme
import os
import UIKit

// Sound and haptics for the costume start-up animations (README section 3,
// "Sound and haptics"; implementation plan, phase 7).
//
// - Sounds use the `.ambient` audio session: they respect the silent switch
//   and mix with whatever else is playing, so the user's music never stops.
// - Each sound is preloaded when its playback starts and plays from its
//   start at full volume every time it is cued.
// - A skip (a tap, Reduce Motion or VoiceOver turning on, the app leaving
//   the foreground) stops every sound; the natural end lets them ring out.
// - The cue player lives on the tabs, apart from the playback, so the
//   playback going away at its natural end never cuts a sound off. The next
//   playback stops whatever the last one left.

/// What playing a start-up's cues needs from the device.
/// `SystemStartUpCueOutput` is the real one; tests record.
@MainActor
protocol StartUpCueOutput: AnyObject {
    /// Loads the sounds and readies the haptics a playback will use.
    func prepare(sounds: Set<String>, haptics: Set<StartUpCue.Haptic>)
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

    /// Readies a playback's sounds and haptics, stopping any sound the last
    /// one left.
    func start(_ sequence: any StartUpSequence) {
        if isActive { output.stopAll() }
        var sounds = Set<String>()
        var haptics = Set<StartUpCue.Haptic>()
        for cue in sequence.cues {
            switch cue.kind {
            case .sound(let name): sounds.insert(name)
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

/// The device's speaker and Taptic Engine.
@MainActor
final class SystemStartUpCueOutput: StartUpCueOutput {
    private var players: [String: AVAudioPlayer] = [:]
    private var generators: [StartUpCue.Haptic: UIImpactFeedbackGenerator] = [:]
    private var sessionIsAmbient = false
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "CycleTracker",
                                       category: "StartUpCues")

    func prepare(sounds: Set<String>, haptics: Set<StartUpCue.Haptic>) {
        if !sounds.isEmpty, !sessionIsAmbient {
            do {
                try AVAudioSession.sharedInstance().setCategory(.ambient)
                try AVAudioSession.sharedInstance().setActive(true)
                sessionIsAmbient = true
            } catch {
                Self.logger.error("The ambient audio session failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        for name in sounds where players[name] == nil {
            guard let url = StartUpSounds.url(named: name) else {
                Self.logger.error("No start-up sound named \(name, privacy: .public)")
                continue
            }
            do {
                let player = try AVAudioPlayer(contentsOf: url)
                player.prepareToPlay()
                players[name] = player
            } catch {
                Self.logger.error("Start-up sound \(name, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
        for haptic in haptics {
            let generator = generators[haptic] ?? UIImpactFeedbackGenerator(style: haptic.style)
            generator.prepare()
            generators[haptic] = generator
        }
    }

    /// From the start at full volume: `stop()` does not rewind, `play()` on a
    /// playing sound does not restart it, and a fade leaves the volume at 0.
    func play(_ sound: String) {
        guard let player = players[sound] else { return }
        player.stop()
        player.currentTime = 0
        player.setVolume(1, fadeDuration: 0)
        player.play()
    }

    func fadeOut(_ sound: String, over seconds: TimeInterval) {
        players[sound]?.setVolume(0, fadeDuration: seconds)
    }

    func stop(_ sound: String) {
        players[sound]?.stop()
    }

    func stopAll() {
        for player in players.values { player.stop() }
    }

    func impact(_ haptic: StartUpCue.Haptic) {
        let generator = generators[haptic] ?? UIImpactFeedbackGenerator(style: haptic.style)
        generators[haptic] = generator
        generator.impactOccurred()
    }

    /// For tests.
    func player(named name: String) -> AVAudioPlayer? {
        players[name]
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

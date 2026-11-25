import AVFoundation
import XCTest
@testable import CycleTheme

/// The start-up sounds (implementation plan, phase 7): every sound a
/// costume's start-up cues has a bundled file that decodes, and every fade or
/// stop names a sound its sequence has already started.
final class StartUpSoundTests: XCTestCase {
    func testEverySoundCueHasAResource() throws {
        for theme in Theme.costumes {
            let sequence = try XCTUnwrap(theme.startUp?.sequence, theme.name)
            let names = sequence.cues.compactMap { cue -> String? in
                if case .sound(let name) = cue.kind { name } else { nil }
            }
            XCTAssertFalse(names.isEmpty, theme.name)
            for name in names {
                let url = try XCTUnwrap(StartUpSounds.url(named: name), "\(theme.name): \(name)")
                let file = try AVAudioFile(forReading: url)
                XCTAssertGreaterThan(file.length, 0, "\(theme.name): \(name)")
            }
        }
    }

    func testAnUnknownSoundHasNoResource() {
        XCTAssertNil(StartUpSounds.url(named: "noSuchSound"))
    }

    func testFadesAndStopsFollowTheirSound() throws {
        for theme in Theme.costumes {
            let cues = try XCTUnwrap(theme.startUp?.sequence.cues, theme.name)
            for cue in cues {
                let name: String
                switch cue.kind {
                case .fadeOut(let sound, let silentBy):
                    name = sound
                    XCTAssertGreaterThan(silentBy, cue.frame, "\(theme.name): \(sound) fades before it is silent")
                case .stop(let sound): name = sound
                case .sound, .haptic: continue
                }
                XCTAssertTrue(cues.contains { $0.kind == .sound(name) && $0.frame < cue.frame },
                              "\(theme.name): \(cue) follows its sound")
            }
        }
    }
}

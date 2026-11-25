import Foundation

// The costume start-up sounds, bundled in `Sounds/` as `<name>.wav`, one per
// sound a start-up cues (implementation plan, phase 7):
//
// - Elevator: ding
// - Coffin: thunder, creak, lidScrape, wingFlutter
// - Shower: ringScrape, knifeSwish, stringStab, drainGurgle
//
// PROVISIONAL: every file here is a silent placeholder, 22.05 kHz 16-bit
// mono, generated locally with Python's `wave` module (no download), long
// enough to stand in for the real sound (the gurgle 2.5 s, so its fade has
// room). Ian supplies the real files, each recorded or licensed (each
// variant's README, "Sounds"); a replacement keeps the same name, and any
// format AVAudioPlayer reads works if the extension stays `.wav` or the
// lookup below changes with it.

/// Where each start-up sound's file is.
public enum StartUpSounds {
    /// The bundled file for a sound a start-up cues, or nil for an unknown
    /// name.
    public static func url(named name: String) -> URL? {
        Bundle.module.url(forResource: name, withExtension: "wav", subdirectory: "Sounds")
    }
}

import CycleFeatures
import CycleTheme

extension CostumeShuffler {
    /// Costume with Shuffle from CycleTheme: the stored value and a random
    /// pick that is never the last one (docs/costume-launch/README.md,
    /// section 4).
    static let live = CostumeShuffler(shuffleValue: ThemeSelection.costumeShuffleValue) { last in
        CostumeShuffle.pick(excludingStored: last)
    }
}

import CycleStore

// Costume with Shuffle (Req 7.9; docs/costume-launch/README.md, section 4).
//
// `settings.theme_id` holds "costumeShuffle" for it, and
// `settings.costume_last_pick` the costume variant picked at the last cold
// launch. The pick itself lives in CycleTheme (`CostumeShuffle`), which this
// package does not depend on, so the app passes it in: `AppComposition`
// re-picks once per cold launch, before any themed view draws, and Settings
// makes the first pick when Shuffle is chosen with none stored.

/// Shuffle's stored value and its pick, from CycleTheme.
public struct CostumeShuffler: Sendable {
    /// The `theme_id` value that means Costume with Shuffle.
    public let shuffleValue: String
    /// A costume variant's theme id that is not `last`, the previous pick
    /// (nil when there is none).
    public let pick: @Sendable (_ last: String?) -> String

    public init(shuffleValue: String, pick: @escaping @Sendable (_ last: String?) -> String) {
        self.shuffleValue = shuffleValue
        self.pick = pick
    }

    /// Whether `settings` has Shuffle chosen.
    func isShuffle(_ settings: StoredSettings) -> Bool {
        settings.themeId == shuffleValue
    }
}

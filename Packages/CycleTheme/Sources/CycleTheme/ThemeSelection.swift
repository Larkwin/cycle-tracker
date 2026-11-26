// What the user chose in Settings, and the theme it resolves to
// (docs/costume-launch/README.md, section 4).
//
// `settings.theme_id` holds a `ThemeID` raw value, or "costumeShuffle" for
// Costume with Shuffle. With Shuffle, the app picks a costume at each cold
// launch, never the one it picked last time, and stores it in
// `settings.costume_last_pick` before any themed view draws. After that the
// theme is a pure function of the two stored values:
//
//     Theme.resolved(themeId: settings.themeId, costumePick: settings.costumeLastPick)

/// A stored theme choice: one theme, or Costume with Shuffle.
public enum ThemeSelection: Hashable, Sendable {
    case theme(ThemeID)
    case costumeShuffle

    /// The stored value meaning Costume with Shuffle.
    public static let costumeShuffleValue = "costumeShuffle"

    /// The selection a stored value names, or nil for none or an unknown
    /// value (for example one a later version removed).
    public init?(storedValue: String?) {
        guard let storedValue else { return nil }
        if storedValue == Self.costumeShuffleValue {
            self = .costumeShuffle
        } else if let id = ThemeID(rawValue: storedValue) {
            self = .theme(id)
        } else {
            return nil
        }
    }

    /// What `settings.theme_id` stores for this selection.
    public var storedValue: String {
        switch self {
        case .theme(let id): id.rawValue
        case .costumeShuffle: Self.costumeShuffleValue
        }
    }

    // MARK: The theme picker's Costume swatch

    /// Costume: Shuffle or one of the variants.
    public var isCostume: Bool {
        switch self {
        case .theme(let id): ThemeID.costumes.contains(id)
        case .costumeShuffle: true
        }
    }

    /// The row Costume shows: Shuffle, then each variant.
    public static let costumeOptions: [ThemeSelection] = [.costumeShuffle] + ThemeID.costumes.map { .theme($0) }

    /// What a tap on the Costume swatch chooses: Shuffle from any other
    /// theme, as nothing records which variant was chosen before, and nothing
    /// while Costume is already chosen.
    public var choosingCostume: ThemeSelection? {
        isCostume ? nil : .costumeShuffle
    }
}

extension Theme {
    /// The theme to show for the stored values.
    ///
    /// - A chosen theme is that theme, whatever the pick.
    /// - Shuffle is the costume in `costumePick`. If there is no pick, or it
    ///   names no costume, it is the first costume, so Shuffle always shows a
    ///   costume. The launch stores a pick before anything is drawn, so this
    ///   only happens if that write failed.
    /// - No choice or an unknown one is `Theme.default`.
    public static func resolved(themeId: String?, costumePick: String?) -> Theme {
        switch ThemeSelection(storedValue: themeId) {
        case .theme(let id):
            return id.theme
        case .costumeShuffle:
            let pick = costumePick.flatMap(ThemeID.init(rawValue:))
            return pick.flatMap { ThemeID.costumes.contains($0) ? $0.theme : nil } ?? costumes[0]
        case nil:
            return .default
        }
    }

    /// The look of the theme picker's Costume swatch: the costume on screen,
    /// or the first costume while another theme is chosen.
    public static func costumeSwatch(themeId: String?, costumePick: String?) -> Theme {
        let theme = resolved(themeId: themeId, costumePick: costumePick)
        return theme.isCostume ? theme : costumes[0]
    }
}

/// Shuffle's pick (Req 7.9): a costume at random, never the last one.
public enum CostumeShuffle {
    /// A costume other than `last`. When `last` is nil or not a costume,
    /// any costume.
    public static func pick(excluding last: ThemeID?, using generator: inout some RandomNumberGenerator) -> ThemeID {
        let choices = ThemeID.costumes.filter { $0 != last }
        guard let pick = choices.randomElement(using: &generator) else {
            preconditionFailure("there are at least two costumes")
        }
        return pick
    }

    /// `pick(excluding:using:)` with the stored raw values.
    public static func pick(excludingStored last: String?, using generator: inout some RandomNumberGenerator) -> String {
        pick(excluding: last.flatMap(ThemeID.init(rawValue:)), using: &generator).rawValue
    }

    /// `pick(excludingStored:using:)` with the system's random numbers.
    public static func pick(excludingStored last: String?) -> String {
        var generator = SystemRandomNumberGenerator()
        return pick(excludingStored: last, using: &generator)
    }
}

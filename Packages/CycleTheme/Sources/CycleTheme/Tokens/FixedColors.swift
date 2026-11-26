import CycleCore

// Tracker, share category and bleed colours (design.md, "Tracker and category
// colours"). They sit outside the theme's palette and do not change with it,
// so the same colour marks a tracker in the daily entry, its category in
// Circle, and that category in what a Viewer sees on the same phone. The one
// exception is a costume variant, which may replace the whole set with its own
// while it is active (`Theme.fixedColors`). Screens read the set in use as
// `theme.fixed`, never `FixedColorSet.standard` directly.
//
// The values below are the standard set.
//
// Light `soft` and `strong` values are the design's table, unchanged.
//
// Added: `optionBorder`, the design's "fix before build" for unselected option
// borders (the flow card's `#E2B9A4` was about 1.5:1 on its card). It is the
// family's `strong` colour at reduced strength (mixed with white) until it
// reaches at least 3.2:1 against both `soft` and white.
//
// PROVISIONAL: dark `soft` and dark `optionBorder`. Dark appearance is not
// designed yet. Dark `soft` is `strong` mixed into a near-black (#16161B) so that
// every theme's dark `ink` and `muted` reach at least 4.7:1 on it. Dark
// `optionBorder` is `strong` lightened until it reaches 3.2:1 against the dark
// `soft` and every theme's dark `card`. `strong` and the bleed colour are the
// same in both appearances.
//
// Pairs every set promises with the theme that uses it (Req 11.7), checked for
// every theme in both appearances by FixedColorContrastTests:
// - the theme's `ink` and `muted` on `soft`, at least 4.5:1;
// - the set's `onStrong` on `strong` and on its `bleed`, at least 4.5:1;
// - `optionBorder` against `soft` and the theme's `card`, at least 3:1;
// - the set's `onStrong` against `optionBorder`, at least 3:1, so a family
//   switch's thumb shows on its track when off;
// - the set's `bleed` against the theme's `ground` and `card`, at least 3:1,
//   so the dashed "predicted" ring is visible.
// `strong` is not a text colour on `soft` or on theme surfaces. `logButtonDot`
// is decoration beside the button's text and has no pair here; a costume set
// keeps it at 3:1 or more on its `primaryFill` (CostumeThemeTests), as it
// keeps `onStrong` against `link` and `fieldBorder` for the theme switch's
// thumb.

/// One fixed colour set. Several trackers can share a family (sex drive and
/// sexual activity), and a share category uses the family of its first tracker.
public enum ColorFamily: String, CaseIterable, Hashable, Sendable {
    case flow
    case pain
    case mood
    case energy
    case sleep
    case discharge
    case sexual
    case medication
    case notes
    /// The "Cycle phase and prediction" category, which has no tracker.
    case cyclePhase
}

/// The colours of one family.
public struct FamilyColors: Hashable, Sendable {
    /// Card and chip fill. Text on it uses the theme's `ink` or `muted`.
    public let soft: Swatch
    /// The dot, the selected option fill and the switch-on fill. Text on it is
    /// the set's `onStrong`.
    public let strong: RGB
    /// The border of an unselected option on this family's card.
    public let optionBorder: Swatch

    public init(soft: Swatch, strong: RGB, optionBorder: Swatch) {
        self.soft = soft
        self.strong = strong
        self.optionBorder = optionBorder
    }
}

func makeFamily(soft: (UInt32, UInt32), strong: UInt32, optionBorder: (UInt32, UInt32)) -> FamilyColors {
    FamilyColors(
        soft: Swatch(light: RGB(soft.0), dark: RGB(soft.1)),
        strong: RGB(strong),
        optionBorder: Swatch(light: RGB(optionBorder.0), dark: RGB(optionBorder.1))
    )
}

/// One complete set of tracker, category and bleed colours.
public struct FixedColorSet: Hashable, Sendable {
    private let families: [ColorFamily: FamilyColors]
    /// Logged and predicted bleed marks (design.md, "Bleed colour").
    public let bleed: RGB
    /// The dot on the "Log {word} today" button.
    public let logButtonDot: RGB
    /// Text and icons on a family's `strong` colour and on `bleed`.
    public let onStrong: RGB

    /// A set with a value for every family.
    public init(families: (ColorFamily) -> FamilyColors, bleed: RGB, logButtonDot: RGB, onStrong: RGB) {
        self.families = Dictionary(uniqueKeysWithValues: ColorFamily.allCases.map { ($0, families($0)) })
        self.bleed = bleed
        self.logButtonDot = logButtonDot
        self.onStrong = onStrong
    }

    /// The colours of one family.
    public subscript(family: ColorFamily) -> FamilyColors {
        guard let colors = families[family] else { preconditionFailure("every family has colours") }
        return colors
    }

    /// The set every neutral theme uses. `bleed` equals the flow family's
    /// `strong`, and the same colours apply in both appearances except `soft`
    /// and `optionBorder`.
    public static let standard = FixedColorSet(
        families: { which in
            switch which {
            case .flow: makeFamily(soft: (0xFBE3D6, 0x4A2316), strong: 0xC2410C, optionBorder: (0xCC6135, 0xCA592A))
            case .pain: makeFamily(soft: (0xFCEBCF, 0x452816), strong: 0xB45309, optionBorder: (0xC06F32, 0xBC6522))
            case .mood: makeFamily(soft: (0xFBF3C9, 0x393013), strong: 0x8A6D00, optionBorder: (0x9E852B, 0x967C1A))
            case .energy: makeFamily(soft: (0xE1F2D3, 0x22341C), strong: 0x3F7A1F, optionBorder: (0x5F9045, 0x568A39))
            case .sleep: makeFamily(soft: (0xDCE8FA, 0x182C45), strong: 0x1D5FA8, optionBorder: (0x4F83BB, 0x447BB7))
            case .discharge: makeFamily(soft: (0xD7F0EC, 0x143332), strong: 0x0F7669, optionBorder: (0x3B8F85, 0x30897E))
            case .sexual: makeFamily(soft: (0xF3DDF0, 0x3A2139), strong: 0x8E3A80, optionBorder: (0xA8679D, 0xA46098))
            case .medication: makeFamily(soft: (0xE0E6F8, 0x212645), strong: 0x3B4BA8, optionBorder: (0x6F7BBF, 0x6471BA))
            case .notes: makeFamily(soft: (0xECEBE6, 0x292829), strong: 0x55534B, optionBorder: (0x84827C, 0x77766F))
            case .cyclePhase: makeFamily(soft: (0xE3E4F8, 0x26274E), strong: 0x4A4FC4, optionBorder: (0x7175D1, 0x6B6FCF))
            }
        },
        bleed: RGB(0xC2410C),
        logButtonDot: RGB(0xF08A5D),
        onStrong: .white
    )
}

extension BuiltinTracker {
    /// The fixed colours that mark this tracker. The trackers added at step 25e
    /// borrow a family until they are designed: symptoms takes pain's and
    /// digestion takes discharge's, in the same category, and physical activity
    /// takes energy's. The pregnancy test, in no category, takes the neutral
    /// notes family.
    public var colorFamily: ColorFamily {
        switch self {
        case .flow: .flow
        case .pain, .symptoms: .pain
        case .mood: .mood
        case .energy, .physicalActivity: .energy
        case .sleep: .sleep
        case .discharge, .digestion: .discharge
        case .sexDrive, .sexualActivity: .sexual
        case .pregnancyTest: .notes
        case .medication: .medication
        case .notes: .notes
        }
    }
}

extension ShareCategory {
    /// The fixed colours that mark this category in Circle and in what a Viewer
    /// sees. A category with several trackers uses its first tracker's colours:
    /// Mood for "Mood and energy", Pain for "Pain and symptoms".
    public var colorFamily: ColorFamily {
        switch self {
        case .cycleAndPrediction: .cyclePhase
        case .bleedDays: .flow
        case .moodAndEnergy: .mood
        case .painAndSymptoms: .pain
        case .sexualActivityAndSexDrive: .sexual
        case .medicationAndHormones: .medication
        case .notes: .notes
        }
    }
}

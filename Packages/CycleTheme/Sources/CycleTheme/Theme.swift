// A theme is one value: colours, type, corner and mark shapes, motion and
// optional sound (design.md, "Rules that hold on every screen"). Tracker,
// category and bleed colours are the standard set (FixedColors.swift) unless a
// theme brings its own.
//
// The six neutral themes are below, with Dusk as the default; none is pink
// (Req 7.3). The Kiroween costume (task 8.13; docs/costume-launch/) is a
// family of variants, each a full `Theme` in `Theme.costumes`: the Elevator,
// the Coffin and the Shower. Each is pinned to the appearance it was designed
// in, may replace the fixed colours, and has a start-up animation. Their state
// changes still go through `ThemeMotion`, so the 600 ms cap holds for them; the
// start-up animation is the one exception (Req 11.10). Their palettes and
// fixed colours are in CostumePalettes.swift and CostumeFixedColors.swift.

/// A stable name for a theme. The raw value is what Settings stores, so it
/// must not change.
public enum ThemeID: String, Codable, CaseIterable, Hashable, Sendable {
    case dusk
    case lagoon
    case moss
    case saffron
    case sky
    case plum
    /// The elevator, named "Elevator" in Settings.
    case costumeElevator
    /// The gothic vampire, named "Coffin" in Settings.
    case costumeVampire
    /// The slasher, named "Shower" in Settings.
    case costumeSlasher

    /// The costume variants, in the order Settings lists them.
    public static let costumes: [ThemeID] = [.costumeElevator, .costumeVampire, .costumeSlasher]

    public var theme: Theme {
        switch self {
        case .dusk: .dusk
        case .lagoon: .lagoon
        case .moss: .moss
        case .saffron: .saffron
        case .sky: .sky
        case .plum: .plum
        case .costumeElevator: .costumeElevator
        case .costumeVampire: .costumeVampire
        case .costumeSlasher: .costumeSlasher
        }
    }
}

/// A sound a theme plays. None of the neutral themes has one.
public struct ThemeSound: Hashable, Sendable {
    /// The name of the sound resource played when a log completes.
    public let logConfirmation: String

    public init(logConfirmation: String) {
        self.logConfirmation = logConfirmation
    }
}

/// Everything that makes up one theme.
public struct Theme: Identifiable, Hashable, Sendable {
    public let id: ThemeID
    /// The name shown in Settings.
    public let name: String
    public let palette: ThemePalette
    public let typography: Typography
    public let shapes: ThemeShapes
    public let motion: ThemeMotion
    public let sound: ThemeSound?
    /// The theme's own tracker, category and bleed colours, replacing the
    /// standard set while it is active. Read them through `fixed`.
    public let fixedColors: FixedColorSet?
    /// The start-up animation played once per cold launch (Req 11.10). Only
    /// costume variants have one.
    public let startUp: StartUp?
    /// The appearance the theme is pinned to, whatever the device setting.
    /// nil follows the device (Req 11.6), as every neutral theme does.
    public let appearance: Appearance?

    public init(
        id: ThemeID, name: String, palette: ThemePalette, typography: Typography,
        shapes: ThemeShapes, motion: ThemeMotion, sound: ThemeSound?,
        fixedColors: FixedColorSet? = nil, startUp: StartUp? = nil, appearance: Appearance? = nil
    ) {
        self.id = id
        self.name = name
        self.palette = palette
        self.typography = typography
        self.shapes = shapes
        self.motion = motion
        self.sound = sound
        self.fixedColors = fixedColors
        self.startUp = startUp
        self.appearance = appearance
    }

    /// The tracker, category and bleed colours to draw with: the theme's own
    /// set, or the standard one.
    public var fixed: FixedColorSet { fixedColors ?? .standard }

    /// Whether this is one of the costume variants.
    public var isCostume: Bool { ThemeID.costumes.contains(id) }
}

extension Theme {
    public static let dusk = makeNeutral(.dusk, name: "Dusk", palette: .dusk)
    public static let lagoon = makeNeutral(.lagoon, name: "Lagoon", palette: .lagoon)
    public static let moss = makeNeutral(.moss, name: "Moss", palette: .moss)
    public static let saffron = makeNeutral(.saffron, name: "Saffron", palette: .saffron)
    public static let sky = makeNeutral(.sky, name: "Sky", palette: .sky)
    public static let plum = makeNeutral(.plum, name: "Plum", palette: .plum)

    /// The elevator: paper, ink and blood, in Dusk's type. Light only.
    public static let costumeElevator = makeCostume(.costumeElevator, name: "Elevator", palette: .elevator,
                                                    typography: .standard, fixedColors: .elevator, appearance: .light,
                                                    startUp: StartUp(ElevatorSequence()))
    /// The gothic vampire: night, bone and crimson. Dark only.
    public static let costumeVampire = makeCostume(.costumeVampire, name: "Coffin", palette: .vampire,
                                                   typography: .vampire, fixedColors: .vampire, appearance: .dark,
                                                   startUp: StartUp(VampireSequence()))
    /// The slasher, in film greys. Light only.
    public static let costumeSlasher = makeCostume(.costumeSlasher, name: "Shower", palette: .slasher,
                                                   typography: .slasher, fixedColors: .slasher, appearance: .light,
                                                   startUp: StartUp(SlasherSequence()))

    /// The six neutral themes, in the order Settings lists them.
    public static let neutral: [Theme] = [.dusk, .lagoon, .moss, .saffron, .sky, .plum]

    /// The costume variants, in the order Settings lists them. None is ever
    /// the default (Req 7.9).
    public static let costumes: [Theme] = [.costumeElevator, .costumeVampire, .costumeSlasher]

    /// Every theme the user can choose.
    public static let all: [Theme] = neutral + costumes

    /// The theme a new install starts in.
    public static let `default`: Theme = .dusk

    private static func makeNeutral(_ id: ThemeID, name: String, palette: ThemePalette) -> Theme {
        Theme(id: id, name: name, palette: palette, typography: .standard, shapes: .standard, motion: .standard, sound: nil)
    }

    /// Shapes, spacing, motion and the hero blob are Dusk's in every costume.
    private static func makeCostume(_ id: ThemeID, name: String, palette: ThemePalette, typography: Typography,
                                    fixedColors: FixedColorSet, appearance: Appearance, startUp: StartUp?) -> Theme {
        Theme(id: id, name: name, palette: palette, typography: typography, shapes: .standard, motion: .standard,
              sound: nil, fixedColors: fixedColors, startUp: startUp, appearance: appearance)
    }
}

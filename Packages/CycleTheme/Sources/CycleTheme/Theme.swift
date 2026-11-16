// A theme is one value: colours, type, corner and mark shapes, motion and
// optional sound (design.md, "Rules that hold on every screen"). Tracker,
// category and bleed colours sit outside it (FixedColors.swift).
//
// The six neutral themes are below, with Dusk as the default; none is pink
// (Req 7.3). The Kiroween costume (task 8.13) is meant to be one more `Theme`
// value: add a `ThemeID` case, build its palette, typography, shapes, motion
// and sound, and append it to `Theme.all`. Its motion goes through
// `ThemeMotion`, so the 600 ms cap holds for it too.

/// A stable name for a theme. The raw value is what Settings stores, so it
/// must not change.
public enum ThemeID: String, Codable, CaseIterable, Hashable, Sendable {
    case dusk
    case lagoon
    case moss
    case saffron
    case sky
    case plum

    public var theme: Theme {
        switch self {
        case .dusk: .dusk
        case .lagoon: .lagoon
        case .moss: .moss
        case .saffron: .saffron
        case .sky: .sky
        case .plum: .plum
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

    public init(
        id: ThemeID, name: String, palette: ThemePalette, typography: Typography,
        shapes: ThemeShapes, motion: ThemeMotion, sound: ThemeSound?
    ) {
        self.id = id
        self.name = name
        self.palette = palette
        self.typography = typography
        self.shapes = shapes
        self.motion = motion
        self.sound = sound
    }
}

extension Theme {
    public static let dusk = makeNeutral(.dusk, name: "Dusk", palette: .dusk)
    public static let lagoon = makeNeutral(.lagoon, name: "Lagoon", palette: .lagoon)
    public static let moss = makeNeutral(.moss, name: "Moss", palette: .moss)
    public static let saffron = makeNeutral(.saffron, name: "Saffron", palette: .saffron)
    public static let sky = makeNeutral(.sky, name: "Sky", palette: .sky)
    public static let plum = makeNeutral(.plum, name: "Plum", palette: .plum)

    /// The six neutral themes, in the order Settings lists them.
    public static let neutral: [Theme] = [.dusk, .lagoon, .moss, .saffron, .sky, .plum]

    /// Every theme the user can choose.
    public static let all: [Theme] = neutral

    /// The theme a new install starts in.
    public static let `default`: Theme = .dusk

    private static func makeNeutral(_ id: ThemeID, name: String, palette: ThemePalette) -> Theme {
        Theme(id: id, name: name, palette: palette, typography: .standard, shapes: .standard, motion: .standard, sound: nil)
    }
}

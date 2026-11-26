// The colour tokens of one theme (design.md, "Theme tokens"). Tracker, category
// and bleed colours are not here: they stay fixed across themes (FixedColors.swift).

/// A colour token of a theme. The names are the design's, plus a few the
/// design implies but does not name (marked "added").
public enum PaletteToken: String, CaseIterable, Hashable, Sendable {
    /// Screen background.
    case ground
    /// Added. Cards and fields. White in every light theme, as the design says.
    case card
    /// Main text.
    case ink
    /// Secondary text.
    case muted
    /// A fill: the hero shape, the selected tab pill, today in the calendar.
    /// Not for text on `ground` or `card`; use `link` for coloured text, because
    /// accent is too dark to read on the dark appearance.
    case accent
    /// Shape behind the hero, info panels, the step bar track.
    case soft
    /// Dividers.
    case line
    /// History bars. The design also used it for field borders, but at about
    /// 1.8:1 it fails SC 1.4.11, so field borders use `fieldBorder` instead.
    case edge
    /// Added, the design's "fix before build": borders of text fields,
    /// outline buttons and unselected options on theme surfaces. At least 3:1
    /// against `card` and `ground`.
    case fieldBorder
    /// Added. Text links and the tint of system controls. Equals `accent` in
    /// light appearance, and a lighter tint of it in dark.
    case link
    /// Added. Main text and icons on `accent`. White, as the design says.
    case onAccentPrimary
    /// Secondary text and outlines on `accent`.
    case onAccent
    /// Added. The primary button fill. Equals `ink` in light appearance, as the
    /// design says; in dark appearance `ink` is light, so the button inverts.
    case primaryFill
    /// Added. Text on `primaryFill`. White in light appearance.
    case onPrimary
    /// Tab bar fill.
    case nav
    /// Unselected tab labels and icons.
    case navMuted
    /// Added. The selected tab's pill. `accent` in the neutral themes; the
    /// Shower's pill is paper on its dark tab bar.
    case navSelected
    /// Added. Text and icons on `navSelected`. `onAccentPrimary` in the neutral
    /// themes.
    case onNavSelected
}

/// All the colour tokens of one theme, each with a light and a dark value.
public struct ThemePalette: Hashable, Sendable {
    public let ground: Swatch
    public let card: Swatch
    public let ink: Swatch
    public let muted: Swatch
    public let accent: Swatch
    public let soft: Swatch
    public let line: Swatch
    public let edge: Swatch
    public let fieldBorder: Swatch
    public let link: Swatch
    public let onAccentPrimary: Swatch
    public let onAccent: Swatch
    public let primaryFill: Swatch
    public let onPrimary: Swatch
    public let nav: Swatch
    public let navMuted: Swatch
    public let navSelected: Swatch
    public let onNavSelected: Swatch

    /// - Parameters:
    ///   - navSelected: the selected tab's pill; `accent` when nil.
    ///   - onNavSelected: text on that pill; `onAccentPrimary` when nil.
    public init(
        ground: Swatch, card: Swatch, ink: Swatch, muted: Swatch, accent: Swatch, soft: Swatch,
        line: Swatch, edge: Swatch, fieldBorder: Swatch, link: Swatch, onAccentPrimary: Swatch,
        onAccent: Swatch, primaryFill: Swatch, onPrimary: Swatch, nav: Swatch, navMuted: Swatch,
        navSelected: Swatch? = nil, onNavSelected: Swatch? = nil
    ) {
        self.ground = ground
        self.card = card
        self.ink = ink
        self.muted = muted
        self.accent = accent
        self.soft = soft
        self.line = line
        self.edge = edge
        self.fieldBorder = fieldBorder
        self.link = link
        self.onAccentPrimary = onAccentPrimary
        self.onAccent = onAccent
        self.primaryFill = primaryFill
        self.onPrimary = onPrimary
        self.nav = nav
        self.navMuted = navMuted
        self.navSelected = navSelected ?? accent
        self.onNavSelected = onNavSelected ?? onAccentPrimary
    }

    public subscript(token: PaletteToken) -> Swatch {
        switch token {
        case .ground: ground
        case .card: card
        case .ink: ink
        case .muted: muted
        case .accent: accent
        case .soft: soft
        case .line: line
        case .edge: edge
        case .fieldBorder: fieldBorder
        case .link: link
        case .onAccentPrimary: onAccentPrimary
        case .onAccent: onAccent
        case .primaryFill: primaryFill
        case .onPrimary: onPrimary
        case .nav: nav
        case .navMuted: navMuted
        case .navSelected: navSelected
        case .onNavSelected: onNavSelected
        }
    }
}

/// A foreground and background pair that screens may use, and the contrast it
/// must reach in both appearances (Req 11.7).
public struct ContrastRule: Hashable, Sendable, CustomStringConvertible {
    public let foreground: PaletteToken
    public let background: PaletteToken
    public let minimum: Double

    public init(_ foreground: PaletteToken, on background: PaletteToken, minimum: Double) {
        self.foreground = foreground
        self.background = background
        self.minimum = minimum
    }

    public var description: String { "\(foreground) on \(background) ≥ \(minimum):1" }
}

extension ThemePalette {
    /// The pairs every theme promises. A screen that puts text or a control
    /// border on a theme colour should use one of these pairs. Text on tracker
    /// and category colours is covered in FixedColors.swift.
    public static let contrastRules: [ContrastRule] = {
        let text: [(PaletteToken, PaletteToken)] = [
            (.ink, .ground), (.ink, .card), (.ink, .soft),
            (.muted, .ground), (.muted, .card), (.muted, .soft),
            (.link, .ground), (.link, .card), (.link, .soft),
            (.onAccentPrimary, .accent), (.onAccent, .accent),
            (.onPrimary, .primaryFill),
            (.navMuted, .nav),
            (.onNavSelected, .navSelected),
        ]
        let boundaries: [(PaletteToken, PaletteToken)] = [
            (.fieldBorder, .card), (.fieldBorder, .ground),
        ]
        return text.map { ContrastRule($0.0, on: $0.1, minimum: Contrast.minimumForText) }
            + boundaries.map { ContrastRule($0.0, on: $0.1, minimum: Contrast.minimumForNonText) }
    }()

    /// The contrast ratio of a rule's pair in one appearance.
    public func ratio(of rule: ContrastRule, in appearance: Appearance) -> Double {
        Contrast.ratio(self[rule.foreground][appearance], self[rule.background][appearance])
    }
}

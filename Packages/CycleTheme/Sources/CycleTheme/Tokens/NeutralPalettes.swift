// The six neutral palettes (design.md, "Theme tokens"; Req 7.3, 11.6, 11.7).
//
// Light values are the design's table, unchanged, except for the tokens the
// design does not list (see `PaletteToken`):
// - `card` is white, `onAccentPrimary` and `onPrimary` are white and
//   `primaryFill` is `ink`, as the design's notes under the table say.
// - `link` is `accent`.
// - `fieldBorder` is the "fix before build" from design.md, "Accessibility":
//   `edge` moved towards `muted` until it reaches at least 3.2:1 against both
//   `ground` and white (3:1 plus a margin).
//
// PROVISIONAL: every dark value. Dark appearance is not designed yet. These were
// derived from the light tokens so that all `ThemePalette.contrastRules`, the
// fixed colours and the bleed marks still pass:
// - `ground` and `card` are the light `ink` darkened towards black, to a
//   relative luminance of at most 0.005 and 0.0095, so the bleed colour still
//   reaches 3:1 for the predicted ring.
// - `ink` is the light `ground`; `muted` and `navMuted` are the light `navMuted`.
// - `accent` and `onAccent` stay as in light, so white text on accent passes.
// - `soft` is `card` tinted towards `accent`; `line` and `edge` are `card`
//   tinted towards `ink`; `nav` is a lighter `card`.
// - `fieldBorder` is `card` moved towards `muted` to at least 3.2:1.
// - `link` is `accent` lightened to at least 4.7:1 on `ground`, `card`, `soft`
//   and `nav`.
// - The primary button inverts: `primaryFill` is the dark `ink`, and
//   `onPrimary` is the light `ink`.
// Known gap: `accent` against the dark `card` is about 2.2 to 2.9:1, so the
// "today" square in the calendar and the selected tab pill rely on their white
// text, not on the fill, to be seen. Settle this when dark is designed.

private func swatch(_ light: UInt32, _ dark: UInt32) -> Swatch {
    Swatch(light: RGB(light), dark: RGB(dark))
}

private let white: UInt32 = 0xFFFFFF

extension ThemePalette {
    public static let dusk = ThemePalette(
        ground: swatch(0xEEF0FA, 0x0D0E1F),
        card: swatch(white, 0x141631),
        ink: swatch(0x1E2148, 0xEEF0FA),
        muted: swatch(0x4F557A, 0xB4B8E0),
        accent: swatch(0x3B3FB6, 0x3B3FB6),
        soft: swatch(0xDADDF5, 0x26286D),
        line: swatch(0xE3E5F3, 0x2E3049),
        edge: swatch(0xB9BDDB, 0x515369),
        fieldBorder: swatch(0x7F84A6, 0x646788),
        link: swatch(0x3B3FB6, 0x9496D7),
        onAccentPrimary: swatch(white, white),
        onAccent: swatch(0xE4E5FA, 0xE4E5FA),
        primaryFill: swatch(0x1E2148, 0xEEF0FA),
        onPrimary: swatch(white, 0x1E2148),
        nav: swatch(0x1E2148, 0x2A2C45),
        navMuted: swatch(0xB4B8E0, 0xB4B8E0)
    )

    public static let lagoon = ThemePalette(
        ground: swatch(0xE8F3F2, 0x061111),
        card: swatch(white, 0x091B1B),
        ink: swatch(0x0F2E2E, 0xE8F3F2),
        muted: swatch(0x476563, 0xA9CFCB),
        accent: swatch(0x0F6E6E, 0x0F6E6E),
        soft: swatch(0xCDE6E3, 0x0C4040),
        line: swatch(0xDCEBE9, 0x243535),
        edge: swatch(0xA9CBC7, 0x475757),
        fieldBorder: swatch(0x6D8C8A, 0x536E6C),
        link: swatch(0x0F6E6E, 0x7AAFAF),
        onAccentPrimary: swatch(white, white),
        onAccent: swatch(0xD4ECEA, 0xD4ECEA),
        primaryFill: swatch(0x0F2E2E, 0xE8F3F2),
        onPrimary: swatch(white, 0x0F2E2E),
        nav: swatch(0x0F2E2E, 0x1F3130),
        navMuted: swatch(0xA9CFCB, 0xA9CFCB)
    )

    public static let moss = ThemePalette(
        ground: swatch(0xEEF3E8, 0x0C1109),
        card: swatch(white, 0x121B0E),
        ink: swatch(0x1F2D17, 0xEEF3E8),
        muted: swatch(0x52604A, 0xBFD0B0),
        accent: swatch(0x3F6B2E, 0x3F6B2E),
        soft: swatch(0xDCE7D0, 0x263F1C),
        line: swatch(0xE2E9D9, 0x2C3528),
        edge: swatch(0xBCCDAE, 0x50574B),
        fieldBorder: swatch(0x7C8B72, 0x606D57),
        link: swatch(0x3F6B2E, 0x93AC8A),
        onAccentPrimary: swatch(white, white),
        onAccent: swatch(0xE1EBD8, 0xE1EBD8),
        primaryFill: swatch(0x1F2D17, 0xEEF3E8),
        onPrimary: swatch(white, 0x1F2D17),
        nav: swatch(0x1F2D17, 0x283124),
        navMuted: swatch(0xBFD0B0, 0xBFD0B0)
    )

    public static let saffron = ThemePalette(
        ground: swatch(0xFAF3E3, 0x130F07),
        card: swatch(white, 0x1F170A),
        ink: swatch(0x2F2410, 0xFAF3E3),
        muted: swatch(0x6A5A3A, 0xE0CFA8),
        accent: swatch(0x8C5300, 0x8C5300),
        soft: swatch(0xF2E2BC, 0x503206),
        line: swatch(0xEFE5CC, 0x393124),
        edge: swatch(0xDCC79A, 0x5C5547),
        fieldBorder: swatch(0x988661, 0x73684F),
        link: swatch(0x8C5300, 0xBFA071),
        onAccentPrimary: swatch(white, white),
        onAccent: swatch(0xF6E7C8, 0xF6E7C8),
        primaryFill: swatch(0x2F2410, 0xFAF3E3),
        onPrimary: swatch(white, 0x2F2410),
        nav: swatch(0x2F2410, 0x352D20),
        navMuted: swatch(0xE0CFA8, 0xE0CFA8)
    )

    public static let sky = ThemePalette(
        ground: swatch(0xEAF1FA, 0x08101A),
        card: swatch(white, 0x0C192A),
        ink: swatch(0x12253D, 0xEAF1FA),
        muted: swatch(0x4A5D75, 0xA9C2E0),
        accent: swatch(0x1D5FA8, 0x1D5FA8),
        soft: swatch(0xD3E2F4, 0x143863),
        line: swatch(0xDDE7F3, 0x273343),
        edge: swatch(0xADC4E2, 0x4A5564),
        fieldBorder: swatch(0x7387A2, 0x586B82),
        link: swatch(0x1D5FA8, 0x82A7CF),
        onAccentPrimary: swatch(white, white),
        onAccent: swatch(0xDCE8F6, 0xDCE8F6),
        primaryFill: swatch(0x12253D, 0xEAF1FA),
        onPrimary: swatch(white, 0x12253D),
        nav: swatch(0x12253D, 0x222F3F),
        navMuted: swatch(0xA9C2E0, 0xA9C2E0)
    )

    public static let plum = ThemePalette(
        ground: swatch(0xF3EEF7, 0x140C1B),
        card: swatch(white, 0x20132B),
        ink: swatch(0x2A1838, 0xF3EEF7),
        muted: swatch(0x5F4E6E, 0xCDB8DD),
        accent: swatch(0x6B3F8A, 0x6B3F8A),
        soft: swatch(0xE4D8EE, 0x422756),
        line: swatch(0xEAE1F0, 0x392D43),
        edge: swatch(0xCDBBDB, 0x5B5064),
        fieldBorder: swatch(0x917F9F, 0x736381),
        link: swatch(0x6B3F8A, 0xAD95BE),
        onAccentPrimary: swatch(white, white),
        onAccent: swatch(0xEADFF2, 0xEADFF2),
        primaryFill: swatch(0x2A1838, 0xF3EEF7),
        onPrimary: swatch(white, 0x2A1838),
        nav: swatch(0x2A1838, 0x35293F),
        navMuted: swatch(0xCDB8DD, 0xCDB8DD)
    )
}

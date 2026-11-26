// The costume variants' palettes (docs/costume-launch/<variant>/README.md,
// section 1). Each costume is pinned to one appearance (`Theme.appearance`), so
// every token has the same value in light and dark.
//
// Named in the READMEs: ground, card (their "surface"), ink, muted (their
// secondary text), accent, soft, the hero text colours, the primary button,
// the tab bar and, except for the Elevator, its labels. Chosen for this build
// and checked by the contrast tests (implementation plan, "Readings of the
// docs"):
// - Elevator: `line` #E8E8E8, `edge` #BFBFBE and `fieldBorder` #878684 (paper
//   mixed towards ink; 3.6:1 on paper and 3.2:1 on surface); `link` #C6021A, a
//   darker blood, because blood on stain is 4.28:1; `navMuted` #CFC8C0, the
//   mockup's tab label grey.
// - Coffin: `line` #2A242A, `edge` #514A4D and `fieldBorder` #716A69 (night
//   mixed towards bone; 3.6:1 on night and 3.2:1 on surface); `link` #C97583, a
//   lighter crimson, because crimson on night is 2.4:1.
// - Shower: `muted` #4A4845, its shadow grey, because the README's #5C5A57 is
//   3.8:1 on its soft; `line` #D5D3CF, `edge` #B0AEAB and `fieldBorder` #737270
//   (paper mixed towards ink); `link` the hero grey, as `link` equals `accent`
//   in every neutral light palette.
// The selected tab's pill (`navSelected`) is the accent for the Elevator and
// the Coffin, and paper with ink for the Shower.

private func both(_ hex: UInt32) -> Swatch {
    Swatch(RGB(hex))
}

extension ThemePalette {
    /// The elevator: white paper, ink and blood.
    public static let elevator = ThemePalette(
        ground: both(0xFFFFFF),
        card: both(0xF4F0EC),
        ink: both(0x1C1A17),
        muted: both(0x5A5650),
        accent: both(0xD0021B),
        soft: both(0xF6D9DC),
        line: both(0xE8E8E8),
        edge: both(0xBFBFBE),
        fieldBorder: both(0x878684),
        link: both(0xC6021A),
        onAccentPrimary: both(0xFFFFFF),
        onAccent: both(0xFFE3E3),
        primaryFill: both(0x1C1A17),
        onPrimary: both(0xFFFFFF),
        nav: both(0x1C1A17),
        navMuted: both(0xCFC8C0),
        navSelected: both(0xD0021B),
        onNavSelected: both(0xFFFFFF)
    )

    /// The gothic vampire: night, bone and crimson.
    public static let vampire = ThemePalette(
        ground: both(0x140E17),
        card: both(0x21182A),
        ink: both(0xEFE6D8),
        muted: both(0xB8AEC0),
        accent: both(0xA3132B),
        soft: both(0x3B1B2C),
        line: both(0x2A242A),
        edge: both(0x514A4D),
        fieldBorder: both(0x716A69),
        link: both(0xC97583),
        onAccentPrimary: both(0xFFFFFF),
        onAccent: both(0xF3D9DE),
        primaryFill: both(0xEFE6D8),
        onPrimary: both(0x140E17),
        nav: both(0x0B080D),
        navMuted: both(0xB8AEC0),
        navSelected: both(0xA3132B),
        onNavSelected: both(0xFFFFFF)
    )

    /// The slasher: film greys, with no pure black or white.
    public static let slasher = ThemePalette(
        ground: both(0xE9E7E3),
        card: both(0xD6D3CE),
        ink: both(0x1E1D1C),
        muted: both(0x4A4845),
        accent: both(0x2F2E2D),
        soft: both(0xC4C1BB),
        line: both(0xD5D3CF),
        edge: both(0xB0AEAB),
        fieldBorder: both(0x737270),
        link: both(0x2F2E2D),
        onAccentPrimary: both(0xF2F0EC),
        onAccent: both(0xC9C6C0),
        primaryFill: both(0x2F2E2D),
        onPrimary: both(0xF2F0EC),
        nav: both(0x262524),
        navMuted: both(0xA8A5A0),
        navSelected: both(0xE9E7E3),
        onNavSelected: both(0x1E1D1C)
    )
}

// The costume variants' fixed colours (design.md, "Tracker and category
// colours": a costume variant may replace the standard set while it is
// active). Each meets every pair in FixedColors.swift, checked by
// FixedColorContrastTests, and is the same in both appearances.
//
// - Elevator and Coffin: the tables in their READMEs, unchanged.
// - Shower: chosen for this build (implementation plan, "Decisions"). Ten warm
//   greys, one family each, with `strong` from #1E1D1C to #67645F and `soft`
//   from #CFCCC6 to #E2DFDB; `optionBorder` is `soft` mixed towards `strong`
//   until it reaches 3.2:1 against both `soft` and the card. `bleed` is its
//   blood #3B3937, `onStrong` its hero text grey #F2F0EC and `logButtonDot`
//   its herosoft grey #C9C6C0, so no pure black or white appears. The marks
//   already differ by shape, so greys lose no meaning.

private func costume(_ soft: UInt32, _ strong: UInt32, _ optionBorder: UInt32) -> FamilyColors {
    FamilyColors(soft: Swatch(RGB(soft)), strong: RGB(strong), optionBorder: Swatch(RGB(optionBorder)))
}

extension FixedColorSet {
    /// The elevator: the standard hues muted and inked down; cycle phase is ink.
    public static let elevator = FixedColorSet(
        families: { which in
            switch which {
            case .flow: costume(0xF9E1E4, 0xD0021B, 0xDE4B5D)
            case .pain: costume(0xF0EAE6, 0x86542D, 0x9F7859)
            case .mood: costume(0xEDEBE4, 0x66561D, 0x8C8055)
            case .energy: costume(0xE8ECE6, 0x426031, 0x718864)
            case .sleep: costume(0xE7EBF0, 0x395C82, 0x67819F)
            case .discharge: costume(0xE5EBEA, 0x245A53, 0x5F8781)
            case .sexual: costume(0xEEE9EE, 0x75496E, 0x977692)
            case .medication: costume(0xEAEBF1, 0x4F5888, 0x777EA3)
            case .notes: costume(0xEAEAE9, 0x4F4E49, 0x82817E)
            case .cyclePhase: costume(0xE4E4E3, 0x1C1A17, 0x7E7C7B)
            }
        },
        bleed: RGB(0xD0021B),
        logButtonDot: RGB(0xE3001B),
        onStrong: .white
    )

    /// The gothic vampire: jewel tones on night, with night text on them; cycle
    /// phase is gold.
    public static let vampire = FixedColorSet(
        families: { which in
            switch which {
            case .flow: costume(0x411926, 0xE2425A, 0xD23E55)
            case .pain: costume(0x3F2A24, 0xD98E54, 0xB27448)
            case .mood: costume(0x3E321A, 0xD5B026, 0xAE9023)
            case .energy: costume(0x293324, 0x75B852, 0x629646)
            case .sleep: costume(0x272C3F, 0x6998CC, 0x587CA8)
            case .discharge: costume(0x1C3538, 0x38BDAC, 0x319A8E)
            case .sexual: costume(0x382738, 0xB97FAF, 0x9B6B94)
            case .medication: costume(0x2F2C3E, 0x8D95C6, 0x757AA3)
            case .notes: costume(0x2F292F, 0x8D8B83, 0x7C7A74)
            case .cyclePhase: costume(0x3C2F26, 0xC9A45C, 0xA5864E)
            }
        },
        bleed: RGB(0xE2425A),
        logButtonDot: RGB(0xA3132B),
        onStrong: RGB(0x140E17)
    )

    /// The slasher: greys only.
    public static let slasher = FixedColorSet(
        families: { which in
            switch which {
            case .flow: costume(0xDEDBD6, 0x3B3937, 0x74726F)
            case .pain: costume(0xD9D6D1, 0x55524E, 0x75726D)
            case .mood: costume(0xE0DDD8, 0x625F5A, 0x75726D)
            case .energy: costume(0xD4D1CB, 0x4A4844, 0x72706B)
            case .sleep: costume(0xDBD8D3, 0x2F2E2D, 0x74726F)
            case .discharge: costume(0xD1CEC8, 0x5C5A56, 0x706E69)
            case .sexual: costume(0xDDDAD5, 0x44423F, 0x73716D)
            case .medication: costume(0xD6D3CD, 0x514F4B, 0x74716D)
            case .notes: costume(0xE2DFDB, 0x67645F, 0x75726D)
            case .cyclePhase: costume(0xCFCCC6, 0x1E1D1C, 0x6F6D6A)
            }
        },
        bleed: RGB(0x3B3937),
        logButtonDot: RGB(0xC9C6C0),
        onStrong: RGB(0xF2F0EC)
    )
}

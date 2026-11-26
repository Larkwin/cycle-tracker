import CycleTheme
import SwiftUI

/// The theme choice (Req 7.3, 7.9): one swatch per neutral theme, drawn from
/// that theme's own palette so each one previews it, and one Costume swatch
/// (docs/costume-launch/README.md, section 4).
///
/// - Costume from another theme chooses Shuffle, as nothing records which
///   variant was chosen before. While a costume is chosen, the Costume
///   swatch changes nothing.
/// - Costume chosen shows a row below: Shuffle, then each variant by name,
///   each with its own small swatch, and "Play start-up", which closes
///   Settings and plays the costume's start-up animation on Today.
/// - "Play start-up" is hidden with Reduce Motion or VoiceOver on, as no
///   start-up plays then, and where there is nothing to play it with
///   (viewer-only Settings).
///
/// Each swatch is a button with its name and the selected trait; the
/// selected one also has a `link` outline and a checkmark, so colour is not
/// the only signal. A tap gives a selection haptic and the Settings screen
/// re-themes at once. Choosing a costume never plays its start-up.
struct SettingsThemePicker: View {
    /// `settings.theme_id`: a theme id, the Shuffle value, or nil.
    let themeId: String?
    /// `settings.costume_last_pick`: the costume Shuffle shows.
    let costumePick: String?
    let text: SettingsText
    let onSelect: (ThemeSelection) -> Void
    /// Closes Settings and plays the start-up; nil where none can play.
    var onPlayStartUp: (() -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var minimumWidth: CGFloat = 92

    /// The colour of Shuffle's symbol, from the screen's palette, drawn on
    /// the screen's `ground`. Not `accent`: the Coffin's crimson is 2.4:1 on
    /// its night.
    static let shuffleSymbolToken: PaletteToken = .link

    /// Whether "Play start-up" shows: there is a way to play, and neither
    /// Reduce Motion nor VoiceOver is on.
    static func showsPlayStartUp(canPlay: Bool, reduceMotion: Bool, voiceOver: Bool) -> Bool {
        canPlay && !reduceMotion && !voiceOver
    }

    /// The choice the swatches show; no choice or an unknown one is the
    /// default theme, as `Theme.resolved` shows it.
    private var selection: ThemeSelection {
        ThemeSelection(storedValue: themeId) ?? .theme(Theme.default.id)
    }

    var body: some View {
        let selection = self.selection
        VStack(spacing: 0) {
            VStack(spacing: 16) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: minimumWidth), spacing: 12)], spacing: 12) {
                    ForEach(Theme.neutral) { theme in
                        SettingsThemeSwatch(mark: .blob(theme), name: theme.name,
                                            isSelected: selection == .theme(theme.id)) {
                            onSelect(.theme(theme.id))
                        }
                    }
                    SettingsThemeSwatch(mark: .blob(Theme.costumeSwatch(themeId: themeId, costumePick: costumePick)),
                                        name: text(.settingsThemeCostume), hint: text(.settingsThemeCostumeHint),
                                        isSelected: selection.isCostume) {
                        if let choice = selection.choosingCostume { onSelect(choice) }
                    }
                }
                if selection.isCostume {
                    costumeOptions(selection)
                }
            }
            .padding(16)
            if selection.isCostume, let onPlayStartUp,
               Self.showsPlayStartUp(canPlay: true, reduceMotion: reduceMotion, voiceOver: voiceOver) {
                SettingsDivider()
                SettingsButtonRow(text(.settingsPlayStartUp), symbol: .resume, action: onPlayStartUp)
                    .accessibilityHint(text(.settingsPlayStartUpHint))
            }
        }
        .sensoryFeedback(.selection, trigger: selection)
    }

    /// Shuffle, then each variant: four to a line, the SE included, as a
    /// compact row of their own (Ian, 25 November 2026: "more vibes than
    /// colours"); two to a line at the accessibility text sizes.
    private func costumeOptions(_ selection: ThemeSelection) -> some View {
        let columns = dynamicTypeSize.isAccessibilitySize ? 2 : ThemeSelection.costumeOptions.count
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) {
            ForEach(ThemeSelection.costumeOptions, id: \.self) { option in
                switch option {
                case .costumeShuffle:
                    SettingsThemeSwatch(mark: .symbol(.shuffle), name: text(.settingsThemeShuffle),
                                        hint: text(.settingsThemeShuffleHint), isSelected: selection == option,
                                        isSmall: true) { onSelect(option) }
                case .theme(let id):
                    SettingsThemeSwatch(mark: .blob(id.theme), name: id.theme.name, isSelected: selection == option,
                                        isSmall: true) { onSelect(option) }
                }
            }
        }
    }
}

/// One choice: a small card with the hero blob in a theme's `soft` and
/// `accent` on its `ground`, and its name in its `ink`; or, for Shuffle, a
/// symbol in the screen's own colours.
private struct SettingsThemeSwatch: View {
    enum Mark {
        /// The theme's own colours.
        case blob(Theme)
        /// A symbol in the screen's colours.
        case symbol(AppSymbol)
    }

    let mark: Mark
    let name: String
    var hint: String?
    let isSelected: Bool
    /// The Costume row's smaller swatches.
    var isSmall = false
    let action: () -> Void

    /// The theme the screen is in, for the outline.
    @Environment(\.theme) private var current
    @ScaledMetric(relativeTo: .body) private var blobSize: CGFloat = 40
    @ScaledMetric(relativeTo: .body) private var smallBlobSize: CGFloat = 28

    private var colors: ThemeColors {
        switch mark {
        case .blob(let theme): theme.colors
        case .symbol: current.colors
        }
    }

    var body: some View {
        let size = isSmall ? smallBlobSize : blobSize
        Button(action: action) {
            VStack(spacing: 8) {
                markView(size: size)
                    .frame(width: size, height: size)
                    .accessibilityHidden(true)
                name(Text(name)
                    .themeFont(.chip)
                    .foregroundStyle(colors.ink)
                    .multilineTextAlignment(.center))
            }
            .padding(.vertical, isSmall ? 10 : 12)
            .padding(.horizontal, isSmall ? 2 : 8)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: current.shapes.smallCardCornerRadius, style: .continuous)
                    .fill(colors.ground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: current.shapes.smallCardCornerRadius, style: .continuous)
                    .strokeBorder(isSelected ? current.colors.link : current.colors.fieldBorder,
                                  lineWidth: isSelected ? 3 : 1)
            )
            .overlay(alignment: .topTrailing) {
                if isSelected {
                    Image(symbol: .saved)
                        .font((isSmall ? Font.footnote : .body).weight(.semibold))
                        .foregroundStyle(current.colors.link)
                        .background(Circle().fill(current.colors.card).padding(2))
                        .padding(isSmall ? 4 : 6)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: current.shapes.smallCardCornerRadius, style: .continuous))
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel(name)
        .accessibilityHint(hint ?? "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// A neutral swatch's name wraps; a costume option's stays on one line,
    /// a little smaller if it must, to keep four to a line. A shrunk name
    /// still takes a full line's height, so the four cards match.
    @ViewBuilder
    private func name(_ text: some View) -> some View {
        if isSmall {
            ZStack {
                Text(verbatim: " ").themeFont(.chip).hidden()
                text.lineLimit(1).minimumScaleFactor(0.7)
            }
        } else {
            text.fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func markView(size: CGFloat) -> some View {
        switch mark {
        case .blob(let theme):
            ZStack {
                OrganicBlobShape.heroBack
                    .fill(theme.colors.soft)
                    .rotationEffect(.degrees(-8))
                OrganicBlobShape.heroFront
                    .fill(theme.colors.accent)
                    .padding(size * 0.12)
            }
        case .symbol(let symbol):
            Image(symbol: symbol)
                .font(.system(size: size * 0.6, weight: .semibold))
                .foregroundStyle(Color(current.palette[SettingsThemePicker.shuffleSymbolToken]))
        }
    }
}

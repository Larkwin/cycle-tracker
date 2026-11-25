import CycleTheme
import SwiftUI

/// The theme choice (Req 7.3): one swatch per neutral theme, drawn from that
/// theme's own palette, so each one previews the theme. The costume variants
/// are in `Theme.all` but not listed yet: the Costume swatch, with Shuffle and
/// a row of variants, comes with the costume picker (docs/costume-launch/
/// implementation-plan.md, phase 6).
///
/// Each swatch is a button with the theme's name and the selected trait;
/// the selected one also has a `link` outline and a checkmark, so colour is
/// not the only signal. A tap gives a selection haptic and the Settings
/// screen re-themes at once.
struct SettingsThemePicker: View {
    let selected: ThemeID
    let onSelect: (ThemeID) -> Void

    @ScaledMetric(relativeTo: .body) private var minimumWidth: CGFloat = 92

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: minimumWidth), spacing: 12)], spacing: 12) {
            ForEach(Theme.neutral) { theme in
                SettingsThemeSwatch(theme: theme, isSelected: theme.id == selected) {
                    onSelect(theme.id)
                }
            }
        }
        .padding(16)
        .sensoryFeedback(.selection, trigger: selected)
    }
}

/// One theme: a small `ground` card with the hero blob in the theme's `soft`
/// and `accent`, and the theme's name in its `ink`.
private struct SettingsThemeSwatch: View {
    let theme: Theme
    let isSelected: Bool
    let action: () -> Void

    /// The theme the screen is in, for the outline.
    @Environment(\.theme) private var current
    @ScaledMetric(relativeTo: .body) private var blobSize: CGFloat = 40

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                ZStack {
                    OrganicBlobShape.heroBack
                        .fill(theme.colors.soft)
                        .rotationEffect(.degrees(-8))
                    OrganicBlobShape.heroFront
                        .fill(theme.colors.accent)
                        .padding(blobSize * 0.12)
                }
                .frame(width: blobSize, height: blobSize)
                .accessibilityHidden(true)
                Text(theme.name)
                    .themeFont(.chip)
                    .foregroundStyle(theme.colors.ink)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: current.shapes.smallCardCornerRadius, style: .continuous)
                    .fill(theme.colors.ground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: current.shapes.smallCardCornerRadius, style: .continuous)
                    .strokeBorder(isSelected ? current.colors.link : current.colors.fieldBorder,
                                  lineWidth: isSelected ? 3 : 1)
            )
            .overlay(alignment: .topTrailing) {
                if isSelected {
                    Image(symbol: .saved)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(current.colors.link)
                        .background(Circle().fill(current.colors.card).padding(2))
                        .padding(6)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: current.shapes.smallCardCornerRadius, style: .continuous))
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel(theme.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

import CycleCore
import CycleTheme
import SwiftUI

/// The date button for "When did your last {bleed} start?" (design.md, "Your
/// cycle"). It shows the chosen date, or "Choose a date" before one is
/// picked, and opens `OnboardingDateSheet`. A field-like row on the white
/// card with a `fieldBorder` outline, at least 52 pt high. The icons are left
/// out at accessibility text sizes so the date can wrap between words.
struct OnboardingDateButton: View {
    let title: String
    let action: () -> Void

    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                // At accessibility sizes the date gets the whole width.
                if !typeSize.isAccessibilitySize {
                    Image(symbol: .calendar)
                        .foregroundStyle(theme.colors.muted)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .themeFont(.bodyStrong)
                    .foregroundStyle(theme.colors.ink)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !typeSize.isAccessibilitySize {
                    Image(symbol: .expand)
                        .foregroundStyle(theme.colors.muted)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(
                RoundedRectangle(cornerRadius: theme.shapes.fieldCornerRadius, style: .continuous)
                    .fill(theme.colors.card)
            )
            .overlay(
                RoundedRectangle(cornerRadius: theme.shapes.fieldCornerRadius, style: .continuous)
                    .strokeBorder(theme.colors.fieldBorder, lineWidth: 1.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: theme.shapes.fieldCornerRadius, style: .continuous))
        }
        .buttonStyle(PressableButtonStyle())
    }
}

/// The date picker sheet: a graphical calendar that allows today and earlier
/// only (Req 2.5 applies to the seed as well), and "Done", which keeps the
/// date shown. Dragging the sheet away keeps the answer as it was.
struct OnboardingDateSheet: View {
    let title: String
    let doneTitle: String
    /// The latest date that can be picked: the end of today.
    let latest: Date
    let onDone: (Date) -> Void

    @State private var draft: Date
    @Environment(\.theme) private var theme

    init(title: String, doneTitle: String, initial: Date, latest: Date, onDone: @escaping (Date) -> Void) {
        self.title = title
        self.doneTitle = doneTitle
        self.latest = latest
        self.onDone = onDone
        _draft = State(initialValue: min(initial, latest))
    }

    var body: some View {
        BottomSheet(title: title, closeTitle: doneTitle, onClose: { onDone(draft) }) {
            DatePicker(title, selection: $draft, in: ...latest, displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
                .tint(theme.colors.link)
                .frame(maxWidth: .infinity)
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: theme.shapes.cardCornerRadius, style: .continuous)
                        .fill(theme.colors.card)
                )
                .sensoryFeedback(.selection, trigger: draft)
        }
    }
}

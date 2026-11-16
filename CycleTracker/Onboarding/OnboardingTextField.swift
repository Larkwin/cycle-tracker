import CycleTheme
import SwiftUI

/// A labelled single-line text field: the label above in `bodyStrong`, and
/// the field on the white `card` fill with a `fieldBorder` outline (at least
/// 3:1, SC 1.4.11) and a `muted` placeholder. VoiceOver reads the label,
/// then the placeholder or the text.
///
/// Keyboard settings such as `.submitLabel` or `.textContentType` can be set
/// from outside; they reach the field through the environment.
///
///     OnboardingTextField(label: "Your name", placeholder: "What should we call you?",
///                         text: $name, focus: $focus, field: .name)
struct OnboardingTextField<Field: Hashable>: View {
    let label: String
    let placeholder: String
    @Binding var text: String
    let focus: FocusState<Field?>.Binding
    let field: Field
    /// false hides the visible label when something next to the field
    /// already names it. VoiceOver still reads the label.
    var showsLabel: Bool

    init(label: String, placeholder: String, text: Binding<String>, focus: FocusState<Field?>.Binding,
         field: Field, showsLabel: Bool = true) {
        self.label = label
        self.placeholder = placeholder
        _text = text
        self.focus = focus
        self.field = field
        self.showsLabel = showsLabel
    }

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if showsLabel {
                Text(label)
                    .themeFont(.bodyStrong)
                    .foregroundStyle(theme.colors.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
            }
            TextField(label, text: $text, prompt: Text(placeholder).foregroundStyle(theme.colors.muted))
                .themeFont(.body)
                .foregroundStyle(theme.colors.ink)
                .focused(focus, equals: field)
                .accessibilityLabel(label)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(minHeight: 52)
                .background(
                    // A tap on the padding around the text focuses the field too.
                    RoundedRectangle(cornerRadius: theme.shapes.fieldCornerRadius, style: .continuous)
                        .fill(theme.colors.card)
                        .onTapGesture { focus.wrappedValue = field }
                        .accessibilityHidden(true)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: theme.shapes.fieldCornerRadius, style: .continuous)
                        .strokeBorder(theme.colors.fieldBorder, lineWidth: 1.5)
                        .allowsHitTesting(false)
                )
        }
    }
}

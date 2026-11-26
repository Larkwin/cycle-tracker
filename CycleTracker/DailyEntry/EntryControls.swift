import CycleTheme
import SwiftUI

// Small controls used on the daily entry's tracker cards. They sit on a
// family's `soft` fill, so their outlines use the family's `optionBorder`,
// which reaches 3:1 against `soft` and white (SC 1.4.11).

/// A fully rounded secondary button on a tracker card, at least 44 pt high:
/// "Add an item", "Add a tag", "Add another note", "Cancel" (outlined), and
/// "Add" (`prominent`, the family's `strong` fill with white text).
struct EntryCapsuleButtonStyle: ButtonStyle {
    let family: ColorFamily
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        EntryCapsuleButtonBody(configuration: configuration, family: family, prominent: prominent)
    }
}

private struct EntryCapsuleButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let family: ColorFamily
    let prominent: Bool
    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let colors = theme.fixed[family]
        configuration.label
            .themeFont(.chip)
            .multilineTextAlignment(.center)
            .foregroundStyle(prominent ? Color(theme.fixed.onStrong) : theme.colors.ink)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(minWidth: 44, minHeight: 44)
            .background(shape.fill(prominent ? Color(colors.strong) : theme.colors.card))
            .overlay {
                if !prominent {
                    shape.strokeBorder(Color(colors.optionBorder), lineWidth: 1.5)
                }
            }
            // Pressed feedback is immediate (Req 11.8).
            .opacity(configuration.isPressed ? 0.8 : (isEnabled ? 1 : 0.45))
            .contentShape(shape)
    }

    /// Fully rounded on one line; a rounded rectangle, not a lozenge, when
    /// large text wraps the label.
    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 22, style: .continuous)
    }
}

/// A medication item's row: its name and a "Mark taken" / "Taken" capsule.
/// The whole row is one toggle, so the target is large, and VoiceOver reads
/// it as a switch with the item's name.
struct EntryTakenToggleStyle: ToggleStyle {
    let family: ColorFamily
    let markTitle: String
    let takenTitle: String

    func makeBody(configuration: Configuration) -> some View {
        EntryTakenToggleBody(configuration: configuration, family: family, markTitle: markTitle,
                             takenTitle: takenTitle)
    }
}

private struct EntryTakenToggleBody: View {
    let configuration: ToggleStyleConfiguration
    let family: ColorFamily
    let markTitle: String
    let takenTitle: String
    @Environment(\.theme) private var theme

    var body: some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    name.frame(maxWidth: .infinity, alignment: .leading)
                    capsule
                }
                VStack(alignment: .leading, spacing: 8) {
                    name
                    capsule
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
        }
    }

    private var name: some View {
        configuration.label
            .themeFont(.body)
            .foregroundStyle(theme.colors.ink)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var capsule: some View {
        let colors = theme.fixed[family]
        let isOn = configuration.isOn
        return HStack(spacing: 6) {
            if isOn {
                Image(symbol: .checkmark)
            }
            Text(isOn ? takenTitle : markTitle)
        }
        .themeFont(.chip)
        .foregroundStyle(isOn ? Color(theme.fixed.onStrong) : theme.colors.ink)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minWidth: 44, minHeight: 44)
        .background(Capsule().fill(isOn ? Color(colors.strong) : theme.colors.card))
        .overlay {
            if !isOn {
                Capsule().strokeBorder(Color(colors.optionBorder), lineWidth: 1.5)
            }
        }
        .fixedSize()
    }
}

/// A switch row on a tracker card: the label, and a switch drawn in the
/// family's `strong` colour when on and the theme's grey `fieldBorder` when
/// off, as iOS draws an off switch in grey (both at least 3:1 against the
/// card). Off used to be the family's `optionBorder`, which on the bleed card
/// looked the same as on (Diya's retest, 25 November). The whole row is the tap target, at least
/// 44 pt high; the system switch alone is smaller and ignores taps on its
/// label. VoiceOver reads it as a standard switch. The change is instant,
/// as option and switch taps are in the design's motion rules.
struct EntrySwitchToggleStyle: ToggleStyle {
    let family: ColorFamily

    func makeBody(configuration: Configuration) -> some View {
        EntrySwitchToggleBody(configuration: configuration, family: family)
    }
}

private struct EntrySwitchToggleBody: View {
    let configuration: ToggleStyleConfiguration
    let family: ColorFamily
    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 12) {
                configuration.label
                    .foregroundStyle(theme.colors.ink)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                track
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle())
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
        }
    }

    private var track: some View {
        let colors = theme.fixed[family]
        let isOn = configuration.isOn
        return Capsule()
            .fill(isOn ? Color(colors.strong) : theme.colors.fieldBorder)
            // On the provisional dark cards some `strong` colours are close
            // to `soft`, so the on track keeps an `optionBorder` edge (3:1).
            .overlay(Capsule().strokeBorder(Color(colors.optionBorder), lineWidth: 1))
            .frame(width: 51, height: 31)
            .overlay(alignment: isOn ? .trailing : .leading) {
                Circle()
                    .fill(Color(theme.fixed.onStrong))
                    .shadow(color: .black.opacity(0.18), radius: 1.5, y: 1)
                    .padding(2.5)
            }
            .accessibilityHidden(true)
    }
}

/// A white text field with the family's option border, for the inline
/// "Add an item" and "Add a tag" fields and for notes.
struct EntryFieldBackground: ViewModifier {
    let family: ColorFamily
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content
            .themeFont(.body)
            .foregroundStyle(theme.colors.ink)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: theme.shapes.fieldCornerRadius, style: .continuous)
                    .fill(theme.colors.card)
            )
            .overlay(
                RoundedRectangle(cornerRadius: theme.shapes.fieldCornerRadius, style: .continuous)
                    .strokeBorder(Color(theme.fixed[family].optionBorder), lineWidth: 1.5)
            )
    }
}

/// A one-line field that adds a named thing, with "Cancel" and "Add". It
/// takes focus when it appears. "Add" is off while the name is blank; the
/// view model refuses a blank name as well.
struct EntryInlineAddField: View {
    let label: String
    let placeholder: String
    let family: ColorFamily
    let addTitle: String
    let cancelTitle: String
    let onAdd: (String) -> Void
    let onCancel: () -> Void

    @State private var name = ""
    @FocusState private var focused: Bool
    @Environment(\.theme) private var theme

    private var isBlank: Bool { !name.contains { !$0.isWhitespace } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label)
                .themeFont(.label)
                .foregroundStyle(theme.colors.muted)
                .accessibilityHidden(true)
            TextField(label, text: $name, prompt: Text(placeholder).foregroundStyle(theme.colors.muted))
                .modifier(EntryFieldBackground(family: family))
                .focused($focused)
                .submitLabel(.done)
                .onSubmit(add)
            HStack(spacing: 10) {
                Button(cancelTitle, action: onCancel)
                    .buttonStyle(EntryCapsuleButtonStyle(family: family))
                Button(addTitle, action: add)
                    .buttonStyle(EntryCapsuleButtonStyle(family: family, prominent: true))
                    .disabled(isBlank)
            }
        }
        .task { focused = true }
    }

    private func add() {
        guard !isBlank else { return }
        onAdd(name)
    }
}

import CycleCore
import CycleFeatures
import CycleTheme
import SwiftUI

/// The choice of word for a period (design.md, "Your word"; Req 1.8, 1.9,
/// 1.11, 7.2), used by onboarding and by Settings (task 8.10).
///
/// - A single choice of Period, Bleed and Your own word. Each option is a
///   button with the selected trait, inside a group named by `label`, so
///   VoiceOver reads "Bleed, selected, button". The selected option is
///   filled with `accent` and carries a checkmark, so colour is not the only
///   signal. Each change gives a selection haptic.
/// - Choosing "Your own word" shows a text field and focuses it. A typed word
///   the fixed labels already use, such as "cycle" in any letter case, shows
///   the short explanation under the field (Req 1.11). Refusing to store it
///   is the caller's job: check `selection.outcome` before saving, as
///   `OnboardingViewModel.continueFromWord()` does.
/// - The live example "How it reads: Next {bleed} in 16–18 days" follows the
///   selection as the user types. A refused or empty word reads "bleed".
/// - A tap on a choice and typing in the field are two separate actions, and
///   each changes only its own part (step 25c). The field can write its text
///   once more as it closes, after a tap on another choice; with one action
///   for the whole selection, that write carried "Your own word" and moved
///   the selection back.
///
///     WordPicker(selection: model.word, label: …,
///                onChoose: { model.chooseWord($0) }, onType: { model.editOwnWord($0) })
struct WordPicker: View {
    let selection: WordSelection
    /// The group's name for VoiceOver. nil uses the onboarding heading,
    /// "What word should we use?".
    var label: String?
    let onChoose: (WordChoice) -> Void
    let onType: (String) -> Void

    init(selection: WordSelection, label: String? = nil, onChoose: @escaping (WordChoice) -> Void,
         onType: @escaping (String) -> Void) {
        self.selection = selection
        self.label = label
        self.onChoose = onChoose
        self.onType = onType
    }

    private enum Field: Hashable {
        case ownWord
    }

    @Environment(\.theme) private var theme
    @Environment(\.motionPolicy) private var motion
    @FocusState private var focus: Field?

    /// Fixed copy only: the options and the field never use the chosen word.
    private func text(_ copy: Copy, _ values: [CopyArgument: String] = [:]) -> String {
        render(copy, lexicon: Lexicon(), values: values)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(spacing: 10) {
                ForEach(WordChoice.allCases, id: \.self) { choice in
                    WordChoiceRow(title: title(of: choice), isSelected: selection.choice == choice) {
                        select(choice)
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(label ?? text(.wordHeading))

            if selection.choice == .own {
                VStack(alignment: .leading, spacing: 10) {
                    // The selected option above names the field.
                    OnboardingTextField(label: text(.wordChoiceOwn), placeholder: text(.wordOwnPlaceholder),
                                        text: Binding(get: { selection.ownWord }, set: onType),
                                        focus: $focus, field: .ownWord, showsLabel: false)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onSubmit { focus = nil }
                    if case .reserved(let typed) = selection.outcome {
                        WordReservedMessage(message: text(.wordReserved, [.typed: typed]))
                            .transition(.opacity)
                    }
                }
                .transition(.opacity)
            }

            InfoPanel(render(.wordExample, lexicon: selection.lexicon))
        }
        .themedAnimation(.fade, value: selection.choice)
        .themedAnimation(.fade, value: selection.outcome.isRefused)
        .sensoryFeedback(.selection, trigger: selection.choice)
    }

    private func title(of choice: WordChoice) -> String {
        switch choice {
        case .period: text(.wordChoicePeriod)
        case .bleed: text(.wordChoiceBleed)
        case .own: text(.wordChoiceOwn)
        }
    }

    private func select(_ choice: WordChoice) {
        motion.perform(.tap) { onChoose(choice) }
        if choice == .own {
            // Once the field exists.
            Task { @MainActor in focus = .ownWord }
        } else {
            focus = nil
        }
    }
}

/// The explanation for a refused word (Req 1.11): plain `ink` text with an
/// information icon. It is not a warning; it says why and what to do.
struct WordReservedMessage: View {
    let message: String

    @Environment(\.theme) private var theme

    var body: some View {
        Label {
            Text(message)
                .themeFont(.bodySmall)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(symbol: .info)
        }
        .foregroundStyle(theme.colors.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// One word option: fully rounded, at least 52 pt high. Selected, it is
/// filled with `accent` and shows a checkmark in a white circle; unselected,
/// it is the white `card` with a `fieldBorder` outline and an empty ring.
private struct WordChoiceRow: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.theme) private var theme
    @ScaledMetric(relativeTo: .body) private var markSize: CGFloat = 24

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                ZStack {
                    if isSelected {
                        Circle().fill(theme.colors.onAccentPrimary)
                        Image(symbol: .checkmark)
                            .font(.system(size: markSize * 0.5, weight: .bold))
                            .foregroundStyle(theme.colors.accent)
                    } else {
                        Circle().strokeBorder(theme.colors.fieldBorder, lineWidth: 2)
                    }
                }
                .frame(width: markSize, height: markSize)
                .accessibilityHidden(true)
                Text(title)
                    .themeFont(.bodyStrong)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(isSelected ? theme.colors.onAccentPrimary : theme.colors.ink)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Capsule().fill(isSelected ? theme.colors.accent : theme.colors.card))
            .overlay {
                if !isSelected {
                    Capsule().strokeBorder(theme.colors.fieldBorder, lineWidth: 1.5)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

import CycleCore
import CycleFeatures
import CycleTheme
import SwiftUI

/// "Add a person" (artboard "Add a person"; Req 8.2, 8.3, 8.5, 8.6): the
/// label, which only the user sees, and the seven category switches, all off
/// at first. Both buttons wait for a label with something visible in it.
///
/// "Create invite" adds the person and makes their invite. If the invite
/// doesn't go out, the screen says so and the button tries again for the same
/// person; the label can't change after the person is added.
struct AddPersonScreen: View {
    let model: CircleViewModel
    let onBack: () -> Void
    let onPreview: () -> Void
    let onCreated: (CircleInvite) -> Void

    @Environment(\.theme) private var theme
    @Environment(\.locale) private var locale
    @FocusState private var focus: AddPersonField?

    var body: some View {
        let draft = model.draft
        let text = CircleText(lexicon: model.content?.lexicon ?? Lexicon(), locale: locale)
        CirclePageLayout(backTitle: text(.tabCircle), onBack: onBack, title: text(.addPersonTitle)) {
            VStack(alignment: .leading, spacing: 8) {
                OnboardingTextField(label: text(.addPersonLabelField), placeholder: text(.addPersonLabelPlaceholder),
                                    text: Binding(get: { model.draft.label }, set: { model.editDraftLabel($0) }),
                                    focus: $focus, field: .label)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { focus = nil }
                    .disabled(draft.memberID != nil)
                Text(text(.addPersonLabelHelp))
                    .themeFont(.bodySmall)
                    .foregroundStyle(theme.colors.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            CircleCategoriesSection(categories: draft.categories, text: text) { category, on in
                model.setDraftCategory(category, on: on)
            }
            if let failure = model.failure, failure.memberID == nil || failure.memberID == draft.memberID {
                SettingsNote(text.failure(failure), symbol: .info)
            }
            VStack(spacing: 12) {
                OutlineButton(text(.addPersonPreviewButton, label: draft.label)) {
                    focus = nil
                    onPreview()
                }
                .disabled(!draft.canCreate)
                PrimaryButton(text(.addPersonCreateInvite), symbol: .link) {
                    focus = nil
                    create()
                }
                .disabled(!draft.canCreate || model.isCreatingInvite)
                if model.isCreatingInvite {
                    ProgressView()
                }
            }
            .padding(.top, 4)
        }
    }

    private func create() {
        let model = self.model
        let onCreated = self.onCreated
        Task {
            if let invite = await model.createInvite() { onCreated(invite) }
        }
    }
}

enum AddPersonField: Hashable {
    case label
}

/// "What they can see", the live "{n} of 7 on", the help line and the seven
/// switches. On person detail it also shows "Saved".
struct CircleCategoriesSection: View {
    let categories: Set<ShareCategory>
    let text: CircleText
    var savedCount: Int?
    let onChange: (ShareCategory, Bool) -> Void

    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
                layout {
                    Text(text(.addPersonCategoriesTitle))
                        .themeFont(.sectionTitle)
                        .foregroundStyle(theme.colors.ink)
                        .accessibilityAddTraits(.isHeader)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let savedCount {
                        SavedIndicator(text(.commonSaved), trigger: savedCount)
                    }
                    Text(text.categoriesOn(categories))
                        .themeFont(.label)
                        .foregroundStyle(theme.colors.muted)
                }
                Text(text(.addPersonCategoriesHelp))
                    .themeFont(.bodySmall)
                    .foregroundStyle(theme.colors.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 4)
            CircleCategorySwitches(categories: categories, text: text, onChange: onChange)
        }
    }
}

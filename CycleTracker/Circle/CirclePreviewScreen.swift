import CycleCore
import CycleFeatures
import CycleStore
import CycleTheme
import SwiftUI

/// Whose view the preview shows.
enum CirclePreviewSource: Hashable {
    /// "Add a person", before the invite.
    case draft
    /// Someone in the Circle, from person detail (Req 8.8: also after the invite).
    case person(UUID)
}

/// "What {label} sees" (artboard "Preview"; Req 8.8): a framed copy of the
/// Viewer card, built from the snapshot the same projection would upload
/// (Property 22). From "Add a person" it offers "Looks right, create
/// invite"; from person detail only "Change what {label} sees", which goes
/// back to the switches.
struct CirclePreviewScreen: View {
    let model: CircleViewModel
    let source: CirclePreviewSource
    let onBack: () -> Void
    let onCreated: (CircleInvite) -> Void

    @Environment(\.theme) private var theme
    @Environment(\.locale) private var locale

    var body: some View {
        let content = model.content
        let text = CircleText(lexicon: content?.lexicon ?? Lexicon(), locale: locale)
        let (label, categories) = shown(content)
        CirclePageLayout(backTitle: text(.commonBack), onBack: onBack, title: text(.previewTitle, label: label),
                         intro: text(.previewBody, label: label)) {
            if let content, let snapshot = model.preview(categories: categories) {
                ViewerSnapshotCard(snapshot: snapshot, today: content.today, updated: text(.viewerUpdatedJustNow))
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: theme.shapes.cardCornerRadius + 8, style: .continuous)
                            .fill(theme.colors.soft)
                    )
            }
            Text(text(.previewSwitchOffNote, label: label))
                .themeFont(.bodySmall)
                .foregroundStyle(theme.colors.muted)
                .fixedSize(horizontal: false, vertical: true)
            if source == .draft, let failure = model.failure,
               failure.memberID == nil || failure.memberID == model.draft.memberID {
                SettingsNote(text.failure(failure), symbol: .info)
            }
            VStack(spacing: 12) {
                OutlineButton(text(.previewChange, label: label), action: onBack)
                if source == .draft {
                    PrimaryButton(text(.previewLooksRight), symbol: .link, action: create)
                        .disabled(!model.draft.canCreate || model.isCreatingInvite)
                    if model.isCreatingInvite {
                        ProgressView()
                    }
                }
            }
            .padding(.top, 4)
        }
    }

    private func shown(_ content: CircleContent?) -> (label: String, categories: Set<ShareCategory>) {
        switch source {
        case .draft:
            return (model.draft.label, model.draft.categories)
        case .person(let id):
            let person = content?.person(id)
            return (person?.label ?? "", person?.categories ?? [])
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

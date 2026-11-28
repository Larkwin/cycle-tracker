import CycleCore
import CycleFeatures
import CycleTheme
import SwiftUI

/// Person detail (Req 8.8, 8.9, 8.16): switches, preview after the invite,
/// and remove person. It had no mockup (design.md, "Not designed yet"), so
/// it is built from the Circle artboards' parts: the person's status, the
/// approval card
/// while one is waiting, the invite's link and code while it is out ("Try
/// again" or "Make a new invite" when it isn't), the seven switches with
/// "Saved", the preview, and "Remove {label}" behind a confirmation.
struct PersonDetailScreen: View {
    let model: CircleViewModel
    let memberID: UUID
    let onBack: () -> Void
    let onPreview: () -> Void
    let onInvite: (CircleInvite) -> Void
    let onRemoved: () -> Void

    @State private var confirmingRemove = false
    @Environment(\.theme) private var theme
    @Environment(\.locale) private var locale

    var body: some View {
        let content = model.content
        let text = CircleText(lexicon: content?.lexicon ?? Lexicon(), locale: locale)
        let person = content?.person(memberID)
        CirclePageLayout(backTitle: text(.tabCircle), onBack: onBack, title: person?.label ?? "") {
            if let person {
                details(person, text: text, content: content)
            }
        }
        .sheet(isPresented: $confirmingRemove) {
            removeConfirmation(person, text: text)
                .pinnedAppearance(theme)
        }
    }

    @ViewBuilder
    private func details(_ person: CirclePerson, text: CircleText, content: CircleContent?) -> some View {
        let failure = model.failure.flatMap { $0.memberID == memberID ? text.failure($0) : nil }
        HStack(spacing: 14) {
            CircleAvatar(label: person.label)
            Text(text.status(person))
                .themeFont(.body)
                .foregroundStyle(theme.colors.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)

        switch person.status {
        case .awaitingApproval, .couldNotConfirm:
            CircleRequestCard(person: person, text: text, failure: failure, actions: requestActions)
        case .invited:
            OutlineButton(text(.circleShowInvite), symbol: .link) {
                if let invite = model.invite(for: memberID) { onInvite(invite) }
            }
        case .inviteNotSent, .inviteEnded:
            OutlineButton(text(person.status == .inviteNotSent ? .circleTryAgain : .circleNewInvite), symbol: .link) {
                send()
            }
            .disabled(person.isBusy)
        case .active:
            EmptyView()
        }
        // The request card shows its own.
        if let failure, content?.requests.contains(where: { $0.id == memberID }) != true {
            SettingsNote(failure, symbol: .info)
        }

        CircleCategoriesSection(categories: person.categories, text: text, savedCount: person.savedCount) { category, on in
            let model = self.model
            let memberID = self.memberID
            Task { await model.setCategory(category, on: on, for: memberID) }
        }
        OutlineButton(text(.addPersonPreviewButton, label: person.label), action: onPreview)
        CircleTextButton(title: text(.personRemove, label: person.label), symbol: .delete) {
            model.dismissFailure()
            confirmingRemove = true
        }
        .disabled(person.isBusy)
        .padding(.top, 8)
    }

    private var requestActions: CircleActions {
        let model = self.model
        return CircleActions(
            approve: { id in Task { await model.approve(id) } },
            decline: { id in Task { await model.decline(id) } },
            reject: { id in Task { await model.reject(id) } }
        )
    }

    private func send() {
        let model = self.model
        let memberID = self.memberID
        let onInvite = self.onInvite
        Task {
            if let invite = await model.sendInvite(for: memberID) { onInvite(invite) }
        }
    }

    private func removeConfirmation(_ person: CirclePerson?, text: CircleText) -> some View {
        let label = person?.label ?? ""
        let failure = model.failure.flatMap { $0.memberID == memberID ? text.failure($0) : nil }
        return CircleConfirmSheet(
            title: text(.personRemoveConfirmTitle, label: label),
            message: text(.personRemoveConfirmBody),
            confirmTitle: text(.personRemove, label: label),
            cancelTitle: text(.commonCancel),
            isWorking: person?.isBusy ?? false,
            failure: failure,
            onConfirm: {
                let model = self.model
                let memberID = self.memberID
                Task {
                    if await model.remove(memberID) {
                        confirmingRemove = false
                        onRemoved()
                    }
                }
            },
            onCancel: { confirmingRemove = false }
        )
    }
}

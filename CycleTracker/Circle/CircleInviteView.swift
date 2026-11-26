import CycleCore
import CycleFeatures
import CycleTheme
import SwiftUI

/// The invite screen connected to the Circle's view model (Req 8.18): once
/// the invite is redeemed, the same approval card as the Circle tab, with
/// Approve and Decline (or "Couldn't confirm this person" with Reject), at
/// the top.
///
/// The Circle tab's own tasks stop while a screen is pushed over it, so this
/// screen follows the store and polls the open invites itself, while it is
/// open and the app is active (`isActive`). It polls every 2 seconds, more
/// often than the Circle tab, because the owner is watching for the redeem
/// (`CircleViewModel.inviteScreenPollInterval`). A poll pass that starts
/// while another runs does nothing, so the invite is never polled twice at
/// once.
struct CircleInviteScreen: View {
    let model: CircleViewModel
    let invite: CircleInvite
    /// The app is active.
    let isActive: Bool
    let onDone: () -> Void

    var body: some View {
        let content = model.content
        let lexicon = content?.lexicon ?? Lexicon()
        let request = content?.person(invite.memberID).flatMap { $0.isRequest ? $0 : nil }
        let failure = content?.failure.flatMap {
            $0.memberID == invite.memberID ? CircleText(lexicon: lexicon).failure($0) : nil
        }
        CircleInviteView(invite: invite, lexicon: lexicon, request: request, requestFailure: failure,
                         actions: actions, onDone: onDone)
            .task { await model.run() }
            .task(id: isActive) {
                guard isActive else { return }
                await model.watchInvites(every: CircleViewModel.inviteScreenPollInterval)
            }
    }

    private var actions: CircleActions {
        let model = self.model
        return CircleActions(
            approve: { id in Task { await model.approve(id) } },
            decline: { id in Task { await model.decline(id) } },
            reject: { id in Task { await model.reject(id) } }
        )
    }
}

private extension CirclePerson {
    /// Waiting for the owner: the approval card or "Couldn't confirm".
    var isRequest: Bool {
        switch status {
        case .awaitingApproval, .couldNotConfirm: true
        default: false
        }
    }
}

/// "Invite {label}" (artboard "Invite"; Req 8.4, 8.17): the link to send one
/// way, through the iOS share sheet, and the code to give another way, in two
/// groups of four that VoiceOver reads one character at a time. "Done" goes
/// back, to Circle after "Add a person", where the person shows as invited.
///
/// Once the invite is redeemed, `request` is the person waiting for the
/// owner, and the Circle's approval card shows above everything else
/// (Req 8.18).
struct CircleInviteView: View {
    let invite: CircleInvite
    let lexicon: Lexicon
    /// The person, while they wait for Approve or Reject.
    var request: CirclePerson?
    /// The request's own failure, shown in the card.
    var requestFailure: String?
    var actions = CircleActions()
    let onDone: () -> Void

    @Environment(\.theme) private var theme
    @Environment(\.locale) private var locale

    var body: some View {
        let text = CircleText(lexicon: lexicon, locale: locale)
        CirclePageLayout(title: text(.inviteTitle, label: invite.label), intro: text(.inviteBody)) {
            if let request {
                CircleRequestCard(person: request, text: text, failure: requestFailure, actions: actions)
            }
            step(1, title: text(.inviteStepLinkTitle), body: text(.inviteStepLinkBody), text: text) {
                ShareLink(item: invite.link) {
                    Label(text(.inviteShareLink), symbol: .share)
                }
                .buttonStyle(OutlineButtonStyle())
            }
            step(2, title: text(.inviteStepCodeTitle), body: text(.inviteStepCodeBody), text: text) {
                CircleCodeText(groups: invite.codeGroups)
                    .padding(.top, 2)
            }
            InfoPanel(text(.inviteApprovePanel, label: invite.label), symbol: .info)
            PrimaryButton(text(.commonDone), action: onDone)
                .padding(.top, 4)
        }
    }

    private func step<Content: View>(_ number: Int, title: String, body: String, text: CircleText,
                                     @ViewBuilder content: () -> Content) -> some View {
        Card {
            HStack(alignment: .top, spacing: 14) {
                Text(text.number(number))
                    .themeFont(.bodyStrong)
                    .foregroundStyle(theme.colors.ink)
                    .frame(minWidth: 32, minHeight: 32)
                    .background(Circle().fill(theme.colors.soft))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 8) {
                    Text(title)
                        .themeFont(.bodyStrong)
                        .foregroundStyle(theme.colors.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text(body)
                        .themeFont(.bodySmall)
                        .foregroundStyle(theme.colors.muted)
                    content()
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

#Preview("Invite") {
    CircleInviteView(invite: CirclePreviewFixture.invite, lexicon: Lexicon(), onDone: {})
        .modifier(CirclePreviewChrome())
}

#Preview("Invite, redeemed") {
    CircleInviteView(invite: CirclePreviewFixture.invite, lexicon: Lexicon(),
                     request: CirclePreviewFixture.inviteRequest, onDone: {})
        .modifier(CirclePreviewChrome())
}

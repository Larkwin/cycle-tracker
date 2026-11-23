import CycleCore
import CycleFeatures
import CycleTheme
import SwiftUI

/// "Invite {label}" (artboard "Invite"; Req 8.4, 8.17): the link to send one
/// way, through the iOS share sheet, and the code to give another way, in two
/// groups of four that VoiceOver reads one character at a time. "Done" goes
/// back, to Circle after "Add a person", where the person shows as invited.
struct CircleInviteView: View {
    let invite: CircleInvite
    let lexicon: Lexicon
    let onDone: () -> Void

    @Environment(\.theme) private var theme
    @Environment(\.locale) private var locale

    var body: some View {
        let text = CircleText(lexicon: lexicon, locale: locale)
        CirclePageLayout(title: text(.inviteTitle, label: invite.label), intro: text(.inviteBody)) {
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

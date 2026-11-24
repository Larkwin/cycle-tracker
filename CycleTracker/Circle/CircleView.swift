import CycleCore
import CycleFeatures
import CycleStore
import CycleTheme
import SwiftUI

/// What the Circle screen's controls do.
struct CircleActions {
    var addPerson: () -> Void = {}
    var openPerson: (UUID) -> Void = { _ in }
    var approve: (UUID) -> Void = { _ in }
    var decline: (UUID) -> Void = { _ in }
    var reject: (UUID) -> Void = { _ in }
    /// "Try again" and "Make a new invite".
    var sendInvite: (UUID) -> Void = { _ in }
    var stopAll: () -> Void = {}
    /// The "Shared with me" row.
    var openSharedWithMe: () -> Void = {}
}

/// The Circle tab (artboard "Circle"; Req 8.1, 8.2, 8.13, 8.14, 8.15, 8.18):
/// the intro, an approval card for each redeemed invite, a card per person
/// with their status and a chip for each category that is on, "Add a person",
/// and "Stop all sharing". At the bottom, while the phone has a connection as
/// someone's Viewer, a "Shared with me" section with one row naming who
/// shares, which opens "Shared with me" (task 8.15).
///
/// A person's card opens person detail. When their invite didn't go out or
/// has ended, the card also carries "Try again" or "Make a new invite".
struct CircleView: View {
    let content: CircleContent?
    var actions = CircleActions()

    @Environment(\.theme) private var theme
    @Environment(\.locale) private var locale

    var body: some View {
        let text = CircleText(lexicon: content?.lexicon ?? Lexicon(), locale: locale)
        CirclePageLayout(title: text(.tabCircle), intro: text(.circleIntro)) {
            if let content {
                if content.stopAllPending {
                    InfoPanel(text(.circleStopAllPending), symbol: .info)
                }
                ForEach(content.requests) { person in
                    CircleRequestCard(person: person, text: text, failure: failure(for: person, in: content),
                                      actions: actions)
                }
                ForEach(content.people) { person in
                    CirclePersonCard(person: person, text: text, failure: personFailure(person, in: content),
                                     actions: actions)
                }
                PrimaryButton(text(.circleAddPerson), symbol: .add, action: actions.addPerson)
                    .padding(.top, 4)
                if !content.people.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        CircleTextButton(title: text(.circleStopAll), action: actions.stopAll)
                            .disabled(content.isStoppingAll)
                        Text(text(.circleStopAllHelp))
                            .themeFont(.bodySmall)
                            .foregroundStyle(theme.colors.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, 8)
                }
                if let shared = content.sharedWithMe {
                    CircleSharedWithMeSection(heading: text(.viewerTitle), row: shared.title(locale: locale),
                                              action: actions.openSharedWithMe)
                        .padding(.top, 16)
                }
            }
        }
    }

    private func failure(for person: CirclePerson, in content: CircleContent) -> String? {
        guard let failure = content.failure, failure.memberID == person.id else { return nil }
        return CircleText(lexicon: content.lexicon).failure(failure)
    }

    /// A request card shows its own failure, so the person's card doesn't.
    private func personFailure(_ person: CirclePerson, in content: CircleContent) -> String? {
        content.requests.contains { $0.id == person.id } ? nil : failure(for: person, in: content)
    }
}

/// "Shared with me" at the bottom of the Circle (task 8.15): the heading and
/// one row naming who shares with this phone, which opens "Shared with me".
/// It shows only what can be read, kept apart from the Circle's controls.
struct CircleSharedWithMeSection: View {
    let heading: String
    /// "Alex and Jo share with you".
    let row: String
    let action: () -> Void

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(heading)
                .themeFont(.sectionTitle)
                .foregroundStyle(theme.colors.ink)
                .accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)
            NavigationRow(row, action: action)
        }
    }
}

/// The approval card (Req 8.18): "{label} accepted your invite", the name they
/// chose and the four-digit check code, with Approve and Decline. For a bind
/// that failed the check: "Couldn't confirm this person" with Reject.
struct CircleRequestCard: View {
    let person: CirclePerson
    let text: CircleText
    var failure: String?
    let actions: CircleActions

    @Environment(\.theme) private var theme

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                switch person.status {
                case .awaitingApproval(let bind):
                    title(text(.circleApprovalTitle, label: person.label))
                    message(text(.circleApprovalBody, [.name: bind.displayName]))
                    CircleCodeText(groups: [bind.checkCode])
                    notice
                    buttons {
                        PrimaryButton(text(.circleApprove), symbol: .checkmark) { actions.approve(person.id) }
                        OutlineButton(text(.circleDecline)) { actions.decline(person.id) }
                    }
                case .couldNotConfirm:
                    Text(person.label)
                        .themeFont(.label)
                        .foregroundStyle(theme.colors.muted)
                    title(text(.circleCouldNotConfirmTitle))
                    message(text(.circleCouldNotConfirmBody))
                    notice
                    PrimaryButton(text(.circleReject)) { actions.reject(person.id) }
                default:
                    EmptyView()
                }
            }
            .disabled(person.isBusy)
        }
        .overlay(alignment: .topTrailing) {
            if person.isBusy {
                ProgressView().padding(16)
            }
        }
    }

    private func title(_ string: String) -> some View {
        Text(string)
            .themeFont(.sectionTitle)
            .foregroundStyle(theme.colors.ink)
            .accessibilityAddTraits(.isHeader)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func message(_ string: String) -> some View {
        Text(string)
            .themeFont(.body)
            .foregroundStyle(theme.colors.ink)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var notice: some View {
        if let failure {
            SettingsNote(failure, symbol: .info)
        }
    }

    /// Side by side when they fit, one above the other at large text sizes.
    private func buttons<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { content() }
            VStack(spacing: 12) { content() }
        }
    }
}

/// A person's card: avatar, label, status and category chips. The card opens
/// person detail.
struct CirclePersonCard: View {
    let person: CirclePerson
    let text: CircleText
    var failure: String?
    let actions: CircleActions

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                actions.openPerson(person.id)
            } label: {
                HStack(alignment: .top, spacing: 14) {
                    CircleAvatar(label: person.label)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(person.label)
                            .themeFont(.bodyStrong)
                            .foregroundStyle(theme.colors.ink)
                        Text(text.status(person))
                            .themeFont(.bodySmall)
                            .foregroundStyle(theme.colors.muted)
                        if !person.categories.isEmpty {
                            CircleCategoryChips(categories: person.categories, text: text)
                                .padding(.top, 2)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(symbol: .forward)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(theme.colors.muted)
                        .padding(.top, 4)
                        .accessibilityHidden(true)
                }
                .padding(18)
                .contentShape(Rectangle())
            }
            .buttonStyle(SettingsRowButtonStyle())
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)

            if let title = inviteActionTitle {
                OutlineButton(title, symbol: .link) { actions.sendInvite(person.id) }
                    .disabled(person.isBusy)
                    .padding(.horizontal, 18)
                    .padding(.bottom, failure == nil ? 18 : 10)
            }
            if let failure {
                SettingsNote(failure, symbol: .info)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 16)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: theme.shapes.cardCornerRadius, style: .continuous)
                .fill(theme.colors.card)
        )
        .clipShape(RoundedRectangle(cornerRadius: theme.shapes.cardCornerRadius, style: .continuous))
    }

    /// "Try again" for an invite that didn't go out, "Make a new invite" for
    /// one that ended.
    private var inviteActionTitle: String? {
        switch person.status {
        case .inviteNotSent: text(.circleTryAgain)
        case .inviteEnded: text(.circleNewInvite)
        default: nil
        }
    }
}

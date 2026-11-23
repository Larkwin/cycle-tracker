// TEMPORARY: replaced by task 8.9
import CycleCore
import CycleFeatures
import CycleTheme
import SwiftUI

/// What an opened invite link shows until the recipient's screens exist
/// (task 8.9): a line saying accepting invites isn't in this build, and
/// "Remove this invite". On a phone with nothing else on it, removing returns
/// to the start screen a new install shows, so a TestFlight build made before
/// task 8.9 never strands someone who taps an invite link. Where the app has
/// something else to show (the tabs, or a saved viewer-only mode) it also
/// offers Close, which keeps the invite stored.
///
/// The seam task 8.9 plugs into: `AppComposition.recipientInvite` says which
/// invite to show, `ViewerOnlyModels.sharing` and `TrackerModels.sharing` give
/// the client and the polls, and `AppComposition.removeRecipientInvite()` is
/// "Remove this invite".
///
/// TEMPORARY: replaced by task 8.9. Remove `Copy.viewerInviteNotInThisBuild` with it.
struct RecipientInvitePlaceholderView: View {
    let onRemove: () -> Void
    /// Nil when there is nothing else to go back to.
    var onClose: (() -> Void)?

    @Environment(\.theme) private var theme

    private func text(_ copy: Copy) -> String { render(copy, lexicon: Lexicon()) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ScreenHeader(title: text(.viewerTitle))
                InfoPanel(text(.viewerInviteNotInThisBuild), symbol: .info)
                OutlineButton(text(.viewerRemoveInvite), action: onRemove)
                    .padding(.top, 8)
                if let onClose {
                    OutlineButton(text(.commonClose), action: onClose)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, theme.shapes.screenPadding)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(theme.colors.ground.ignoresSafeArea())
    }
}

/// Viewer-only mode until "Shared with me" exists (task 8.9): the invite in
/// progress, or the title, the intro and "Start tracking", so the screen is
/// never a dead end.
///
/// TEMPORARY: replaced by task 8.9. Remove `Copy.viewerNotInThisBuild` with it.
struct ViewerOnlyPlaceholderView: View {
    let models: ViewerOnlyModels
    let composition: AppComposition
    let isModeSaved: Bool

    @Environment(\.theme) private var theme

    private func text(_ copy: Copy) -> String { render(copy, lexicon: Lexicon()) }

    var body: some View {
        if composition.recipientInvite != nil {
            RecipientInvitePlaceholderView(
                onRemove: { Task { await composition.removeRecipientInvite() } },
                onClose: isModeSaved ? { composition.dismissRecipientInvite() } : nil
            )
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ScreenHeader(title: text(.viewerTitle))
                    Text(text(.viewerIntro))
                        .themeFont(.body)
                        .foregroundStyle(theme.colors.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    InfoPanel(text(.viewerNotInThisBuild), symbol: .info)
                    PrimaryButton(text(.viewerStartTracking)) {
                        Task { await composition.startTracking() }
                    }
                    .padding(.top, 8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, theme.shapes.screenPadding)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(theme.colors.ground.ignoresSafeArea())
        }
    }
}

#Preview("Invite placeholder") {
    RecipientInvitePlaceholderView(onRemove: {}, onClose: {})
        .cycleTheme(.default)
}

import CycleCore
import CycleFeatures
import CycleStore
import CycleTheme
import SwiftUI

/// Viewer-only mode (task 8.9; design.md, "Viewer-only mode"; Req 8.12): one
/// destination and no `LogStore`.
///
/// - An invite in progress (`AppComposition.recipientInvite`) takes the whole
///   screen. Close is offered only once the mode is saved: on a phone with
///   nothing else on it there is nowhere to go back to, and "Remove this
///   invite" returns to the start screen a new install shows.
/// - Otherwise "Shared with me", with Settings in a sheet: the theme, the app
///   lock, the privacy summary and delete everything.
/// - The stored theme (`Theme.resolved`, with Shuffle's pick) and its pinned
///   appearance apply here, as the tabs apply them in tracker mode.
struct ViewerOnlyRootView: View {
    let models: ViewerOnlyModels
    let composition: AppComposition
    /// Read for `isModeSaved` (`.viewerOnly` is saved: there is something to
    /// go back to). It is observable, so an invite opened after the first
    /// connection offers Close at once, not only after a relaunch.
    let session: ViewerOnlySession
    let lock: AppLock

    @State private var settings: ViewerSettingsRequest?
    @Environment(\.scenePhase) private var scenePhase
    /// The window's colour scheme, for Settings while the theme pins none.
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let theme = Theme.resolved(themeId: models.themeID, costumePick: models.costumePick)
        content
            .cycleTheme(theme)
            .pinnedAppearance(theme)
            .environment(\.sheetShielded, lock.isShielded)
            .task { await models.run() }
            .sheet(item: $settings) { request in
                SettingsScreen(model: request.model, presenterColorScheme: colorScheme) { settings = nil }
                    .modifier(SheetShield())
            }
    }

    @ViewBuilder
    private var content: some View {
        if let route = composition.recipientInvite {
            RecipientInviteHost(model: models.makeRecipientInvite(route), actions: RecipientInviteActions(
                remove: { Task { await composition.removeRecipientInvite() } },
                close: session.isModeSaved ? { composition.dismissRecipientInvite() } : nil
            ))
            .id(route)
        } else {
            SharedWithMeScreen(model: models.sharedWithMe, isActive: scenePhase == .active,
                               placement: .viewerOnly(onOpenSettings: openSettings,
                                                      onStartTracking: { Task { await composition.startTracking() } }))
                // A tap on a Viewer reminder (step 25f): this is already the screen.
                .onChange(of: NotificationTaps.shared.opensSharedWithMe, initial: true) { _, opens in
                    if opens { _ = NotificationTaps.shared.takeSharedWithMe() }
                }
        }
    }

    private func openSettings() {
        guard settings == nil else { return }
        settings = ViewerSettingsRequest(model: models.makeSettings())
    }
}

/// An open Settings sheet. The view model is made once, when it opens.
private struct ViewerSettingsRequest: Identifiable {
    let id = UUID()
    let model: SettingsViewModel
}

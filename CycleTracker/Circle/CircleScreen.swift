import CycleCore
import CycleFeatures
import CycleTheme
import SwiftUI

/// The Circle tab connected to its view model (task 8.8).
///
/// The tab is built once and kept, so `run()` follows the store for the whole
/// session. The open invites are polled every 5 seconds only while the tab is
/// on screen and the app is active (`isWatching`), which is when an approval
/// card can be acted on.
///
/// "Stop all sharing" asks first, in a sheet. It had no mockup, so it follows
/// the delete everything confirmation.
struct CircleScreen: View {
    let model: CircleViewModel
    /// The Circle tab is selected and the app is active.
    let isWatching: Bool
    let onAddPerson: () -> Void
    let onOpenPerson: (UUID) -> Void
    /// After "Try again" or "Make a new invite" made the invite.
    let onInvite: (CircleInvite) -> Void
    /// The "Shared with me" row (task 8.15).
    let onOpenSharedWithMe: () -> Void

    @State private var confirmingStopAll = false
    @Environment(\.locale) private var locale
    @Environment(\.theme) private var theme

    var body: some View {
        CircleView(content: model.content, actions: actions)
            .task { await model.run() }
            .task(id: isWatching) {
                guard isWatching else { return }
                await model.watchInvites()
            }
            .sheet(isPresented: $confirmingStopAll) {
                stopAllConfirmation
                    .pinnedAppearance(theme)
            }
    }

    private var actions: CircleActions {
        let model = self.model
        let onInvite = self.onInvite
        return CircleActions(
            addPerson: onAddPerson,
            openPerson: onOpenPerson,
            approve: { id in Task { await model.approve(id) } },
            decline: { id in Task { await model.decline(id) } },
            reject: { id in Task { await model.reject(id) } },
            sendInvite: { id in
                Task {
                    if let invite = await model.sendInvite(for: id) { onInvite(invite) }
                }
            },
            stopAll: {
                model.dismissFailure()
                confirmingStopAll = true
            },
            openSharedWithMe: onOpenSharedWithMe
        )
    }

    private var stopAllConfirmation: some View {
        let text = CircleText(lexicon: model.content?.lexicon ?? Lexicon(), locale: locale)
        let failure = model.failure.flatMap { $0.memberID == nil ? text.failure($0) : nil }
        return CircleConfirmSheet(
            title: text(.circleStopAllConfirmTitle),
            message: text(.circleStopAllConfirmBody),
            confirmTitle: text(.circleStopAll),
            cancelTitle: text(.commonCancel),
            isWorking: model.isStoppingAll,
            failure: failure,
            onConfirm: {
                Task {
                    if await model.stopAllSharing() { confirmingStopAll = false }
                }
            },
            onCancel: { confirmingStopAll = false }
        )
    }
}

import CycleTheme
import SwiftUI

/// "Saved", shown for a moment each time `trigger` changes, and announced to
/// VoiceOver (design.md, "Daily entry" and "Accessibility"). It keeps its
/// space while hidden, so the card around it does not jump.
///
/// Pass a value that changes after each successful save, such as a count:
///
///     SavedIndicator(render(.commonSaved, lexicon: lexicon), trigger: savedCount)
struct SavedIndicator<Trigger: Equatable>: View {
    let title: String
    let trigger: Trigger
    var visibleFor: Duration

    init(_ title: String, trigger: Trigger, visibleFor: Duration = .seconds(2)) {
        self.title = title
        self.trigger = trigger
        self.visibleFor = visibleFor
    }

    @Environment(\.theme) private var theme
    @Environment(\.motionPolicy) private var motion
    @State private var isShown = false
    @State private var showings = 0

    var body: some View {
        Label(title, symbol: .saved)
            .themeFont(.label)
            .foregroundStyle(theme.colors.muted)
            .opacity(isShown ? 1 : 0)
            .accessibilityHidden(!isShown)
            .onChange(of: trigger) {
                motion.perform(.fade) { isShown = true }
                showings += 1
                AccessibilityNotification.Announcement(title).post()
            }
            .task(id: showings) {
                guard showings > 0 else { return }
                try? await Task.sleep(for: visibleFor)
                guard !Task.isCancelled else { return }
                motion.perform(.fade) { isShown = false }
            }
    }
}

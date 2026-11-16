import CycleTheme
import SwiftUI

/// A short message with one action, such as "Bleed logged for today" with
/// "Undo" (Req 2.7). `primaryFill` with `onPrimary` text, announced to
/// VoiceOver when it appears.
///
/// Show it at the bottom of a screen's safe area, so it sits above the
/// floating tab bar (see `floatingTabBar(selection:)`), and slide it in with
/// the `.toast` motion token. The owner decides how long it stays: Today
/// shows it for as long as `LogViewModel` keeps the undo (6 s).
///
///     UndoToast(message: "Bleed logged for today", actionTitle: "Undo") { … }
struct UndoToast: View {
    let message: String
    let actionTitle: String
    let action: () -> Void

    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            Text(message)
                .themeFont(.bodyStrong)
                .foregroundStyle(theme.colors.onPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: action) {
                Label(actionTitle, symbol: .undo)
                    .themeFont(.button)
                    .foregroundStyle(theme.colors.onPrimary)
                    .padding(.horizontal, 16)
                    .frame(minWidth: 44, minHeight: 44)
                    .overlay(Capsule().strokeBorder(theme.colors.onPrimary, lineWidth: 1.5))
                    .contentShape(Capsule())
            }
            .buttonStyle(PressableButtonStyle())
        }
        .padding(.leading, 20)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: theme.shapes.cardCornerRadius, style: .continuous)
                .fill(theme.colors.primaryFill)
                .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
        )
        .accessibilityElement(children: .contain)
        .onAppear {
            AccessibilityNotification.Announcement(message).post()
        }
    }
}

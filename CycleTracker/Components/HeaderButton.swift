import CycleTheme
import SwiftUI

/// A compact, fully rounded button for a screen header, such as "Settings"
/// on Today: an icon and a visible label on the white `card` fill, at least
/// 44 pt high. VoiceOver reads the label.
///
///     HeaderButton("Settings", symbol: .settings) { … }
struct HeaderButton: View {
    let title: String
    let symbol: AppSymbol
    let action: () -> Void

    init(_ title: String, symbol: AppSymbol, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.action = action
    }

    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            Label(title, symbol: symbol)
                .themeFont(.chip)
                .foregroundStyle(theme.colors.ink)
                .padding(.horizontal, 14)
                .frame(minWidth: 44, minHeight: 44)
                .background(Capsule().fill(theme.colors.card))
                .contentShape(Capsule())
        }
        .buttonStyle(PressableButtonStyle())
    }
}

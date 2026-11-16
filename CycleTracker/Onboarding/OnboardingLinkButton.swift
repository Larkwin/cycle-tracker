import CycleTheme
import SwiftUI

/// A text link under the primary button, such as "Skip" or "How we look
/// after your data": `link` text with an optional icon, at least 44 pt high
/// and as wide as the screen, so it is easy to hit.
struct OnboardingLinkButton: View {
    let title: String
    var symbol: AppSymbol?
    let action: () -> Void

    init(_ title: String, symbol: AppSymbol? = nil, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.action = action
    }

    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let symbol {
                    Image(symbol: symbol).accessibilityHidden(true)
                }
                Text(title)
                    .multilineTextAlignment(.center)
            }
            .themeFont(.button)
            .foregroundStyle(isEnabled ? theme.colors.link : theme.colors.muted)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle())
    }
}

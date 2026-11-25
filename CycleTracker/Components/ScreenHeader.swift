import CycleTheme
import SwiftUI

/// The top of a screen: an optional `muted` caption line (such as the date),
/// the screen title in the display face, and an optional trailing control
/// such as `HeaderButton`. The title is a heading for VoiceOver.
///
///     ScreenHeader(title: "Today", caption: "Wednesday 11 November") {
///         HeaderButton("Settings", symbol: .settings) { … }
///     }
///     ScreenHeader(title: "Calendar", caption: "Tap a past day to change it")
struct ScreenHeader<Trailing: View>: View {
    let title: String
    var caption: String?
    let trailing: Trailing

    init(title: String, caption: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.caption = caption
        self.trailing = trailing()
    }

    @Environment(\.theme) private var theme

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                if let caption {
                    Text(caption)
                        .themeFont(.label)
                        .foregroundStyle(theme.colors.muted)
                }
                Text(title)
                    .themeFont(.screenTitle)
                    .foregroundStyle(theme.colors.ink)
                    .accessibilityAddTraits(.isHeader)
            }
            // The text itself, before it stretches: what Today's costume
            // dressing keeps clear of.
            .todayAnchor(.header)
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
    }
}

extension ScreenHeader where Trailing == EmptyView {
    init(title: String, caption: String? = nil) {
        self.init(title: title, caption: caption) { EmptyView() }
    }
}

import CycleTheme
import SwiftUI

/// A smaller card with the theme's small card radius (16) on the white `card`
/// fill, for rows and compact groups.
///
///     SmallCard { Text("Testosterone gel") }
struct SmallCard<Content: View>: View {
    var fill: Color?
    var padding: CGFloat
    let content: Content

    init(fill: Color? = nil, padding: CGFloat = 14, @ViewBuilder content: () -> Content) {
        self.fill = fill
        self.padding = padding
        self.content = content()
    }

    @Environment(\.theme) private var theme

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: theme.shapes.smallCardCornerRadius, style: .continuous)
                    .fill(fill ?? theme.colors.card)
            )
    }
}

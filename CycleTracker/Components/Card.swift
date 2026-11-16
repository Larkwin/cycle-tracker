import CycleTheme
import SwiftUI

/// A full-width card with the theme's card radius (24) on the white `card`
/// fill (design.md, "Shape and spacing": cards are white in every theme).
/// Pass a fill to tint it, such as a tracker family's `soft`.
///
///     Card { Text("Pause predictions?") }
///     Card(fill: Color(ColorFamily.flow.colors.soft)) { … }
struct Card<Content: View>: View {
    var fill: Color?
    var padding: CGFloat
    let content: Content

    init(fill: Color? = nil, padding: CGFloat = 20, @ViewBuilder content: () -> Content) {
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
                RoundedRectangle(cornerRadius: theme.shapes.cardCornerRadius, style: .continuous)
                    .fill(fill ?? theme.colors.card)
            )
    }
}

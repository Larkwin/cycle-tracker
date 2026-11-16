import CycleTheme
import SwiftUI

/// The content of a bottom sheet: a title, any content, and a full-width
/// close button, on the theme's `ground`, scrolling when it is taller than
/// the sheet. It sets the sheet's detents, drag indicator, corner radius and
/// background.
///
/// Present it with SwiftUI's `.sheet`, changing the binding inside
/// `motionPolicy.perform(.sheet)` so that Reduce Motion makes it instant:
///
///     .sheet(isPresented: $showsReasons) {
///         BottomSheet(title: "Some reasons…", closeTitle: "Close") { showsReasons = false } content: { … }
///     }
struct BottomSheet<Content: View>: View {
    let title: String
    let closeTitle: String
    var detents: Set<PresentationDetent>
    let onClose: () -> Void
    let content: Content

    init(title: String, closeTitle: String, detents: Set<PresentationDetent> = [.large],
         onClose: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.title = title
        self.closeTitle = closeTitle
        self.detents = detents
        self.onClose = onClose
        self.content = content()
    }

    @Environment(\.theme) private var theme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(title)
                    .themeFont(.sectionTitle)
                    .accessibilityAddTraits(.isHeader)
                    .fixedSize(horizontal: false, vertical: true)
                content
                PrimaryButton(closeTitle, action: onClose)
                    .padding(.top, 8)
            }
            .foregroundStyle(theme.colors.ink)
            .padding(.horizontal, 24)
            .padding(.top, 28)
            .padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(theme.colors.ground)
        .presentationDetents(detents)
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(theme.shapes.cardCornerRadius)
        .presentationBackground(theme.colors.ground)
    }
}

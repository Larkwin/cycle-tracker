// TEMPORARY: replaced by task 8.8
import CycleCore
import CycleTheme
import SwiftUI

/// The Circle tab until sharing is built (task 8.8): the title, the intro the
/// design gives Circle, and a line saying adding people isn't available in
/// this build. Nothing here is a control, and nothing suggests sharing is
/// switched on (Req 8.1).
///
/// TEMPORARY: replaced by task 8.8. Remove `Copy.circleNotInThisBuild` with it.
struct CirclePlaceholderView: View {
    @Environment(\.theme) private var theme

    private func text(_ copy: Copy) -> String { render(copy, lexicon: Lexicon()) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ScreenHeader(title: text(.tabCircle))
                Text(text(.circleIntro))
                    .themeFont(.body)
                    .foregroundStyle(theme.colors.muted)
                    .fixedSize(horizontal: false, vertical: true)
                InfoPanel(text(.circleNotInThisBuild), symbol: .info)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, theme.shapes.screenPadding)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(theme.colors.ground.ignoresSafeArea())
    }
}

#Preview("Circle placeholder") {
    CirclePlaceholderView()
        .cycleTheme(.default)
}

import CycleCore
import CycleTheme
import SwiftUI

/// "Some reasons a cycle runs long" (Req 4.5, 7.5). The only screen that
/// mentions pregnancy, as one reason among several, with no prompt to take a
/// test.
struct MoreReasonsSheet: View {
    let lexicon: Lexicon
    let onClose: () -> Void

    @Environment(\.theme) private var theme
    @ScaledMetric(relativeTo: .body) private var bulletSize: CGFloat = 7

    var body: some View {
        BottomSheet(title: text(.moreReasonsTitle), closeTitle: text(.commonClose), onClose: onClose) {
            Text(text(.moreReasonsIntro))
                .themeFont(.body)
                .fixedSize(horizontal: false, vertical: true)
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Copy.moreReasonsList, id: \.self) { reason in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Circle()
                                .fill(theme.colors.accent)
                                .frame(width: bulletSize, height: bulletSize)
                                .alignmentGuide(.firstTextBaseline) { $0[.bottom] }
                                .accessibilityHidden(true)
                            Text(text(reason))
                                .themeFont(.body)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            Text(text(.moreReasonsClosing))
                .themeFont(.bodySmall)
                .foregroundStyle(theme.colors.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func text(_ copy: Copy) -> String {
        render(copy, lexicon: lexicon)
    }
}

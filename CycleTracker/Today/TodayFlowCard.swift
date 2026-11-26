import CycleCore
import CycleTheme
import SwiftUI

/// "How heavy? Optional" after logging today (Req 2.3; design.md, "Just
/// logged"). One tap saves a level and shows "Saved"; tapping the selected
/// level again clears it. The card uses the flow family's fixed colours from
/// the theme's set.
struct TodayFlowCard: View {
    let selected: FlowLevel?
    /// Changes after each successful save, which shows and announces "Saved".
    let savedCount: Int
    let text: TodayText
    let onSelect: (FlowLevel) -> Void

    @ScaledMetric(relativeTo: .body) private var dotSize: CGFloat = 10
    @Environment(\.theme) private var theme

    var body: some View {
        let colors = theme.fixed[.flow]
        Card(fill: Color(colors.soft), padding: 18) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Circle()
                        .fill(Color(colors.strong))
                        .frame(width: dotSize, height: dotSize)
                        .accessibilityHidden(true)
                    Text(text(.todayFlowQuestion))
                        .themeFont(.bodyStrong)
                        .accessibilityAddTraits(.isHeader)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    SavedIndicator(text(.commonSaved), trigger: savedCount)
                }
                WrapLayout(spacing: 8, lineSpacing: 8) {
                    ForEach(FlowLevel.allCases, id: \.self) { level in
                        TrackerOptionButton(text.flowOption(level), family: .flow, isSelected: selected == level) {
                            onSelect(level)
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}

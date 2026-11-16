import CycleCore
import CycleTheme
import SwiftUI

/// The four primary destinations (Req 11.3). Settings opens from Today.
enum AppTab: String, CaseIterable, Identifiable, Hashable, Sendable {
    case today, calendar, insights, circle

    var id: Self { self }

    var title: String {
        let copy: Copy = switch self {
        case .today: .tabToday
        case .calendar: .tabCalendar
        case .insights: .tabInsights
        case .circle: .tabCircle
        }
        // Tab names have no placeholders, so any lexicon gives the same text.
        return render(copy, lexicon: Lexicon())
    }

    var symbol: AppSymbol {
        switch self {
        case .today: .today
        case .calendar: .calendar
        case .insights: .insights
        case .circle: .circle
        }
    }
}

/// The floating, rounded tab bar (design.md, "Decisions from the design
/// round"): a `nav` capsule with Today, Calendar, Insights and Circle. The
/// selected tab is a filled pill in `accent` with `onAccentPrimary` text;
/// the others use `navMuted`. Each tab is at least 44 pt high, carries the
/// selected trait when selected, and shows the large content viewer at
/// accessibility text sizes.
///
/// It is only the component. The app root (task 10.1) places it, most simply
/// with `floatingTabBar(selection:)`, which puts it in the bottom safe area
/// so that screens, and toasts at the bottom of their safe area, sit above it.
struct FloatingTabBar: View {
    @Binding var selection: AppTab

    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 4) {
            ForEach(AppTab.allCases) { tab in
                let isSelected = tab == selection
                Button {
                    selection = tab
                } label: {
                    VStack(spacing: 2) {
                        Image(symbol: tab.symbol)
                            .font(.system(.body, weight: .semibold))
                            .accessibilityHidden(true)
                        Text(tab.title)
                            .themeFont(.tab)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(isSelected ? theme.colors.onAccentPrimary : theme.colors.navMuted)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Capsule().fill(isSelected ? theme.colors.accent : Color.clear))
                    .contentShape(Capsule())
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityShowsLargeContentViewer {
                    Label(tab.title, symbol: tab.symbol)
                }
            }
        }
        .padding(6)
        .background(
            Capsule()
                .fill(theme.colors.nav)
                .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
        )
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
        // Like the system tab bar, it stops growing at large text sizes; a long
        // press shows the large content viewer instead.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

extension View {
    /// Shows the floating tab bar at the bottom, inside this view's bottom
    /// safe area, so content and bottom toasts stay above it.
    func floatingTabBar(selection: Binding<AppTab>) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            FloatingTabBar(selection: selection)
        }
    }
}

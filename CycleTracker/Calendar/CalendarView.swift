import CycleCore
import CycleFeatures
import CycleTheme
import SwiftUI

/// What the Calendar's controls do. `CalendarScreen` connects them to
/// `CalendarViewModel` and to `onOpenDay`; previews leave them empty.
struct CalendarActions {
    var showPreviousMonth: () -> Void = {}
    var showNextMonth: () -> Void = {}
    /// Called for today and earlier days only.
    var openDay: (LocalDay) -> Void = { _ in }
}

/// The Calendar screen for one `CalendarContent` value (design.md,
/// "Calendar"; Req 2.4, 2.5, 5.1 to 5.5).
///
/// Top to bottom: the title "Calendar" with the hint under it, the month card
/// (month switcher, weekday initials, the grid and the key), and "Past
/// cycles". The history rows sit in a lazy stack, so only the rows on screen
/// are built, however long the history is (Req 5.5).
///
/// At accessibility text sizes the month card lists the days one per row
/// instead of in seven columns, because the enlarged numbers no longer fit a
/// column (`CalendarMonthCard`).
struct CalendarView: View {
    let content: CalendarContent?
    var actions = CalendarActions()
    /// false lays the screen out without its scroll view, for `ImageRenderer`,
    /// which cannot draw scroll views.
    var scrolls = true

    @Environment(\.theme) private var theme

    var body: some View {
        let lexicon = content?.lexicon ?? Lexicon()
        scrollContainer {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    ScreenHeader(title: render(.tabCalendar, lexicon: lexicon))
                    Text(render(.calendarHint, lexicon: lexicon))
                        .themeFont(.bodySmall)
                        .foregroundStyle(theme.colors.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let content {
                    CalendarMonthCard(content: content, actions: actions)
                    CalendarHistorySection(history: content.history, lexicon: content.lexicon)
                }
            }
            .padding(.horizontal, theme.shapes.screenPadding)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(theme.colors.ground.ignoresSafeArea())
    }

    @ViewBuilder
    private func scrollContainer<Inner: View>(@ViewBuilder _ inner: () -> Inner) -> some View {
        if scrolls {
            ScrollView { inner() }
                .scrollBounceBehavior(.basedOnSize)
        } else {
            inner().frame(maxHeight: .infinity, alignment: .top)
        }
    }
}

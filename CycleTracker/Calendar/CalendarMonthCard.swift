import CycleCore
import CycleFeatures
import CycleTheme
import SwiftUI

/// The month card: the pill month switcher, the weekday initials, the days
/// and the key under them (design.md, "Calendar"; Req 5.1 to 5.3, 5.5).
///
/// - Today and earlier days are buttons that call `openDay`. Later days are
///   plain text for VoiceOver, not buttons (Req 2.5).
/// - Each day is one VoiceOver element with the view model's label, such as
///   "Today, 11 November, bleed logged, other entries".
/// - The month changes with the switcher's buttons, a horizontal swipe on the
///   card, or a three-finger swipe in VoiceOver. The new month cross-fades in,
///   or appears at once with Reduce Motion on, and VoiceOver announces it.
/// - Accessibility text sizes (AX1 to AX5): the days become a list, one row
///   per day with its weekday, its mark and the mark's name in words. Seven
///   columns of at least 44 pt leave no room for numbers that large. Below
///   those sizes the marks grow with the text from 36 pt up to 40 pt, inside
///   cells of at least 44 × 44 pt.
struct CalendarMonthCard: View {
    let content: CalendarContent
    let actions: CalendarActions

    @Environment(\.theme) private var theme
    @Environment(\.motionPolicy) private var motion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Card(padding: 12) {
            VStack(alignment: .leading, spacing: 12) {
                CalendarMonthSwitcher(title: content.grid.title, previous: content.previousMonth,
                                      next: content.nextMonth, canShowNext: content.canShowNextMonth,
                                      onPrevious: showPrevious, onNext: showNext)
                Group {
                    if dynamicTypeSize.isAccessibilitySize {
                        CalendarDayList(days: content.grid.days, lexicon: content.lexicon, onOpenDay: actions.openDay)
                    } else {
                        CalendarMonthGridView(grid: content.grid, onOpenDay: actions.openDay)
                    }
                }
                .id(content.grid.month)
                .transition(.opacity)
                CalendarKey(lexicon: content.lexicon)
                    .padding(.horizontal, 6)
                    .padding(.bottom, 4)
            }
        }
        .simultaneousGesture(swipe)
        .accessibilityElement(children: .contain)
        .accessibilityScrollAction { edge in
            switch edge {
            case .trailing: showNext()
            case .leading: showPrevious()
            default: break
            }
        }
        .onChange(of: content.grid.month) { _, _ in
            AccessibilityNotification.Announcement(content.grid.title).post()
        }
    }

    private func showPrevious() {
        motion.perform(.fade) { actions.showPreviousMonth() }
    }

    private func showNext() {
        guard content.canShowNextMonth else { return }
        motion.perform(.fade) { actions.showNextMonth() }
    }

    /// A mostly horizontal swipe moves a month: towards the leading edge for
    /// the next month, as a page turns. Vertical drags are left to the scroll
    /// view.
    private var swipe: some Gesture {
        DragGesture(minimumDistance: 24)
            .onEnded { value in
                let across = value.translation.width
                guard abs(across) > 60, abs(across) > abs(value.translation.height) * 1.5 else { return }
                if across < 0 { showNext() } else { showPrevious() }
            }
    }
}

/// The pill-shaped month switcher: previous, the month's name, next. Each
/// button is 44 × 44 pt and is named with the month it shows ("Previous
/// month, October 2026"). Next is disabled at the latest month.
struct CalendarMonthSwitcher: View {
    let title: String
    let previous: CalendarMonthLink
    let next: CalendarMonthLink
    let canShowNext: Bool
    let onPrevious: () -> Void
    let onNext: () -> Void

    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 4) {
            arrow(.back, label: previous.accessibilityLabel, enabled: true, action: onPrevious)
            Text(title)
                .themeFont(.bodyStrong)
                .foregroundStyle(theme.colors.ink)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)
            arrow(.forward, label: next.accessibilityLabel, enabled: canShowNext, action: onNext)
        }
        .padding(4)
        .background(Capsule().fill(theme.colors.soft))
    }

    private func arrow(_ symbol: AppSymbol, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(symbol: symbol)
                .font(.system(.body, weight: .semibold))
                .foregroundStyle(enabled ? theme.colors.ink : theme.colors.muted)
                .frame(width: 44, height: 44)
                .background(Circle().fill(theme.colors.card))
                .contentShape(Circle())
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
        .accessibilityLabel(label)
    }
}

/// The weekday initials and the month's days in seven columns.
struct CalendarMonthGridView: View {
    let grid: CalendarMonthGrid
    let onOpenDay: (LocalDay) -> Void

    @Environment(\.theme) private var theme
    /// 36 pt at the default text size, growing with it.
    @ScaledMetric(relativeTo: .body) private var scaledMark: CGFloat = 36

    var body: some View {
        // Up to 40 pt, so neighbouring marks never touch, even on the
        // smallest phones. The tap area is the whole cell, at least 44 pt.
        let mark = min(scaledMark, 40)
        let rowHeight = max(ThemeShapes.minimumTouchTarget, mark + 6)
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(Array(grid.weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                    Text(symbol)
                        .themeFont(.label)
                        .foregroundStyle(theme.colors.muted)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.bottom, 6)
            // Each day's label names the date; seven initials would only be noise.
            .accessibilityHidden(true)

            ForEach(grid.weeks) { week in
                HStack(spacing: 0) {
                    ForEach(0..<week.days.count, id: \.self) { slot in
                        if let day = week.days[slot] {
                            CalendarDayCell(day: day, onOpenDay: onOpenDay) {
                                CalendarDayMark(number: day.number, marks: day.marks, isToday: day.isToday,
                                                isLater: !day.isTappable, size: mark)
                                    .frame(maxWidth: .infinity, minHeight: rowHeight)
                            }
                        } else {
                            Color.clear
                                .frame(maxWidth: .infinity)
                                .frame(height: rowHeight)
                                .accessibilityHidden(true)
                        }
                    }
                }
            }
        }
    }
}

/// One day as one VoiceOver element: a button for today and earlier days,
/// plain text for later days (Req 2.5, 5.3).
struct CalendarDayCell<Face: View>: View {
    let day: CalendarDay
    let onOpenDay: (LocalDay) -> Void
    @ViewBuilder let face: () -> Face

    var body: some View {
        if day.isTappable {
            Button { onOpenDay(day.day) } label: {
                face().contentShape(Rectangle())
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityLabel(day.accessibilityLabel)
        } else {
            face()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(day.accessibilityLabel)
        }
    }
}

/// The month as a list, for accessibility text sizes: one row per day with
/// its mark, the weekday and day ("Wed 11"), and the marks in words.
struct CalendarDayList: View {
    let days: [CalendarDay]
    let lexicon: Lexicon
    let onOpenDay: (LocalDay) -> Void

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            ForEach(days) { day in
                CalendarDayCell(day: day, onOpenDay: onOpenDay) {
                    row(day)
                }
                if day.id != days.last?.id {
                    Rectangle().fill(theme.colors.line).frame(height: 1).accessibilityHidden(true)
                }
            }
        }
    }

    private func row(_ day: CalendarDay) -> some View {
        HStack(spacing: 12) {
            // The mark is an icon here: its number stays at a size that fits,
            // and the large text beside it carries the date.
            CalendarDayMark(number: day.number, marks: day.marks, isToday: day.isToday,
                            isLater: !day.isTappable, size: ThemeShapes.minimumTouchTarget)
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
            VStack(alignment: .leading, spacing: 2) {
                Text(day.listTitle)
                    .themeFont(.bodyStrong)
                    .foregroundStyle(day.isTappable ? theme.colors.ink : theme.colors.muted)
                if let summary = summary(day) {
                    Text(summary)
                        .themeFont(.bodySmall)
                        .foregroundStyle(theme.colors.muted)
                }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            if day.isTappable {
                Image(symbol: .forward)
                    .foregroundStyle(theme.colors.muted)
            }
        }
        .padding(.vertical, 8)
        .frame(minHeight: 56)
    }

    /// "Today · Bleed · Other entries", or nil for a day with nothing on it.
    private func summary(_ day: CalendarDay) -> String? {
        var parts: [String] = []
        if day.isToday { parts.append(render(.calendarA11yToday, lexicon: lexicon)) }
        if day.marks.contains(.loggedBleed) { parts.append(render(.calendarKeyBleed, lexicon: lexicon)) }
        if day.marks.contains(.predictedBleed) { parts.append(render(.calendarKeyPredicted, lexicon: lexicon)) }
        if day.marks.contains(.otherEntry) { parts.append(render(.calendarKeyOther, lexicon: lexicon)) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// The key under the grid: "{Bleed}", "Predicted", "Other entries", each with
/// its mark's shape, so the shapes are explained in words.
struct CalendarKey: View {
    let lexicon: Lexicon

    @Environment(\.theme) private var theme
    @ScaledMetric(relativeTo: .footnote) private var sample: CGFloat = 16

    var body: some View {
        WrapLayout(spacing: 16, lineSpacing: 8) {
            item(theme.shapes.loggedBleedMark, color: Color(FixedColors.bleed), title: render(.calendarKeyBleed, lexicon: lexicon))
            item(theme.shapes.predictedBleedMark, color: Color(FixedColors.bleed),
                 title: render(.calendarKeyPredicted, lexicon: lexicon))
            item(theme.shapes.otherEntryMark, color: theme.colors.muted, title: render(.calendarKeyOther, lexicon: lexicon),
                 glyphSize: sample * 6 / 16)
        }
    }

    private func item(_ shape: MarkShape, color: Color, title: String, glyphSize: CGFloat? = nil) -> some View {
        HStack(spacing: 6) {
            CalendarMarkGlyph(shape: shape, color: color, size: glyphSize ?? sample)
                .frame(width: sample, height: sample)
            Text(title)
                .themeFont(.label)
                .foregroundStyle(theme.colors.muted)
        }
        .accessibilityElement(children: .combine)
    }
}

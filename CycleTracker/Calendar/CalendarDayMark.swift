import CycleCore
import CycleTheme
import SwiftUI

/// How one day looks in the month grid (design.md, "Calendar"; Req 5.1, 5.2).
///
/// Each mark has its own shape, from the theme's `ThemeShapes`, so colour is
/// never the only signal:
/// - logged bleed: a filled circle in the theme's bleed colour, with the
///   number in its `onStrong`;
/// - predicted: a dashed ring in the bleed colour;
/// - other entries: a small square under the number, `muted` on plain days and
///   in the colour for the filled shape under it otherwise, so it stays
///   visible;
/// - today: a rounded square in `accent` with the number in `onAccentPrimary`.
///   A logged or predicted mark on today sits inside the square, with an
///   `onAccentPrimary` edge so it stands out from the accent.
///
/// The standard set's `onStrong` and `onAccentPrimary` are both white; a
/// costume's may differ, so each colour follows the surface it sits on.
///
/// Later days have `muted` numbers, as a quiet hint that they cannot be
/// tapped. The mark is decoration: the cell around it carries the VoiceOver
/// label.
struct CalendarDayMark: View {
    let number: String
    let marks: Set<CalendarMark>
    let isToday: Bool
    let isLater: Bool
    /// The side of the mark: 36 pt at the default text size.
    let size: CGFloat

    @Environment(\.theme) private var theme

    private var logged: Bool { marks.contains(.loggedBleed) }
    private var predicted: Bool { marks.contains(.predictedBleed) && !logged }
    private var other: Bool { marks.contains(.otherEntry) }
    /// Marks drawn inside today's square leave this much of it showing.
    private var inset: CGFloat { isToday ? size * 0.12 : 0 }

    var body: some View {
        ZStack {
            if isToday {
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .fill(theme.colors.accent)
            }
            if logged {
                CalendarMarkGlyph(shape: theme.shapes.loggedBleedMark, color: Color(theme.fixed.bleed), size: size - 2 * inset)
                if isToday {
                    Circle()
                        .strokeBorder(theme.colors.onAccentPrimary, lineWidth: 1.5)
                        .frame(width: size - 2 * inset, height: size - 2 * inset)
                }
            } else if predicted {
                CalendarMarkGlyph(shape: theme.shapes.predictedBleedMark,
                                  color: isToday ? theme.colors.onAccentPrimary : Color(theme.fixed.bleed),
                                  size: size - 2 * inset)
            }
            Text(number)
                .themeFont(.chip)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(numberColor)
                .offset(y: other ? -size * 0.08 : 0)
            if other {
                CalendarMarkGlyph(shape: theme.shapes.otherEntryMark,
                                  color: color(Self.otherEntryInk(isToday: isToday, logged: logged)),
                                  size: size * 6 / 36)
                    .offset(y: size * 0.27)
            }
        }
        .frame(width: size, height: size)
    }

    private var numberColor: Color {
        color(Self.numberInk(isToday: isToday, logged: logged, isLater: isLater))
    }

    /// Where a colour comes from: the surface it is drawn on.
    enum Ink: Equatable {
        /// On the bleed circle: the fixed set's `onStrong`.
        case onBleed
        /// On today's accent square: `onAccentPrimary`.
        case onToday
        case ink
        case muted
    }

    /// The day number's colour. On a logged today the number sits on the bleed
    /// circle inside the square.
    nonisolated static func numberInk(isToday: Bool, logged: Bool, isLater: Bool) -> Ink {
        if logged { return .onBleed }
        if isToday { return .onToday }
        return isLater ? .muted : .ink
    }

    /// The "other entries" square's colour. It sits inside the bleed circle on
    /// a logged day.
    nonisolated static func otherEntryInk(isToday: Bool, logged: Bool) -> Ink {
        if logged { return .onBleed }
        return isToday ? .onToday : .muted
    }

    private func color(_ ink: Ink) -> Color {
        switch ink {
        case .onBleed: Color(theme.fixed.onStrong)
        case .onToday: theme.colors.onAccentPrimary
        case .ink: theme.colors.ink
        case .muted: theme.colors.muted
        }
    }
}

/// One mark shape at a given size: the filled circle, the dashed ring or the
/// small square (`MarkShape`). Used in the grid and in the key, so both always
/// match.
struct CalendarMarkGlyph: View {
    let shape: MarkShape
    let color: Color
    let size: CGFloat

    var body: some View {
        Group {
            switch shape {
            case .filledCircle:
                Circle().fill(color)
            case .dashedRing:
                // About 15 dashes round a 36 pt ring, and fewer, longer ones
                // relative to the size on the small key sample.
                Circle()
                    .strokeBorder(color, style: StrokeStyle(lineWidth: max(1.5, size / 18),
                                                            dash: [max(2.5, size / 9), max(2, size / 12)]))
            case .smallSquare:
                Rectangle().fill(color)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

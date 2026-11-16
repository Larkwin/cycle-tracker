import CoreGraphics
import CycleCore

// Corner and mark shapes (design.md, "Shape and spacing" and "Rules that hold
// on every screen"). Chips, option buttons and primary buttons are fully
// rounded (`Capsule`), so they have no radius here.

/// How a calendar mark is drawn. The three marks must differ by shape, not only
/// by colour (Req 5.2).
public enum MarkShape: String, CaseIterable, Hashable, Sendable {
    case filledCircle
    case dashedRing
    case smallSquare
}

/// A theme's corner radii, sizes and calendar mark shapes.
public struct ThemeShapes: Hashable, Sendable {
    /// Every touch target is at least 44 × 44 pt in every theme (Req 11.7).
    public static let minimumTouchTarget: CGFloat = 44

    public let cardCornerRadius: CGFloat
    /// Small cards and fields.
    public let smallCardCornerRadius: CGFloat
    public let fieldCornerRadius: CGFloat
    public let primaryButtonHeight: CGFloat
    /// Screen side padding.
    public let screenPadding: CGFloat
    /// The size of a day in the month grid.
    public let calendarDaySize: CGFloat
    public let loggedBleedMark: MarkShape
    public let predictedBleedMark: MarkShape
    public let otherEntryMark: MarkShape

    public init(
        cardCornerRadius: CGFloat, smallCardCornerRadius: CGFloat, fieldCornerRadius: CGFloat,
        primaryButtonHeight: CGFloat, screenPadding: CGFloat, calendarDaySize: CGFloat,
        loggedBleedMark: MarkShape, predictedBleedMark: MarkShape, otherEntryMark: MarkShape
    ) {
        self.cardCornerRadius = cardCornerRadius
        self.smallCardCornerRadius = smallCardCornerRadius
        self.fieldCornerRadius = fieldCornerRadius
        self.primaryButtonHeight = primaryButtonHeight
        self.screenPadding = screenPadding
        self.calendarDaySize = calendarDaySize
        self.loggedBleedMark = loggedBleedMark
        self.predictedBleedMark = predictedBleedMark
        self.otherEntryMark = otherEntryMark
    }

    /// The values in the Dusk mockups, used by all six neutral themes.
    public static let standard = ThemeShapes(
        cardCornerRadius: 24,
        smallCardCornerRadius: 16,
        fieldCornerRadius: 14,
        primaryButtonHeight: 56,
        screenPadding: 20,
        calendarDaySize: 36,
        loggedBleedMark: .filledCircle,
        predictedBleedMark: .dashedRing,
        otherEntryMark: .smallSquare
    )

    public func markShape(for mark: CalendarMark) -> MarkShape {
        switch mark {
        case .loggedBleed: loggedBleedMark
        case .predictedBleed: predictedBleedMark
        case .otherEntry: otherEntryMark
        }
    }
}

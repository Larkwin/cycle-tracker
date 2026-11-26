import CycleCore
import CycleFeatures
import CycleTheme
import SwiftUI

/// "Past cycles": one row per cycle, newest first (design.md, "Calendar";
/// Req 5.4, 5.5).
///
/// The rows sit in a `LazyVStack` inside the screen's scroll view, and
/// `CalendarHistory` builds a row only when it is read, so a history of any
/// length can be scrolled back to its first cycle while only the rows on
/// screen are made.
struct CalendarHistorySection: View {
    let history: CalendarHistory
    let lexicon: Lexicon

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(render(.calendarPastCycles, lexicon: lexicon))
                .themeFont(.sectionTitle)
                .foregroundStyle(theme.colors.ink)
                .accessibilityAddTraits(.isHeader)
            if history.isEmpty {
                InfoPanel(render(.calendarHistoryEmpty, lexicon: lexicon), symbol: .info)
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(Array(history.starts.enumerated()), id: \.element) { index, _ in
                        CalendarHistoryRowView(row: history[index], scaleDays: history.scaleDays)
                    }
                }
            }
        }
    }
}

/// One cycle: the start date on the left, "26 days · bleed 5 days" on the
/// right, and the bar under them. The row reads as one VoiceOver element.
/// At large text sizes the two texts stack.
struct CalendarHistoryRowView: View {
    let row: CalendarHistoryRow
    let scaleDays: Int

    @Environment(\.theme) private var theme

    var body: some View {
        SmallCard {
            VStack(alignment: .leading, spacing: 10) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        title
                        Spacer(minLength: 8)
                        detail
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        title
                        detail
                    }
                }
                CalendarHistoryBar(segments: row.segments, scaleDays: scaleDays)
                if let note = row.note {
                    Text(note)
                        .themeFont(.label)
                        .foregroundStyle(theme.colors.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.accessibilityLabel)
    }

    private var title: some View {
        Text(row.title)
            .themeFont(.bodyStrong)
            .foregroundStyle(theme.colors.ink)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var detail: some View {
        Text(row.detail)
            .themeFont(.bodySmall)
            .foregroundStyle(theme.colors.muted)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A cycle's bar: bleed days in the bleed colour, the rest in `edge`, and for
/// the current cycle a dashed run up to the predicted start. Every row uses
/// the history's shared scale (`CalendarBarLayout`: the longest counted cycle
/// fills the row at most), so bars compare by length. A longer bar is cut and
/// fades out at the row's end. The row's text says the same in words, so the
/// bar is hidden from VoiceOver.
struct CalendarHistoryBar: View {
    let segments: [CalendarBarSegment]
    let scaleDays: Int

    @Environment(\.theme) private var theme

    private let height: CGFloat = 10
    private let gap: CGFloat = 2

    var body: some View {
        GeometryReader { proxy in
            let layout = CalendarBarLayout.layout(segments, availableWidth: Double(proxy.size.width), scaleDays: scaleDays)
            HStack(spacing: 0) {
                ForEach(segments.indices, id: \.self) { index in
                    let trailingGap = index < segments.count - 1 ? gap : 0
                    segment(segments[index].kind)
                        .frame(width: max(CGFloat(layout.widths[index]) - trailingGap, 0))
                        .padding(.trailing, trailingGap)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .mask {
                if layout.isCut {
                    LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.82),
                                           .init(color: .clear, location: 1)],
                                   startPoint: .leading, endPoint: .trailing)
                } else {
                    Rectangle()
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func segment(_ kind: CalendarBarSegment.Kind) -> some View {
        switch kind {
        case .bleed:
            Capsule().fill(Color(theme.fixed.bleed))
        case .rest:
            Capsule().fill(theme.colors.edge)
        case .predicted:
            Capsule().strokeBorder(theme.colors.muted, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
        }
    }
}

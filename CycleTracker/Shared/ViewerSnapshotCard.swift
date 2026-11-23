import CycleCore
import CycleFeatures
import CycleTheme
import SwiftUI

/// One owner's card as a Viewer sees it, drawn from a `ViewerSnapshot` and
/// nothing else (design.md, "Shared with me"; Req 8.10). Circle's preview
/// frames it (task 8.8), so the owner sees exactly what the person's app gets
/// (Property 22); "Shared with me" (task 8.9) is meant to show the same card.
///
/// - The header: the owner's initial, their name with pronouns after it if
///   they gave any, and when it was updated.
/// - One panel per category with something in it, in the category's colour and
///   written with the owner's word. A category withheld and one with nothing
///   logged are both `.empty` and both absent, so they look the same.
/// - Day lists show the latest three days, then how many more the last 90 days
///   hold.
/// - Nothing to show: "Nothing to show right now."
struct ViewerSnapshotCard: View {
    let snapshot: ViewerSnapshot
    let today: LocalDay
    /// "Updated just now", or "Last updated …".
    let updated: String

    /// Days listed in full under each category.
    static let daysShown = 3

    @Environment(\.theme) private var theme
    @Environment(\.locale) private var locale
    @Environment(\.timeZone) private var timeZone

    private var lexicon: Lexicon { Lexicon(periodWord: snapshot.owner.periodWord) }

    var body: some View {
        let shown = ShareCategory.allCases.filter { !snapshot[$0].isEmpty }
        Card {
            VStack(alignment: .leading, spacing: 14) {
                header
                if shown.isEmpty {
                    Text(render(.viewerNothingToShow, lexicon: lexicon))
                        .themeFont(.body)
                        .foregroundStyle(theme.colors.muted)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(shown, id: \.self) { category in
                        panel(category)
                    }
                }
            }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 12) {
            if ownerName != nil {
                CircleAvatar(label: snapshot.owner.name ?? "")
            }
            VStack(alignment: .leading, spacing: 2) {
                if let name = ownerName {
                    Text(name)
                        .themeFont(.bodyStrong)
                        .foregroundStyle(theme.colors.ink)
                }
                Text(updated)
                    .themeFont(.label)
                    .foregroundStyle(theme.colors.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    /// "Morgan · they/them", "Morgan", or nil when the owner gave no name.
    private var ownerName: String? {
        let name = snapshot.owner.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let pronouns = snapshot.owner.pronouns?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !name.isEmpty else { return nil }
        guard !pronouns.isEmpty else { return name }
        return render(.viewerNameWithPronouns, lexicon: lexicon, values: [.name: name, .pronouns: pronouns])
    }

    // MARK: Panels

    private func panel(_ category: ShareCategory) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(CircleText(lexicon: lexicon, locale: locale).name(category))
                .themeFont(.bodyStrong)
            ForEach(Array(lines(snapshot[category]).enumerated()), id: \.offset) { _, line in
                Text(line)
                    .themeFont(.bodySmall)
            }
        }
        .foregroundStyle(theme.colors.ink)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: theme.shapes.smallCardCornerRadius, style: .continuous)
                .fill(Color(category.colorFamily.colors.soft))
        )
        .accessibilityElement(children: .combine)
    }

    private func lines(_ payload: CategoryPayload) -> [String] {
        let entry = DailyEntryText(lexicon: lexicon, locale: locale, timeZone: timeZone)
        switch payload {
        case .empty:
            return []
        case .cycleAndPrediction(let cycle):
            return cycleLines(cycle)
        case .bleedDays(let days):
            return dayLines(days.map { ($0.day, [$0.flow.map(entry.option)].compactMap { $0 }) })
        case .moodAndEnergy(let days):
            return dayLines(days.map { day in
                var values: [String] = []
                if !day.mood.isEmpty { values.append(day.mood.map(entry.option).joined(separator: ", ")) }
                if let energy = day.energy { values.append(labelled(.trackerEnergy, entry.option(energy))) }
                if let sleep = day.sleep { values.append(labelled(.trackerSleep, entry.option(sleep))) }
                return (day.day, values)
            })
        case .painAndSymptoms(let days):
            return dayLines(days.map { day in
                var values: [String] = []
                if let pain = day.pain { values.append(labelled(.trackerPain, entry.option(pain))) }
                if let discharge = day.discharge { values.append(labelled(.trackerDischarge, entry.option(discharge))) }
                return (day.day, values)
            })
        case .sexualActivityAndSexDrive(let days):
            return dayLines(days.map { day in
                var values: [String] = []
                if let drive = day.sexDrive { values.append(labelled(.trackerSexDrive, entry.option(drive))) }
                if let activity = day.sexualActivity {
                    let tags = activity.tags.isEmpty ? entry(.sexualActivityYes) : activity.tags.joined(separator: ", ")
                    values.append(labelled(.trackerSexualActivity, tags))
                }
                return (day.day, values)
            })
        case .medicationAndHormones(let days):
            return dayLines(days.map { ($0.day, [$0.taken.joined(separator: ", ")]) })
        case .notes(let notes):
            return dayLines(notes.map { ($0.day, [$0.text]) })
        }
    }

    private func cycleLines(_ cycle: SharedCycle) -> [String] {
        let today = TodayText(lexicon: lexicon, locale: locale, timeZone: timeZone)
        var lines: [String] = []
        if let day = cycle.currentCycleDay {
            lines.append(today(.todayCycleDayChip, [.day: today.number(day)]))
        }
        // A range that has passed has no "next" to count down to.
        if let range = cycle.predictedRange, range.upperBound >= self.today {
            let days = max(0, range.lowerBound - self.today)...(range.upperBound - self.today)
            lines.append(today(.viewerNextBleed, [.range: today.numberRange(days)]))
        }
        return lines
    }

    /// The latest days first, "20 November · Light", then how many more.
    private func dayLines(_ days: [(day: LocalDay, values: [String])]) -> [String] {
        let format = TodayText(lexicon: lexicon, locale: locale, timeZone: timeZone)
        let latest = days.sorted { $0.day > $1.day }
        var lines = latest.prefix(Self.daysShown).map { day in
            ([format.dayAndMonth(day.day)] + day.values).joined(separator: " · ")
        }
        if latest.count > Self.daysShown {
            lines.append(format(.viewerMoreEntries, [.count: format.number(latest.count - Self.daysShown)]))
        }
        return lines
    }

    /// "Energy: Okay".
    private func labelled(_ tracker: Copy, _ value: String) -> String {
        render(tracker, lexicon: lexicon) + ": " + value
    }
}

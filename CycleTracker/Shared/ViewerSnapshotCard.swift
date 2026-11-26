import CycleCore
import CycleFeatures
import CycleTheme
import SwiftUI

/// One owner's card as a Viewer sees it, drawn from the owner's display and
/// the seven slots and nothing else (design.md, "Shared with me"; Req 8.10,
/// 12.3, 12.4). "Shared with me" shows one per connection (task 8.9), and
/// Circle's preview frames one built from the snapshot the upload would send
/// (task 8.8), so the owner sees exactly what the person's app gets
/// (Property 22).
///
/// - The header: the owner's initial, their name with pronouns after it if
///   they gave any, and when it was updated, or "Checking for changes…".
/// - Offline: a banner inside the card (Req 12.3).
/// - Checking: grey placeholder lines in place of the data, which is never
///   shown as current before a sync (Req 12.4).
/// - One panel per category with something in it, in the category's colour and
///   written with the owner's word. A category withheld and one with nothing
///   logged are both `.empty` and both absent, so they look the same.
/// - Day lists show the latest three days, then how many more the last 90 days
///   hold.
/// - Nothing to show: "Nothing to show right now.", with the same header.
struct ViewerSnapshotCard: View {
    /// nil before the first snapshot.
    let owner: OwnerDisplay?
    /// nil while checking.
    let slots: [ShareCategory: CategoryPayload]?
    let today: LocalDay
    /// "Updated just now", "Last updated …" or "Checking for changes…".
    let statusLine: String
    /// The offline banner, or nil.
    var notice: String?
    /// The title when the owner gave no name, or nil for none.
    var unnamedTitle: String?

    init(owner: OwnerDisplay?, slots: [ShareCategory: CategoryPayload]?, today: LocalDay, statusLine: String,
         notice: String? = nil, unnamedTitle: String? = nil) {
        self.owner = owner
        self.slots = slots
        self.today = today
        self.statusLine = statusLine
        self.notice = notice
        self.unnamedTitle = unnamedTitle
    }

    /// The card for a snapshot that has just been fetched, as Circle's preview
    /// shows it.
    init(snapshot: ViewerSnapshot, today: LocalDay, updated: String) {
        self.init(owner: snapshot.owner, slots: snapshot.slots, today: today, statusLine: updated)
    }

    /// Days listed in full under each category.
    static let daysShown = 3

    @Environment(\.theme) private var theme
    @Environment(\.locale) private var locale
    @Environment(\.timeZone) private var timeZone

    private var lexicon: Lexicon { Lexicon(periodWord: owner?.periodWord) }

    private func payload(_ category: ShareCategory) -> CategoryPayload {
        slots?[category] ?? .empty
    }

    var body: some View {
        let shown = ShareCategory.allCases.filter { !payload($0).isEmpty }
        Card {
            VStack(alignment: .leading, spacing: 14) {
                header
                if let notice {
                    InfoPanel(notice, symbol: .offline)
                }
                if slots == nil {
                    placeholderLines
                } else if shown.isEmpty {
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
                CircleAvatar(label: owner?.name ?? "")
            }
            VStack(alignment: .leading, spacing: 2) {
                if let name = ownerName ?? unnamedTitle {
                    Text(name)
                        .themeFont(.bodyStrong)
                        .foregroundStyle(theme.colors.ink)
                }
                Text(statusLine)
                    .themeFont(.label)
                    .foregroundStyle(theme.colors.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    /// "Morgan · they/them", "Morgan", or nil when the owner gave no name.
    private var ownerName: String? {
        let name = owner?.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let pronouns = owner?.pronouns?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !name.isEmpty else { return nil }
        guard !pronouns.isEmpty else { return name }
        return render(.viewerNameWithPronouns, lexicon: lexicon, values: [.name: name, .pronouns: pronouns])
    }

    /// Grey lines where the data will be, while checking. Not read out: the
    /// status line says "Checking for changes…".
    private var placeholderLines: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach([1.0, 0.72, 0.85], id: \.self) { width in
                Capsule()
                    .fill(theme.colors.soft)
                    .frame(height: 14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .scaleEffect(x: width, anchor: .leading)
            }
        }
        .padding(.vertical, 4)
        .accessibilityHidden(true)
    }

    // MARK: Panels

    private func panel(_ category: ShareCategory) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(CircleText(lexicon: lexicon, locale: locale).name(category))
                .themeFont(.bodyStrong)
            ForEach(Array(lines(payload(category)).enumerated()), id: \.offset) { _, line in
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
                .fill(Color(theme.fixed[category.colorFamily].soft))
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
                if !day.physicalActivity.isEmpty {
                    values.append(labelled(.trackerPhysicalActivity, listed(day.physicalActivity.map(entry.option))))
                }
                return (day.day, values)
            })
        case .painAndSymptoms(let days):
            return dayLines(days.map { day in
                var values: [String] = []
                if let pain = day.pain { values.append(labelled(.trackerPain, entry.option(pain))) }
                if !day.symptoms.isEmpty {
                    values.append(labelled(.trackerSymptoms, listed(day.symptoms.map(entry.option))))
                }
                if !day.discharge.isEmpty {
                    values.append(labelled(.trackerDischarge, listed(day.discharge.map(entry.option))))
                }
                if !day.digestion.isEmpty {
                    values.append(labelled(.trackerDigestion, listed(day.digestion.map(entry.option))))
                }
                return (day.day, values)
            })
        case .sexualActivityAndSexDrive(let days):
            return dayLines(days.map { day in
                var values: [String] = []
                if let drive = day.sexDrive { values.append(labelled(.trackerSexDrive, entry.option(drive))) }
                if let activity = day.sexualActivity {
                    // The built-in choices in option order, then the tags; "Yes" alone.
                    let details = activity.choices.map(entry.option) + activity.tags
                    values.append(labelled(.trackerSexualActivity,
                                           details.isEmpty ? entry(.sexualActivityYes) : listed(details)))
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
        Self.cycleLines(cycle, today: today, text: TodayText(lexicon: lexicon, locale: locale, timeZone: timeZone))
    }

    /// The cycle panel's lines on `today`: "Cycle day 11", then the next
    /// bleed (`SharedCycle.nextBleed(on:)`). "Next visitor in 5–8 days" while
    /// the whole predicted range is ahead, "in 1 day" for a count of one, and
    /// "Next visitor expected any day now" from its first day to its last.
    /// Once the range has passed there is no "next", so that line goes.
    static func cycleLines(_ cycle: SharedCycle, today: LocalDay, text: TodayText) -> [String] {
        var lines: [String] = []
        if let day = cycle.currentCycleDay {
            lines.append(text(.todayCycleDayChip, [.day: text.number(day)]))
        }
        switch cycle.nextBleed(on: today) {
        case .inDays(let days) where days == 1...1:
            lines.append(text(.viewerNextBleedOneDay))
        case .inDays(let days):
            lines.append(text(.viewerNextBleed, [.range: text.numberRange(days)]))
        case .anyDayNow:
            lines.append(text(.viewerNextBleedAnyDayNow))
        case nil:
            break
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

    /// Several choices, in the order given: "Cramps, Headache".
    private func listed(_ values: [String]) -> String {
        values.joined(separator: ", ")
    }
}

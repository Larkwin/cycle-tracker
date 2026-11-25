import CycleCore
import CycleFeatures
import CycleTheme
import SwiftUI

/// What the daily entry's controls do. `DailyEntryScreen` connects them to
/// `DailyEntryViewModel` and to the navigation closures it receives;
/// previews leave them empty.
struct DailyEntryActions {
    var back: () -> Void = {}
    var manageTrackers: () -> Void = {}
    var toggleFlow: (FlowLevel) -> Void = { _ in }
    var setBleedDay: (Bool) -> Void = { _ in }
    var togglePain: (PainLevel) -> Void = { _ in }
    var toggleSymptom: (Symptom) -> Void = { _ in }
    var toggleMood: (Mood) -> Void = { _ in }
    var toggleEnergy: (EnergyLevel) -> Void = { _ in }
    var toggleSleep: (SleepQuality) -> Void = { _ in }
    var togglePhysicalActivity: (PhysicalActivity) -> Void = { _ in }
    var toggleDischarge: (Discharge) -> Void = { _ in }
    var toggleDigestion: (Digestion) -> Void = { _ in }
    var toggleSexDrive: (SexDriveLevel) -> Void = { _ in }
    var toggleSexualActivity: () -> Void = {}
    var toggleNoSexualActivity: () -> Void = {}
    var toggleActivityChoice: (SexualActivityChoice) -> Void = { _ in }
    var toggleActivityTag: (String) -> Void = { _ in }
    var togglePregnancyTest: (PregnancyTestResult) -> Void = { _ in }
    var addActivityTag: (String) -> Void = { _ in }
    var setMedicationTaken: (UUID, Bool) -> Void = { _, _ in }
    var addMedication: (String) -> Void = { _ in }
    /// Returns the new field's id, to focus it.
    var addNote: () -> UUID? = { nil }
    var editNote: (UUID, String) -> Void = { _, _ in }
    var setNoteShareable: (UUID, Bool) -> Void = { _, _ in }
    var deleteNote: (UUID) -> Void = { _ in }
}

/// The daily entry for one day (design.md, "Daily entry"; Req 3.1, 3.2, 3.5
/// to 3.8, 8.7, 11.2).
///
/// Top to bottom: the back link, the date as the title, "Each answer saves
/// as you tap. Tap again to clear it.", the bleed card, one card per tracker
/// that is switched on, then the footer with "Manage trackers". Every option
/// is one tap that saves, so a typical day (a flow level, a mood or two,
/// pain, energy, sleep and a medication) is about six taps (Req 11.2).
///
/// Taps change the screen at once and give a haptic (Req 11.8). The screen
/// scrolls, so every text size up to the accessibility sizes fits.
struct DailyEntryView: View {
    let day: LocalDay
    let content: DailyEntryContent?
    /// The back link's title: "Today", or "Calendar" when opened from there.
    var backTitle: Copy = .tabToday
    var actions = DailyEntryActions()
    /// false lays the screen out without its scroll view, for render tests.
    var scrolls = true

    @Environment(\.theme) private var theme
    @Environment(\.locale) private var locale
    @Environment(\.timeZone) private var timeZone
    @State private var taps = 0
    @FocusState private var focusedNote: UUID?

    private var text: DailyEntryText {
        DailyEntryText(lexicon: content?.lexicon ?? Lexicon(), locale: locale, timeZone: timeZone)
    }

    var body: some View {
        let text = self.text
        scrollContainer {
            VStack(alignment: .leading, spacing: 16) {
                header(text)
                if let content {
                    cards(content, text)
                        .disabled(!content.canEdit)
                    footer(content, text)
                }
            }
            .padding(.horizontal, theme.shapes.screenPadding)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .background(theme.colors.ground.ignoresSafeArea())
        // Haptics come with the tap, before the write (Req 11.8).
        .sensoryFeedback(.selection, trigger: taps)
        .sensoryFeedback(.error, trigger: content?.failedCard) { _, new in new != nil }
    }

    @ViewBuilder
    private func scrollContainer<Inner: View>(@ViewBuilder _ inner: () -> Inner) -> some View {
        if scrolls {
            ScrollView { inner() }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
        } else {
            inner().frame(maxHeight: .infinity, alignment: .top)
        }
    }

    // MARK: Header

    private func header(_ text: DailyEntryText) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: actions.back) {
                Label(text(backTitle), symbol: .back)
                    .themeFont(.chip)
                    .foregroundStyle(theme.colors.link)
                    .padding(.trailing, 8)
                    .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressableButtonStyle())
            Text(text.dateTitle(day))
                .themeFont(.screenTitle)
                .foregroundStyle(theme.colors.ink)
                .accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)
            Text(text(.entrySubtitle))
                .themeFont(.bodySmall)
                .foregroundStyle(theme.colors.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Cards

    @ViewBuilder
    private func cards(_ content: DailyEntryContent, _ text: DailyEntryText) -> some View {
        ForEach(content.cards, id: \.self) { card in
            self.card(card, content, text)
        }
    }

    @ViewBuilder
    private func card(_ card: DailyEntryCard, _ content: DailyEntryContent, _ text: DailyEntryText) -> some View {
        let entry = content.entry
        switch card {
        case .bleed:
            EntryBleedCard(content: content, text: text, onLevel: tap(actions.toggleFlow),
                           onBleedDay: tap(actions.setBleedDay))
        case .pain:
            choice(card, content, text, options: PainLevel.allCases, label: text.option, selected: { entry.pain == $0 },
                   onTap: actions.togglePain)
        case .symptoms:
            choice(card, content, text, subtitle: text(.moodPickAny), options: Symptom.allCases, label: text.option,
                   selected: { entry.symptoms.contains($0) }, onTap: actions.toggleSymptom)
        case .mood:
            choice(card, content, text, subtitle: text(.moodPickAny), options: Mood.allCases, label: text.option,
                   selected: { entry.mood.contains($0) }, onTap: actions.toggleMood)
        case .energy:
            choice(card, content, text, options: EnergyLevel.allCases, label: text.option,
                   selected: { entry.energy == $0 }, onTap: actions.toggleEnergy)
        case .sleep:
            choice(card, content, text, options: SleepQuality.allCases, label: text.option,
                   selected: { entry.sleep == $0 }, onTap: actions.toggleSleep)
        case .physicalActivity:
            choice(card, content, text, subtitle: text(.moodPickAny), options: PhysicalActivity.allCases,
                   label: text.option, selected: { entry.physicalActivity.contains($0) },
                   onTap: actions.togglePhysicalActivity)
        case .discharge:
            choice(card, content, text, subtitle: text(.moodPickAny), options: Discharge.allCases, label: text.option,
                   selected: { entry.discharge.contains($0) }, onTap: actions.toggleDischarge)
        case .digestion:
            choice(card, content, text, subtitle: text(.moodPickAny), options: Digestion.allCases, label: text.option,
                   selected: { entry.digestion.contains($0) }, onTap: actions.toggleDigestion)
        case .sexDrive:
            choice(card, content, text, options: SexDriveLevel.allCases, label: text.option,
                   selected: { entry.sexDrive == $0 }, onTap: actions.toggleSexDrive)
        case .sexualActivity:
            EntrySexualActivityCard(content: content, text: text, onYes: tap(actions.toggleSexualActivity),
                                    onNo: tap(actions.toggleNoSexualActivity),
                                    onChoice: tap(actions.toggleActivityChoice),
                                    onTag: tap(actions.toggleActivityTag), onAddTag: tap(actions.addActivityTag))
        case .pregnancyTest:
            // Says it is never shared (Req 7.5).
            choice(card, content, text, subtitle: text(.pregnancyTestNeverShared), options: PregnancyTestResult.allCases,
                   label: text.option, selected: { entry.pregnancyTest == $0 }, onTap: actions.togglePregnancyTest)
        case .medication:
            EntryMedicationCard(content: content, text: text, onTaken: tap(actions.setMedicationTaken),
                                onAdd: tap(actions.addMedication))
        case .notes:
            EntryNotesCard(content: content, text: text, focus: $focusedNote, onEdit: actions.editNote,
                           onShare: tap(actions.setNoteShareable), onDelete: tap(actions.deleteNote)) {
                taps += 1
                if let id = actions.addNote() { focusedNote = id }
            }
        }
    }

    private func choice<Option: Hashable>(_ card: DailyEntryCard, _ content: DailyEntryContent, _ text: DailyEntryText,
                                          subtitle: String? = nil, options: [Option], label: @escaping (Option) -> String,
                                          selected: @escaping (Option) -> Bool,
                                          onTap: @escaping (Option) -> Void) -> some View {
        EntryChoiceCard(title: text.title(card), subtitle: subtitle, family: card.tracker.colorFamily, options: options,
                        label: label, isSelected: selected, savedCount: content.savedCount(card),
                        failed: content.failedCard == card, text: text, onTap: tap(onTap))
    }

    // MARK: Footer

    private func footer(_ content: DailyEntryContent, _ text: DailyEntryText) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(text(content.sexualTrackersOff ? .entryFooter : .entryFooterManage))
                .themeFont(.bodySmall)
                .foregroundStyle(theme.colors.muted)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: actions.manageTrackers) {
                Label(text(.entryManageTrackers), symbol: .trackers)
                    .themeFont(.chip)
                    .foregroundStyle(theme.colors.link)
                    .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressableButtonStyle())
        }
        .padding(.top, 4)
    }

    // MARK: Haptics

    private func tap(_ action: @escaping () -> Void) -> () -> Void {
        { taps += 1; action() }
    }

    private func tap<Value>(_ action: @escaping (Value) -> Void) -> (Value) -> Void {
        { value in taps += 1; action(value) }
    }

    private func tap<First, Second>(_ action: @escaping (First, Second) -> Void) -> (First, Second) -> Void {
        { first, second in taps += 1; action(first, second) }
    }
}

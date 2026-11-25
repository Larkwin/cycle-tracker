import CycleCore
import CycleFeatures
import CycleTheme
import SwiftUI

/// A card of option buttons: one choice (tap again to clear) or, for mood,
/// any number. Each option carries the selected trait.
struct EntryChoiceCard<Option: Hashable>: View {
    let title: String
    var subtitle: String?
    let family: ColorFamily
    let options: [Option]
    let label: (Option) -> String
    let isSelected: (Option) -> Bool
    let savedCount: Int
    let failed: Bool
    let text: DailyEntryText
    let onTap: (Option) -> Void

    var body: some View {
        EntryCard(title: title, subtitle: subtitle, family: family, savedCount: savedCount, failed: failed, text: text) {
            WrapLayout(spacing: 8, lineSpacing: 8) {
                ForEach(options, id: \.self) { option in
                    TrackerOptionButton(label(option), family: family, isSelected: isSelected(option)) {
                        onTap(option)
                    }
                }
            }
        }
    }
}

/// "{Bleed} flow": the four levels when the flow tracker is on, then the
/// "{Bleed} on this day" switch (Req 2.3, 2.4). A level makes the day a
/// bleed day; tapping the selected level clears the level only; the switch
/// adds or removes the bleed day.
struct EntryBleedCard: View {
    let content: DailyEntryContent
    let text: DailyEntryText
    let onLevel: (FlowLevel) -> Void
    let onBleedDay: (Bool) -> Void

    var body: some View {
        let family = ColorFamily.flow
        EntryCard(title: text.title(.bleed, showsFlowLevels: content.showsFlowLevels), family: family,
                  savedCount: content.savedCount(.bleed), failed: content.failedCard == .bleed, text: text) {
            if content.showsFlowLevels {
                WrapLayout(spacing: 8, lineSpacing: 8) {
                    ForEach(FlowLevel.allCases, id: \.self) { level in
                        TrackerOptionButton(text.option(level), family: family, isSelected: content.flow == level) {
                            onLevel(level)
                        }
                    }
                }
            }
            Toggle(isOn: Binding(get: { content.isBleedDay }, set: onBleedDay)) {
                Text(text(.entryBleedDaySwitch))
                    .themeFont(.body)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .toggleStyle(EntrySwitchToggleStyle(family: family))
        }
    }
}

/// Sexual activity (Req 3.5): "Yes" and "No", then the built-in choices
/// (Solo, Partnered, …) beside optional tags of the user's own, any number
/// together. "No" records that it didn't happen; tapping the chosen answer
/// clears it. Tags used on any day are offered, so a repeat takes one tap;
/// tapping a choice or a tag also records the yes. Nothing asks about
/// anyone's gender or about protection.
struct EntrySexualActivityCard: View {
    let content: DailyEntryContent
    let text: DailyEntryText
    let onYes: () -> Void
    let onNo: () -> Void
    let onChoice: (SexualActivityChoice) -> Void
    let onTag: (String) -> Void
    let onAddTag: (String) -> Void

    @State private var isAdding = false
    @Environment(\.theme) private var theme
    @Environment(\.motionPolicy) private var motion

    var body: some View {
        let family = ColorFamily.sexual
        let activity = content.entry.sexualActivity
        EntryCard(title: text(.trackerSexualActivity), family: family, savedCount: content.savedCount(.sexualActivity),
                  failed: content.failedCard == .sexualActivity, text: text) {
            WrapLayout(spacing: 8, lineSpacing: 8) {
                TrackerOptionButton(text(.sexualActivityYes), family: family, isSelected: activity?.happened == true,
                                    action: onYes)
                TrackerOptionButton(text(.sexualActivityNo), family: family, isSelected: activity?.happened == false,
                                    action: onNo)
            }
            Text(text(.sexualActivityTags))
                .themeFont(.label)
                .foregroundStyle(theme.colors.muted)
                .accessibilityAddTraits(.isHeader)
            WrapLayout(spacing: 8, lineSpacing: 8) {
                // The built-in choices first, then the user's own tags.
                ForEach(SexualActivityChoice.allCases, id: \.self) { choice in
                    TrackerOptionButton(text.option(choice), family: family,
                                        isSelected: activity?.choices.contains(choice) == true) {
                        onChoice(choice)
                    }
                }
                ForEach(content.activityTags, id: \.self) { tag in
                    TrackerOptionButton(tag, family: family, isSelected: activity?.tags.contains(tag) == true) {
                        onTag(tag)
                    }
                }
                if !isAdding {
                    Button {
                        motion.perform(.fade) { isAdding = true }
                    } label: {
                        Label(text(.sexualActivityAddTag), symbol: .add)
                    }
                    .buttonStyle(EntryCapsuleButtonStyle(family: family))
                }
            }
            if isAdding {
                EntryInlineAddField(label: text(.sexualActivityAddTag), placeholder: text(.sexualActivityTagPlaceholder),
                                    family: family, addTitle: text(.entryAdd), cancelTitle: text(.commonCancel)) { tag in
                    onAddTag(tag)
                    motion.perform(.fade) { isAdding = false }
                } onCancel: {
                    motion.perform(.fade) { isAdding = false }
                }
            }
        }
    }
}

/// Medication and hormones (Req 3.6): each item with "Mark taken" or
/// "Taken", and "Add an item" with any name.
struct EntryMedicationCard: View {
    let content: DailyEntryContent
    let text: DailyEntryText
    let onTaken: (UUID, Bool) -> Void
    let onAdd: (String) -> Void

    @State private var isAdding = false
    @Environment(\.theme) private var theme
    @Environment(\.motionPolicy) private var motion

    var body: some View {
        let family = ColorFamily.medication
        EntryCard(title: text(.trackerMedication), family: family, savedCount: content.savedCount(.medication),
                  failed: content.failedCard == .medication, text: text) {
            if content.medications.isEmpty && !isAdding {
                Text(text(.medicationEmpty))
                    .themeFont(.bodySmall)
                    .foregroundStyle(theme.colors.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(content.medications, id: \.id) { item in
                Toggle(isOn: Binding(get: { content.isTaken(item.id) }, set: { onTaken(item.id, $0) })) {
                    Text(item.name)
                }
                .toggleStyle(EntryTakenToggleStyle(family: family, markTitle: text(.medicationMarkTaken),
                                                   takenTitle: text(.medicationTaken)))
            }
            if isAdding {
                EntryInlineAddField(label: text(.medicationNameLabel), placeholder: text(.medicationNamePlaceholder),
                                    family: family, addTitle: text(.entryAdd), cancelTitle: text(.commonCancel)) { name in
                    onAdd(name)
                    motion.perform(.fade) { isAdding = false }
                } onCancel: {
                    motion.perform(.fade) { isAdding = false }
                }
            } else {
                Button {
                    motion.perform(.fade) { isAdding = true }
                } label: {
                    Label(text(.medicationAddItem), symbol: .add)
                }
                .buttonStyle(EntryCapsuleButtonStyle(family: family))
            }
        }
    }
}

/// Notes (Req 8.7): a text field per note, each with "Share this note",
/// which starts off, and "Delete note". Text saves shortly after typing
/// stops. A note with text asks before it is deleted.
struct EntryNotesCard: View {
    let content: DailyEntryContent
    let text: DailyEntryText
    var focus: FocusState<UUID?>.Binding
    let onEdit: (UUID, String) -> Void
    let onShare: (UUID, Bool) -> Void
    let onDelete: (UUID) -> Void
    let onAdd: () -> Void

    @State private var confirmingDelete: UUID?
    @Environment(\.theme) private var theme

    var body: some View {
        let family = ColorFamily.notes
        EntryCard(title: text(.trackerNotes), family: family, savedCount: content.savedCount(.notes),
                  failed: content.failedCard == .notes, text: text) {
            ForEach(content.notes) { note in
                noteField(note, family: family)
            }
            if content.canAddNote {
                Button(action: onAdd) {
                    Label(text(.noteAddAnother), symbol: .add)
                }
                .buttonStyle(EntryCapsuleButtonStyle(family: family))
            }
        }
        .confirmationDialog(text(.noteDeleteConfirmTitle), isPresented: Binding(
            get: { confirmingDelete != nil }, set: { if !$0 { confirmingDelete = nil } }
        ), titleVisibility: .visible, presenting: confirmingDelete) { id in
            Button(text(.noteDelete), role: .destructive) { onDelete(id) }
            Button(text(.commonCancel), role: .cancel) {}
        } message: { _ in
            Text(text(.noteDeleteConfirmBody))
        }
    }

    private func noteField(_ note: EntryNote, family: ColorFamily) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField(text(.noteFieldLabel), text: Binding(get: { note.text }, set: { onEdit(note.id, $0) }),
                      prompt: Text(text(.notePlaceholder)).foregroundStyle(theme.colors.muted), axis: .vertical)
                .lineLimit(2...10)
                .modifier(EntryFieldBackground(family: family))
                .focused(focus, equals: note.id)
            Toggle(isOn: Binding(get: { note.shareable }, set: { onShare(note.id, $0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(text(.noteShareSwitch))
                        .themeFont(.body)
                    Text(text(.noteShareHelp))
                        .themeFont(.bodySmall)
                        .foregroundStyle(theme.colors.muted)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .toggleStyle(EntrySwitchToggleStyle(family: family))
            if note.isSaved || !note.isBlank {
                Button {
                    if note.isBlank { onDelete(note.id) } else { confirmingDelete = note.id }
                } label: {
                    Label(text(.noteDelete), symbol: .delete)
                        .themeFont(.chip)
                        .foregroundStyle(theme.colors.ink)
                        .padding(.horizontal, 4)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressableButtonStyle())
            }
        }
    }
}

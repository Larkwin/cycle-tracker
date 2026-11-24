import CycleCore
import CycleFeatures
import SwiftUI

/// The daily entry connected to its view model. Navigation goes through the
/// closures it receives.
///
/// Today's "Fill in today" opens it for today, and the Calendar opens it for
/// a tapped day (today or earlier):
///
///     DailyEntryScreen(model: DailyEntryViewModel(store: store),
///                      onBack: { … }, onManageTrackers: { … })
///     DailyEntryScreen(model: DailyEntryViewModel(store: store, day: tapped),
///                      backTitle: .tabCalendar, onBack: { … }, onManageTrackers: { … })
///
/// The app root (task 10.1) builds the view model inside the unlocked scope.
/// This view runs it while it is shown and saves any unsaved note text when
/// it closes or the app goes to the background. The screen draws its own
/// back link, so a host `NavigationStack` should hide its bar for it.
struct DailyEntryScreen: View {
    let model: DailyEntryViewModel
    /// The back link's title: `.tabToday` or `.tabCalendar`.
    var backTitle: Copy = .tabToday
    let onBack: () -> Void
    /// "Manage trackers": the tracker switches in Settings (task 8.10).
    let onManageTrackers: () -> Void

    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        DailyEntryView(day: model.day, content: model.content, backTitle: backTitle, actions: actions)
            .task { await model.run() }
            .onDisappear { flushNotes() }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { flushNotes() }
            }
    }

    private func flushNotes() {
        let model = self.model
        Task { await model.flushNotes() }
    }

    private var actions: DailyEntryActions {
        let model = self.model
        return DailyEntryActions(
            back: onBack,
            manageTrackers: onManageTrackers,
            toggleFlow: { level in Task { await model.toggleFlow(level) } },
            setBleedDay: { isOn in Task { await model.setBleedDay(isOn) } },
            togglePain: { level in Task { await model.togglePain(level) } },
            toggleMood: { mood in Task { await model.toggleMood(mood) } },
            toggleEnergy: { level in Task { await model.toggleEnergy(level) } },
            toggleSleep: { quality in Task { await model.toggleSleep(quality) } },
            toggleDischarge: { discharge in Task { await model.toggleDischarge(discharge) } },
            toggleSexDrive: { level in Task { await model.toggleSexDrive(level) } },
            toggleSexualActivity: { Task { await model.toggleSexualActivity() } },
            toggleNoSexualActivity: { Task { await model.toggleNoSexualActivity() } },
            toggleActivityTag: { tag in Task { await model.toggleActivityTag(tag) } },
            addActivityTag: { tag in Task { await model.addActivityTag(tag) } },
            setMedicationTaken: { id, taken in Task { await model.setMedicationTaken(id, taken: taken) } },
            addMedication: { name in Task { await model.addMedication(named: name) } },
            addNote: { model.addNote() },
            editNote: { id, text in model.editNote(id, text: text) },
            setNoteShareable: { id, shareable in Task { await model.setNoteShareable(id, shareable: shareable) } },
            deleteNote: { id in Task { await model.deleteNote(id) } }
        )
    }
}

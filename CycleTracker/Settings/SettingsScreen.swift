import CycleCore
import CycleFeatures
import CycleStore
import CycleTheme
import SwiftUI
import UIKit

/// Settings connected to its view model (task 8.10).
///
/// Decision: Settings owns its `NavigationStack` and is presented as a sheet
/// from Today's Settings button (Req 11.3), rather than pushed onto the app
/// root's stack. Everything saves as it changes, so closing it, with "Done" or
/// a swipe down, loses nothing; its pages (word, trackers, reminders, privacy
/// summary) push inside it with the system back button, which keeps the
/// swipe-back gesture; and the floating tab bar stays out of the way. The app
/// root (task 10.1) presents it:
///
///     .sheet(item: $settingsPage) { request in
///         SettingsScreen(model: makeSettingsViewModel(), initialPage: request.page) {
///             settingsPage = nil
///         }
///     }
///
/// with `initialPage: nil` from Today and `.trackers` from the daily entry's
/// "Manage trackers". The view model is built inside the unlocked scope and
/// dropped when the sheet closes; its `run()` runs while the screen is shown.
///
/// The screen applies the stored theme (`Theme.resolved`) to itself, and its
/// pinned appearance, so a new choice shows at once; the app root applies the
/// same to the rest. When the theme pins no appearance, the screen asks for
/// the presenter's colour scheme instead of none, so leaving a costume pinned
/// to dark turns it light at once when the device is light
/// (`pinnedAppearance(_:otherwise:)`).
///
/// It presents, as sheets of its own: the passcode flows (`PasscodeFlowView`),
/// the delete confirmation, and the share sheet for an export, whose
/// temporary file is deleted when the share sheet closes.
struct SettingsScreen: View {
    let model: SettingsViewModel
    /// "Play start-up": the tabs close Settings and play. Nil in viewer-only
    /// mode, where no start-up plays.
    let onPlayStartUp: (() -> Void)?
    /// The presenting view's colour scheme, used while the theme pins none.
    /// Nil in previews and tests that show the screen on its own.
    let presenterColorScheme: ColorScheme?
    let onClose: () -> Void

    @State private var path: [SettingsPage]
    @State private var passcodeSheet: SettingsPasscodeSheet?
    @State private var showsDeleteConfirm = false

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.locale) private var locale

    /// - Parameter initialPage: a page to open on top of the main page, such
    ///   as `.trackers` for "Manage trackers". Back goes to the main page.
    init(model: SettingsViewModel, initialPage: SettingsPage? = nil, onPlayStartUp: (() -> Void)? = nil,
         presenterColorScheme: ColorScheme? = nil, onClose: @escaping () -> Void) {
        self.model = model
        self.onPlayStartUp = onPlayStartUp
        self.presenterColorScheme = presenterColorScheme
        self.onClose = onClose
        _path = State(initialValue: initialPage.map { [$0] } ?? [])
    }

    var body: some View {
        let theme = Theme.resolved(themeId: model.content?.themeId, costumePick: model.content?.costumeLastPick)
        let text = SettingsText(lexicon: model.content?.lexicon ?? Lexicon(), locale: locale)
        NavigationStack(path: $path) {
            SettingsView(content: model.content, actions: actions)
                .navigationTitle(text(.navSettings))
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: SettingsPage.self) { page in
                    destination(page)
                }
        }
        .tint(theme.colors.link)
        .cycleTheme(theme)
        .pinnedAppearance(theme, otherwise: presenterColorScheme)
        .task { await model.run() }
        .task { await model.refreshSystemState() }
        .onChange(of: scenePhase) { _, phase in
            let model = self.model
            if phase == .active {
                Task { await model.refreshSystemState() }
            } else {
                Task { await model.flushText() }
            }
        }
        .onDisappear {
            let model = self.model
            Task { await model.flushText() }
        }
        .sheet(item: $passcodeSheet) { sheet in
            PasscodeFlowView(lock: model.appLock, purpose: sheet.purpose,
                             onCancel: { passcodeSheet = nil },
                             onFinish: { _ in
                                 model.passcodeFlowFinished()
                                 passcodeSheet = nil
                             })
                .cycleTheme(theme)
                .pinnedAppearance(theme)
        }
        .sheet(isPresented: $showsDeleteConfirm) {
            let model = self.model
            SettingsDeleteConfirmView(
                model: SettingsDeleteConfirmModel(needsPasscode: model.deleteNeedsPasscode) { passcode in
                    await model.deleteEverything(passcode: passcode)
                },
                onCancel: { showsDeleteConfirm = false },
                onStarted: { showsDeleteConfirm = false }
            )
            .cycleTheme(theme)
            .pinnedAppearance(theme)
        }
        .sheet(item: exportFile, onDismiss: { model.finishExport() }) { file in
            SettingsShareSheet(url: file.url) { model.finishExport() }
                .presentationDetents([.medium, .large])
                .ignoresSafeArea()
        }
    }

    @ViewBuilder
    private func destination(_ page: SettingsPage) -> some View {
        switch page {
        case .word:
            SettingsWordPage(content: model.content, actions: actions, refusals: model.wordRefusals)
        case .trackers:
            SettingsTrackersPage(content: model.content, actions: actions)
        case .reminders:
            SettingsRemindersPage(content: model.content, actions: actions)
        case .privacySummary:
            PrivacySummaryView()
                .navigationTitle("")
                .navigationBarTitleDisplayMode(.inline)
        }
    }

    /// The export waiting for the share sheet. Setting it to nil (the sheet
    /// closed) deletes the file.
    private var exportFile: Binding<ExportFile?> {
        let model = self.model
        return Binding(
            get: {
                if case .ready(let file) = model.export { return file }
                return nil
            },
            set: { file in
                if file == nil { model.finishExport() }
            }
        )
    }

    private var actions: SettingsActions {
        let model = self.model
        return SettingsActions(
            close: {
                Task { await model.flushText() }
                onClose()
            },
            open: { page in path.append(page) },
            chooseWord: { model.chooseWord($0) },
            editOwnWord: { model.editOwnWord($0) },
            editName: { model.editName($0) },
            editPronouns: { model.editPronouns($0) },
            flushText: { Task { await model.flushText() } },
            selectTheme: { selection in Task { await model.selectTheme(selection.storedValue) } },
            playStartUp: onPlayStartUp.map { play in
                {
                    Task { await model.flushText() }
                    play()
                }
            },
            setTracker: { tracker, isOn in Task { await model.setTracker(tracker, enabled: isOn) } },
            setRemindersOn: { isOn in Task { await model.setRemindersOn(isOn) } },
            setReminder: { kind, isOn in Task { await model.setReminder(kind, isOn: isOn) } },
            setReminderTime: { kind, time in Task { await model.setReminderTime(kind, to: time) } },
            setDaysAhead: { days in Task { await model.setDaysAhead(days) } },
            editReminderText: { kind, text in model.editReminderText(kind, text) },
            openSystemSettings: {
                if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
            },
            setPaused: { paused in Task { await model.setPaused(paused) } },
            setPasscode: { isOn in passcodeSheet = SettingsPasscodeSheet(purpose: isOn ? .set : .turnOff) },
            changePasscode: { passcodeSheet = SettingsPasscodeSheet(purpose: .change) },
            setBiometrics: { isOn in Task { await model.setBiometrics(isOn) } },
            export: { format in Task { await model.prepareExport(format) } },
            dismissExportFailure: { model.dismissExportFailure() },
            deleteEverything: { showsDeleteConfirm = true }
        )
    }
}

/// A passcode flow to present from the App lock rows.
struct SettingsPasscodeSheet: Identifiable {
    let id = UUID()
    let purpose: PasscodeFlowModel.Purpose
}

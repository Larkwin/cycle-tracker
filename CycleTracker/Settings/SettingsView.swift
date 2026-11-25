import CycleCore
import CycleFeatures
import CycleStore
import CycleTheme
import SwiftUI

/// The pages Settings can push, and open at directly. The daily entry's
/// "Manage trackers" opens Settings at `.trackers`.
enum SettingsPage: Hashable {
    case word
    case trackers
    case reminders
    case privacySummary
}

/// What Settings' controls do. `SettingsScreen` connects them to
/// `SettingsViewModel` and its own navigation; previews leave them empty.
struct SettingsActions {
    var close: () -> Void = {}
    var open: (SettingsPage) -> Void = { _ in }
    /// A tap on a choice in the word picker.
    var chooseWord: (WordChoice) -> Void = { _ in }
    /// Typing in the word picker's "Your own word" field.
    var editOwnWord: (String) -> Void = { _ in }
    var editName: (String) -> Void = { _ in }
    var editPronouns: (String) -> Void = { _ in }
    /// Saves typed text now: a field was submitted or a page closed.
    var flushText: () -> Void = {}
    var selectTheme: (ThemeSelection) -> Void = { _ in }
    /// "Play start-up" in the Costume row: closes Settings and plays the
    /// start-up on Today. Nil where none can play (viewer-only mode,
    /// previews), which hides the button.
    var playStartUp: (() -> Void)?
    var setTracker: (BuiltinTracker, Bool) -> Void = { _, _ in }
    var setRemindersOn: (Bool) -> Void = { _ in }
    var setReminder: (ReminderKind, Bool) -> Void = { _, _ in }
    var setReminderTime: (ReminderKind, TimeOfDay) -> Void = { _, _ in }
    var setDaysAhead: (Int) -> Void = { _ in }
    var editReminderText: (ReminderKind, String) -> Void = { _, _ in }
    var openSystemSettings: () -> Void = {}
    var setPaused: (Bool) -> Void = { _ in }
    /// The passcode switch: on presents "Choose a passcode", off presents
    /// "Enter your passcode to turn the lock off".
    var setPasscode: (Bool) -> Void = { _ in }
    var changePasscode: () -> Void = {}
    var setBiometrics: (Bool) -> Void = { _ in }
    var export: (ExportFormat) -> Void = { _ in }
    var dismissExportFailure: () -> Void = {}
    /// Opens the delete confirmation.
    var deleteEverything: () -> Void = {}
}

/// The main Settings page for one `SettingsContent` value (task 8.10; Req 1.7,
/// 3.2, 4.7, 7.2, 7.3, 9.4, 9.6, 9.8, 9.9, 10.1).
///
/// The design has no Settings artboard, so it follows the Dusk system: the
/// title "Settings" with "Done", then one titled card per section, in the
/// order of `SettingsSection`:
///
/// - You: "Your word" (opens the word page), then the name and pronouns
///   fields, which save as you type.
/// - Theme: a swatch per theme and one for Costume, applied at once. Costume
///   shows Shuffle, each variant and "Play start-up".
/// - Trackers and Reminders: rows with the current state that open their pages.
/// - Predictions: pause or resume, with what pausing does.
/// - Privacy and security: the passcode switch, "Change passcode", the
///   biometrics switch, and the privacy summary.
/// - Your data: export as JSON or CSV, and delete everything.
///
/// In viewer-only mode the tracker-only sections and export are left out.
/// The page scrolls at every text size.
struct SettingsView: View {
    let content: SettingsContent?
    var actions = SettingsActions()
    /// false lays the page out without its scroll view, for render tests.
    var scrolls = true

    @Environment(\.theme) private var theme
    @Environment(\.locale) private var locale
    @FocusState private var focus: SettingsTextFieldID?

    private var text: SettingsText {
        SettingsText(lexicon: content?.lexicon ?? Lexicon(), locale: locale)
    }

    var body: some View {
        let text = self.text
        container {
            VStack(alignment: .leading, spacing: 28) {
                ScreenHeader(title: text(.navSettings)) {
                    HeaderButton(text(.commonDone), symbol: .checkmark) {
                        focus = nil
                        actions.close()
                    }
                }
                if let content {
                    ForEach(SettingsCardGroup.groups(content.sections), id: \.self) { group in
                        switch group {
                        case .section(let section): self.section(section, content, text)
                        case .tracking: tracking(content, text)
                        }
                    }
                }
            }
            .padding(.horizontal, theme.shapes.screenPadding)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .background(theme.colors.ground.ignoresSafeArea())
        .onChange(of: focus) { old, new in
            if old != nil, new != old { actions.flushText() }
        }
        .onChange(of: content?.failedSection) { _, failed in
            if failed != nil { AccessibilityNotification.Announcement(text(.commonSaveFailed)).post() }
        }
        .sensoryFeedback(.error, trigger: content?.failedSection) { _, new in new != nil }
    }

    @ViewBuilder
    private func container<Inner: View>(@ViewBuilder _ inner: () -> Inner) -> some View {
        if scrolls {
            ScrollView { inner() }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
        } else {
            inner().frame(maxHeight: .infinity, alignment: .top)
        }
    }

    // MARK: Sections

    @ViewBuilder
    private func section(_ section: SettingsSection, _ content: SettingsContent, _ text: SettingsText) -> some View {
        SettingsSectionCard(title: text.section(section), savedTitle: text(.commonSaved),
                            savedCount: content.savedCount(section), help: help(section, content, text),
                            notice: content.failedSection == section ? text(.commonSaveFailed) : nil) {
            switch section {
            case .you: you(content, text)
            case .theme:
                SettingsThemePicker(themeId: content.themeId, costumePick: content.costumeLastPick, text: text,
                                    onSelect: actions.selectTheme, onPlayStartUp: actions.playStartUp)
            case .trackers, .reminders: EmptyView()
            case .predictions: predictions(content, text)
            case .privacy: privacy(content, text)
            case .data: data(content, text)
            }
        }
    }

    /// Trackers and Reminders are one card with no heading: each is a single
    /// row that names itself and opens its page, where it saves and says so.
    private func tracking(_ content: SettingsContent, _ text: SettingsText) -> some View {
        SettingsSectionCard(title: nil, savedTitle: text(.commonSaved), notice: reminderNotice(content, text)) {
            SettingsLinkRow(text(.settingsTrackersRow), value: text.trackerCount(content.enabledTrackerCount),
                            symbol: .trackers) { actions.open(.trackers) }
            SettingsDivider()
            SettingsLinkRow(text(.settingsRemindersRow),
                            value: text(content.reminders.notificationsEnabled ? .settingsRemindersOn
                                : .settingsRemindersOff),
                            symbol: .reminders) { actions.open(.reminders) }
        }
    }

    private func help(_ section: SettingsSection, _ content: SettingsContent, _ text: SettingsText) -> String? {
        switch section {
        case .you: text(.settingsAboutHelp)
        case .theme, .trackers, .reminders: nil
        case .predictions: text(.settingsPauseHelp)
        case .privacy: content.appLock.isEnabled ? text(.settingsAppLockHelp) : nil
        case .data: content.mode.offersExport ? text(.settingsExportHelp) : nil
        }
    }

    private func reminderNotice(_ content: SettingsContent, _ text: SettingsText) -> String? {
        switch content.reminderNotice {
        case .declined: text(.settingsReminderDeclined)
        case .offInSystemSettings: text(.settingsReminderSystemOff)
        case nil: nil
        }
    }

    @ViewBuilder
    private func you(_ content: SettingsContent, _ text: SettingsText) -> some View {
        SettingsLinkRow(text(.settingsWordRow), value: content.lexicon.capitalizedWord, symbol: .word) {
            actions.open(.word)
        }
        SettingsDivider()
        VStack(alignment: .leading, spacing: 16) {
            OnboardingTextField(label: text(.aboutNameLabel), placeholder: text(.aboutNamePlaceholder),
                                text: Binding(get: { content.name }, set: { actions.editName($0) }),
                                focus: $focus, field: .name)
                .textContentType(.nickname)
                .textInputAutocapitalization(.words)
                .submitLabel(.next)
                .onSubmit { focus = .pronouns }
            OnboardingTextField(label: text(.aboutPronounsLabel), placeholder: text(.aboutPronounsPlaceholder),
                                text: Binding(get: { content.pronouns }, set: { actions.editPronouns($0) }),
                                focus: $focus, field: .pronouns)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .onSubmit { focus = nil }
        }
        .padding(18)
    }

    @ViewBuilder
    private func predictions(_ content: SettingsContent, _ text: SettingsText) -> some View {
        if content.isPaused {
            SettingsNote(text(.todayPausedTitle), symbol: .pause)
                .padding(.horizontal, 14)
                .padding(.top, 16)
                .padding(.bottom, 4)
            SettingsButtonRow(text(.settingsResumeRow), subtitle: text(.todayPausedReminderNote),
                              symbol: .resume) { actions.setPaused(false) }
        } else {
            SettingsButtonRow(text(.settingsPauseRow), symbol: .pause) { actions.setPaused(true) }
        }
    }

    @ViewBuilder
    private func privacy(_ content: SettingsContent, _ text: SettingsText) -> some View {
        let lock = content.appLock
        SettingsToggleRow(text(.settingsAppLockPasscode), symbol: .passcode, isOn: lock.isEnabled,
                          onChange: actions.setPasscode)
        if lock.isEnabled {
            SettingsDivider()
            SettingsButtonRow(text(.settingsAppLockChange), symbol: .lock, action: actions.changePasscode)
        }
        if lock.showsBiometricsSwitch {
            SettingsDivider()
            SettingsToggleRow(text.biometricsSwitch(lock.biometry), symbol: biometricSymbol(lock.biometry),
                              isOn: lock.isBiometricsEnabled, onChange: actions.setBiometrics)
            if content.biometricsNotTurnedOn {
                SettingsNote(text(.settingsBiometricsNotTurnedOn), symbol: .info)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)
            }
        }
        SettingsDivider()
        SettingsLinkRow(text(.welcomePrivacyLink), symbol: .privacy) { actions.open(.privacySummary) }
    }

    private func biometricSymbol(_ kind: BiometryKind?) -> AppSymbol {
        switch kind {
        case .touchID: .touchID
        case .opticID: .opticID
        case .faceID, nil: .biometrics
        }
    }

    @ViewBuilder
    private func data(_ content: SettingsContent, _ text: SettingsText) -> some View {
        if content.mode.offersExport {
            SettingsButtonRow(text(.settingsExportJSON), symbol: .export, isBusy: content.export == .preparing(.json)) {
                actions.export(.json)
            }
            .disabled(isPreparing(content))
            SettingsDivider()
            SettingsButtonRow(text(.settingsExportCSV), symbol: .export, isBusy: content.export == .preparing(.csv)) {
                actions.export(.csv)
            }
            .disabled(isPreparing(content))
            if content.export == .failed {
                SettingsExportFailure(message: text(.settingsExportFailed), closeTitle: text(.commonClose),
                                      onClose: actions.dismissExportFailure)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)
            }
            SettingsDivider()
        }
        SettingsButtonRow(text(.settingsDeleteRow), subtitle: text(.settingsDeleteRowHelp), symbol: .delete,
                          action: actions.deleteEverything)
    }

    private func isPreparing(_ content: SettingsContent) -> Bool {
        if case .preparing = content.export { return true }
        return false
    }
}

/// The text fields on the main page.
enum SettingsTextFieldID: Hashable {
    case name, pronouns
}

/// The cards of the main page, in order: one per section, except Trackers and
/// Reminders, which share one card.
enum SettingsCardGroup: Hashable {
    case section(SettingsSection)
    case tracking

    static func groups(_ sections: [SettingsSection]) -> [SettingsCardGroup] {
        var groups: [SettingsCardGroup] = []
        for section in sections {
            if section == .trackers || section == .reminders {
                if !groups.contains(.tracking) { groups.append(.tracking) }
            } else {
                groups.append(.section(section))
            }
        }
        return groups
    }
}

/// "Couldn't export your data. Nothing has changed.", announced when it
/// appears, with a button to hide it.
private struct SettingsExportFailure: View {
    let message: String
    let closeTitle: String
    let onClose: () -> Void

    @Environment(\.theme) private var theme

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(symbol: .info).accessibilityHidden(true)
            Text(message)
                .themeFont(.bodySmall)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(closeTitle, action: onClose)
                .themeFont(.chip)
                .foregroundStyle(theme.colors.link)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .foregroundStyle(theme.colors.ink)
        .padding(.horizontal, 12)
        .background(
            RoundedRectangle(cornerRadius: theme.shapes.smallCardCornerRadius, style: .continuous)
                .fill(theme.colors.soft)
        )
        .onAppear { AccessibilityNotification.Announcement(message).post() }
    }
}

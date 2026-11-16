import CycleCore
import CycleFeatures
import CycleTheme
import SwiftUI

/// "Reminders" (Req 10.1 to 10.6).
///
/// - "Turn on reminders" is the only control that asks iOS for permission,
///   and nothing is sent until it is on (Req 10.1). If iOS says no, the switch
///   stays off and a panel says why, with "Open iOS Settings". The same panel
///   shows when notifications were turned off for the app in iOS Settings.
/// - Once on, each reminder has its own switch (Req 10.2), and when that is
///   on: its time (Req 10.5), "Your own text" with the discreet default as the
///   placeholder (Req 10.3, 10.4), and for "expected soon" how many days ahead,
///   one to five (Req 10.5). While predictions are paused, "expected soon"
///   says it is off for now (Req 10.6).
/// - The discreet-text note sits under the switch, before the reminders,
///   because it explains what every reminder shows on the lock screen.
struct SettingsRemindersPage: View {
    let content: SettingsContent?
    var actions = SettingsActions()
    var scrolls = true

    @Environment(\.locale) private var locale
    @Environment(\.theme) private var theme
    @Environment(\.motionPolicy) private var motion
    @FocusState private var focus: ReminderKind?
    @State private var editingTime: ReminderKind?

    var body: some View {
        let text = SettingsText(lexicon: content?.lexicon ?? Lexicon(), locale: locale)
        SettingsPageLayout(title: text(.settingsRemindersRow), savedTitle: text(.commonSaved),
                           savedCount: content?.savedCount(.reminders) ?? 0, scrolls: scrolls) {
            if let content {
                card {
                    SettingsToggleRow(text(.settingsRemindersToggle), symbol: .reminders,
                                      isOn: content.reminders.notificationsEnabled, onChange: actions.setRemindersOn)
                }
                if let notice = content.reminderNotice {
                    SettingsPermissionPanel(message: text(notice == .declined ? .settingsReminderDeclined
                                                              : .settingsReminderSystemOff),
                                            buttonTitle: text(.settingsOpenSystemSettings),
                                            onOpen: actions.openSystemSettings)
                }
                if content.failedSection == .reminders {
                    SettingsNote(text(.commonSaveFailed), symbol: .info)
                }
                SettingsNote(text(.settingsReminderDiscreetHelp), symbol: .lock)
                if content.reminders.notificationsEnabled {
                    ForEach(ReminderKind.allCases, id: \.self) { kind in
                        reminderCard(kind, content, text)
                    }
                }
            }
        }
        .onChange(of: focus) { old, new in
            if old != nil, new != old { actions.flushText() }
        }
        .onDisappear(perform: actions.flushText)
        .themedAnimation(.fade, value: content?.reminders)
    }

    private func card<Inner: View>(@ViewBuilder _ inner: () -> Inner) -> some View {
        VStack(spacing: 0) { inner() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: theme.shapes.cardCornerRadius, style: .continuous)
                    .fill(theme.colors.card)
            )
            .clipShape(RoundedRectangle(cornerRadius: theme.shapes.cardCornerRadius, style: .continuous))
    }

    private func reminderCard(_ kind: ReminderKind, _ content: SettingsContent, _ text: SettingsText) -> some View {
        let config = content.reminders[kind]
        return card {
            SettingsToggleRow(text.reminder(kind), isOn: config.isOn) { actions.setReminder(kind, $0) }
            if config.isOn {
                SettingsDivider()
                timeRow(kind, config.time, text)
                SettingsDivider()
                OnboardingTextField(label: text(.settingsReminderCustomText),
                                    placeholder: content.defaultReminderText(kind),
                                    text: Binding(get: { content.reminderText(kind) },
                                                  set: { actions.editReminderText(kind, $0) }),
                                    focus: $focus, field: kind)
                    .submitLabel(.done)
                    .onSubmit { focus = nil }
                    .padding(18)
                if kind == .expectedSoon {
                    SettingsDivider()
                    daysAhead(content.reminders.clampedDaysAhead, text)
                    if content.isPaused {
                        SettingsNote(text(.todayPausedReminderNote), symbol: .pause)
                            .padding(.horizontal, 14)
                            .padding(.bottom, 16)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func timeRow(_ kind: ReminderKind, _ time: TimeOfDay, _ text: SettingsText) -> some View {
        let isEditing = editingTime == kind
        Button {
            focus = nil
            motion.perform(.fade) { editingTime = isEditing ? nil : kind }
        } label: {
            HStack(spacing: 12) {
                Text(text(.settingsReminderTime))
                    .themeFont(.bodyStrong)
                    .foregroundStyle(theme.colors.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(text.time(time))
                    .themeFont(.body)
                    .monospacedDigit()
                    .foregroundStyle(theme.colors.link)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(theme.colors.soft))
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(SettingsRowButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text(.settingsReminderTime))
        .accessibilityValue(text.time(time))
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(isEditing ? .isSelected : [])
        if isEditing {
            DatePicker(text(.settingsReminderTime),
                       selection: Binding(get: { SettingsTime.date(for: time) },
                                          set: { actions.setReminderTime(kind, SettingsTime.time(from: $0)) }),
                       displayedComponents: .hourAndMinute)
                .datePickerStyle(.wheel)
                .labelsHidden()
                .environment(\.timeZone, SettingsTime.calendar.timeZone)
                .environment(\.calendar, SettingsTime.calendar)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 18)
                .padding(.bottom, 8)
        }
    }

    private func daysAhead(_ selected: Int, _ text: SettingsText) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(text(.settingsReminderDaysAhead))
                    .themeFont(.bodyStrong)
                    .foregroundStyle(theme.colors.ink)
                Text(text(.settingsReminderDaysAheadHelp))
                    .themeFont(.bodySmall)
                    .foregroundStyle(theme.colors.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            WrapLayout(spacing: 8, lineSpacing: 8) {
                ForEach(Array(ReminderSettings.daysAheadRange), id: \.self) { days in
                    TrackerOptionButton(text.days(days), family: .cyclePhase, isSelected: days == selected) {
                        actions.setDaysAhead(days)
                    }
                }
            }
            .sensoryFeedback(.selection, trigger: selected)
        }
        .padding(18)
        .accessibilityElement(children: .contain)
    }
}

/// Why reminders are off, with a way to iOS Settings. Information, not a
/// warning: `soft` fill, `ink` text.
struct SettingsPermissionPanel: View {
    let message: String
    let buttonTitle: String
    let onOpen: () -> Void

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(symbol: .info).accessibilityHidden(true)
                Text(message)
                    .themeFont(.bodySmall)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .combine)
            OutlineButton(buttonTitle, symbol: .settings, fullWidth: false, action: onOpen)
        }
        .foregroundStyle(theme.colors.ink)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: theme.shapes.smallCardCornerRadius, style: .continuous)
                .fill(theme.colors.soft)
        )
        .onAppear { AccessibilityNotification.Announcement(message).post() }
    }
}

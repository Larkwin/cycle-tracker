import CycleCore
import CycleFeatures
import CycleTheme
import SwiftUI

/// "Reminder for {name}" (step 25f; Req 10.7 to 10.11): a Viewer's "expected
/// soon" reminder about one owner, opened from the owner's card on "Shared with
/// me". It mirrors the owner's own reminder in Settings: a switch, and when it
/// is on, the days before, the time and the Viewer's own text, with the
/// discreet default as the placeholder.
///
/// - The owner's name and word appear here, never on the lock screen (Req
///   10.3). No pronouns: an unnamed owner reads "Remind me before the next
///   bleed".
/// - Turning the switch on is the only thing that asks iOS for permission. If
///   iOS says no, the switch stays off and the panel from Settings says why.
/// - With no upcoming date (predictions paused, or the range has passed), the
///   reminder keeps its choices and a note says nothing is planned.
/// - The text saves when the field loses focus, on Done and when the page goes.
struct ViewerReminderPage: View {
    let model: SharedWithMeViewModel
    let connectionID: UUID
    let onClose: () -> Void

    @Environment(\.openURL) private var openURL

    var body: some View {
        let model = self.model
        let id = connectionID
        ViewerReminderView(
            card: model.cards.first { $0.id == id },
            defaultText: model.defaultReminderTexts[id] ?? "",
            notice: model.reminderNotice[id],
            saveFailed: model.reminderSaveFailed == id,
            onSave: { config in Task { await model.setReminder(config, for: id) } },
            onOpenSystemSettings: {
                if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
            },
            onClose: onClose)
            .task { await model.prepareReminderPage(for: id) }
    }
}

/// The reminder page's content from plain values, for the screen above, the
/// previews and the render tests.
struct ViewerReminderView: View {
    let card: SharedWithMeCard?
    let defaultText: String
    let notice: ReminderPermissionNotice?
    let saveFailed: Bool
    let onSave: (ViewerReminderConfig) -> Void
    let onOpenSystemSettings: () -> Void
    let onClose: () -> Void
    /// false lays the page out without its scroll view, for render tests.
    var scrolls = true

    @Environment(\.theme) private var theme
    @Environment(\.locale) private var locale
    @Environment(\.timeZone) private var timeZone
    @Environment(\.motionPolicy) private var motion
    @FocusState private var focus: Field?
    @State private var draftText: String?
    @State private var editingTime = false

    private enum Field: Hashable { case text }

    private var config: ViewerReminderConfig { card?.reminder ?? ViewerReminderConfig() }

    var body: some View {
        let text = SettingsText(lexicon: card?.lexicon ?? Lexicon(), locale: locale)
        container {
            VStack(alignment: .leading, spacing: 18) {
                ScreenHeader(title: title(text)) {
                    HeaderButton(text(.commonDone), symbol: .checkmark) { close() }
                }
                if let card, card.offersReminder {
                    content(card, text)
                }
            }
            .padding(.horizontal, theme.shapes.screenPadding)
            .padding(.top, 16)
            .padding(.bottom, 32)
        }
        .background(theme.colors.ground.ignoresSafeArea())
        .onChange(of: focus) { old, new in
            if old != nil, new != old { saveText() }
        }
        .onDisappear(perform: saveText)
        // The owner stopped sharing the prediction while the page was open.
        .onChange(of: card?.offersReminder ?? false) { _, offers in
            if !offers { onClose() }
        }
    }

    @ViewBuilder
    private func content(_ card: SharedWithMeCard, _ text: SettingsText) -> some View {
        let name = Self.name(card)
        cardBackground {
            SettingsToggleRow(name.map { text(.viewerReminderSwitch, [.name: $0]) } ?? text(.viewerReminderSwitchNoName),
                              symbol: .reminders, isOn: config.isOn) { isOn in
                var changed = config
                changed.isOn = isOn
                save(changed)
            }
            if config.isOn {
                SettingsDivider()
                daysBefore(config.clampedDaysBefore, text)
                SettingsDivider()
                timeRow(config.time, text)
                SettingsDivider()
                OnboardingTextField(label: text(.settingsReminderCustomText),
                                    placeholder: defaultText,
                                    text: Binding(get: { draftText ?? config.customText ?? "" },
                                                  set: { draftText = $0 }),
                                    focus: $focus, field: .text)
                    .submitLabel(.done)
                    .onSubmit { focus = nil }
                    .padding(18)
            }
        }
        if let notice {
            SettingsPermissionPanel(message: text(notice == .declined ? .settingsReminderDeclined
                                                      : .settingsReminderSystemOff),
                                    buttonTitle: text(.settingsOpenSystemSettings), onOpen: onOpenSystemSettings)
        }
        if saveFailed {
            SettingsNote(text(.commonSaveFailed), symbol: .info)
        }
        if config.isOn, !card.reminderHasUpcomingDate(now: Date(), timeZone: timeZone) {
            SettingsNote(text(.viewerReminderNoDateNote), symbol: .info)
        }
        SettingsNote(text(.settingsReminderDiscreetHelp), symbol: .lock)
    }

    private func title(_ text: SettingsText) -> String {
        guard let card, let name = Self.name(card) else { return text(.viewerReminderTitleNoName) }
        return text(.viewerReminderTitle, [.name: name])
    }

    /// The owner's name as the card shows it, or nil when they gave none.
    static func name(_ card: SharedWithMeCard) -> String? {
        let name = card.owner?.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? nil : name
    }

    private func daysBefore(_ selected: Int, _ text: SettingsText) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(text(.viewerReminderDaysBefore))
                .themeFont(.bodyStrong)
                .foregroundStyle(theme.colors.ink)
                .fixedSize(horizontal: false, vertical: true)
            WrapLayout(spacing: 8, lineSpacing: 8) {
                ForEach(Array(ReminderSettings.daysAheadRange), id: \.self) { days in
                    TrackerOptionButton(text.days(days), family: .cyclePhase, isSelected: days == selected) {
                        var changed = config
                        changed.daysBefore = days
                        save(changed)
                    }
                }
            }
            .sensoryFeedback(.selection, trigger: selected)
        }
        .padding(18)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func timeRow(_ time: TimeOfDay, _ text: SettingsText) -> some View {
        Button {
            focus = nil
            motion.perform(.fade) { editingTime.toggle() }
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
        .accessibilityAddTraits(editingTime ? .isSelected : [])
        if editingTime {
            DatePicker(text(.settingsReminderTime),
                       selection: Binding(get: { SettingsTime.date(for: time) },
                                          set: { date in
                                              var changed = config
                                              changed.time = SettingsTime.time(from: date)
                                              save(changed)
                                          }),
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

    @ViewBuilder
    private func container<Inner: View>(@ViewBuilder _ inner: () -> Inner) -> some View {
        if scrolls {
            ScrollView { inner() }
                .scrollBounceBehavior(.basedOnSize)
        } else {
            inner().frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private func cardBackground<Inner: View>(@ViewBuilder _ inner: () -> Inner) -> some View {
        VStack(spacing: 0) { inner() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: theme.shapes.cardCornerRadius, style: .continuous)
                    .fill(theme.colors.card)
            )
            .clipShape(RoundedRectangle(cornerRadius: theme.shapes.cardCornerRadius, style: .continuous))
    }

    // MARK: Saving

    private func save(_ changed: ViewerReminderConfig) {
        var changed = changed
        if let draftText { changed.customText = draftText }
        onSave(changed)
    }

    private func saveText() {
        guard let draftText, draftText != (config.customText ?? ""), config.isOn else { return }
        var changed = config
        changed.customText = draftText
        onSave(changed)
    }

    private func close() {
        focus = nil
        saveText()
        onClose()
    }
}

/// The "Reminder" row under an owner's card on "Shared with me" (step 25f):
/// "Off", "2 days before, 9:00", or "No upcoming date" while predictions are
/// paused or the range has passed.
struct ViewerReminderRow: View {
    let card: SharedWithMeCard
    let now: Date
    let action: () -> Void

    @Environment(\.timeZone) private var timeZone

    @Environment(\.theme) private var theme
    @Environment(\.locale) private var locale

    var body: some View {
        let text = SettingsText(lexicon: card.lexicon, locale: locale)
        SettingsLinkRow(text(.viewerReminderRow), value: value(text), symbol: .reminders, action: action)
            .background(
                RoundedRectangle(cornerRadius: theme.shapes.cardCornerRadius, style: .continuous)
                    .fill(theme.colors.card)
            )
            .clipShape(RoundedRectangle(cornerRadius: theme.shapes.cardCornerRadius, style: .continuous))
    }

    private func value(_ text: SettingsText) -> String {
        guard let reminder = card.reminder, reminder.isOn else { return text(.viewerReminderOff) }
        guard card.reminderHasUpcomingDate(now: now, timeZone: timeZone) else { return text(.viewerReminderNoDate) }
        let days = reminder.clampedDaysBefore
        let time = text.time(reminder.time)
        return days == 1 ? text(.viewerReminderSummaryOne, [.time: time])
                         : text(.viewerReminderSummaryMany, [.count: text.number(days), .time: time])
    }
}

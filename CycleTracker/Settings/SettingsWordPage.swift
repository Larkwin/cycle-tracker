import CycleCore
import CycleFeatures
import CycleTheme
import SwiftUI

/// "Your word" (Req 1.8, 1.11, 7.2): the same picker as onboarding, starting
/// from the stored word. A new choice saves at once and a typed word saves as
/// you type; a word the fixed labels already use is explained under the field
/// and not saved. Every label in the app follows the saved word.
struct SettingsWordPage: View {
    let content: SettingsContent?
    var actions = SettingsActions()
    /// Bumped each time a reserved word is refused, to announce why.
    var refusals = 0
    var scrolls = true

    @Environment(\.locale) private var locale

    var body: some View {
        let text = SettingsText(lexicon: content?.lexicon ?? Lexicon(), locale: locale)
        SettingsPageLayout(title: text(.settingsWordRow), intro: text(.settingsWordHelp),
                           savedTitle: text(.commonSaved), savedCount: content?.savedCount(.you) ?? 0,
                           scrolls: scrolls) {
            if let content {
                WordPicker(selection: content.word, label: text(.settingsWordRow),
                           onChoose: actions.chooseWord, onType: actions.editOwnWord)
                if content.failedSection == .you {
                    SettingsNote(text(.commonSaveFailed), symbol: .info)
                }
            }
        }
        .onDisappear(perform: actions.flushText)
        .onChange(of: refusals) {
            if case .reserved(let typed)? = content?.word.outcome {
                AccessibilityNotification.Announcement(text(.wordReserved, [.typed: typed])).post()
            }
        }
    }
}

/// "Trackers" (Req 3.1, 3.2, 3.3, 3.8): a switch for each built-in tracker, in
/// the daily entry's order (`BuiltinTracker.allCases`) and colours. Switching
/// one off hides it from the daily entry and insights and keeps what was
/// logged; the help says so. Sex drive, sexual activity, digestion and stool,
/// physical activity and the pregnancy test start off. The pregnancy test's
/// row says it is never shared.
struct SettingsTrackersPage: View {
    let content: SettingsContent?
    var actions = SettingsActions()
    var scrolls = true

    @Environment(\.locale) private var locale
    @Environment(\.theme) private var theme

    var body: some View {
        let text = SettingsText(lexicon: content?.lexicon ?? Lexicon(), locale: locale)
        SettingsPageLayout(title: text(.settingsTrackersRow), intro: text(.settingsTrackersHelp),
                           savedTitle: text(.commonSaved), savedCount: content?.savedCount(.trackers) ?? 0,
                           scrolls: scrolls) {
            if let content {
                VStack(spacing: 0) {
                    ForEach(Array(BuiltinTracker.allCases.enumerated()), id: \.element) { index, tracker in
                        if index > 0 { SettingsDivider() }
                        SettingsToggleRow(text.tracker(tracker), subtitle: text.trackerNote(tracker),
                                          family: tracker.colorFamily,
                                          isOn: content.trackers.isEnabled(tracker)) { isOn in
                            actions.setTracker(tracker, isOn)
                        }
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: theme.shapes.cardCornerRadius, style: .continuous)
                        .fill(theme.colors.card)
                )
                if content.failedSection == .trackers {
                    SettingsNote(text(.commonSaveFailed), symbol: .info)
                }
            }
        }
    }
}

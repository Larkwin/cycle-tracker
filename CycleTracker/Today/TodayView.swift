import CycleCore
import CycleFeatures
import CycleTheme
import SwiftUI

/// What Today's controls do. `TodayScreen` connects them to `TodayViewModel`
/// and to the navigation closures it receives; previews leave them empty.
struct TodayActions {
    var logToday: () -> Void = {}
    /// "Logged today": removes today's bleed day, with an undo.
    var removeToday: () -> Void = {}
    var toggleFlow: (FlowLevel) -> Void = { _ in }
    var undo: () -> Void = {}
    var acceptOffer: () -> Void = {}
    var declineOffer: () -> Void = {}
    var openSettings: () -> Void = {}
    var fillInToday: () -> Void = {}
}

/// The Today screen for one `TodayContent` value (design.md, "Today" and
/// "Today states"; Req 2.1, 2.3, 2.7, 4.2 to 4.5, 4.7, 7.6 to 7.8, 11.1, 11.3).
///
/// Top to bottom: the date line and "Today" with Settings on the right, the
/// hero, the state's own block (estimate basis, onboarding answers, "More
/// reasons", the paused note or the pause offer), the chips, the flow card
/// once today is logged, the log button, and "Fill in today". At the default
/// text size on an iPhone 17 the cycle day, the next range and the log
/// button show without scrolling (Req 11.1); larger sizes scroll.
///
/// The log button never moves or disappears (Req 11.1). Once today is
/// logged it reads "✓ Logged today" with "Tap again to remove" under it, and
/// stays tappable all day (Diya, step 25c): a tap removes today's bleed day,
/// as turning off "Bleed on this day" in the daily entry does, and the undo
/// toast offers to put it back in case of a mis-tap. It looks like the log
/// button, not disabled, and VoiceOver reads a hint for what it does.
///
/// The undo toast sits at the bottom of the safe area, which puts it above
/// the floating tab bar when the app root uses `floatingTabBar(selection:)`.
/// It says "{Bleed} logged for today" or "{Bleed} removed for today".
struct TodayView: View {
    let content: TodayContent?
    var actions = TodayActions()
    /// false lays the screen out without its scroll view, for `ImageRenderer`,
    /// which cannot draw scroll views.
    var scrolls = true

    @Environment(\.theme) private var theme
    @Environment(\.motionPolicy) private var motion
    @Environment(\.locale) private var locale
    @Environment(\.timeZone) private var timeZone
    @State private var showsMoreReasons = false

    private var text: TodayText {
        TodayText(lexicon: content?.lexicon ?? Lexicon(), locale: locale, timeZone: timeZone)
    }

    /// 8 pt under the status bar, or, in a costume, below the room its Today
    /// dressing keeps there, so the drips, bats or rod cover neither the
    /// status bar nor the header.
    private var topMargin: CGFloat {
        max(8, TodayDressing.reservedTop(for: CostumeVariant(themeID: theme.id)))
    }

    private var isLogged: Bool { content?.isTodayLogged == true }
    private var showsUndo: Bool { content?.showsUndo == true }

    var body: some View {
        let text = self.text
        scrollContainer {
            VStack(alignment: .leading, spacing: 16) {
                ScreenHeader(title: text(.tabToday), caption: content.map { text.dateLine($0.today) }) {
                    HeaderButton(text(.navSettings), symbol: .settings, action: actions.openSettings)
                        .todayAnchor(.settingsButton)
                }
                if let content {
                    sections(content, text)
                }
            }
            .padding(.horizontal, theme.shapes.screenPadding)
            .padding(.top, topMargin)
            // Where Today's content ends, for the dressing: the blank space
            // under the last card is not content.
            .todayAnchor(.content)
            .padding(.bottom, 24)
            .themedAnimation(.fade, value: content?.state)
        }
        .background(theme.colors.ground.ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let content, let undo = content.undo {
                UndoToast(message: text(undo == .removed ? .todayRemovedToast : .todayLoggedToast),
                          actionTitle: text(.commonUndo), action: actions.undo)
                    .todayAnchor(.toast)
                    .padding(.horizontal, theme.shapes.screenPadding)
                    .padding(.bottom, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .themedAnimation(.toast, value: showsUndo)
        .sheet(isPresented: $showsMoreReasons) {
            MoreReasonsSheet(lexicon: content?.lexicon ?? Lexicon()) {
                motion.perform(.sheet) { showsMoreReasons = false }
            }
            .pinnedAppearance(theme)
        }
        // Haptics on the optimistic change, so they come with the tap (Req 11.8).
        .sensoryFeedback(.success, trigger: isLogged) { old, new in new && !old }
        .sensoryFeedback(.impact(weight: .light), trigger: isLogged) { old, new in old && !new }
        .sensoryFeedback(.selection, trigger: content?.todayFlow)
        // The header, hero, scroll view and toast publish where they are, for
        // the costume dressing (StartUpAnchors.swift).
        .environment(\.publishesTodayAnchors, true)
    }

    @ViewBuilder
    private func scrollContainer<Inner: View>(@ViewBuilder _ inner: () -> Inner) -> some View {
        if scrolls {
            ScrollView { inner() }
                .scrollBounceBehavior(.basedOnSize)
                .todayAnchor(.viewport)
        } else {
            inner()
                .todayAnchor(.viewport)
                .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    @ViewBuilder
    private func sections(_ content: TodayContent, _ text: TodayText) -> some View {
        TodayHero(content: content, text: text)
            .padding(.vertical, 6)

        belowHero(content, text)

        if let chips = content.chips {
            WrapLayout(spacing: 8, lineSpacing: 8) {
                if let day = chips.cycleDay {
                    Chip(text(.todayCycleDayChip, [.day: text.number(day)]))
                }
                if let bleed = chips.lastBleed {
                    Chip(text(.todayLastBleedChip, [.dates: text.range(bleed, .short)]), dot: Color(theme.fixed.bleed))
                }
            }
        }

        if content.isTodayLogged {
            TodayFlowCard(selected: content.todayFlow, savedCount: content.savedCount, text: text,
                          onSelect: actions.toggleFlow)
        }

        if content.isTodayLogged {
            loggedButton(text)
        } else {
            PrimaryButton(text(.todayLogButton), dot: Color(theme.fixed.logButtonDot), action: actions.logToday)
        }

        if content.saveFailed {
            Label(text(.commonSaveFailed), symbol: .info)
                .themeFont(.bodySmall)
                .foregroundStyle(theme.colors.muted)
        }

        NavigationRow(text(.todayFillInTitle), subtitle: text(.todayFillInSubtitle), action: actions.fillInToday)
    }

    @ViewBuilder
    private func belowHero(_ content: TodayContent, _ text: TodayText) -> some View {
        switch content.state {
        case .noPrediction(let seed):
            if let seed, let line = text.seed(seed) {
                note(line)
            }
        case .estimate(let estimate):
            if let line = text.estimateBasis(estimate) {
                note(line)
            }
        case .later:
            // Always shown with the message (Req 4.5); it can't be hidden.
            // At its own width, centred on the screen under the centred hero
            // (step 25d). When the label is wider than the column, at the
            // largest text sizes on a narrow phone, it wraps, still centred.
            OutlineButton(text(.todayMoreReasonsButton), fullWidth: false) {
                motion.perform(.sheet) { showsMoreReasons = true }
            }
            .frame(maxWidth: .infinity)
        case .paused:
            InfoPanel(text(.todayPausedReminderNote), symbol: .info)
        case .pauseOffer:
            TodayPauseOfferCard(text: text, onAccept: actions.acceptOffer, onDecline: actions.declineOffer)
        case .logged:
            EmptyView()
        }
    }

    /// "✓ Logged today" with "Tap again to remove" under it, in the log
    /// button's place and look. VoiceOver reads "Logged today" and a hint for
    /// what a tap does; the smaller line is left out for it.
    private func loggedButton(_ text: TodayText) -> some View {
        Button(action: actions.removeToday) {
            VStack(spacing: 2) {
                HStack(spacing: 10) {
                    Image(symbol: .checkmark).accessibilityHidden(true)
                    Text(text(.todayLogButtonDone))
                }
                Text(text(.todayLogButtonRemoveLine))
                    .themeFont(.bodySmall)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(PrimaryButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(text(.todayLogButtonDone))
        .accessibilityHint(text(.todayLogButtonRemoveHint))
    }

    private func note(_ line: String) -> some View {
        Text(line)
            .themeFont(.bodySmall)
            .foregroundStyle(theme.colors.muted)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

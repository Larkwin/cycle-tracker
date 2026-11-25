import CycleCore
import CycleFeatures
import CycleTheme
import SwiftUI

/// "Shared with me" connected to its view model (task 8.9, and task 8.15 in
/// tracker mode). It syncs only while it is open and the app is active
/// (`isActive`), and every run starts with each card checking, so cached data
/// is never shown as current (Req 12.4). Pull to refresh checks again at once.
struct SharedWithMeScreen: View {
    let model: SharedWithMeViewModel
    /// The app is active. The model runs only while this screen is open and
    /// this is true.
    let isActive: Bool
    let placement: SharedWithMePlacement

    /// The connection whose reminder page is open (step 25f).
    @State private var reminderFor: ReminderPageRequest?

    var body: some View {
        SharedWithMeView(cards: model.cards, placement: placement,
                         onOpenReminder: { reminderFor = ReminderPageRequest(id: $0) })
            .refreshable { await model.refresh() }
            .task(id: isActive) {
                guard isActive else { return }
                await model.run()
            }
            .sheet(item: $reminderFor) { request in
                ViewerReminderPage(model: model, connectionID: request.id) { reminderFor = nil }
                    .modifier(SheetShield())
            }
    }
}

private struct ReminderPageRequest: Identifiable {
    let id: UUID
}

/// Where "Shared with me" is shown. The cards, the checking state, the offline
/// banner and the empty card are the same in both.
enum SharedWithMePlacement {
    /// Viewer-only mode's one destination: a Settings button by the title, and
    /// "Start tracking" at the end.
    case viewerOnly(onOpenSettings: () -> Void, onStartTracking: () -> Void)
    /// Tracker mode (task 8.15): pushed from the row at the bottom of the
    /// Circle, with a back link to the Circle. No Settings button, because
    /// Settings is on Today, and no "Start tracking".
    case circle(onBack: () -> Void)
}

/// "Shared with me" (artboard "Shared with me (viewer)"; Req 8.10 to 8.13,
/// 8.16, 12.3, 12.4). In viewer-only mode it is the one destination, with no
/// tab bar: the title with a Settings button, the intro, one card per
/// connection in the order they were made, then "Want to track your own
/// cycle?" and "Start tracking". In tracker mode it is pushed from the Circle,
/// with a back link instead of the Settings button and no footer. Nothing here
/// can change another person's data (Req 8.11).
struct SharedWithMeView: View {
    let cards: [SharedWithMeCard]
    var placement: SharedWithMePlacement = .viewerOnly(onOpenSettings: {}, onStartTracking: {})
    /// Opens the reminder page for a connection (step 25f). nil hides the
    /// "Reminder" rows, for previews.
    var onOpenReminder: ((UUID) -> Void)?
    /// false lays the screen out without its scroll view, for render tests.
    var scrolls = true

    @Environment(\.theme) private var theme
    @Environment(\.locale) private var locale
    @Environment(\.timeZone) private var timeZone

    private var text: CircleText { CircleText(lexicon: Lexicon(), locale: locale) }

    var body: some View {
        container {
            VStack(alignment: .leading, spacing: 16) {
                header
                Text(text(.viewerIntro))
                    .themeFont(.body)
                    .foregroundStyle(theme.colors.muted)
                    .fixedSize(horizontal: false, vertical: true)
                // The "Updated" times move on by themselves while offline.
                TimelineView(.everyMinute) { context in
                    // The timeline's date is the start of the minute; a sync
                    // can be later than that.
                    let now = max(context.date, Date())
                    let today = LocalDayCalendar.day(containing: now, in: timeZone)
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(cards) { card in
                            VStack(alignment: .leading, spacing: 8) {
                                ViewerSnapshotCard(owner: card.owner, slots: card.card.slots,
                                                   today: today,
                                                   statusLine: ViewerCardText.statusLine(card, now: now, locale: locale),
                                                   notice: card.isOffline ? ViewerCardText.offline(card) : nil,
                                                   unnamedTitle: text(.viewerUnnamedOwner))
                                // Only while the card shows the owner's cycle and
                                // prediction (step 25f).
                                if let onOpenReminder, card.offersReminder {
                                    ViewerReminderRow(card: card, now: now) { onOpenReminder(card.id) }
                                }
                            }
                        }
                    }
                }
                if case .viewerOnly(_, let onStartTracking) = placement {
                    footer(onStartTracking)
                        .padding(.top, 8)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, theme.shapes.screenPadding)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .background(theme.colors.ground.ignoresSafeArea())
    }

    /// The title, with the Settings button in viewer-only mode, or the back
    /// link to the Circle above it in tracker mode, as on the Circle's pushed
    /// screens.
    @ViewBuilder
    private var header: some View {
        switch placement {
        case .viewerOnly(let onOpenSettings, _):
            ScreenHeader(title: text(.viewerTitle)) {
                HeaderButton(text(.navSettings), symbol: .settings, action: onOpenSettings)
            }
        case .circle(let onBack):
            VStack(alignment: .leading, spacing: 6) {
                CircleBackLink(title: text(.tabCircle), action: onBack)
                ScreenHeader(title: text(.viewerTitle))
            }
        }
    }

    private func footer(_ onStartTracking: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(text(.viewerTrackPrompt))
                .themeFont(.bodyStrong)
                .foregroundStyle(theme.colors.ink)
                .fixedSize(horizontal: false, vertical: true)
            OutlineButton(text(.viewerStartTracking), action: onStartTracking)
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
}

/// The lines a card's header and banner show.
enum ViewerCardText {
    /// "Checking for changes…", "Updated just now" (within the last minute),
    /// or "Last updated 2 hours ago": the time of the Viewer's last sync, the
    /// same on every card, the empty card included.
    static func statusLine(_ card: SharedWithMeCard, now: Date, locale: Locale) -> String {
        guard !card.isChecking, let synced = card.lastSyncedAt else {
            return render(.viewerChecking, lexicon: Lexicon())
        }
        guard now.timeIntervalSince(synced) >= 60 else { return render(.viewerUpdatedJustNow, lexicon: Lexicon()) }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = locale
        formatter.unitsStyle = .full
        let time = formatter.localizedString(for: synced, relativeTo: now)
        return render(.viewerLastUpdated, lexicon: Lexicon(), values: [.time: time])
    }

    /// "You're offline. This is what {name} last shared." (Req 12.3)
    static func offline(_ card: SharedWithMeCard) -> String {
        let name = card.owner?.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty
            ? render(.viewerOfflineNoName, lexicon: Lexicon())
            : render(.viewerOffline, lexicon: Lexicon(), values: [.name: name])
    }
}

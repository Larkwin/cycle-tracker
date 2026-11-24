import CycleCore
import CycleFeatures
import CycleTheme
import SwiftUI

/// "Shared with me" connected to its view model (task 8.9). It syncs only
/// while the app is active (`isActive`), and every sync starts with each card
/// checking, so cached data is never shown as current (Req 12.4). Pull to
/// refresh checks again at once.
struct SharedWithMeScreen: View {
    let model: SharedWithMeViewModel
    let isActive: Bool
    let onOpenSettings: () -> Void
    let onStartTracking: () -> Void

    var body: some View {
        SharedWithMeView(cards: model.cards, onOpenSettings: onOpenSettings, onStartTracking: onStartTracking)
            .refreshable { await model.refresh() }
            .task(id: isActive) {
                guard isActive else { return }
                await model.run()
            }
    }
}

/// "Shared with me" (artboard "Shared with me (viewer)"; Req 8.10 to 8.12,
/// 8.16, 12.3, 12.4): the one destination in viewer-only mode, with no tab
/// bar. The title with a Settings button, the intro, one card per connection
/// in the order they were made, then "Want to track your own cycle?" and
/// "Start tracking". Nothing here can change another person's data
/// (Req 8.11).
struct SharedWithMeView: View {
    let cards: [SharedWithMeCard]
    var onOpenSettings: () -> Void = {}
    var onStartTracking: () -> Void = {}
    /// false lays the screen out without its scroll view, for render tests.
    var scrolls = true

    @Environment(\.theme) private var theme
    @Environment(\.locale) private var locale
    @Environment(\.timeZone) private var timeZone

    private var text: CircleText { CircleText(lexicon: Lexicon(), locale: locale) }

    var body: some View {
        container {
            VStack(alignment: .leading, spacing: 16) {
                ScreenHeader(title: text(.viewerTitle)) {
                    HeaderButton(text(.navSettings), symbol: .settings, action: onOpenSettings)
                }
                Text(text(.viewerIntro))
                    .themeFont(.body)
                    .foregroundStyle(theme.colors.muted)
                    .fixedSize(horizontal: false, vertical: true)
                // The "Updated" times move on by themselves while offline.
                TimelineView(.everyMinute) { context in
                    // The timeline's date is the start of the minute; a sync
                    // can be later than that.
                    let now = max(context.date, Date())
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(cards) { card in
                            ViewerSnapshotCard(owner: card.owner, slots: card.card.slots,
                                               today: LocalDayCalendar.day(containing: now, in: timeZone),
                                               statusLine: ViewerCardText.statusLine(card, now: now, locale: locale),
                                               notice: card.isOffline ? ViewerCardText.offline(card) : nil,
                                               unnamedTitle: text(.viewerUnnamedOwner))
                        }
                    }
                }
                footer
                    .padding(.top, 8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, theme.shapes.screenPadding)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .background(theme.colors.ground.ignoresSafeArea())
    }

    private var footer: some View {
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

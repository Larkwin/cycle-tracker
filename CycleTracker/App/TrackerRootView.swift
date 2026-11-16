import CycleCore
import CycleFeatures
import CycleStore
import CycleTheme
import SwiftUI

/// The four tabs and what opens from them, in tracker mode (task 10.1;
/// design.md, "Navigation map" and "Rules that hold on every screen";
/// Req 11.3, 8.14).
///
/// Navigation choices:
/// - One `NavigationStack` for the whole tab container rather than one per
///   tab. Its root is the four tabs with the floating tab bar; the daily entry
///   is pushed onto it, so the bar is not shown there (the daily entry design
///   has none) and the screen's own back link returns to the tab it came from.
///   Tabs cannot be switched while the daily entry is open, so per-tab stacks
///   would add nothing. The system navigation bar is hidden everywhere: each
///   screen draws its own header or back link.
/// - The tabs are all built once and kept, with only the selected one shown,
///   so switching keeps each tab's scroll position and the Calendar's month.
///   Hidden tabs take no taps and are hidden from VoiceOver.
/// - Settings is a sheet with its own stack (SettingsScreen.swift explains
///   why): from Today's Settings button with no page, and from the daily
///   entry's "Manage trackers" on the trackers page. Its view model is made
///   when the sheet opens and dropped when it closes.
/// - Circle is a placeholder until task 8.8.
///
/// Everything here is under the lock gate, so locking drops this view, its
/// navigation state and every view model it holds.
///
/// Theme: the stored theme (`Theme.stored(themeId)`) once the shared log has
/// its first value, so a change in Settings shows everywhere at once.
struct TrackerRootView: View {
    let models: TrackerModels
    /// For the shield over the Settings sheet.
    let lock: AppLock

    @State private var selection: AppTab
    @State private var path: [DailyEntryRoute] = []
    @State private var settings: SettingsRequest?

    init(models: TrackerModels, lock: AppLock, startTab: AppTab = .today) {
        self.models = models
        self.lock = lock
        _selection = State(initialValue: startTab)
    }

    var body: some View {
        if let state = models.log.state {
            stack.cycleTheme(Theme.stored(state.log.settings.themeId))
        } else {
            // A moment at most, until the shared log's first value. Waiting
            // avoids showing the default theme and then the stored one.
            WaitingGround()
        }
    }

    private var stack: some View {
        NavigationStack(path: $path) {
            tabs
                .floatingTabBar(selection: $selection)
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: DailyEntryRoute.self) { route in
                    DailyEntryScreen(model: route.model, backTitle: route.backTitle,
                                     onBack: { close(route) },
                                     onManageTrackers: { openSettings(.trackers) })
                        .toolbar(.hidden, for: .navigationBar)
                }
        }
        .sheet(item: $settings) { request in
            SettingsScreen(model: request.model, initialPage: request.page) {
                settings = nil
            }
            // The gate's shield cannot cover a sheet, so the sheet carries its
            // own while the scene is inactive (the task switcher's card).
            .accessibilityHidden(lock.isShielded)
            .overlay {
                if lock.isShielded {
                    LockShieldView()
                }
            }
        }
        #if DEBUG
        .onAppear(perform: openDebugScreen)
        #endif
    }

    private var tabs: some View {
        ZStack {
            tab(.today) {
                TodayScreen(model: models.today,
                            onOpenSettings: { openSettings(nil) },
                            onFillInToday: { openDailyEntry(for: nil, from: .tabToday) })
            }
            tab(.calendar) {
                CalendarScreen(model: models.calendar,
                               onOpenDay: { day in openDailyEntry(for: day, from: .tabCalendar) })
            }
            tab(.insights) {
                InsightsScreen(model: models.insights)
            }
            tab(.circle) {
                CirclePlaceholderView()
            }
        }
    }

    private func tab<Content: View>(_ tab: AppTab, @ViewBuilder content: () -> Content) -> some View {
        let isSelected = selection == tab
        return content()
            .opacity(isSelected ? 1 : 0)
            .allowsHitTesting(isSelected)
            .accessibilityHidden(!isSelected)
            .zIndex(isSelected ? 1 : 0)
    }

    // MARK: Navigation

    private func openDailyEntry(for day: LocalDay?, from backTitle: Copy) {
        path.append(DailyEntryRoute(model: models.makeDailyEntry(for: day), backTitle: backTitle))
    }

    private func close(_ route: DailyEntryRoute) {
        path.removeAll { $0 == route }
    }

    private func openSettings(_ page: SettingsPage?) {
        guard settings == nil else { return }
        settings = SettingsRequest(page: page, model: models.makeSettings())
    }

    #if DEBUG
    /// `-OpenScreen` (App/SampleHistoryLaunch.swift), once per launch.
    private func openDebugScreen() {
        guard let screen = DebugLaunchOptions.takeOpenScreen(), let today = models.log.state?.today else { return }
        switch screen {
        case .settings: openSettings(nil)
        case .trackers: openSettings(.trackers)
        case .entry: openDailyEntry(for: nil, from: .tabToday)
        case .calendarDay:
            selection = .calendar
            openDailyEntry(for: today - 1, from: .tabCalendar)
        case .logToday:
            selection = .today
            let model = models.today
            Task { await model.logToday() }
        case .deleteEverything:
            openSettings(nil)
            guard let model = settings?.model else { return }
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                _ = await model.deleteEverything()
            }
        }
    }
    #endif
}

/// A daily entry on the navigation stack. The view model is made once, when
/// the entry opens, and lives as long as the route.
private struct DailyEntryRoute: Hashable {
    let id = UUID()
    let model: DailyEntryViewModel
    /// `.tabToday` from "Fill in today", `.tabCalendar` from a Calendar day.
    let backTitle: Copy

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

/// An open Settings sheet. The view model is made once, when it opens.
private struct SettingsRequest: Identifiable {
    let id = UUID()
    let page: SettingsPage?
    let model: SettingsViewModel
}

private struct WaitingGround: View {
    @Environment(\.theme) private var theme

    var body: some View {
        theme.colors.ground
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}

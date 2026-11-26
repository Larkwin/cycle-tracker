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
/// - Circle's screens (task 8.8) are pushed onto the same stack: Add a person,
///   Preview, Invite and person detail. They all share `models.circle`. "Done"
///   on an invite made from "Add a person" returns to Circle; from person
///   detail it returns there. The Circle tab polls the open invites only
///   while it is selected and the app is active; the invite screen does the
///   same while it is open, so its approval card shows once the invite is
///   redeemed.
/// - "Shared with me" (task 8.15) is pushed from the row at the bottom of
///   the Circle, with a back link to it. Its view model is made when it
///   opens, and it syncs only while it is open and the app is active.
///
/// Everything here is under the lock gate, so locking drops this view, its
/// navigation state and every view model it holds.
///
/// Start-up: the first time the tabs show with the stored theme known, the
/// launch's flag is consumed, and a costume's start-up animation plays over
/// Today if `StartUpGate` allows it (StartUpPlayer.swift). It never plays again
/// after a lock and unlock: the flag lives above the lock. "Play start-up" in
/// Settings closes Settings and anything it was opened over, selects Today,
/// and plays once the sheet has gone, under the same gate. A request never
/// outlives the tabs that made it: showing the tabs again drops one.
///
/// Theme: the stored theme (`Theme.resolved`, with Shuffle's pick) once the
/// shared log has its first value, so a change in Settings shows everywhere at
/// once. A costume variant pinned to one appearance also sets the preferred
/// colour scheme, so the status bar and system controls match it.
struct TrackerRootView: View {
    let models: TrackerModels
    /// For the shield over the Settings sheet.
    let lock: AppLock
    let startUp: StartUpLaunch

    @State private var selection: AppTab
    @State private var path: [TrackerRoute] = []
    @State private var settings: SettingsRequest?
    /// The start-up animation, while it plays.
    @State private var playback: StartUpPlayback?
    /// Its sounds and haptics. Kept apart from the playback, so sounds ring
    /// out after its natural end (StartUpCuePlayer.swift).
    @State private var cuePlayer = StartUpCuePlayer()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    /// The window's colour scheme, for Settings while the theme pins none.
    @Environment(\.colorScheme) private var colorScheme

    init(models: TrackerModels, lock: AppLock, startTab: AppTab = .today, startUp: StartUpLaunch = .none) {
        self.models = models
        self.lock = lock
        self.startUp = startUp
        _selection = State(initialValue: startTab)
    }

    var body: some View {
        if let state = models.log.state {
            let theme = Theme.resolved(themeId: state.log.settings.themeId,
                                       costumePick: state.log.settings.costumeLastPick)
            stack.cycleTheme(theme)
                .pinnedAppearance(theme)
                .environment(playback)
                .onAppear { beginStartUp(theme) }
                // Reduce Motion or VoiceOver turning on ends it at once.
                .onChange(of: reduceMotion) { _, on in if on { playback?.finish() } }
                .onChange(of: voiceOver) { _, on in if on { playback?.finish() } }
                .onChange(of: playback?.isFinished) { _, finished in if finished == true { playback = nil } }
                // Leaving the app mid-play ends it (not on inactive: a Face ID
                // unlock is inactive, and the clock waits for it instead).
                .onChange(of: scenePhase) { _, phase in if phase == .background { playback?.sceneEnteredBackground() } }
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
                .todayDressing(isShown: selection == .today)
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: TrackerRoute.self) { route in
                    destination(route)
                        .toolbar(.hidden, for: .navigationBar)
                }
        }
        .environment(\.sheetShielded, lock.isShielded)
        .sheet(item: $settings, onDismiss: playRequestedStartUp) { request in
            SettingsScreen(model: request.model, initialPage: request.page, onPlayStartUp: requestStartUp,
                           presenterColorScheme: colorScheme) {
                settings = nil
            }
            // The gate's own shield cannot cover a sheet; `SceneShield` covers
            // it, and the sheets inside it, from a window above. This overlay
            // also hides the sheet from VoiceOver while the scene is inactive.
            .accessibilityHidden(lock.isShielded)
            .overlay {
                if lock.isShielded {
                    LockShieldView()
                }
            }
        }
        // A tap on a Viewer reminder (step 25f): the Circle, then "Shared with me".
        // In every build, not only Debug.
        .onChange(of: NotificationTaps.shared.opensSharedWithMe, initial: true) { _, opens in
            guard opens, NotificationTaps.shared.takeSharedWithMe() else { return }
            selection = .circle
            path.removeAll()
            openSharedWithMe()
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
                CircleScreen(model: models.circle,
                             isWatching: selection == .circle && scenePhase == .active,
                             onAddPerson: openAddPerson,
                             onOpenPerson: { path.append(.person($0)) },
                             onInvite: { path.append(.invite($0, returnsToCircle: false)) },
                             onOpenSharedWithMe: openSharedWithMe)
            }
        }
    }

    @ViewBuilder
    private func destination(_ route: TrackerRoute) -> some View {
        let circle = models.circle
        switch route {
        case .dailyEntry(let entry):
            DailyEntryScreen(model: entry.model, backTitle: entry.backTitle,
                             onBack: { close(route) },
                             onManageTrackers: { openSettings(.trackers) })
        case .addPerson:
            AddPersonScreen(model: circle, onBack: { close(route) },
                            onPreview: { path.append(.preview(.draft)) },
                            onCreated: { path.append(.invite($0, returnsToCircle: true)) })
        case .preview(let source):
            CirclePreviewScreen(model: circle, source: source, onBack: { close(route) },
                                onCreated: { path.append(.invite($0, returnsToCircle: true)) })
        case .invite(let invite, let returnsToCircle):
            // Polls the invite only while it is open and the app is active.
            CircleInviteScreen(model: circle, invite: invite, isActive: scenePhase == .active,
                               onDone: { returnsToCircle ? path.removeAll() : close(route) })
        case .person(let id):
            PersonDetailScreen(model: circle, memberID: id, onBack: { close(route) },
                               onPreview: { path.append(.preview(.person(id))) },
                               onInvite: { path.append(.invite($0, returnsToCircle: false)) },
                               onRemoved: { close(route) })
        case .sharedWithMe(let shared):
            // Syncs only while it is open and the app is active.
            SharedWithMeScreen(model: shared.model, isActive: scenePhase == .active,
                               placement: .circle(onBack: { close(route) }))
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

    // MARK: Start-up

    /// Consumes the launch's flag, whether or not the animation then plays,
    /// and plays it if the gate allows. A "Play start-up" request left from
    /// before a lock is dropped, so closing Settings later never plays it.
    private func beginStartUp(_ theme: Theme) {
        _ = startUp.takeReplay()
        play(theme, firstTime: startUp.consume(), isReplay: false)
    }

    /// "Play start-up" in Settings: closes Settings and whatever it was
    /// opened over, and selects Today. The animation starts once the sheet
    /// has gone (`playRequestedStartUp`).
    private func requestStartUp() {
        startUp.requestReplay()
        settings = nil
        path.removeAll()
        selection = .today
    }

    /// Settings has closed: plays the start-up if "Play start-up" closed it.
    private func playRequestedStartUp() {
        guard startUp.takeReplay(), let settings = models.log.state?.log.settings else { return }
        play(Theme.resolved(themeId: settings.themeId, costumePick: settings.costumeLastPick),
             firstTime: false, isReplay: true)
    }

    private func play(_ theme: Theme, firstTime: Bool, isReplay: Bool) {
        var startUpSequence = theme.startUp
        var destinationIsToday = selection == .today && startUp.nothingOverToday
        #if DEBUG
        if startUpSequence == nil, theme.isCostume { startUpSequence = DebugLaunchOptions.startUpStandIn(for: theme) }
        if !isReplay, DebugLaunchOptions.hasOpenScreenRequest { destinationIsToday = false }
        #endif
        let conditions = StartUpGate.Conditions(
            theme: theme, startUp: startUpSequence, isTrackerMode: true, destinationIsToday: destinationIsToday,
            isUnlocked: true, isFirstTimeThisLaunch: firstTime, isReplay: isReplay,
            reduceMotion: reduceMotion, voiceOver: voiceOver)
        guard StartUpGate.shouldPlay(conditions), let startUpSequence else { return }
        var frozenFrame: Int?
        #if DEBUG
        frozenFrame = DebugLaunchOptions.startUpFrame
        #endif
        let playback = StartUpPlayback(startUpSequence, frozenFrame: frozenFrame)
        // A replay replaces one still playing: that one is skipped, so its
        // sounds stop.
        cuePlayer.attach(playback, replacing: self.playback)
        self.playback = playback
    }

    // MARK: Navigation

    private func openDailyEntry(for day: LocalDay?, from backTitle: Copy) {
        path.append(.dailyEntry(DailyEntryRoute(model: models.makeDailyEntry(for: day), backTitle: backTitle)))
    }

    private func openAddPerson() {
        models.circle.startDraft()
        path.append(.addPerson)
    }

    /// "Shared with me" from the Circle's row (task 8.15), with a view model
    /// of its own for as long as it is open.
    private func openSharedWithMe() {
        guard let model = models.makeSharedWithMe() else { return }
        path.append(.sharedWithMe(SharedWithMeRoute(model: model)))
    }

    /// Takes `route` and everything above it off the stack.
    private func close(_ route: TrackerRoute) {
        guard let index = path.lastIndex(of: route) else { return }
        path.removeSubrange(index...)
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

/// A screen pushed over the tabs.
private enum TrackerRoute: Hashable {
    case dailyEntry(DailyEntryRoute)
    case addPerson
    case preview(CirclePreviewSource)
    /// `returnsToCircle`: "Done" goes back to the Circle tab, as after "Add a
    /// person"; otherwise to the screen below.
    case invite(CircleInvite, returnsToCircle: Bool)
    case person(UUID)
    case sharedWithMe(SharedWithMeRoute)
}

/// "Shared with me" on the navigation stack. The view model is made once,
/// when the screen opens, and lives as long as the route.
private struct SharedWithMeRoute: Hashable {
    let id = UUID()
    let model: SharedWithMeViewModel

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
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

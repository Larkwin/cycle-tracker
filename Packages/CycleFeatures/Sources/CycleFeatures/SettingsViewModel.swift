import CycleCore
import CycleStore
import Foundation
import Observation

// SettingsViewModel: the Settings screen's state and writes (task 8.10;
// design.md, "Not designed yet", "LogStore and view models", "Delete
// everything" and the error handling table; Req 1.7, 1.8, 3.2, 3.3, 4.7, 7.2,
// 9.4, 9.6, 9.8 to 9.10, 10.1, 10.2, 10.4, 10.5).
//
// - Every change saves at once, as on Today and the daily entry: switches,
//   choices and buttons write on tap, and text saves `textSaveDelay` after the
//   last keystroke and at once on `flushText()`, which the screen calls when it
//   closes. Each successful write adds one to its section's count in
//   `savedCounts`, which drives "Saved". A failed write sets `failedSection`
//   ("Couldn't save, try again") and the screen goes back to what is stored.
// - Taps show at once (Req 11.8): each one records a pending edit laid over the
//   store's latest value until the store sends a value that has it. Writes run
//   one at a time, in tap order.
// - The word (Req 1.8, 1.11, 7.2): a reserved word is refused and nothing is
//   written; the picker explains why. "Your own word" with nothing typed is not
//   saved either, so the stored word stays until a real one is typed.
// - Name and pronouns (Req 1.7) are free text, trimmed, and nil when empty, as
//   onboarding stores them.
// - The theme is stored as `ThemeID.rawValue`. nil means never chosen, which
//   the app reads as `Theme.default`. Choosing Dusk stores "dusk", so a later
//   change of default theme does not change an explicit choice. Costume with
//   Shuffle stores the `CostumeShuffler`'s value; chosen with no pick stored,
//   it makes one in the same write, so the screen never shows Shuffle without
//   a variant. An earlier pick stays: the launch re-picks.
// - Trackers (Req 3.2, 3.3): switching one off only hides it; its data stays.
// - Reminders (Req 10.1, 10.2, 10.4, 10.5): the "Turn on reminders" switch goes
//   through `ReminderScheduler`, the only place that asks for permission. The
//   other choices are written with `updateSettings`, and `ReminderCoordinator`
//   reschedules when it sees them. Custom text is stored exactly as typed; text
//   with no visible characters is stored as nil, which means the discreet
//   default.
// - App lock (Req 9.4): the state shown is `AppLock.isEnabled` and
//   `isBiometricsEnabled`, never the `settings` table's columns (task 6.6).
// - Export (Req 9.6): see DataExport.swift.
// - Delete everything (Req 9.7, 9.8): with the app lock on, the passcode is
//   checked first. `AppLock` has no check-only call, so the check is
//   `changePasscode(current: code, to: code)`, as the passcode change flow does:
//   it counts the attempt like any other (the escalating delay applies) and on
//   a match stores the same passcode with a fresh salt. Then every pending
//   reminder is removed, the injected `DeleteEverythingPerforming` runs, and the
//   reminders are removed again in case anything rescheduled meanwhile. If the
//   delete throws, nothing was deleted, and the reminders are scheduled again.
//
// Viewer-only mode (task 8.9) has no `LogStore` (Req 8.12). Its Settings
// (`init(viewerOnly:…)`) reads and writes the `settings` row alone through
// `SettingsRecordStore`, where the theme is kept, and has no
// `ReminderScheduler`. The screen shows only the theme, the app lock, the
// privacy summary and delete everything (`SettingsSection.sections(for:)`).

/// Which kind of user the Settings screen is for.
public enum SettingsMode: String, Hashable, Sendable {
    /// Someone tracking their own cycle: every section.
    case tracker
    /// Viewer-only mode (design.md, "Viewer-only mode"): no log of their own,
    /// so no word, trackers, reminders, predictions or export.
    case viewerOnly

    /// Export is about the user's own log, which a viewer-only user has none of.
    public var offersExport: Bool { self == .tracker }
}

/// The sections of the Settings screen, in display order.
public enum SettingsSection: String, CaseIterable, Hashable, Sendable {
    /// Word, name and pronouns.
    case you
    case theme
    case trackers
    case reminders
    /// Pause and resume predictions.
    case predictions
    /// App lock and the privacy summary.
    case privacy
    /// Export and delete everything.
    case data

    /// The sections shown in `mode`.
    public static func sections(for mode: SettingsMode) -> [SettingsSection] {
        allCases.filter { mode == .tracker || !$0.isTrackerOnly }
    }

    /// Needs the user's own log.
    public var isTrackerOnly: Bool {
        switch self {
        case .you, .trackers, .reminders, .predictions: true
        case .theme, .privacy, .data: false
        }
    }
}

/// Why the reminders are off although the user wanted them on (Req 10.1).
public enum ReminderPermissionNotice: Hashable, Sendable {
    /// The user declined the iOS prompt just now.
    case declined
    /// Notifications are off for the app in iOS Settings: iOS showed no prompt,
    /// or the stored switch is on but iOS stops every notification.
    case offInSystemSettings
}

/// The app lock as Settings shows it, read from `AppLock`.
public struct SettingsAppLock: Hashable, Sendable {
    /// A passcode is set.
    public var isEnabled: Bool
    public var isBiometricsEnabled: Bool
    /// What the device offers now. nil when it offers nothing.
    public var biometry: BiometryKind?

    public init(isEnabled: Bool, isBiometricsEnabled: Bool, biometry: BiometryKind?) {
        self.isEnabled = isEnabled
        self.isBiometricsEnabled = isBiometricsEnabled
        self.biometry = biometry
    }

    /// The biometrics switch shows with a passcode, when the device offers
    /// biometrics or they are on (so they can be turned off).
    public var showsBiometricsSwitch: Bool { isEnabled && (biometry != nil || isBiometricsEnabled) }
}

/// Where an export is.
public enum SettingsExportState: Hashable, Sendable {
    case idle
    case preparing(ExportFormat)
    /// Written and waiting for the share sheet.
    case ready(ExportFile)
    /// "Couldn't export your data. Nothing has changed."
    case failed
}

/// The result of asking to delete everything.
public enum DeleteRequestOutcome: Hashable, Sendable {
    /// The delete has started: the data is unreadable and hidden.
    case started
    /// The app lock is on and no passcode was given.
    case passcodeNeeded
    /// Wrong passcode. `retryAfter` is the wait in seconds before the next try.
    case passcodeRejected(retryAfter: TimeInterval)
    /// Still waiting after earlier wrong passcodes. Nothing was checked.
    case tooSoon(retryAfter: TimeInterval)
    /// Nothing was deleted: the passcode check or the delete itself threw.
    case notDeleted
}

/// Everything the Settings screen shows, as one value.
public struct SettingsContent: Hashable, Sendable {
    public var mode: SettingsMode
    public var today: LocalDay
    /// The stored word, for every label on the screen (Req 7.2).
    public var lexicon: Lexicon
    /// The word picker's state. Starts from the stored word.
    public var word: WordSelection
    /// The picker holds a reserved word, which is not saved (Req 1.11).
    public var wordRefused: Bool
    /// The name field, as typed.
    public var name: String
    /// The pronouns field, as typed.
    public var pronouns: String
    /// `StoredSettings.themeId`: nil for the default theme.
    public var themeId: String?
    /// `StoredSettings.costumeLastPick`: the costume Shuffle shows.
    public var costumeLastPick: String?
    public var trackers: TrackerSettings
    /// The stored reminder settings, pending taps included.
    public var reminders: ReminderSettings
    /// The "Your own text" field of each reminder, as typed.
    public var reminderTexts: [ReminderKind: String]
    /// Why reminders are off although wanted, if they are.
    public var reminderNotice: ReminderPermissionNotice?
    /// A pause span is open (Req 4.7).
    public var isPaused: Bool
    public var appLock: SettingsAppLock
    /// The last biometrics switch-on did not work ("wasn't turned on").
    public var biometricsNotTurnedOn: Bool
    public var export: SettingsExportState
    /// Successful saves per section since the screen opened.
    public var savedCounts: [SettingsSection: Int]
    /// The section whose last write failed, until the next action.
    public var failedSection: SettingsSection?

    public init(mode: SettingsMode, today: LocalDay, lexicon: Lexicon, word: WordSelection, wordRefused: Bool,
                name: String, pronouns: String, themeId: String?, costumeLastPick: String? = nil,
                trackers: TrackerSettings,
                reminders: ReminderSettings, reminderTexts: [ReminderKind: String],
                reminderNotice: ReminderPermissionNotice?, isPaused: Bool, appLock: SettingsAppLock,
                biometricsNotTurnedOn: Bool = false, export: SettingsExportState = .idle,
                savedCounts: [SettingsSection: Int] = [:], failedSection: SettingsSection? = nil) {
        self.mode = mode
        self.today = today
        self.lexicon = lexicon
        self.word = word
        self.wordRefused = wordRefused
        self.name = name
        self.pronouns = pronouns
        self.themeId = themeId
        self.costumeLastPick = costumeLastPick
        self.trackers = trackers
        self.reminders = reminders
        self.reminderTexts = reminderTexts
        self.reminderNotice = reminderNotice
        self.isPaused = isPaused
        self.appLock = appLock
        self.biometricsNotTurnedOn = biometricsNotTurnedOn
        self.export = export
        self.savedCounts = savedCounts
        self.failedSection = failedSection
    }

    public var sections: [SettingsSection] { SettingsSection.sections(for: mode) }

    public func savedCount(_ section: SettingsSection) -> Int { savedCounts[section] ?? 0 }

    /// How many built-in trackers are on, for "8 of 10 on".
    public var enabledTrackerCount: Int { BuiltinTracker.allCases.filter(trackers.isEnabled).count }

    /// The text field of a reminder.
    public func reminderText(_ kind: ReminderKind) -> String { reminderTexts[kind] ?? "" }

    /// The discreet text a reminder shows when the user writes none (Req 10.3).
    public func defaultReminderText(_ kind: ReminderKind) -> String {
        discreetReminderText(for: kind, userWord: lexicon.periodWord)
    }
}

/// The Settings screen's state and actions.
///
/// Call `run()` from SwiftUI's `.task`, `refreshSystemState()` when the screen
/// appears and when the app becomes active, and `flushText()` when the screen
/// closes. Actions never throw: a failed write shows as `failedSection`.
@MainActor
@Observable
public final class SettingsViewModel {
    /// How long after the last keystroke text is saved.
    nonisolated public static let defaultTextSaveDelay: Duration = .seconds(1)
    /// Store values that may arrive after a write returns without having it
    /// yet, before its pending edit is dropped anyway.
    nonisolated static let staleValueLimit = 3

    public let mode: SettingsMode
    /// For the passcode flows, which the screen presents.
    public let appLock: AppLock

    /// Successful saves per section since the screen opened.
    public private(set) var savedCounts: [SettingsSection: Int] = [:]
    /// The section whose last write failed. Cleared by the next action.
    public private(set) var failedSection: SettingsSection?
    /// The current notification permission, once read.
    public private(set) var authorization: NotificationAuthorization?
    /// What biometrics the device offers, as last read. nil when none.
    public private(set) var biometry: BiometryKind?
    /// The answer to the last "Turn on reminders", when it was not a yes.
    public private(set) var permissionNotice: ReminderPermissionNotice?
    public private(set) var biometricsNotTurnedOn = false
    public private(set) var export: SettingsExportState = .idle
    /// True while delete everything runs.
    public private(set) var isDeleting = false
    /// How many times a reserved word was refused instead of saved, so the
    /// screen can announce the explanation each time.
    public private(set) var wordRefusals = 0

    private let store: any SettingsStorage
    /// nil in viewer-only mode, which has no reminders.
    private let scheduler: ReminderScheduler?
    private let clock: DayClock
    private let deleter: any DeleteEverythingPerforming
    private let exportWriter: any ExportFileWriting
    private let costumeShuffler: CostumeShuffler?
    private let textSaveDelay: Duration
    private let sleep: @Sendable (Duration) async throws -> Void

    /// The store's latest value.
    private var latest: RawLog?
    private var pending: [PendingEdit] = []
    private var drafts = Drafts()
    @ObservationIgnored private var edited: Set<TextField> = []
    @ObservationIgnored private var unsaved: Set<TextField> = []
    @ObservationIgnored private var textTimers: [TextField: Task<Void, Never>] = [:]
    @ObservationIgnored private var writeChain: Task<Void, Never>?

    /// - Parameters:
    ///   - mode: `.tracker`; `.viewerOnly` hides the tracker-only sections.
    ///   - scheduler: the app's one `ReminderScheduler`, shared with the
    ///     `ReminderCoordinator`.
    ///   - clock: where "today" comes from, for pauses and file names.
    ///   - deleter: the app root's delete (task 10.1).
    ///   - exportWriter: where export files go.
    ///   - costumeShuffler: Costume with Shuffle's stored value and first pick.
    ///   - textSaveDelay: how long after the last keystroke text saves.
    ///   - sleep: waits out `textSaveDelay`, and throws when its task is
    ///     cancelled. Tests pass one they end by hand.
    public convenience init(store: any LogStore, appLock: AppLock, scheduler: ReminderScheduler,
                deleter: any DeleteEverythingPerforming, mode: SettingsMode = .tracker, clock: DayClock = .system,
                exportWriter: any ExportFileWriting = TemporaryExportFileWriter(),
                costumeShuffler: CostumeShuffler? = nil,
                textSaveDelay: Duration = SettingsViewModel.defaultTextSaveDelay,
                sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.init(storage: LogStoreSettings(base: store), appLock: appLock, scheduler: scheduler, deleter: deleter,
                  mode: mode, clock: clock, exportWriter: exportWriter, costumeShuffler: costumeShuffler,
                  textSaveDelay: textSaveDelay, sleep: sleep)
    }

    /// Settings in viewer-only mode (task 8.9), which has no `LogStore`
    /// (Req 8.12): the theme, kept in the `settings` row, the app lock, the
    /// privacy summary and delete everything. The tracker-only sections and
    /// export are not shown, so nothing here writes a log.
    public convenience init(viewerOnly settings: SettingsRecordStore, appLock: AppLock,
                            deleter: any DeleteEverythingPerforming, clock: DayClock = .system,
                            costumeShuffler: CostumeShuffler? = nil,
                            sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.init(storage: SettingsRowOnly(record: settings), appLock: appLock, scheduler: nil, deleter: deleter,
                  mode: .viewerOnly, clock: clock, exportWriter: TemporaryExportFileWriter(),
                  costumeShuffler: costumeShuffler, textSaveDelay: Self.defaultTextSaveDelay, sleep: sleep)
    }

    private init(storage: any SettingsStorage, appLock: AppLock, scheduler: ReminderScheduler?,
                 deleter: any DeleteEverythingPerforming, mode: SettingsMode, clock: DayClock,
                 exportWriter: any ExportFileWriting, costumeShuffler: CostumeShuffler?, textSaveDelay: Duration,
                 sleep: @escaping @Sendable (Duration) async throws -> Void) {
        store = storage
        self.appLock = appLock
        self.scheduler = scheduler
        self.deleter = deleter
        self.mode = mode
        self.clock = clock
        self.exportWriter = exportWriter
        self.costumeShuffler = costumeShuffler
        self.textSaveDelay = textSaveDelay
        self.sleep = sleep
        biometry = Self.biometry(of: appLock)
    }

    private static func biometry(of lock: AppLock) -> BiometryKind? {
        if case .available(let kind) = lock.biometricAvailability() { return kind }
        return nil
    }

    // MARK: Content

    /// What to show, or nil until the store's first value arrives.
    public var content: SettingsContent? {
        guard let latest else { return nil }
        let log = effectiveLog(latest)
        let settings = log.settings
        let word = drafts.word ?? WordSelection(periodWord: settings.periodWord)
        return SettingsContent(
            mode: mode,
            today: clock.today(),
            lexicon: Lexicon(periodWord: settings.periodWord),
            word: word,
            wordRefused: word.outcome.isRefused,
            name: drafts.name ?? settings.name ?? "",
            pronouns: drafts.pronouns ?? settings.pronouns ?? "",
            themeId: settings.themeId,
            costumeLastPick: settings.costumeLastPick,
            trackers: log.trackers,
            reminders: settings.reminders,
            reminderTexts: Dictionary(uniqueKeysWithValues: ReminderKind.allCases.map { kind in
                (kind, drafts.reminderTexts[kind] ?? settings.reminders[kind].customText ?? "")
            }),
            reminderNotice: reminderNotice(for: settings.reminders),
            isPaused: log.pauses.contains(where: \.isOpen),
            appLock: SettingsAppLock(isEnabled: appLock.isEnabled, isBiometricsEnabled: appLock.isBiometricsEnabled,
                                     biometry: biometry),
            biometricsNotTurnedOn: biometricsNotTurnedOn,
            export: export,
            savedCounts: savedCounts,
            failedSection: failedSection
        )
    }

    private func reminderNotice(for reminders: ReminderSettings) -> ReminderPermissionNotice? {
        if let permissionNotice, !reminders.notificationsEnabled { return permissionNotice }
        if reminders.notificationsEnabled, authorization == .denied { return .offInSystemSettings }
        return nil
    }

    // MARK: Running

    /// Follows the store until the calling task is cancelled or the store's
    /// stream finishes (for example once delete everything closes it).
    public func run() async {
        for await value in store.observe() {
            latest = value
            prune(countingNewValue: true)
            syncDrafts()
        }
    }

    /// Reads the notification permission, without asking, and what biometrics
    /// the device offers. Call when the screen appears and when the app becomes
    /// active, since the user may have changed either in iOS Settings.
    public func refreshSystemState() async {
        biometry = Self.biometry(of: appLock)
        guard let scheduler else { return }
        let current = await scheduler.authorization()
        authorization = current
        if current == .allowed { permissionNotice = nil }
    }

    // MARK: You (Req 1.7, 1.8, 1.11, 7.2)

    /// A tap on one of the word picker's choices. It saves at once, and
    /// changes only the choice: the typed word stays for when "Your own word"
    /// is chosen again.
    ///
    /// The picker's two parts have one action each (step 25c, "'Your word'
    /// flips back"). With one action for the whole selection, a write from
    /// the own-word field as it closed, after a tap on "Bleed", carried the
    /// "Your own word" choice the field was made with, and moved the
    /// selection back.
    public func chooseWord(_ choice: WordChoice) {
        guard var selection = content?.word, selection.choice != choice else { return }
        selection.choice = choice
        drafts.word = selection
        edit(.word, immediately: true)
    }

    /// Typing in the "Your own word" field. It changes only the typed word,
    /// never the choice, and saves `textSaveDelay` after the last keystroke
    /// while "Your own word" is chosen. A reserved word is refused and nothing
    /// is written.
    public func editOwnWord(_ text: String) {
        guard var selection = content?.word, selection.ownWord != text else { return }
        selection.ownWord = text
        drafts.word = selection
        edit(.word, immediately: false)
    }

    /// The name field changed. Text past `OwnerDisplayText.maximumCharacters`
    /// is not taken. Saves `textSaveDelay` after the last keystroke, with
    /// spaces at either end trimmed.
    public func editName(_ typed: String) {
        let text = OwnerDisplayText.limited(typed)
        let changed = text != content?.name
        // Set even when unchanged, so a field that showed one character too
        // many shows the limited text again.
        drafts.name = text
        if changed { edit(.name, immediately: false) }
    }

    /// The pronouns field changed, with the same limit as the name.
    public func editPronouns(_ typed: String) {
        let text = OwnerDisplayText.limited(typed)
        let changed = text != content?.pronouns
        drafts.pronouns = text
        if changed { edit(.pronouns, immediately: false) }
    }

    /// Saves every unsaved text field now, then waits for every write to
    /// finish. The screen calls this when it closes or a field is submitted.
    public func flushText() async {
        for timer in textTimers.values { timer.cancel() }
        textTimers.removeAll()
        for field in TextField.allFields where unsaved.contains(field) {
            await save(field)
        }
        await writeChain?.value
    }

    // MARK: Theme (Req 7.3)

    /// Stores the chosen theme's `ThemeID.rawValue`, or the Shuffle value.
    /// Shuffle chosen with no pick stored gets its first pick in the same
    /// write.
    public func selectTheme(_ themeId: String) async {
        guard content?.themeId != themeId else { return }
        let pick = costumeShuffler.flatMap { shuffler in
            themeId == shuffler.shuffleValue && content?.costumeLastPick == nil ? shuffler.pick(nil) : nil
        }
        await perform(.theme, .theme(themeId, costumePick: pick)) { [store] in
            try await store.updateSettings { settings in
                settings.themeId = themeId
                if let pick, settings.costumeLastPick == nil { settings.costumeLastPick = pick }
            }
        }
    }

    // MARK: Trackers (Req 3.2, 3.3)

    /// Switches a built-in tracker on or off. Its data stays either way.
    public func setTracker(_ tracker: BuiltinTracker, enabled: Bool) async {
        guard content?.trackers.isEnabled(tracker) != enabled else { return }
        await perform(.trackers, .tracker(tracker, enabled)) { [store] in
            try await store.setTrackerEnabled(tracker, enabled: enabled)
        }
    }

    // MARK: Reminders (Req 10.1, 10.2, 10.4, 10.5, 10.6)

    /// The "Turn on reminders" switch. Turning it on asks for permission when
    /// iOS has not asked yet; if notifications are not allowed, the switch
    /// stays off and `content.reminderNotice` says why.
    public func setRemindersOn(_ on: Bool) async {
        guard let reminders = content?.reminders, reminders.notificationsEnabled != on else { return }
        permissionNotice = nil
        guard let scheduler else { return }
        await perform(.reminders, .notificationsEnabled(on)) { [scheduler] in
            if on {
                let outcome = try await scheduler.turnOnReminders()
                switch outcome {
                case .granted:
                    self.authorization = .allowed
                case .denied:
                    self.authorization = .denied
                    self.permissionNotice = .declined
                    throw PermissionNotGranted()
                case .previouslyDenied:
                    self.authorization = .denied
                    self.permissionNotice = .offInSystemSettings
                    throw PermissionNotGranted()
                }
            } else {
                try await scheduler.turnOffReminders()
            }
        }
    }

    /// One reminder's own switch.
    public func setReminder(_ kind: ReminderKind, isOn: Bool) async {
        guard content?.reminders[kind].isOn != isOn else { return }
        await perform(.reminders, .reminderOn(kind, isOn)) { [store] in
            try await store.updateSettings { $0.reminders[kind].isOn = isOn }
        }
    }

    /// One reminder's time of day (Req 10.5).
    public func setReminderTime(_ kind: ReminderKind, to time: TimeOfDay) async {
        guard content?.reminders[kind].time != time else { return }
        await perform(.reminders, .reminderTime(kind, time)) { [store] in
            try await store.updateSettings { $0.reminders[kind].time = time }
        }
    }

    /// How many days ahead "expected soon" fires, clamped to 1...5 (Req 10.5).
    public func setDaysAhead(_ days: Int) async {
        let range = ReminderSettings.daysAheadRange
        let clamped = min(max(days, range.lowerBound), range.upperBound)
        guard content?.reminders.daysAhead != clamped else { return }
        await perform(.reminders, .daysAhead(clamped)) { [store] in
            try await store.updateSettings { $0.reminders.daysAhead = clamped }
        }
    }

    /// A reminder's "Your own text" field changed. Saves `textSaveDelay` after
    /// the last keystroke, exactly as typed (Req 10.4).
    public func editReminderText(_ kind: ReminderKind, _ text: String) {
        guard text != content?.reminderText(kind) else { return }
        drafts.reminderTexts[kind] = text
        edit(.reminderText(kind), immediately: false)
    }

    // MARK: Predictions (Req 4.7)

    /// Pauses predictions from today, or resumes them today.
    public func setPaused(_ paused: Bool) async {
        guard let content, content.isPaused != paused else { return }
        let today = clock.today()
        if paused {
            await perform(.predictions, .pause(today)) { [store] in
                do {
                    try await store.startPause(on: today)
                } catch LogStoreError.pauseAlreadyOpen {
                    // Already paused: the screen was behind the store.
                }
            }
        } else {
            await perform(.predictions, .resume(today)) { [store] in
                do {
                    try await store.endPause(on: today)
                } catch LogStoreError.noOpenPause {
                    // Already resumed.
                }
            }
        }
    }

    // MARK: App lock (Req 9.4)

    /// The biometrics switch. Turning it on shows the system prompt once.
    public func setBiometrics(_ on: Bool) async {
        guard appLock.isBiometricsEnabled != on else { return }
        failedSection = nil
        biometricsNotTurnedOn = false
        do {
            if on {
                let reason = render(.lockBiometricReason, lexicon: Lexicon())
                let fallback = render(.lockBiometricFallback, lexicon: Lexicon())
                switch try await appLock.enableBiometrics(reason: reason, fallbackTitle: fallback) {
                case .succeeded:
                    savedCounts[.privacy, default: 0] += 1
                case .cancelled:
                    break
                case .failed, .unavailable, .notEnabled, .enrollmentChanged:
                    biometricsNotTurnedOn = true
                }
            } else {
                try appLock.disableBiometrics()
                savedCounts[.privacy, default: 0] += 1
            }
        } catch {
            failedSection = .privacy
        }
    }

    /// A passcode flow the screen presented finished: the passcode was set,
    /// changed or turned off.
    public func passcodeFlowFinished() {
        failedSection = nil
        biometricsNotTurnedOn = false
        savedCounts[.privacy, default: 0] += 1
    }

    // MARK: Export (Req 9.6)

    /// Reads the whole log, encodes it and writes the file. The screen offers
    /// the file with the share sheet and calls `finishExport()` when it closes.
    /// Returns nil, with `export == .failed`, when anything fails; nothing in
    /// the store changes either way.
    @discardableResult
    public func prepareExport(_ format: ExportFormat) async -> ExportFile? {
        if case .preparing = export { return nil }
        if case .ready(let earlier) = export { exportWriter.remove(earlier.url) }
        export = .preparing(format)
        do {
            let log = try await store.snapshot()
            let bundle = ExportBundle(log: log, appLockEnabled: appLock.isEnabled,
                                      biometricsEnabled: appLock.isBiometricsEnabled)
            let fileName = format.fileName(on: clock.today())
            let writer = exportWriter
            let url = try await Task.detached(priority: .userInitiated) {
                try writer.write(try format.data(for: bundle), fileName: fileName)
            }.value
            let file = ExportFile(url: url, format: format)
            export = .ready(file)
            return file
        } catch {
            export = .failed
            return nil
        }
    }

    /// The share sheet closed, whether the file was shared or not: deletes the
    /// temporary file.
    public func finishExport() {
        if case .ready(let file) = export { exportWriter.remove(file.url) }
        export = .idle
    }

    /// Hides "Couldn't export your data".
    public func dismissExportFailure() {
        if export == .failed { export = .idle }
    }

    // MARK: Delete everything (Req 9.7, 9.8)

    /// The delete needs the app passcode first.
    public var deleteNeedsPasscode: Bool { appLock.isEnabled }

    /// The user confirmed delete everything on the screen that says it cannot
    /// be undone. With the app lock on, `passcode` must be the app passcode.
    public func deleteEverything(passcode: String? = nil) async -> DeleteRequestOutcome {
        guard !isDeleting else { return .notDeleted }
        isDeleting = true
        defer { isDeleting = false }

        if appLock.isEnabled {
            guard let passcode else { return .passcodeNeeded }
            do {
                switch try await appLock.changePasscode(current: passcode, to: passcode) {
                case .accepted: break
                case .rejected(_, let retryAfter): return .passcodeRejected(retryAfter: retryAfter)
                case .tooSoon(let retryAfter): return .tooSoon(retryAfter: retryAfter)
                }
            } catch {
                return .notDeleted
            }
        }

        // Nothing more is written to a store that is about to close.
        for timer in textTimers.values { timer.cancel() }
        textTimers.removeAll()
        unsaved.removeAll()
        await writeChain?.value

        await scheduler?.removeAllReminders()
        do {
            try await deleter.deleteEverything()
        } catch {
            if let scheduler, let log = try? await store.snapshot() {
                await scheduler.reschedule(for: LogState(log: log, today: clock.today()))
            }
            return .notDeleted
        }
        await scheduler?.removeAllReminders()
        return .started
    }

    // MARK: Writes

    /// Shows `edit` at once, then runs `write` after any earlier writes.
    private func perform(_ section: SettingsSection, _ edit: Edit,
                         _ write: @escaping @MainActor () async throws -> Void) async {
        failedSection = nil
        let id = UUID()
        pending.append(PendingEdit(id: id, edit: edit))
        await serialized {
            do {
                try await write()
                if let index = self.pending.firstIndex(where: { $0.id == id }) {
                    self.pending[index].settled = true
                    self.prune(countingNewValue: false)
                }
                self.savedCounts[section, default: 0] += 1
            } catch is PermissionNotGranted {
                // The notice explains; nothing was written.
                self.pending.removeAll { $0.id == id }
            } catch {
                self.pending.removeAll { $0.id == id }
                self.failedSection = section
            }
        }
    }

    /// Runs `work` after every write started before it has finished, so the
    /// store sees writes in tap order. The write finishes even if the calling
    /// task is cancelled.
    private func serialized(_ work: @escaping @MainActor () async -> Void) async {
        let previous = writeChain
        let task = Task { @MainActor in
            await previous?.value
            await work()
        }
        writeChain = task
        await task.value
    }

    // MARK: Text fields

    private enum TextField: Hashable {
        case word, name, pronouns
        case reminderText(ReminderKind)

        static let allFields: [TextField] = [.word, .name, .pronouns] + ReminderKind.allCases.map { .reminderText($0) }

        var section: SettingsSection {
            switch self {
            case .word, .name, .pronouns: .you
            case .reminderText: .reminders
            }
        }
    }

    /// What the text fields hold, when the user has typed in them.
    private struct Drafts: Hashable {
        var word: WordSelection?
        var name: String?
        var pronouns: String?
        var reminderTexts: [ReminderKind: String] = [:]
    }

    private func edit(_ field: TextField, immediately: Bool) {
        if failedSection == field.section { failedSection = nil }
        edited.insert(field)
        unsaved.insert(field)
        textTimers.removeValue(forKey: field)?.cancel()
        let delay = immediately ? Duration.zero : textSaveDelay
        let sleep = self.sleep
        textTimers[field] = Task { [weak self] in
            if delay > .zero {
                do { try await sleep(delay) } catch { return }
            }
            guard !Task.isCancelled else { return }
            await self?.save(field)
        }
    }

    /// Writes one field's text, when it differs from what is stored. Does
    /// nothing for a field with nothing unsaved.
    private func save(_ field: TextField) async {
        guard unsaved.remove(field) != nil else { return }
        textTimers.removeValue(forKey: field)
        let stored = effectiveLog(latest ?? .empty).settings
        switch field {
        case .word:
            guard let selection = drafts.word else { return }
            switch selection.outcome {
            case .reserved:
                // Refused (Req 1.11): the stored word stays.
                wordRefusals += 1
                return
            case .notChosen:
                // Nothing typed yet: the stored word stays.
                return
            case .word(let word):
                guard word != stored.periodWord else { return }
                await perform(.you, .periodWord(word)) { [store] in
                    try await store.updateSettings { $0.periodWord = word }
                }
            }
        case .name:
            let value = Self.freeText(drafts.name ?? "")
            guard value != stored.name else { return }
            await perform(.you, .name(value)) { [store] in
                try await store.updateSettings { $0.name = value }
            }
        case .pronouns:
            let value = Self.freeText(drafts.pronouns ?? "")
            guard value != stored.pronouns else { return }
            await perform(.you, .pronouns(value)) { [store] in
                try await store.updateSettings { $0.pronouns = value }
            }
        case .reminderText(let kind):
            // Verbatim (Req 10.4). Blank means the discreet default.
            let typed = drafts.reminderTexts[kind] ?? ""
            let value: String? = typed.contains(where: { !$0.isWhitespace }) ? typed : nil
            guard value != stored.reminders[kind].customText else { return }
            await perform(.reminders, .reminderText(kind, value)) { [store] in
                try await store.updateSettings { $0.reminders[kind].customText = value }
            }
        }
    }

    /// Fields the user has not typed in follow the store.
    private func syncDrafts() {
        if !edited.contains(.word) { drafts.word = nil }
        if !edited.contains(.name) { drafts.name = nil }
        if !edited.contains(.pronouns) { drafts.pronouns = nil }
        for kind in ReminderKind.allCases where !edited.contains(.reminderText(kind)) {
            drafts.reminderTexts[kind] = nil
        }
    }

    /// Free text with surrounding whitespace removed, or nil when nothing is
    /// left, as onboarding stores it.
    private static func freeText(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    // MARK: Pending edits

    private enum EditTarget: Hashable {
        case periodWord, name, pronouns, theme, pause, notificationsEnabled, daysAhead
        case tracker(BuiltinTracker)
        case reminderOn(ReminderKind), reminderTime(ReminderKind), reminderText(ReminderKind)
    }

    private enum Edit: Hashable {
        case periodWord(String?)
        case name(String?)
        case pronouns(String?)
        /// A theme choice, and Shuffle's first pick when it makes one.
        case theme(String?, costumePick: String?)
        case tracker(BuiltinTracker, Bool)
        case notificationsEnabled(Bool)
        case reminderOn(ReminderKind, Bool)
        case reminderTime(ReminderKind, TimeOfDay)
        case reminderText(ReminderKind, String?)
        case daysAhead(Int)
        case pause(LocalDay)
        case resume(LocalDay)

        var target: EditTarget {
            switch self {
            case .periodWord: .periodWord
            case .name: .name
            case .pronouns: .pronouns
            case .theme: .theme
            case .tracker(let tracker, _): .tracker(tracker)
            case .notificationsEnabled: .notificationsEnabled
            case .reminderOn(let kind, _): .reminderOn(kind)
            case .reminderTime(let kind, _): .reminderTime(kind)
            case .reminderText(let kind, _): .reminderText(kind)
            case .daysAhead: .daysAhead
            case .pause, .resume: .pause
            }
        }

        func apply(to log: inout RawLog) {
            switch self {
            case .periodWord(let word): log.settings.periodWord = word
            case .name(let name): log.settings.name = name
            case .pronouns(let pronouns): log.settings.pronouns = pronouns
            case .theme(let theme, let pick):
                log.settings.themeId = theme
                if let pick, log.settings.costumeLastPick == nil { log.settings.costumeLastPick = pick }
            case .tracker(let tracker, let enabled):
                if enabled { log.trackers.enabled.insert(tracker) } else { log.trackers.enabled.remove(tracker) }
            case .notificationsEnabled(let on): log.settings.reminders.notificationsEnabled = on
            case .reminderOn(let kind, let on): log.settings.reminders[kind].isOn = on
            case .reminderTime(let kind, let time): log.settings.reminders[kind].time = time
            case .reminderText(let kind, let text): log.settings.reminders[kind].customText = text
            case .daysAhead(let days): log.settings.reminders.daysAhead = days
            case .pause(let day):
                if !log.pauses.contains(where: \.isOpen) { log.pauses.append(PauseSpan(from: day)) }
            case .resume(let day):
                if let index = log.pauses.firstIndex(where: \.isOpen) { log.pauses[index].to = day }
            }
        }

        func isReflected(in log: RawLog) -> Bool {
            switch self {
            case .pause: return log.pauses.contains(where: \.isOpen)
            case .resume: return !log.pauses.contains(where: \.isOpen)
            default:
                var applied = log
                apply(to: &applied)
                return applied == log
            }
        }
    }

    /// An edit laid over the store's value. `settled` once its write has
    /// returned; it is dropped when a store value has it.
    private struct PendingEdit {
        let id: UUID
        let edit: Edit
        var settled = false
        var staleValues = 0
    }

    private func effectiveLog(_ log: RawLog) -> RawLog {
        guard !pending.isEmpty else { return log }
        var log = log
        for edit in pending { edit.edit.apply(to: &log) }
        return log
    }

    /// Drops settled edits that the store's latest value already has. An edit
    /// waits for every earlier edit to the same thing, so a store value from
    /// before an earlier write never removes a later one. One that a few new
    /// values have not had is dropped anyway, so the store always wins in the
    /// end.
    private func prune(countingNewValue: Bool) {
        guard let latest, !pending.isEmpty else { return }
        var waiting: Set<EditTarget> = []
        var kept: [PendingEdit] = []
        for var edit in pending {
            if edit.settled, !waiting.contains(edit.edit.target) {
                if edit.edit.isReflected(in: latest) { continue }
                if countingNewValue {
                    edit.staleValues += 1
                    if edit.staleValues > Self.staleValueLimit { continue }
                }
            }
            waiting.insert(edit.edit.target)
            kept.append(edit)
        }
        if countingNewValue || kept.count != pending.count { pending = kept }
    }
}

/// Thrown inside a reminders write when notifications are not allowed, so the
/// switch goes back to off without "Couldn't save".
private struct PermissionNotGranted: Error {}

// MARK: - Where Settings reads and writes

/// What Settings needs from storage: the `LogStore` in tracker mode, and in
/// viewer-only mode the `settings` row alone.
protocol SettingsStorage: Sendable {
    func observe() -> AsyncStream<RawLog>
    func snapshot() async throws -> RawLog
    func updateSettings(_ change: @escaping @Sendable (inout StoredSettings) throws -> Void) async throws
    func setTrackerEnabled(_ id: TrackerID, enabled: Bool) async throws
    func startPause(on day: LocalDay) async throws
    func endPause(on day: LocalDay) async throws
}

private struct LogStoreSettings: SettingsStorage {
    let base: any LogStore

    func observe() -> AsyncStream<RawLog> { base.observe() }
    func snapshot() async throws -> RawLog { try await base.snapshot() }
    func updateSettings(_ change: @escaping @Sendable (inout StoredSettings) throws -> Void) async throws {
        try await base.updateSettings(change)
    }
    func setTrackerEnabled(_ id: TrackerID, enabled: Bool) async throws {
        try await base.setTrackerEnabled(id, enabled: enabled)
    }
    func startPause(on day: LocalDay) async throws { try await base.startPause(on: day) }
    func endPause(on day: LocalDay) async throws { try await base.endPause(on: day) }
}

/// Viewer-only mode: a `RawLog` that holds the stored settings and nothing
/// else. The writes only a log has are refused; the screen offers none.
private struct SettingsRowOnly: SettingsStorage {
    struct NoLog: Error {}

    let record: SettingsRecordStore

    func observe() -> AsyncStream<RawLog> {
        let settings = record.observe()
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let task = Task {
                for await value in settings { continuation.yield(RawLog(settings: value)) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func snapshot() async throws -> RawLog { RawLog(settings: try await record.snapshot()) }
    func updateSettings(_ change: @escaping @Sendable (inout StoredSettings) throws -> Void) async throws {
        try await record.update(change)
    }
    func setTrackerEnabled(_ id: TrackerID, enabled: Bool) async throws { throw NoLog() }
    func startPause(on day: LocalDay) async throws { throw NoLog() }
    func endPause(on day: LocalDay) async throws { throw NoLog() }
}

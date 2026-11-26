import CycleCore
import CycleFeatures
import CycleStore
import Foundation

/// Settings' strings: catalogue copy filled with the user's word (Req 7.2),
/// tracker and reminder names, section titles, and times in the user's
/// locale. Every sentence comes from `Copy`.
struct SettingsText {
    let lexicon: Lexicon
    let locale: Locale

    func callAsFunction(_ copy: Copy, _ values: [CopyArgument: String] = [:]) -> String {
        render(copy, lexicon: lexicon, values: values)
    }

    func section(_ section: SettingsSection) -> String {
        switch section {
        case .you: self(.settingsSectionYou)
        case .theme: self(.settingsThemeRow)
        case .trackers: self(.settingsTrackersRow)
        case .reminders: self(.settingsRemindersRow)
        case .predictions: self(.settingsSectionPredictions)
        case .privacy: self(.settingsSectionPrivacy)
        case .data: self(.settingsSectionData)
        }
    }

    /// The daily entry's card names: "{Bleed} flow", "Pain", …
    func tracker(_ tracker: BuiltinTracker) -> String {
        switch tracker {
        case .flow: self(.trackerFlow)
        case .pain: self(.trackerPain)
        case .symptoms: self(.trackerSymptoms)
        case .mood: self(.trackerMood)
        case .energy: self(.trackerEnergy)
        case .sleep: self(.trackerSleep)
        case .physicalActivity: self(.trackerPhysicalActivity)
        case .discharge: self(.trackerDischarge)
        case .digestion: self(.trackerDigestion)
        case .sexDrive: self(.trackerSexDrive)
        case .sexualActivity: self(.trackerSexualActivity)
        case .pregnancyTest: self(.trackerPregnancyTest)
        case .medication: self(.trackerMedication)
        case .notes: self(.trackerNotes)
        }
    }

    /// The line under a tracker's switch, or nil: the pregnancy test says it
    /// is never shared (Req 7.5).
    func trackerNote(_ tracker: BuiltinTracker) -> String? {
        tracker == .pregnancyTest ? self(.pregnancyTestNeverShared) : nil
    }

    func reminder(_ kind: ReminderKind) -> String {
        switch kind {
        case .expectedSoon: self(.settingsReminderExpectedSoon)
        case .dailyLog: self(.settingsReminderDailyLog)
        case .medication: self(.settingsReminderMedication)
        }
    }

    /// "8 of 10 on".
    func trackerCount(_ count: Int) -> String {
        self(.settingsTrackersCount, [.count: number(count), .total: number(BuiltinTracker.allCases.count)])
    }

    /// "1 day", "3 days".
    func days(_ count: Int) -> String {
        count == 1 ? self(.commonOneDay) : self(.commonDays, [.count: number(count)])
    }

    func number(_ value: Int) -> String {
        value.formatted(.number.locale(locale))
    }

    /// "09:00" or "9:00 AM", as the user's locale writes times.
    func time(_ time: TimeOfDay) -> String {
        let date = SettingsTime.date(for: time)
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = SettingsTime.calendar
        formatter.timeZone = SettingsTime.calendar.timeZone
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    /// The biometrics switch: "Unlock with Face ID", or the generic label
    /// when the device offers nothing right now.
    func biometricsSwitch(_ kind: BiometryKind?) -> String {
        guard let kind else { return self(.settingsAppLockBiometrics) }
        return LockText.unlock(with: kind)
    }
}

/// `TimeOfDay` and `Date` for the time picker. Any fixed day works, because
/// only the hour and minute are read back, in the same calendar.
enum SettingsTime {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return calendar
    }()

    static func date(for time: TimeOfDay) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: time.hour, minute: time.minute))
            ?? Date(timeIntervalSince1970: 0)
    }

    static func time(from date: Date) -> TimeOfDay {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return TimeOfDay(hour: parts.hour ?? 0, minute: parts.minute ?? 0)
    }
}

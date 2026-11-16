// Unit tests for discreetReminderText and planReminders (task 3.3; Req 10.1 to 10.6).
// The property tests for discreet text and reminder planning (design Properties 16
// and 17) are tasks 3.4 and 3.5.
import Foundation
import XCTest
@testable import CycleCore

final class ReminderTests: XCTestCase {
    private let london = TimeZone(identifier: "Europe/London")!
    /// The predicted range used by most tests: 1 to 5 December 2026.
    private let rangeStart = LocalDayCalendar.day(year: 2026, month: 12, day: 1)
    /// 20 November 2026, 12:00 in London.
    private var now: Date { moment(2026, 11, 20, 12, 0, in: london) }

    // MARK: - Switches (Req 10.1, 10.2)

    func testNothingIsPlannedUntilRemindersAreTurnedOn() {
        let defaults = ReminderSettings()
        XCTAssertFalse(defaults.notificationsEnabled)
        XCTAssertTrue(ReminderKind.allCases.allSatisfy { !defaults[$0].isOn })
        XCTAssertEqual(plan(defaults), [])

        var kindsOnly = allOn()
        kindsOnly.notificationsEnabled = false
        XCTAssertEqual(plan(kindsOnly), [])

        var masterOnly = ReminderSettings()
        masterOnly.notificationsEnabled = true
        XCTAssertEqual(plan(masterOnly), [])
    }

    func testEachKindIsSwitchableOnItsOwn() {
        let kinds = ReminderKind.allCases
        for mask in 0..<(1 << kinds.count) {
            var settings = ReminderSettings(notificationsEnabled: true)
            let chosen = kinds.enumerated().filter { mask & (1 << $0.offset) != 0 }.map(\.element)
            for kind in chosen { settings[kind].isOn = true }
            XCTAssertEqual(plan(settings).map(\.kind), chosen, "mask \(mask)")
        }
    }

    // MARK: - Pause (Req 10.6)

    func testPauseLeavesOutOnlyExpectedSoon() {
        XCTAssertEqual(plan(allOn(), paused: false).map(\.kind), [.expectedSoon, .dailyLog, .medication])
        XCTAssertEqual(plan(allOn(), paused: true).map(\.kind), [.dailyLog, .medication])
        XCTAssertEqual(plan(allOn(), prediction: .none(reason: .paused), paused: true).map(\.kind),
                       [.dailyLog, .medication])
    }

    // MARK: - Times and days ahead (Req 10.5)

    func testDailyRemindersRepeatAtTheirOwnTime() throws {
        var settings = allOn()
        settings.dailyLog.time = TimeOfDay(hour: 20, minute: 30)
        settings.medication.time = TimeOfDay(hour: 7, minute: 5)
        let requests = Dictionary(uniqueKeysWithValues: plan(settings).map { ($0.kind, $0) })

        let daily = try XCTUnwrap(requests[.dailyLog])
        XCTAssertEqual(daily.schedule, .daily(at: TimeOfDay(hour: 20, minute: 30)))
        XCTAssertTrue(daily.repeats)
        XCTAssertEqual(daily.identifier, "reminder.dailyLog")
        XCTAssertEqual(daily.dateComponents.hour, 20)
        XCTAssertEqual(daily.dateComponents.minute, 30)
        XCTAssertNil(daily.dateComponents.year)
        XCTAssertNil(daily.dateComponents.day)

        let medication = try XCTUnwrap(requests[.medication])
        XCTAssertEqual(medication.schedule, .daily(at: TimeOfDay(hour: 7, minute: 5)))
        XCTAssertTrue(medication.repeats)
        XCTAssertEqual(medication.identifier, "reminder.medication")
    }

    func testExpectedSoonFiresKDaysBeforeTheRangeWithKClampedToOneToFive() throws {
        for (chosen, used) in [(-3, 1), (0, 1), (1, 1), (3, 3), (5, 5), (6, 5)] {
            var settings = allOn()
            settings.daysAhead = chosen
            settings.expectedSoon.time = TimeOfDay(hour: 8, minute: 15)
            let request = plan(settings).first { $0.kind == .expectedSoon }
            XCTAssertEqual(request?.schedule, .once(on: rangeStart - used, at: TimeOfDay(hour: 8, minute: 15)),
                           "daysAhead \(chosen)")
            XCTAssertEqual(request?.repeats, false)
        }

        var settings = allOn()
        settings.daysAhead = 2
        let request = try XCTUnwrap(plan(settings).first { $0.kind == .expectedSoon })
        XCTAssertEqual(request.identifier, "reminder.expectedSoon")
        let components = request.dateComponents
        XCTAssertEqual([components.year, components.month, components.day, components.hour, components.minute],
                       [2026, 11, 29, 9, 0])
        XCTAssertEqual(components.calendar?.identifier, .gregorian)
        XCTAssertNil(components.timeZone)
    }

    func testExpectedSoonNeedsAnEstimateWhoseFireMomentIsStillAhead() {
        let today = LocalDayCalendar.day(year: 2026, month: 11, day: 20)
        func plansExpectedSoon(_ prediction: PredictionState, time: TimeOfDay = TimeOfDay(hour: 9), daysAhead: Int = 2) -> Bool {
            var settings = allOn()
            settings.daysAhead = daysAhead
            settings.expectedSoon.time = time
            return plan(settings, prediction: prediction).contains { $0.kind == .expectedSoon }
        }

        XCTAssertFalse(plansExpectedSoon(.none(reason: .noUserBleedYet)))
        XCTAssertFalse(plansExpectedSoon(.later(range: (today - 10)...(today - 6), recentLengths: 26...30)))
        XCTAssertFalse(plansExpectedSoon(.later(range: (today - 10)...(today - 6), recentLengths: nil)))
        // Early and irregular estimates plan the reminder like any other estimate.
        XCTAssertTrue(plansExpectedSoon(.estimate(range: rangeStart...(rangeStart + 8), early: true, irregular: true)))

        // Range starts tomorrow and k is 2: the fire day was yesterday, so nothing is sent late.
        XCTAssertFalse(plansExpectedSoon(estimate(from: today + 1)))
        // Fire day is today (now is 12:00): only a later time of day is still ahead.
        XCTAssertTrue(plansExpectedSoon(estimate(from: today + 2), time: TimeOfDay(hour: 12, minute: 1)))
        XCTAssertFalse(plansExpectedSoon(estimate(from: today + 2), time: TimeOfDay(hour: 12, minute: 0)))
        XCTAssertFalse(plansExpectedSoon(estimate(from: today + 2), time: TimeOfDay(hour: 9)))
        // Daily reminders do not depend on the prediction.
        XCTAssertEqual(plan(allOn(), prediction: .none(reason: .noUserBleedYet)).map(\.kind), [.dailyLog, .medication])
    }

    func testTheTimeZoneDecidesTodayAndTheWallClock() {
        let losAngeles = TimeZone(identifier: "America/Los_Angeles")!
        let tokyo = TimeZone(identifier: "Asia/Tokyo")!
        // 20 Nov 23:30 in Los Angeles is 21 Nov 16:30 in Tokyo.
        let instant = moment(2026, 11, 20, 23, 30, in: losAngeles)
        let fireDay = LocalDayCalendar.day(year: 2026, month: 11, day: 21)
        var settings = allOn()
        settings.daysAhead = 1
        let prediction = estimate(from: fireDay + 1)    // fires 21 Nov at 09:00

        func kinds(in timeZone: TimeZone) -> [ReminderKind] {
            planReminders(settings: settings, state: state(prediction), paused: false,
                          now: instant, timeZone: timeZone, userWord: nil).map(\.kind)
        }
        XCTAssertEqual(kinds(in: losAngeles), [.expectedSoon, .dailyLog, .medication])
        XCTAssertEqual(kinds(in: tokyo), [.dailyLog, .medication])
    }

    func testTimeOfDayIsClampedWhenBuiltOrDecoded() throws {
        XCTAssertEqual(TimeOfDay(hour: 25, minute: -1), TimeOfDay(hour: 23, minute: 0))
        let decoded = try JSONDecoder().decode(TimeOfDay.self, from: Data(#"{"hour":30,"minute":70}"#.utf8))
        XCTAssertEqual(decoded, TimeOfDay(hour: 23, minute: 59))

        let settings = allOn()
        let roundTripped = try JSONDecoder().decode(ReminderSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(roundTripped, settings)
    }

    // MARK: - Text (Req 10.3, 10.4)

    func testUserTextIsUsedVerbatim() {
        var settings = allOn()
        settings.medication.customText = "  Take the green one 💊 "
        // The user may write anything, including words the default avoids.
        settings.expectedSoon.customText = "Period soon!"
        settings.dailyLog.customText = "   "
        let bodies = Dictionary(uniqueKeysWithValues: plan(settings, userWord: "visitor").map { ($0.kind, $0.body) })

        XCTAssertEqual(bodies[.medication], "  Take the green one 💊 ")
        XCTAssertEqual(bodies[.expectedSoon], "Period soon!")
        // Whitespace-only text counts as not written.
        XCTAssertEqual(bodies[.dailyLog], discreetReminderText(for: .dailyLog, userWord: "visitor"))

        settings.dailyLog.customText = ""
        XCTAssertEqual(plan(settings).first { $0.kind == .dailyLog }?.body, "Time for a check-in")
    }

    func testPlannedDefaultTextAvoidsTheUserWord() {
        let bodies = plan(allOn(), userWord: "check").map(\.body)
        XCTAssertEqual(bodies, ["Heads up for the next few days", "A quick nudge", "Time for your reminder"])
    }

    func testDiscreetTextAvoidsBannedWordsAndTheUserWord() {
        let words: [String?] = [nil, "", "   ", "e", "cyc", "time", "check", "TIME", " Check ", "a", "nudge",
                                "bleed", "Period", "CYCLE", "visitor", "aunt flo", "quick check-in", "🔔",
                                "Heads up for the next few days, friend"]
        for kind in ReminderKind.allCases {
            for word in words {
                let text = discreetReminderText(for: kind, userWord: word).lowercased()
                for banned in ["period", "bleed", "cycle"] {
                    XCTAssertFalse(text.contains(banned), "\(kind) with \(word ?? "nil"): \(text)")
                }
                guard let trimmed = word?.trimmingCharacters(in: .whitespaces).lowercased(), !trimmed.isEmpty else { continue }
                XCTAssertFalse(text.contains(trimmed), "\(kind) with \(trimmed): \(text)")
                XCTAssertFalse(trimmed.contains(text), "\(kind) with \(trimmed): \(text)")
            }
        }

        XCTAssertEqual(discreetReminderText(for: .expectedSoon, userWord: nil), "Heads up for the next few days")
        XCTAssertEqual(discreetReminderText(for: .dailyLog, userWord: nil), "Time for a check-in")
        XCTAssertEqual(discreetReminderText(for: .medication, userWord: nil), "Time for your reminder")
        XCTAssertEqual(discreetReminderText(for: .dailyLog, userWord: "cyc"), "Time for a check-in")
        XCTAssertEqual(discreetReminderText(for: .dailyLog, userWord: "TIME"), "A moment to check in")
        XCTAssertEqual(discreetReminderText(for: .medication, userWord: "time"), "Your scheduled reminder")
        XCTAssertEqual(discreetReminderText(for: .dailyLog, userWord: " Check "), "A quick nudge")
        // A candidate the word contains is skipped too.
        XCTAssertEqual(discreetReminderText(for: .expectedSoon, userWord: "Heads up for the next few days, friend"),
                       "A quick heads-up")
    }

    func testSymbolOnlyFallback() {
        // Every written candidate contains an "e".
        for kind in ReminderKind.allCases {
            XCTAssertEqual(discreetReminderText(for: kind, userWord: "e"), "🔔")
            XCTAssertEqual(discreetReminderText(for: kind, userWord: "E"), "🔔")
        }

        // A word that contains every written candidate and the first symbol leaves the second.
        let allWritten = (reminderTextCandidates.values.flatMap { $0 } + reminderSharedCandidates).joined(separator: " ")
        XCTAssertEqual(discreetReminderText(for: .dailyLog, userWord: allWritten + " 🔔"), "✦")

        // A word that contains every candidate still gets a symbol that does not contain it.
        let everything = allWritten + reminderSymbolCandidates.joined()
        for kind in ReminderKind.allCases {
            let text = discreetReminderText(for: kind, userWord: everything)
            XCTAssertTrue(reminderSymbolCandidates.contains(text))
            XCTAssertFalse(text.lowercased().contains(everything.lowercased()))
        }
    }

    func testEveryCandidateIsDiscreetOnItsOwn() {
        let all = reminderTextCandidates.values.flatMap { $0 } + reminderSharedCandidates + reminderSymbolCandidates
        XCTAssertEqual(Set(reminderTextCandidates.keys), Set(ReminderKind.allCases))
        for candidate in all {
            XCTAssertFalse(candidate.isEmpty)
            let text = candidate.lowercased()
            for banned in reminderBannedWords + ["streak", "miss", "forget", "late", "overdue"] {
                XCTAssertFalse(text.contains(banned), "\(candidate) contains \(banned)")
            }
        }
        XCTAssertTrue(reminderSymbolCandidates.allSatisfy { $0.count == 1 && !$0.contains(where: \.isLetter) })
    }

    // MARK: - Helpers

    /// Master switch and every kind on, other settings at their defaults.
    private func allOn() -> ReminderSettings {
        var settings = ReminderSettings(notificationsEnabled: true)
        for kind in ReminderKind.allCases { settings[kind].isOn = true }
        return settings
    }

    private func estimate(from start: LocalDay) -> PredictionState {
        .estimate(range: start...(start + 4), early: false, irregular: false)
    }

    private func plan(_ settings: ReminderSettings, prediction: PredictionState? = nil,
                      paused: Bool = false, userWord: String? = nil) -> [ReminderRequest] {
        planReminders(settings: settings, state: state(prediction ?? estimate(from: rangeStart)),
                      paused: paused, now: now, timeZone: london, userWord: userWord)
    }

    private func state(_ prediction: PredictionState) -> CycleState {
        CycleState(cycles: [], currentCycleDay: nil, prediction: prediction, marks: [:], stats: nil)
    }

    private func moment(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int,
                        in timeZone: TimeZone) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }
}

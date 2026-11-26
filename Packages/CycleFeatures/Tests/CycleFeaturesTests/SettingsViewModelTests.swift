import CycleCore
import CycleFeatures
import CycleStore
import Foundation
import Observation
import XCTest

// SettingsViewModel and DeleteProgressViewModel (task 8.10; Req 1.7, 1.8, 1.11,
// 3.2, 3.3, 4.7, 7.2, 9.4, 9.6 to 9.10, 10.1, 10.2, 10.4, 10.5). Against a real
// encrypted GRDBLogStore, the in-memory notification center and an AppLock on
// in-memory secrets.
@MainActor
final class SettingsViewModelTests: XCTestCase {
    // MARK: You

    func testAReservedWordIsRefusedAndNothingIsWritten() async throws {
        let h = try SettingsHarness(self)
        try await h.base.updateSettings { $0.periodWord = "period" }
        try await h.start()

        h.model.chooseWord(.own)
        h.model.editOwnWord("  Cycle ")
        XCTAssertEqual(h.model.content?.wordRefused, true)
        await h.model.flushText()

        let value1 = try await h.base.snapshot()
        XCTAssertEqual(value1.settings.periodWord, "period")
        XCTAssertEqual(h.model.wordRefusals, 1)
        XCTAssertEqual(h.model.content?.savedCount(.you), 0)
        XCTAssertNil(h.model.content?.failedSection)
        // The screen keeps showing what was typed, and the word in use is unchanged.
        XCTAssertEqual(h.model.content?.word.ownWord, "  Cycle ")
        XCTAssertEqual(h.model.content?.lexicon.word, "period")
    }

    func testTheWordNameAndPronounsSave() async throws {
        let h = try SettingsHarness(self)
        try await h.start()
        XCTAssertEqual(h.model.content?.word, WordSelection(choice: .bleed))

        // A fixed choice saves at once.
        h.model.chooseWord(.period)
        await h.model.flushText()
        let value2 = try await h.base.snapshot()
        XCTAssertEqual(value2.settings.periodWord, "period")

        // A typed word is stored trimmed, and every label follows it (Req 7.2).
        h.model.chooseWord(.own)
        h.model.editOwnWord(" visitor ")
        h.model.editName("  Morgan ")
        h.model.editPronouns("they/them")
        await h.model.flushText()
        let settings = try await h.base.snapshot().settings
        XCTAssertEqual(settings.periodWord, "visitor")
        XCTAssertEqual(settings.name, "Morgan")
        XCTAssertEqual(settings.pronouns, "they/them")
        try await waitUntil("the new word") { h.model.content?.lexicon.word == "visitor" }
        XCTAssertEqual(h.model.content?.savedCount(.you), 4)

        // "Your own word" with nothing typed keeps the stored word; an empty name is nil.
        h.model.editOwnWord("")
        h.model.editName("   ")
        await h.model.flushText()
        let cleared = try await h.base.snapshot().settings
        XCTAssertEqual(cleared.periodWord, "visitor")
        XCTAssertNil(cleared.name)
    }

    func testTypedTextSavesAfterTheDelayAndNotBefore() async throws {
        let h = try SettingsHarness(self)
        try await h.start()

        h.model.editName("Al")
        h.model.editName("Alex")
        try await waitUntil("a timer") { h.timer.waitingCount == 1 }
        XCTAssertEqual(h.timer.requested.last, SettingsHarness.textDelay)
        let value3 = try await h.base.snapshot()
        XCTAssertNil(value3.settings.name)
        // The field shows what was typed at once.
        XCTAssertEqual(h.model.content?.name, "Alex")

        h.timer.fire()
        try await waitUntil("the saved name") { h.model.content?.savedCount(.you) == 1 }
        let value4 = try await h.base.snapshot()
        XCTAssertEqual(value4.settings.name, "Alex")
    }

    /// "Your own word", then "Bleed", one tap each: Bleed sticks on the first
    /// tap, even when the own-word field writes its text again as it closes
    /// (step 25c).
    func testOwnWordThenBleedSticksOnTheFirstTap() async throws {
        let h = try SettingsHarness(self)
        try await h.start()
        XCTAssertEqual(h.model.content?.word.choice, .bleed)

        h.model.chooseWord(.own)
        XCTAssertEqual(h.model.content?.word.choice, .own)
        h.model.chooseWord(.bleed)
        XCTAssertEqual(h.model.content?.word.choice, .bleed)
        // The field leaving the screen writes what it holds.
        h.model.editOwnWord("")
        XCTAssertEqual(h.model.content?.word.choice, .bleed)
        await h.model.flushText()
        XCTAssertEqual(h.model.content?.word.choice, .bleed)
        let stored = try await h.base.snapshot().settings.periodWord
        XCTAssertEqual(stored, "bleed")

        // The same with a word typed: Bleed saves at once and the typed word
        // stays for "Your own word".
        h.model.chooseWord(.own)
        h.model.editOwnWord("visitor")
        h.model.chooseWord(.bleed)
        h.model.editOwnWord("visitor")
        await h.model.flushText()
        XCTAssertEqual(h.model.content?.word, WordSelection(choice: .bleed, ownWord: "visitor"))
        let afterTyping = try await h.base.snapshot().settings.periodWord
        XCTAssertEqual(afterTyping, "bleed")

        // And after a stored own word: Bleed replaces it on the first tap.
        h.model.chooseWord(.own)
        await h.model.flushText()
        let own = try await h.base.snapshot().settings.periodWord
        XCTAssertEqual(own, "visitor")
        h.model.chooseWord(.bleed)
        h.model.editOwnWord("visitor")
        await h.model.flushText()
        let back = try await h.base.snapshot().settings.periodWord
        XCTAssertEqual(back, "bleed")
        XCTAssertEqual(h.model.content?.word.choice, .bleed)
    }

    /// The name and pronouns take at most 40 characters each; spaces at
    /// either end are trimmed when stored (step 25c).
    func testTheNameAndPronounsStopAtFortyCharacters() async throws {
        let h = try SettingsHarness(self)
        try await h.start()
        let forty = String(repeating: "a", count: OwnerDisplayText.maximumCharacters)
        XCTAssertEqual(OwnerDisplayText.maximumCharacters, 40)

        h.model.editName(forty + "b")
        XCTAssertEqual(h.model.content?.name, forty)
        h.model.editPronouns("they/them" + String(repeating: "x", count: 40))
        XCTAssertEqual(h.model.content?.pronouns.count, 40)
        XCTAssertEqual(h.model.content?.pronouns.hasPrefix("they/them"), true)

        // A keystroke past the limit changes nothing and starts no new save.
        await h.model.flushText()
        let saves = h.model.content?.savedCount(.you)
        h.model.editName(forty + "c")
        XCTAssertEqual(h.model.content?.name, forty)
        await h.model.flushText()
        XCTAssertEqual(h.model.content?.savedCount(.you), saves)

        h.model.editName("  Morgan  ")
        h.model.editPronouns(" she/her ")
        await h.model.flushText()
        let settings = try await h.base.snapshot().settings
        XCTAssertEqual(settings.name, "Morgan")
        XCTAssertEqual(settings.pronouns, "she/her")
    }

    // MARK: Theme

    func testTheThemeIsSaved() async throws {
        let h = try SettingsHarness(self)
        try await h.start()
        XCTAssertNil(h.model.content?.themeId)

        await h.model.selectTheme("lagoon")

        // Shown at once, before the store's next value.
        XCTAssertEqual(h.model.content?.themeId, "lagoon")
        let value5 = try await h.base.snapshot()
        XCTAssertEqual(value5.settings.themeId, "lagoon")
        XCTAssertEqual(h.model.content?.savedCount(.theme), 1)
    }

    func testChoosingShuffleWithNoPickYetMakesOneAtOnce() async throws {
        let h = try SettingsHarness(self)
        try await h.start()
        XCTAssertNil(h.model.content?.costumeLastPick)

        await h.model.selectTheme("costumeShuffle")

        XCTAssertEqual(h.model.content?.themeId, "costumeShuffle")
        XCTAssertEqual(h.model.content?.costumeLastPick, "costumeElevator", "shown with its pick, never without")
        let stored = try await h.base.snapshot().settings
        XCTAssertEqual(stored.themeId, "costumeShuffle")
        XCTAssertEqual(stored.costumeLastPick, "costumeElevator")
        XCTAssertEqual(h.model.content?.savedCount(.theme), 1)
    }

    func testChoosingShuffleKeepsAnEarlierPick() async throws {
        let h = try SettingsHarness(self)
        try await h.base.updateSettings { $0.costumeLastPick = "costumeSlasher" }
        try await h.start()

        await h.model.selectTheme("costumeShuffle")

        XCTAssertEqual(h.model.content?.costumeLastPick, "costumeSlasher")
        let stored = try await h.base.snapshot().settings
        XCTAssertEqual(stored.themeId, "costumeShuffle")
        XCTAssertEqual(stored.costumeLastPick, "costumeSlasher")
    }

    /// The Costume row (phase 6): Costume from another theme is Shuffle, then
    /// a variant, then Shuffle again. Shuffle's pick is made once and never
    /// re-made in Settings, so going back to Shuffle shows that pick until the
    /// next cold launch picks another.
    func testTheCostumeRowSwitchesBetweenShuffleAndAVariantWithOnePick() async throws {
        let h = try SettingsHarness(self)
        try await h.start()

        await h.model.selectTheme("costumeShuffle")
        await h.model.selectTheme("costumeSlasher")
        await h.model.selectTheme("costumeShuffle")

        XCTAssertEqual(h.model.content?.themeId, "costumeShuffle")
        XCTAssertEqual(h.model.content?.costumeLastPick, "costumeElevator")
        let stored = try await h.base.snapshot().settings
        XCTAssertEqual(stored.themeId, "costumeShuffle")
        XCTAssertEqual(stored.costumeLastPick, "costumeElevator")
        XCTAssertEqual(h.model.content?.savedCount(.theme), 3)
    }

    func testChoosingAnotherThemeLeavesThePickAlone() async throws {
        let h = try SettingsHarness(self)
        try await h.start()
        await h.model.selectTheme("costumeVampire")
        await h.model.selectTheme("moss")

        let stored = try await h.base.snapshot().settings
        XCTAssertEqual(stored.themeId, "moss")
        XCTAssertNil(stored.costumeLastPick)
    }

    // MARK: Trackers

    func testSwitchingATrackerOffHidesItAndKeepsItsData() async throws {
        let h = try SettingsHarness(self)
        let day = SettingsHarness.today - 3
        try await h.base.setTracker(.pain, day: day, value: .pain(.mild))
        try await h.start()
        // 9 of 14: every tracker but sex drive, sexual activity, digestion and
        // stool, physical activity and the pregnancy test (Req 3.8).
        XCTAssertEqual(h.model.content?.enabledTrackerCount, 9)
        XCTAssertEqual(h.model.content?.trackers.isEnabled(.sexDrive), false)

        await h.model.setTracker(.pain, enabled: false)
        await h.model.setTracker(.sexDrive, enabled: true)

        XCTAssertEqual(h.model.content?.trackers.isEnabled(.pain), false)
        let log = try await h.base.snapshot()
        XCTAssertFalse(log.trackers.isEnabled(.pain))
        XCTAssertTrue(log.trackers.isEnabled(.sexDrive))
        XCTAssertEqual(log.days[day]?.pain, .mild, "switching a tracker off keeps its data (Req 3.3)")
        XCTAssertEqual(h.model.content?.savedCount(.trackers), 2)

        await h.model.setTracker(.pain, enabled: true)
        let value6 = try await h.base.snapshot()
        XCTAssertEqual(value6.days[day]?.pain, .mild)
    }

    func testAFailedWriteSaysSoAndGoesBackToWhatIsStored() async throws {
        let h = try SettingsHarness(self)
        try await h.start()
        h.store.failWrites = true

        await h.model.setTracker(.mood, enabled: false)

        XCTAssertEqual(h.model.content?.failedSection, .trackers)
        XCTAssertEqual(h.model.content?.trackers.isEnabled(.mood), true)
        XCTAssertEqual(h.model.content?.savedCount(.trackers), 0)

        h.store.failWrites = false
        await h.model.setTracker(.mood, enabled: false)
        XCTAssertNil(h.model.content?.failedSection)
        let value7 = try await h.base.snapshot()
        XCTAssertFalse(value7.trackers.isEnabled(.mood))
    }

    // MARK: Reminders

    func testTurningRemindersOnAsksForPermissionOnce() async throws {
        let h = try SettingsHarness(self)
        try await h.start()
        await h.model.refreshSystemState()
        XCTAssertEqual(h.center.authorizationRequests, 0, "nothing asks before the switch (Req 10.1)")

        await h.model.setRemindersOn(true)
        XCTAssertEqual(h.center.authorizationRequests, 1)
        let value8 = try await h.base.snapshot()
        XCTAssertTrue(value8.settings.reminders.notificationsEnabled)
        XCTAssertEqual(h.model.content?.reminders.notificationsEnabled, true)
        XCTAssertNil(h.model.content?.reminderNotice)
        XCTAssertEqual(h.model.content?.savedCount(.reminders), 1)

        await h.model.setRemindersOn(false)
        let value9 = try await h.base.snapshot()
        XCTAssertFalse(value9.settings.reminders.notificationsEnabled)
        await h.model.setRemindersOn(true)
        XCTAssertEqual(h.center.authorizationRequests, 1, "an answered prompt is not shown again")
        let value10 = try await h.base.snapshot()
        XCTAssertTrue(value10.settings.reminders.notificationsEnabled)
    }

    func testDeclinedPermissionLeavesRemindersOffAndExplains() async throws {
        let h = try SettingsHarness(self, center: InMemoryUserNotificationCenter(promptAnswer: false))
        try await h.start()

        await h.model.setRemindersOn(true)

        XCTAssertEqual(h.center.authorizationRequests, 1)
        let value11 = try await h.base.snapshot()
        XCTAssertFalse(value11.settings.reminders.notificationsEnabled)
        XCTAssertEqual(h.model.content?.reminders.notificationsEnabled, false)
        XCTAssertEqual(h.model.content?.reminderNotice, .declined)
        XCTAssertNil(h.model.content?.failedSection, "declining is not a failed save")
        XCTAssertTrue(h.center.pending.isEmpty)
    }

    func testNotificationsOffInIOSSettingsAreExplained() async throws {
        // Already off in iOS Settings: no prompt, and the switch stays off.
        let h = try SettingsHarness(self, center: InMemoryUserNotificationCenter(status: .denied))
        try await h.start()
        await h.model.setRemindersOn(true)
        XCTAssertEqual(h.center.authorizationRequests, 0)
        XCTAssertEqual(h.model.content?.reminderNotice, .offInSystemSettings)
        let value12 = try await h.base.snapshot()
        XCTAssertFalse(value12.settings.reminders.notificationsEnabled)

        // Turned off in iOS Settings after the switch was on.
        let later = try SettingsHarness(self, center: InMemoryUserNotificationCenter(status: .allowed))
        try await later.start()
        await later.model.setRemindersOn(true)
        XCTAssertNil(later.model.content?.reminderNotice)
        later.center.status = .denied
        await later.model.refreshSystemState()
        XCTAssertEqual(later.model.content?.reminders.notificationsEnabled, true)
        XCTAssertEqual(later.model.content?.reminderNotice, .offInSystemSettings)
        later.center.status = .allowed
        await later.model.refreshSystemState()
        XCTAssertNil(later.model.content?.reminderNotice)
    }

    func testEachReminderChoiceIsSavedAndCustomTextIsVerbatim() async throws {
        let h = try SettingsHarness(self, center: InMemoryUserNotificationCenter(status: .allowed))
        try await h.base.setBleed(SettingsHarness.today - 10, flow: nil)
        try await h.start()
        await h.model.setRemindersOn(true)

        await h.model.setReminder(.dailyLog, isOn: true)
        await h.model.setReminder(.medication, isOn: true)
        await h.model.setReminderTime(.dailyLog, to: TimeOfDay(hour: 21, minute: 30))
        await h.model.setDaysAhead(4)
        let written = "  Take the green one 💊 \n"
        h.model.editReminderText(.medication, written)
        await h.model.flushText()

        var reminders = try await h.base.snapshot().settings.reminders
        XCTAssertTrue(reminders.dailyLog.isOn)
        XCTAssertTrue(reminders.medication.isOn)
        XCTAssertFalse(reminders.expectedSoon.isOn)
        XCTAssertEqual(reminders.dailyLog.time, TimeOfDay(hour: 21, minute: 30))
        XCTAssertEqual(reminders.daysAhead, 4)
        XCTAssertEqual(reminders.medication.customText, written, "custom text is stored exactly as typed (Req 10.4)")

        // The notification carries it verbatim too.
        let log = try await h.base.snapshot()
        await h.scheduler.reschedule(for: LogState(log: log, today: SettingsHarness.today))
        XCTAssertEqual(h.center.reminder(.medication)?.content.body, written)
        XCTAssertEqual(h.center.reminder(.dailyLog)?.content.body,
                       discreetReminderText(for: .dailyLog, userWord: nil))

        // Days ahead stays in 1...5 (Req 10.5); blank text means the default.
        await h.model.setDaysAhead(9)
        h.model.editReminderText(.medication, "   ")
        await h.model.flushText()
        reminders = try await h.base.snapshot().settings.reminders
        XCTAssertEqual(reminders.daysAhead, 5)
        XCTAssertNil(reminders.medication.customText)
        XCTAssertEqual(h.model.content?.reminderText(.medication), "   ")
    }

    // MARK: App lock

    func testTheAppLockStateComesFromAppLockNotTheSettingsTable() async throws {
        let h = try SettingsHarness(self)
        // A stale database flag must not show the lock as on (task 6.6).
        try await h.base.updateSettings {
            $0.appLockEnabled = true
            $0.biometricsEnabled = true
        }
        try await h.start()
        XCTAssertEqual(h.model.content?.appLock,
                       SettingsAppLock(isEnabled: false, isBiometricsEnabled: false, biometry: .faceID))
        XCTAssertEqual(h.model.content?.appLock.showsBiometricsSwitch, false)

        try await h.lock.setPasscode("2468")
        h.model.passcodeFlowFinished()
        XCTAssertEqual(h.model.content?.appLock.isEnabled, true)
        XCTAssertEqual(h.model.content?.appLock.showsBiometricsSwitch, true)

        await h.model.setBiometrics(true)
        XCTAssertEqual(h.model.content?.appLock.isBiometricsEnabled, true)
        XCTAssertEqual(h.model.content?.savedCount(.privacy), 2)

        await h.model.setBiometrics(false)
        XCTAssertEqual(h.model.content?.appLock.isBiometricsEnabled, false)
        h.biometrics.setResult(.failed)
        await h.model.setBiometrics(true)
        XCTAssertEqual(h.model.content?.appLock.isBiometricsEnabled, false)
        XCTAssertEqual(h.model.content?.biometricsNotTurnedOn, true)

        // The table's columns are not touched.
        let stored = try await h.base.snapshot().settings
        XCTAssertTrue(stored.appLockEnabled)
        XCTAssertTrue(stored.biometricsEnabled)
    }

    // MARK: Predictions

    func testPauseAndResume() async throws {
        let h = try SettingsHarness(self)
        try await h.start()
        XCTAssertEqual(h.model.content?.isPaused, false)

        await h.model.setPaused(true)
        XCTAssertEqual(h.model.content?.isPaused, true)
        let value13 = try await h.base.snapshot()
        XCTAssertEqual(value13.pauses, [PauseSpan(from: SettingsHarness.today)])

        h.clock.advance(by: 3 * 86_400)
        await h.model.setPaused(false)
        XCTAssertEqual(h.model.content?.isPaused, false)
        let value14 = try await h.base.snapshot()
        XCTAssertEqual(value14.pauses,
                       [PauseSpan(from: SettingsHarness.today, to: SettingsHarness.today + 3)])
        XCTAssertEqual(h.model.content?.savedCount(.predictions), 2)
    }

    // MARK: Export

    func testTheJSONExportRoundTripsWithCircleLabelsAndNoSecrets() async throws {
        let h = try SettingsHarness(self)
        try await h.seedLog()
        let grant = GrantID(rawValue: "grant-\(UUID().uuidString)")
        let memberID = UUID()
        h.store.circle = [CircleMember(id: memberID, label: "Sam, my sibling", grantID: grant,
                                       categories: [.bleedDays, .notes], status: .active)]
        try await h.lock.setPasscode("2468")
        try h.lockSecrets.setData(Data("invite-token-secret".utf8), for: "invite_token.abc")
        try await h.start()

        let filePrepared = await h.model.prepareExport(.json)
        let file = try XCTUnwrap(filePrepared)
        XCTAssertEqual(h.model.content?.export, .ready(file))
        XCTAssertEqual(file.url.deletingLastPathComponent().standardizedFileURL, h.exportFolder.standardizedFileURL)
        XCTAssertEqual(file.url.lastPathComponent, "export-2026-11-20.json")

        let data = try Data(contentsOf: file.url)
        let decoded = try ExportCodec.decodeJSON(data)
        let log = try await h.store.snapshot()
        XCTAssertEqual(decoded, ExportBundle(log: log, appLockEnabled: true, biometricsEnabled: false))
        XCTAssertEqual(decoded.circle, [ExportCircleMember(label: "Sam, my sibling", categories: [.bleedDays, .notes])])
        XCTAssertEqual(decoded.settings.periodWord, "visitor")
        XCTAssertTrue(decoded.settings.appLockEnabled, "the lock flag comes from AppLock")
        XCTAssertEqual(decoded.days[SettingsHarness.today - 2]?.notes.first?.text, "Tired, \"wired\"\nand fine")

        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains("Sam, my sibling"))
        for secret in try h.secretStrings() + [grant.rawValue, memberID.uuidString, "passcode", "invite"] {
            XCTAssertFalse(text.lowercased().contains(secret.lowercased()), "the export contains \(secret)")
        }

        h.model.finishExport()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.url.path), "the temporary file is removed")
        XCTAssertEqual(h.model.content?.export, .idle)
    }

    func testTheCSVExportHasAByteOrderMarkRoundTripsAndIsRemoved() async throws {
        let h = try SettingsHarness(self)
        try await h.seedLog()
        h.store.circle = [CircleMember(id: UUID(), label: "Robin", grantID: GrantID(rawValue: "g-1"),
                                       categories: [.cycleAndPrediction], status: .invited)]
        try await h.start()

        let filePrepared = await h.model.prepareExport(.csv)
        let file = try XCTUnwrap(filePrepared)
        XCTAssertEqual(file.url.pathExtension, "csv")
        let data = try Data(contentsOf: file.url)
        XCTAssertEqual(data.prefix(3), ExportFormat.csvByteOrderMark)
        let log = try await h.store.snapshot()
        XCTAssertEqual(try ExportCodec.decodeCSV(data), ExportBundle(log: log, appLockEnabled: false, biometricsEnabled: false))
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains("Robin"))
        XCTAssertFalse(text.contains("g-1"))

        // A second export replaces the first file.
        let jsonPrepared = await h.model.prepareExport(.json)
        let json = try XCTUnwrap(jsonPrepared)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.url.path))
        h.model.finishExport()
        XCTAssertFalse(FileManager.default.fileExists(atPath: json.url.path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: h.exportFolder.path), [])
    }

    func testAFailedExportSaysSoAndChangesNothing() async throws {
        let h = try SettingsHarness(self, exportWriter: FailingExportWriter())
        try await h.seedLog()
        try await h.start()
        let before = try await h.base.snapshot()

        let file = await h.model.prepareExport(.json)

        XCTAssertNil(file)
        XCTAssertEqual(h.model.content?.export, .failed)
        let value15 = try await h.base.snapshot()
        XCTAssertEqual(value15, before)
        h.model.dismissExportFailure()
        XCTAssertEqual(h.model.content?.export, .idle)
    }

    // MARK: Delete everything

    func testDeleteCallsTheActionAndRemovesReminders() async throws {
        let h = try SettingsHarness(self, center: InMemoryUserNotificationCenter(status: .allowed))
        try await h.start()
        await h.model.setRemindersOn(true)
        await h.model.setReminder(.dailyLog, isOn: true)
        h.model.editReminderText(.dailyLog, "Private words")
        await h.model.flushText()
        await h.scheduler.reschedule(for: LogState(log: try await h.base.snapshot(), today: SettingsHarness.today))
        XCTAssertEqual(h.center.reminderIdentifiers, ["reminder.dailyLog"])
        var pendingDuringDelete: Set<String>?
        h.deleter.onDelete = { pendingDuringDelete = h.center.reminderIdentifiers }

        let outcome = await h.model.deleteEverything()

        XCTAssertEqual(outcome, .started)
        XCTAssertEqual(h.deleter.calls, 1)
        XCTAssertEqual(pendingDuringDelete, [], "reminders are gone before the delete runs")
        XCTAssertTrue(h.center.reminderIdentifiers.isEmpty)
        XCTAssertFalse(h.model.isDeleting)
    }

    func testDeleteAsksForThePasscodeWhenTheLockIsOn() async throws {
        let h = try SettingsHarness(self)
        try await h.lock.setPasscode("2468")
        try await h.start()
        XCTAssertTrue(h.model.deleteNeedsPasscode)

        let value16 = await h.model.deleteEverything()
        XCTAssertEqual(value16, .passcodeNeeded)
        let value17 = await h.model.deleteEverything(passcode: "1111")
        XCTAssertEqual(value17, .passcodeRejected(retryAfter: 0))
        XCTAssertEqual(h.deleter.calls, 0)
        XCTAssertEqual(h.lock.failedAttempts, 1, "a wrong passcode counts like any other")

        let value18 = await h.model.deleteEverything(passcode: "2468")
        XCTAssertEqual(value18, .started)
        XCTAssertEqual(h.deleter.calls, 1)
        // The same passcode still unlocks.
        h.lock.lock()
        let value19 = try await h.lock.unlock(passcode: "2468")
        XCTAssertEqual(value19, .accepted)
    }

    func testADeleteThatThrowsChangesNothingAndBringsRemindersBack() async throws {
        let h = try SettingsHarness(self, center: InMemoryUserNotificationCenter(status: .allowed))
        try await h.start()
        await h.model.setRemindersOn(true)
        await h.model.setReminder(.dailyLog, isOn: true)
        h.deleter.error = FakeDeleter.Refused()

        let outcome = await h.model.deleteEverything()

        XCTAssertEqual(outcome, .notDeleted)
        XCTAssertEqual(h.deleter.calls, 1)
        XCTAssertEqual(h.center.reminderIdentifiers, ["reminder.dailyLog"])
        let value20 = try await h.base.snapshot()
        XCTAssertTrue(value20.settings.reminders.dailyLog.isOn)
    }

    // MARK: Modes

    func testViewerOnlyModeHidesTheTrackerOnlySections() {
        XCTAssertEqual(SettingsSection.sections(for: .tracker), SettingsSection.allCases)
        XCTAssertEqual(SettingsSection.sections(for: .viewerOnly), [.theme, .privacy, .data])
        XCTAssertTrue(SettingsMode.tracker.offersExport)
        XCTAssertFalse(SettingsMode.viewerOnly.offersExport)
    }
}

// MARK: - Delete progress

@MainActor
final class DeleteProgressViewModelTests: XCTestCase {
    func testEachPhaseShowsItsStageAndTheAwaitingMessageWhileSharingHasNotEnded() {
        let source = FakeDeleteProgress()
        let model = DeleteProgressViewModel(source: source)
        XCTAssertNil(model.stage)

        source.status = DeleteStatus(phase: .localErased, dataVisible: false, sharingHasNotEnded: true, failedAttempts: 0)
        XCTAssertEqual(model.stage, .finishing)
        XCTAssertEqual(model.stage?.message, .settingsDeleteFinishing)
        XCTAssertFalse(model.showsTryAgain)

        source.status = DeleteStatus(phase: .awaitingServer, dataVisible: false, sharingHasNotEnded: true, failedAttempts: 3)
        XCTAssertEqual(model.stage, .awaitingServer)
        XCTAssertEqual(model.stage?.message, .settingsDeleteAwaitingServer)
        XCTAssertTrue(render(.settingsDeleteAwaitingServer, lexicon: Lexicon()).contains("Sharing has not ended yet"))
        XCTAssertTrue(model.showsTryAgain)
        XCTAssertFalse(model.canStartAgain)
        model.tryAgain()
        model.appBecameActive()
        XCTAssertEqual(source.retries, 2)
        model.startAgain()
        XCTAssertEqual(source.startAgains, 0, "no start again before everything is erased")

        source.status = DeleteStatus(phase: .erased, dataVisible: false, sharingHasNotEnded: false, failedAttempts: 0)
        XCTAssertEqual(model.stage, .erased)
        XCTAssertTrue(model.canStartAgain)
        model.tryAgain()
        XCTAssertEqual(source.retries, 2)
        model.startAgain()
        XCTAssertEqual(source.startAgains, 1)
    }

    /// With a real executor: offline after confirming, the screen says sharing
    /// has not ended and "Try again" finishes it once the service answers.
    func testARealExecutorWaitingOnTheServerShowsTheAwaitingMessage() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("settings-delete-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let secrets = InMemorySecretStore()
        try secrets.setData(Data(repeating: 1, count: 32), for: SecretAccount.databaseKey)
        try secrets.setData(Data(repeating: 2, count: 32), for: SecretAccount.identitySigningKey)
        let server = OfflineAccountServer()
        let executor = DeleteExecutor(databaseURL: folder.appendingPathComponent("db/log.sqlite"),
                                      intent: DeleteIntentFile(url: folder.appendingPathComponent("delete-intent.json")),
                                      secrets: secrets, server: server, sleeper: SleepUntilCancelled(),
                                      jitter: { 0 })
        try executor.resume()
        let model = DeleteProgressViewModel(source: executor)

        try executor.confirm(closing: nil)
        XCTAssertFalse(executor.status.dataVisible)
        try await waitUntil("awaiting the server") { model.stage == .awaitingServer }
        XCTAssertTrue(executor.status.sharingHasNotEnded)
        XCTAssertTrue(model.showsTryAgain)

        server.isOnline = true
        model.tryAgain()
        try await waitUntil("erased") { model.stage == .erased }
        model.startAgain()
        XCTAssertNil(model.stage)
        XCTAssertEqual(executor.status.phase, .intact)
    }
}

// MARK: - Harness

/// A Settings view model on a real encrypted store, with every collaborator
/// held so tests can look at it.
@MainActor
final class SettingsHarness {
    /// 20 November 2026, in London.
    static let today = LocalDayCalendar.day(year: 2026, month: 11, day: 20)
    static let london = TimeZone(identifier: "Europe/London")!
    static let textDelay: Duration = .seconds(60)

    /// Holds the database key.
    let databaseSecrets: InMemorySecretStore
    /// Holds the app lock's items.
    let lockSecrets: InMemorySecretStore
    let base: GRDBLogStore
    let store: ForwardingLogStore
    let center: InMemoryUserNotificationCenter
    let clock: TestClock
    let scheduler: ReminderScheduler
    let biometrics: StubBiometricAuthenticator
    let lock: AppLock
    let deleter: FakeDeleter
    let timer: ManualTimer
    let exportFolder: URL
    let model: SettingsViewModel
    private let testCase: XCTestCase

    init(_ testCase: XCTestCase, center: InMemoryUserNotificationCenter = InMemoryUserNotificationCenter(),
         exportWriter: (any ExportFileWriting)? = nil, costumeShuffler: CostumeShuffler? = .inOrder) throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("settings-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        testCase.addTeardownBlock { try? FileManager.default.removeItem(at: folder) }

        let databaseSecrets = InMemorySecretStore()
        let lockSecrets = InMemorySecretStore()
        let clock = TestClock(day: Self.today, hour: 10, timeZone: Self.london)
        let biometrics = StubBiometricAuthenticator()
        let deleter = FakeDeleter()
        let timer = ManualTimer()
        let bootstrap = StoreBootstrap(databaseURL: folder.appendingPathComponent("db/log.sqlite"),
                                       secrets: databaseSecrets, marker: InMemoryInstallMarker())
        let base = GRDBLogStore(database: try bootstrap.open().database)
        let store = ForwardingLogStore(base)
        let scheduler = ReminderScheduler(store: store, center: center, clock: clock.dayClock)
        let lock = AppLock(secrets: lockSecrets, biometrics: biometrics, clock: ManualLockClock(),
                           hasher: PasscodeHasher(iterations: 1_000))
        let exportFolder = folder.appendingPathComponent("Export", isDirectory: true)

        self.testCase = testCase
        self.databaseSecrets = databaseSecrets
        self.lockSecrets = lockSecrets
        self.clock = clock
        self.biometrics = biometrics
        self.deleter = deleter
        self.timer = timer
        self.base = base
        self.store = store
        self.center = center
        self.scheduler = scheduler
        self.lock = lock
        self.exportFolder = exportFolder
        model = SettingsViewModel(store: store, appLock: lock, scheduler: scheduler, deleter: deleter,
                                  clock: clock.dayClock,
                                  exportWriter: exportWriter ?? TemporaryExportFileWriter(directory: exportFolder),
                                  costumeShuffler: costumeShuffler,
                                  textSaveDelay: Self.textDelay,
                                  sleep: { try await timer.sleep(for: $0) })
    }

    /// Runs the model until the test ends, and waits for its first content.
    func start() async throws {
        let model = self.model
        let task = Task { await model.run() }
        testCase.addTeardownBlock { task.cancel() }
        try await waitUntil("the first content") { model.content != nil }
    }

    /// Bleed days, tracker values, a note with commas, quotes and a line
    /// break, a medication, a closed pause and some settings.
    func seedLog() async throws {
        let today = Self.today
        for day in (today - 12)...(today - 9) { try await base.setBleed(day, flow: .medium) }
        try await base.setTracker(.mood, day: today - 2, value: .mood([.calm, .low]))
        _ = try await base.addNote(day: today - 2, text: "Tired, \"wired\"\nand fine", shareable: true)
        let item = try await base.addMedication(named: "Iron tablet")
        try await base.setMedicationTaken(item.id, day: today - 1, taken: true)
        try await base.startPause(on: today - 60)
        try await base.endPause(on: today - 40)
        try await base.updateSettings {
            $0.periodWord = "visitor"
            $0.name = "Morgan"
            $0.themeId = "moss"
        }
    }

    /// Every stored secret, as hex and base64, for checking an export.
    func secretStrings() throws -> [String] {
        var values: [Data] = []
        for secrets in [databaseSecrets, lockSecrets] {
            for account in try secrets.allAccounts() {
                if let data = try secrets.data(for: account) { values.append(data) }
            }
        }
        XCTAssertFalse(values.isEmpty)
        return values.flatMap { data in
            [data.base64EncodedString(), data.map { String(format: "%02x", $0) }.joined()]
        }
    }
}

/// Passes every call to a real store. It can lay a Circle over what the store
/// returns, in states the store's writes would not make in one step, and make
/// writes fail.
final class ForwardingLogStore: LogStore, @unchecked Sendable {
    struct WriteFailed: Error {}

    let base: any LogStore
    private let lock = NSLock()
    private var members: [CircleMember] = []
    private var failing = false

    init(_ base: any LogStore) {
        self.base = base
    }

    /// Shown as the Circle in every value read. Empty keeps the store's own.
    var circle: [CircleMember] {
        get { lock.withLock { members } }
        set { lock.withLock { members = newValue } }
    }

    /// Every write throws `WriteFailed` while true.
    var failWrites: Bool {
        get { lock.withLock { failing } }
        set { lock.withLock { failing = newValue } }
    }

    private func check() throws {
        if failWrites { throw WriteFailed() }
    }

    private func shaped(_ log: RawLog) -> RawLog {
        let circle = self.circle
        guard !circle.isEmpty else { return log }
        var log = log
        log.circle = circle
        return log
    }

    func observe() -> AsyncStream<RawLog> {
        let upstream = base.observe()
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let task = Task {
                for await log in upstream { continuation.yield(self.shaped(log)) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func snapshot() async throws -> RawLog { shaped(try await base.snapshot()) }

    func setBleed(_ day: LocalDay, flow: FlowLevel?) async throws {
        try check()
        try await base.setBleed(day, flow: flow)
    }

    func clearBleed(_ day: LocalDay) async throws {
        try check()
        try await base.clearBleed(day)
    }

    func setTracker(_ id: TrackerID, day: LocalDay, value: TrackerValue?) async throws {
        try check()
        try await base.setTracker(id, day: day, value: value)
    }

    func setOnboardingBleedStart(_ day: LocalDay?) async throws {
        try check()
        try await base.setOnboardingBleedStart(day)
    }

    func restoreBleed(_ day: LocalDay, to bleed: Bleed?) async throws {
        try check()
        try await base.restoreBleed(day, to: bleed)
    }

    func setTrackerEnabled(_ id: TrackerID, enabled: Bool) async throws {
        try check()
        try await base.setTrackerEnabled(id, enabled: enabled)
    }

    func addMedication(named name: String) async throws -> MedicationItem {
        try check()
        return try await base.addMedication(named: name)
    }

    func renameMedication(_ id: UUID, to name: String) async throws {
        try check()
        try await base.renameMedication(id, to: name)
    }

    func setMedicationTaken(_ id: UUID, day: LocalDay, taken: Bool) async throws {
        try check()
        try await base.setMedicationTaken(id, day: day, taken: taken)
    }

    func addNote(day: LocalDay, text: String, shareable: Bool) async throws -> Note {
        try check()
        return try await base.addNote(day: day, text: text, shareable: shareable)
    }

    func setNoteText(_ id: UUID, text: String) async throws {
        try check()
        try await base.setNoteText(id, text: text)
    }

    func setNoteShareable(_ id: UUID, shareable: Bool) async throws {
        try check()
        try await base.setNoteShareable(id, shareable: shareable)
    }

    func deleteNote(_ id: UUID) async throws {
        try check()
        try await base.deleteNote(id)
    }

    func startPause(on day: LocalDay) async throws {
        try check()
        try await base.startPause(on: day)
    }

    func endPause(on day: LocalDay) async throws {
        try check()
        try await base.endPause(on: day)
    }

    func updateSettings(_ change: @escaping @Sendable (inout StoredSettings) throws -> Void) async throws {
        try check()
        try await base.updateSettings(change)
    }

    func addCircleMember(label: String, categories: Set<ShareCategory>) async throws -> CircleMember {
        try check()
        return try await base.addCircleMember(label: label, categories: categories)
    }

    func setCircleCategories(_ categories: Set<ShareCategory>, for member: UUID) async throws {
        try check()
        try await base.setCircleCategories(categories, for: member)
    }

    func setCircleMemberState(_ status: CircleMember.Status, grantID: GrantID?, grantBindMac: Data?,
                              for member: UUID) async throws {
        try check()
        try await base.setCircleMemberState(status, grantID: grantID, grantBindMac: grantBindMac, for: member)
    }

    func removeCircleMember(_ member: UUID) async throws {
        try check()
        try await base.removeCircleMember(member)
    }
}

/// Stands in for the app root's delete (task 10.1).
@MainActor
final class FakeDeleter: DeleteEverythingPerforming {
    struct Refused: Error {}

    private(set) var calls = 0
    var error: (any Error)?
    var onDelete: () -> Void = {}

    func deleteEverything() async throws {
        calls += 1
        onDelete()
        if let error { throw error }
    }
}

struct FailingExportWriter: ExportFileWriting {
    func write(_ data: Data, fileName: String) throws -> URL {
        throw CocoaError(.fileWriteNoPermission)
    }

    func remove(_ url: URL) {}
}

@MainActor
@Observable
final class FakeDeleteProgress: DeleteProgressSource {
    var status: DeleteStatus = .intact
    private(set) var retries = 0
    private(set) var startAgains = 0

    func retryNow() { retries += 1 }
    func startAgain() { startAgains += 1 }
}

/// `DELETE /account` that fails as if offline until `isOnline`.
final class OfflineAccountServer: AccountDeleting, @unchecked Sendable {
    struct Offline: Error {}
    private let lock = NSLock()
    private var online = false

    var isOnline: Bool {
        get { lock.withLock { online } }
        set { lock.withLock { online = newValue } }
    }

    func deleteAccount() async throws -> AccountDeletionOutcome {
        guard isOnline else { throw Offline() }
        return .deleted
    }
}

/// A backoff wait that lasts until `retryNow()` cancels it.
struct SleepUntilCancelled: DeleteRetrySleeper {
    func sleep(for duration: Duration) async throws {
        try await Task.sleep(for: .seconds(3_600))
    }
}

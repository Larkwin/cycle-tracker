// The built-in copy catalogue (design.md, "UI" and "Screens"; Req 4.5, 4.6, 6.3, 6.4,
// 7.1, 7.2, 7.5, 11.9).
//
// Every user-facing sentence and label the app ships lives here, so one lint test
// (CopyLintTests) can check all of it. Screens read an entry through `render`, which
// fills `{bleed}` with the user's word. Placeholder rules are documented in Lexicon.swift.
//
// Writing rules for new entries:
// - Plain, friendly and gender-neutral. Address the user as "you". Refer to another
//   person as "they" or by their label.
// - Use `{bleed}` or `{Bleed}` for the period word. Never write "period" or "bleed"
//   literally; the only exceptions are the word-choice options on the onboarding screen.
// - No streak or guilt wording, no comparison to a norm, no condition names, no fertile
//   window or ovulation wording.
// - "Pregnancy" appears only in `Copy.moreReasonsList` and in the optional pregnancy
//   test tracker's own strings, `Copy.pregnancyTestTracker`. Nothing prompts,
//   reminds or suggests anyone to take a test (Req 7.5).
// - Default reminder text is not here; see `discreetReminderText`.
// - Some options under "Daily entry" are a proposal awaiting confirmation
//   (design.md, open question 1); those added at step 25e are Diya's.

/// Where a copy entry is used.
public enum CopySection: String, CaseIterable, Sendable {
    case common, navigation, onboarding, today, moreReasons, dailyEntry, calendar
    case insights, settings, circle, viewer, lock
}

/// One built-in string. The case name is a stable identifier; `template` is the text,
/// with placeholders.
public enum Copy: String, CaseIterable, Sendable {
    // MARK: Common
    case commonContinue, commonSkip, commonBack, commonDone, commonClose, commonCancel
    case commonUndo, commonSaved, commonSaveFailed, commonNotSure
    case commonOneDay, commonDays
    case startupUnavailableTitle, startupUnavailableBody, startupTryAgain

    // MARK: Navigation
    case tabToday, tabCalendar, tabInsights, tabCircle, navSettings

    // MARK: Onboarding
    case welcomeHeading, welcomeBody, welcomeGetStarted, welcomePrivacyLink
    case welcomeAppName
    case onboardingStep
    case wordHeading, wordBody, wordChoicePeriod, wordChoiceBleed, wordChoiceOwn
    case wordOwnPlaceholder, wordExample, wordReserved, wordSkip
    case cycleHeading, cycleBody, cycleLastStartQuestion, cycleLengthQuestion
    case cycleLengthHelp, cyclePredictionsPanel
    case cycleChooseDate, cycleLengthShorter, cycleLengthLonger
    case aboutHeading, aboutBody, aboutNameLabel, aboutNamePlaceholder
    case aboutPronounsLabel, aboutPronounsPlaceholder, aboutPrivacyPanel, aboutFinish

    // MARK: Today
    case todayHeroLead, todayHeroDaysAway, todayCycleDayChip, todayLastBleedChip
    case todayLogButton, todayFillInTitle, todayFillInSubtitle
    case todayNoPredictionTitle, todayNoPredictionBody
    case todaySeedBoth, todaySeedDateOnly, todaySeedLengthOnly
    case todayEarlyPill, todayEarlyNoCycles, todayEarlyOneCycle, todayEarlyTwoCycles
    case todayIrregularPill, todayIrregularBody, todayEarlyIrregularBody
    case todayLoggedTitle, todayDayNumber, todayNextAroundPill, todayFlowQuestion, todayLoggedToast
    case todayLogButtonDone, todayLogButtonRemoveLine, todayLogButtonRemoveHint, todayRemovedToast
    case todayLaterDayLabel, todayLaterTitle, todayLaterBody, todayLaterBodyNoLengths, todayLaterBodySame
    case todayMoreReasonsButton
    case todayPausedTitle, todayPausedBody, todayPausedReminderNote
    case todayOfferDaysLabel, todayOfferTitle, todayOfferBody, todayOfferAccept
    case todayOfferDecline, todayOfferFootnote

    // MARK: More reasons (the only place pregnancy is mentioned, Req 4.5, 7.5)
    case moreReasonsTitle, moreReasonsIntro
    case moreReasonsStress, moreReasonsRoutine, moreReasonsUnwell
    case moreReasonsSleepEatingExercise, moreReasonsPregnancy, moreReasonsHormones
    case moreReasonsOverTheYears
    case moreReasonsClosing

    // MARK: Daily entry
    case entrySubtitle
    case trackerFlow, flowSpotting, flowLight, flowMedium, flowHeavy
    case trackerPain, painNone, painMild, painModerate, painStrong
    case trackerSymptoms, symptomCramps, symptomHeadache, symptomBackache, symptomTenderChest, symptomAcne
    case symptomFatigue, symptomCravings, symptomHotFlushes, symptomBrainFog, symptomNone
    case trackerMood, moodPickAny, moodCalm, moodHappy, moodLow, moodIrritable
    case moodAnxious, moodSensitive, moodConfident, moodStressed, moodMoodSwings, moodUnmotivated
    case trackerEnergy, energyLow, energyOkay, energyHigh
    case trackerSleep, sleepPoor, sleepOkay, sleepGood
    case trackerPhysicalActivity, activityWalking, activityRunning, activityCycling, activitySwimming
    case activityYogaOrStretching, activityStrengthTraining, activityDancing, activityTeamSports, activityRestDay
    case trackerDischarge, dischargeNone, dischargeSticky, dischargeCreamy
    case dischargeWatery, dischargeOther
    case dischargeStretchy, dischargeClumpy, dischargeUnusualColour, dischargeUnusualSmell
    case trackerDigestion, digestionNausea, digestionBloating, digestionGas, digestionConstipation
    case digestionDiarrhoea, digestionHeartburn, digestionStomachAche, digestionLossOfAppetite, digestionAllNormal
    case trackerPregnancyTest, pregnancyTestPositive, pregnancyTestNegative, pregnancyTestUnclear
    case pregnancyTestNeverShared
    case sexualActivitySolo, sexualActivityPartnered, sexualActivityOral, sexualActivityAnal
    case sexualActivityTouch, sexualActivityToys, sexualActivityOrgasm, sexualActivityNoOrgasm
    case trackerSexDrive, trackerSexualActivity
    case trackerMedication, medicationMarkTaken, medicationTaken, medicationAddItem
    case trackerNotes, noteShareSwitch, noteShareHelp
    case entryFooter, entryManageTrackers
    case entryBleedDaySwitch, entryAdd, entryFooterManage
    case sexDriveLow, sexDriveOkay, sexDriveHigh
    case sexualActivityYes, sexualActivityNo, sexualActivityTags, sexualActivityAddTag, sexualActivityTagPlaceholder
    case medicationEmpty, medicationNameLabel, medicationNamePlaceholder
    case noteFieldLabel, notePlaceholder, noteAddAnother, noteDelete
    case noteDeleteConfirmTitle, noteDeleteConfirmBody

    // MARK: Calendar
    case calendarHint, calendarKeyBleed, calendarKeyPredicted, calendarKeyOther
    case calendarPastCycles, calendarHistoryRow, calendarCurrentCycleStart
    case calendarCurrentCycleRow
    case calendarA11yBleedLogged, calendarA11yPredicted, calendarA11yOtherEntries
    case calendarA11yToday, calendarPreviousMonth, calendarNextMonth
    case calendarHistoryNotCounted, calendarHistoryEmpty
    case calendarA11yHistoryRow, calendarA11yCurrentCycleRow, calendarA11yNextPredicted

    // MARK: Insights (observations about the user's own data only, Req 6.3, 6.4)
    case insightsNotYetTitle, insightsNotYetBody, insightsOneMoreCycle, insightsMoreCycles
    case insightsAverageCycleTitle, insightsAverageCycleBody
    case insightsRangeTitle, insightsRangeBody, insightsRangeBodySame
    case insightsAverageBleedTitle, insightsAverageBleedBody
    case insightsBasis, insightsWhatCounts
    case insightsRangeStripCaption

    // MARK: Settings
    case settingsWordRow, settingsWordHelp, settingsThemeRow
    case settingsThemeCostume, settingsThemeCostumeHint, settingsThemeShuffle, settingsThemeShuffleHint
    case settingsPlayStartUp, settingsPlayStartUpHint
    case settingsTrackersRow, settingsTrackersHelp
    case settingsRemindersRow, settingsRemindersToggle, settingsReminderExpectedSoon
    case settingsReminderDailyLog, settingsReminderMedication, settingsReminderTime
    case settingsReminderDaysAhead, settingsReminderCustomText, settingsReminderDiscreetHelp
    case settingsAppLockRow, settingsAppLockPasscode, settingsAppLockBiometrics, settingsAppLockHelp
    case settingsPauseRow, settingsResumeRow, settingsPauseHelp
    case settingsExportRow, settingsExportCSV, settingsExportJSON, settingsExportFailed
    case privacySummary
    case settingsDeleteRow, settingsDeleteConfirmTitle, settingsDeleteConfirmBody
    case settingsDeleteFinishing, settingsDeleteAwaitingServer
    case settingsSectionYou, settingsSectionPredictions, settingsSectionPrivacy, settingsSectionData
    case settingsAboutHelp, settingsTrackersCount, settingsRemindersOn, settingsRemindersOff
    case settingsReminderDeclined, settingsReminderSystemOff, settingsOpenSystemSettings
    case settingsReminderDaysAheadHelp, settingsAppLockChange, settingsBiometricsNotTurnedOn
    case settingsExportHelp, settingsDeleteRowHelp, settingsDeletePasscodeNote, settingsDeletePasscodeTitle
    case settingsDeleteNotDeleted, settingsDeleteFinishingBody, settingsDeleteTryAgain, settingsDeleteRetryNote
    case settingsDeleteErasedTitle, settingsDeleteErasedBody, settingsDeleteStartAgain

    // MARK: Circle
    case circleIntro
    case circleApprovalTitle, circleApprovalBody, circleApprove, circleDecline
    case circleCouldNotConfirmTitle, circleCouldNotConfirmBody, circleReject, circleInviteDead
    case circleStatusActive, circleStatusInvited, circleAddPerson
    case circleStopAll, circleStopAllHelp, circleStopAllConfirmTitle, circleStopAllConfirmBody
    case addPersonTitle, addPersonLabelField, addPersonLabelPlaceholder, addPersonLabelHelp
    case addPersonCategoriesTitle, addPersonCategoriesCount, addPersonCategoriesHelp
    case categoryCyclePhase, categoryCyclePhaseHelp, categoryBleedDays, categoryBleedDaysHelp
    case categoryMoodEnergy, categoryMoodEnergyHelp, categoryPainSymptoms, categoryPainSymptomsHelp
    case categorySexual, categorySexualHelp, categoryMedication, categoryMedicationHelp
    case categoryNotes, categoryNotesHelp
    case addPersonPreviewButton, addPersonCreateInvite
    case previewTitle, previewBody, previewSwitchOffNote, previewChange, previewLooksRight
    case inviteTitle, inviteBody, inviteStepLinkTitle, inviteStepLinkBody, inviteShareLink
    case inviteStepCodeTitle, inviteStepCodeBody, inviteApprovePanel
    case personRemove, personRemoveConfirmTitle, personRemoveConfirmBody
    case circleStatusAwaitingApproval, circleInviteNotSent, circleTryAgain, circleNewInvite, circleShowInvite
    case circleActionFailed, circleStopAllPending
    case circleSharedWithMeOne, circleSharedWithMeMany, circleSharedWithMeSomeone, circleSharedWithMePeople
    case circleSharedWithMeSomeoneElse, circleSharedWithMeOthers

    // MARK: Viewer
    case viewerTitle, viewerIntro, viewerNameWithPronouns, viewerUpdatedJustNow
    case viewerLastUpdated, viewerOffline, viewerChecking, viewerNothingToShow
    case viewerNextBleed, viewerMoreEntries, viewerTrackPrompt, viewerStartTracking
    case viewerNextBleedOneDay, viewerNextBleedAnyDayNow
    case viewerInviteUnusable, viewerInviteUnusableBody
    case viewerEnterCodeTitle, viewerEnterCodeBody, viewerNameTitle, viewerNameHelp
    case viewerCheckCodeTitle, viewerCheckCodeBody, viewerWaiting
    case viewerRemoveInvite, viewerCouldNotConnectTitle, viewerCouldNotConnectBody
    case viewerCodeField, viewerNamePlaceholder, viewerNotReached, viewerUnnamedOwner, viewerOfflineNoName
    // A Viewer's reminder about one owner (step 25f; Req 10.7 to 10.11)
    case viewerReminderRow, viewerReminderOff, viewerReminderSummaryOne, viewerReminderSummaryMany
    case viewerReminderNoDate, viewerReminderTitle, viewerReminderTitleNoName, viewerReminderSwitch
    case viewerReminderSwitchNoName, viewerReminderDaysBefore, viewerReminderNoDateNote
    case circlePredictionReminderNote

    // MARK: Lock (Req 9.4, 9.5). Neutral: nothing here says what the app is for.
    case lockTitle, lockWrongPasscode, lockWrongPasscodeWait, lockTryAgainIn, lockTryAgainNow
    case lockCheckFailed, lockBiometricsChanged, lockBiometricReason, lockBiometricFallback
    case lockUnlockFaceID, lockUnlockTouchID, lockUnlockOpticID
    case lockDigitsEntered, lockDelete
    case passcodeSetTitle, passcodeSetBody, passcodeConfirmTitle, passcodeMismatch
    case passcodeCurrentTitle, passcodeNewTitle, passcodeTurnOffTitle, passcodeSaveFailed

    /// The "More reasons" list, in display order (Req 4.5). With
    /// `pregnancyTestTracker`, the only entries allowed to mention pregnancy
    /// (Req 7.5).
    public static let moreReasonsList: [Copy] = [
        .moreReasonsStress, .moreReasonsRoutine, .moreReasonsUnwell,
        .moreReasonsSleepEatingExercise, .moreReasonsPregnancy, .moreReasonsHormones,
        .moreReasonsOverTheYears,
    ]

    /// The optional pregnancy test tracker's own strings: its name, which is also
    /// its Settings row, its choices, and the line saying it is never shared. The
    /// only entries besides `moreReasonsList` allowed to mention pregnancy, and the
    /// only ones allowed to name a test (Req 7.5).
    public static let pregnancyTestTracker: [Copy] = [
        .trackerPregnancyTest, .pregnancyTestPositive, .pregnancyTestNegative, .pregnancyTestUnclear,
        .pregnancyTestNeverShared,
    ]

    /// The text with its placeholders, before `render`.
    public var template: String { entry.template }

    /// The screen or area the entry belongs to.
    public var section: CopySection { entry.section }

    /// Placeholder names in `template`, without braces, such as "bleed" or "label".
    public var placeholders: Set<String> { placeholderNames(in: template) }

    private var entry: (section: CopySection, template: String) {
        switch self {
        // Common
        case .commonContinue: (.common, "Continue")
        case .commonSkip: (.common, "Skip")
        case .commonBack: (.common, "Back")
        case .commonDone: (.common, "Done")
        case .commonClose: (.common, "Close")
        case .commonCancel: (.common, "Cancel")
        case .commonUndo: (.common, "Undo")
        case .commonSaved: (.common, "Saved")
        case .commonSaveFailed: (.common, "Couldn’t save, try again")
        case .commonNotSure: (.common, "I’m not sure")
        case .commonOneDay: (.common, "1 day")
        case .commonDays: (.common, "{count} days")
        // Added in task 10.1: the screen shown when the app's data can't be
        // opened at launch, usually because the phone is locked and the
        // Keychain can't be read. Neutral like the lock screen: it shows no
        // data and says nothing about what the app is for.
        case .startupUnavailableTitle: (.common, "Can’t open right now")
        case .startupUnavailableBody: (.common, "This can happen while your phone is locked. Unlock it, then try again.")
        case .startupTryAgain: (.common, "Try again")

        // Navigation (Req 11.3)
        case .tabToday: (.navigation, "Today")
        case .tabCalendar: (.navigation, "Calendar")
        case .tabInsights: (.navigation, "Insights")
        case .tabCircle: (.navigation, "Circle")
        case .navSettings: (.navigation, "Settings")

        // Onboarding: Welcome (Req 1.6, 9.9)
        case .welcomeHeading: (.onboarding, "Track your cycle, your way.")
        case .welcomeBody: (.onboarding, "No account and no email. What you log stays on this phone unless you choose to share it.")
        case .welcomeGetStarted: (.onboarding, "Get started")
        case .welcomePrivacyLink: (.onboarding, "How we look after your data")
        // "CycleTracker" until the real name is chosen (design.md, "Welcome").
        case .welcomeAppName: (.onboarding, "CycleTracker")
        case .onboardingStep: (.onboarding, "Step {step} of {total}")

        // Onboarding: Your word (Req 1.8, 1.9, 1.11)
        case .wordHeading: (.onboarding, "What word should we use?")
        case .wordBody: (.onboarding, "We’ll use it everywhere in the app and in anything you share. You can change it later.")
        case .wordChoicePeriod: (.onboarding, "Period")
        case .wordChoiceBleed: (.onboarding, "Bleed")
        case .wordChoiceOwn: (.onboarding, "Your own word")
        case .wordOwnPlaceholder: (.onboarding, "Type your word")
        case .wordExample: (.onboarding, "How it reads: Next {bleed} in 16–18 days")
        case .wordReserved: (.onboarding, "The app already uses “{typed}” for something else, so it could get confusing. Try a different word.")
        case .wordSkip: (.onboarding, "Skip and use “bleed”")

        // Onboarding: Your cycle (Req 1.4, 1.5, 1.10)
        case .cycleHeading: (.onboarding, "A bit about your cycle")
        case .cycleBody: (.onboarding, "Both are optional. A rough answer is fine.")
        case .cycleLastStartQuestion: (.onboarding, "When did your last {bleed} start?")
        case .cycleLengthQuestion: (.onboarding, "How long is your cycle, usually?")
        case .cycleLengthHelp: (.onboarding, "From the first day of one {bleed} to the day before the next.")
        case .cyclePredictionsPanel: (.onboarding, "Predictions start the first time you log your {bleed} in the app. Until then, Today shows how to begin.")
        // The date button before a date is picked, and the stepper's − and + buttons.
        case .cycleChooseDate: (.onboarding, "Choose a date")
        case .cycleLengthShorter: (.onboarding, "One day shorter")
        case .cycleLengthLonger: (.onboarding, "One day longer")

        // Onboarding: About you (Req 1.2, 1.7)
        case .aboutHeading: (.onboarding, "Anything else?")
        case .aboutBody: (.onboarding, "Both are optional, and you can change them any time in Settings.")
        case .aboutNameLabel: (.onboarding, "Your name")
        case .aboutNamePlaceholder: (.onboarding, "What should we call you?")
        case .aboutPronounsLabel: (.onboarding, "Pronouns")
        case .aboutPronounsPlaceholder: (.onboarding, "Type them however you like")
        case .aboutPrivacyPanel: (.onboarding, "No account, no email. Nothing leaves this phone unless you add someone to your Circle.")
        case .aboutFinish: (.onboarding, "Finish")

        // Today: default layout (Req 11.1)
        case .todayHeroLead: (.today, "Your next {bleed} is")
        case .todayHeroDaysAway: (.today, "days away")
        case .todayCycleDayChip: (.today, "Cycle day {day}")
        // Diya's wording (step 25c), the same during a bleed. Draft: listed in
        // docs/end-of-cycle-checks.md, "Draft copy needs a review".
        case .todayLastBleedChip: (.today, "Last {bleed} {dates}")
        case .todayLogButton: (.today, "Log {bleed} today")
        case .todayFillInTitle: (.today, "Fill in today")
        case .todayFillInSubtitle: (.today, "Mood, pain, sleep and more")

        // Today: no prediction yet (Req 1.5, 1.10)
        case .todayNoPredictionTitle: (.today, "Predictions start with your first log")
        case .todayNoPredictionBody: (.today, "Tap the button below on the first day of your next {bleed}. We’ll estimate the one after from there.")
        case .todaySeedBoth: (.today, "You told us your last {bleed} started around {date} and cycles run about {length} days. We use that once you log.")
        case .todaySeedDateOnly: (.today, "You told us your last {bleed} started around {date}. We use that once you log.")
        case .todaySeedLengthOnly: (.today, "You told us your cycles run about {length} days. We use that once you log.")

        // Today: early and irregular (Req 4.3, 4.4)
        case .todayEarlyPill: (.today, "Early estimate")
        case .todayEarlyNoCycles: (.today, "A first estimate. The range narrows as you log more.")
        case .todayEarlyOneCycle: (.today, "Based on your first full cycle. The range narrows after three.")
        case .todayEarlyTwoCycles: (.today, "Based on your first two full cycles. The range narrows after three.")
        case .todayIrregularPill: (.today, "Irregular cycles")
        case .todayIrregularBody: (.today, "Your recent cycles ran {min} to {max} days, so the range is wide.")
        case .todayEarlyIrregularBody: (.today, "Based on two cycles, {first} and {second} days long. It narrows as you log more.")

        // Today: just logged (Req 2.1, 2.3, 2.7)
        case .todayLoggedTitle: (.today, "{Bleed} logged today")
        case .todayDayNumber: (.today, "Day {day}")
        case .todayNextAroundPill: (.today, "Next {bleed} around {dates}")
        case .todayFlowQuestion: (.today, "How heavy? Optional")
        case .todayLoggedToast: (.today, "{Bleed} logged for today")
        // The log button once today is logged: it stays in place, confirmed,
        // and tapping it removes today's bleed day with an undo (step 25c).
        case .todayLogButtonDone: (.today, "Logged today")
        // Added at step 25c. "Tap again to remove" is Diya's wording; the
        // VoiceOver hint and the toast are draft, listed in
        // docs/end-of-cycle-checks.md, "Draft copy needs a review".
        case .todayLogButtonRemoveLine: (.today, "Tap again to remove")
        case .todayLogButtonRemoveHint: (.today, "Removes today’s {bleed}. You can undo it for a few seconds.")
        case .todayRemovedToast: (.today, "{Bleed} removed for today")

        // Today: later than usual (Req 4.5, 7.6). No pregnancy wording here.
        case .todayLaterDayLabel: (.today, "Day")
        case .todayLaterTitle: (.today, "Later than usual")
        case .todayLaterBody: (.today, "Your recent cycles ran {min} to {max} days; today is day {day}.")
        case .todayLaterBodyNoLengths: (.today, "Today is day {day} of this cycle.")
        // Added at step 25b: the recent cycles all had the same length. Draft:
        // listed in docs/end-of-cycle-checks.md, "Draft copy needs a review".
        case .todayLaterBodySame: (.today, "Your recent cycles ran {length} days; today is day {day}.")
        // The message and "More reasons" always show (step 25c: "Hide this
        // message" is gone).
        case .todayMoreReasonsButton: (.today, "More reasons")

        // Today: paused and the one-time pause offer (Req 4.7, 7.7, 7.8, 10.6)
        case .todayPausedTitle: (.today, "Predictions are paused")
        case .todayPausedBody: (.today, "You can still log anything. Turn predictions back on in Settings whenever you like.")
        case .todayPausedReminderNote: (.today, "The “expected soon” reminder is off while paused. Other reminders carry on.")
        case .todayOfferDaysLabel: (.today, "since your last logged {bleed}")
        case .todayOfferTitle: (.today, "Pause predictions?")
        case .todayOfferBody: (.today, "It’s been a while since you logged your {bleed}. Pausing hides predicted dates and the “expected soon” reminder.")
        case .todayOfferAccept: (.today, "Pause predictions")
        case .todayOfferDecline: (.today, "Not now")
        case .todayOfferFootnote: (.today, "We’ll only ask this once. You can pause or resume any time in Settings.")

        // More reasons sheet (Req 4.5, 7.5)
        case .moreReasonsTitle: (.moreReasons, "Some reasons a cycle runs long")
        case .moreReasonsIntro: (.moreReasons, "Cycles change for lots of reasons. A few common ones:")
        case .moreReasonsStress: (.moreReasons, "Stress or a big change in your life")
        case .moreReasonsRoutine: (.moreReasons, "Travel, shift work or a new routine")
        case .moreReasonsUnwell: (.moreReasons, "Being unwell")
        case .moreReasonsSleepEatingExercise: (.moreReasons, "Changes in sleep, eating or exercise")
        case .moreReasonsPregnancy: (.moreReasons, "Pregnancy")
        case .moreReasonsHormones: (.moreReasons, "Starting, stopping or changing hormones or medication")
        case .moreReasonsOverTheYears: (.moreReasons, "Cycles naturally shifting over the years")
        case .moreReasonsClosing: (.moreReasons, "Sometimes there’s no clear reason. If something feels off, a health professional can help.")

        // Daily entry (Req 3.1, 3.5, 3.6, 3.7, 3.8, 8.7)
        case .entrySubtitle: (.dailyEntry, "Each answer saves as you tap. Tap again to clear it.")
        case .trackerFlow: (.dailyEntry, "{Bleed} flow")
        case .flowSpotting: (.dailyEntry, "Spotting")
        case .flowLight: (.dailyEntry, "Light")
        case .flowMedium: (.dailyEntry, "Medium")
        case .flowHeavy: (.dailyEntry, "Heavy")
        case .trackerPain: (.dailyEntry, "Pain")
        case .painNone: (.dailyEntry, "None")
        case .painMild: (.dailyEntry, "Mild")
        case .painModerate: (.dailyEntry, "Moderate")
        case .painStrong: (.dailyEntry, "Strong")
        // Added at step 25e, in Diya's wording (25 November): the symptoms,
        // physical activity, digestion and stool, and pregnancy test trackers,
        // the new mood and discharge options, and the sexual activity choices.
        case .trackerSymptoms: (.dailyEntry, "Symptoms")
        case .symptomCramps: (.dailyEntry, "Cramps")
        case .symptomHeadache: (.dailyEntry, "Headache")
        case .symptomBackache: (.dailyEntry, "Backache")
        case .symptomTenderChest: (.dailyEntry, "Tender chest")
        case .symptomAcne: (.dailyEntry, "Acne")
        case .symptomFatigue: (.dailyEntry, "Fatigue")
        case .symptomCravings: (.dailyEntry, "Cravings")
        case .symptomHotFlushes: (.dailyEntry, "Hot flushes")
        case .symptomBrainFog: (.dailyEntry, "Brain fog")
        case .symptomNone: (.dailyEntry, "No symptoms")
        case .trackerMood: (.dailyEntry, "Mood")
        // Under the title of every card that takes several choices.
        case .moodPickAny: (.dailyEntry, "Pick any")
        case .moodCalm: (.dailyEntry, "Calm")
        case .moodHappy: (.dailyEntry, "Happy")
        case .moodLow: (.dailyEntry, "Low")
        case .moodIrritable: (.dailyEntry, "Irritable")
        case .moodAnxious: (.dailyEntry, "Anxious")
        case .moodSensitive: (.dailyEntry, "Sensitive")
        case .moodConfident: (.dailyEntry, "Confident")
        case .moodStressed: (.dailyEntry, "Stressed")
        case .moodMoodSwings: (.dailyEntry, "Mood swings")
        case .moodUnmotivated: (.dailyEntry, "Unmotivated")
        case .trackerPhysicalActivity: (.dailyEntry, "Physical activity")
        case .activityWalking: (.dailyEntry, "Walking")
        case .activityRunning: (.dailyEntry, "Running")
        case .activityCycling: (.dailyEntry, "Cycling")
        case .activitySwimming: (.dailyEntry, "Swimming")
        case .activityYogaOrStretching: (.dailyEntry, "Yoga or stretching")
        case .activityStrengthTraining: (.dailyEntry, "Strength training")
        case .activityDancing: (.dailyEntry, "Dancing")
        case .activityTeamSports: (.dailyEntry, "Team sports")
        case .activityRestDay: (.dailyEntry, "Rest day")
        case .dischargeStretchy: (.dailyEntry, "Stretchy")
        case .dischargeClumpy: (.dailyEntry, "Clumpy")
        case .dischargeUnusualColour: (.dailyEntry, "Unusual colour")
        case .dischargeUnusualSmell: (.dailyEntry, "Unusual smell")
        case .trackerDigestion: (.dailyEntry, "Digestion and stool")
        case .digestionNausea: (.dailyEntry, "Nausea")
        case .digestionBloating: (.dailyEntry, "Bloating")
        case .digestionGas: (.dailyEntry, "Gas")
        case .digestionConstipation: (.dailyEntry, "Constipation")
        case .digestionDiarrhoea: (.dailyEntry, "Diarrhoea")
        case .digestionHeartburn: (.dailyEntry, "Heartburn")
        case .digestionStomachAche: (.dailyEntry, "Stomach ache")
        case .digestionLossOfAppetite: (.dailyEntry, "Loss of appetite")
        case .digestionAllNormal: (.dailyEntry, "All normal")
        case .trackerPregnancyTest: (.dailyEntry, "Pregnancy test")
        case .pregnancyTestPositive: (.dailyEntry, "Positive")
        case .pregnancyTestNegative: (.dailyEntry, "Negative")
        case .pregnancyTestUnclear: (.dailyEntry, "Unclear")
        // Under the pregnancy test card's title and its Settings row. Draft:
        // listed in docs/end-of-cycle-checks.md, "Draft copy needs a review".
        case .pregnancyTestNeverShared: (.dailyEntry, "Only you can see this for now. Sharing is coming in a future update.")
        case .sexualActivitySolo: (.dailyEntry, "Solo")
        case .sexualActivityPartnered: (.dailyEntry, "Partnered")
        case .sexualActivityOral: (.dailyEntry, "Oral")
        case .sexualActivityAnal: (.dailyEntry, "Anal")
        case .sexualActivityTouch: (.dailyEntry, "Touch")
        case .sexualActivityToys: (.dailyEntry, "Toys")
        case .sexualActivityOrgasm: (.dailyEntry, "Orgasm")
        case .sexualActivityNoOrgasm: (.dailyEntry, "No orgasm")
        case .trackerEnergy: (.dailyEntry, "Energy")
        case .energyLow: (.dailyEntry, "Low")
        case .energyOkay: (.dailyEntry, "Okay")
        case .energyHigh: (.dailyEntry, "High")
        case .trackerSleep: (.dailyEntry, "Sleep")
        case .sleepPoor: (.dailyEntry, "Poor")
        case .sleepOkay: (.dailyEntry, "Okay")
        case .sleepGood: (.dailyEntry, "Good")
        case .trackerDischarge: (.dailyEntry, "Discharge")
        case .dischargeNone: (.dailyEntry, "None")
        case .dischargeSticky: (.dailyEntry, "Sticky")
        case .dischargeCreamy: (.dailyEntry, "Creamy")
        case .dischargeWatery: (.dailyEntry, "Watery")
        case .dischargeOther: (.dailyEntry, "Other")
        case .trackerSexDrive: (.dailyEntry, "Sex drive")
        case .trackerSexualActivity: (.dailyEntry, "Sexual activity")
        case .trackerMedication: (.dailyEntry, "Medication and hormones")
        case .medicationMarkTaken: (.dailyEntry, "Mark taken")
        case .medicationTaken: (.dailyEntry, "Taken")
        case .medicationAddItem: (.dailyEntry, "Add an item")
        case .trackerNotes: (.dailyEntry, "Notes")
        case .noteShareSwitch: (.dailyEntry, "Share this note")
        case .noteShareHelp: (.dailyEntry, "Only people who can see notes will see it")
        case .entryFooter: (.dailyEntry, "Sex drive and sexual activity are switched off. You can turn them on, or switch any tracker off, in Settings.")
        case .entryManageTrackers: (.dailyEntry, "Manage trackers")
        // Added in task 8.5 for the parts the mockups leave open: the bleed-day
        // switch, sex drive and sexual activity (not mocked; proposed options),
        // adding a medication item, and adding or deleting notes.
        case .entryBleedDaySwitch: (.dailyEntry, "{Bleed} on this day")
        case .entryAdd: (.dailyEntry, "Add")
        case .entryFooterManage: (.dailyEntry, "You can switch any tracker on or off in Settings.")
        case .sexDriveLow: (.dailyEntry, "Low")
        case .sexDriveOkay: (.dailyEntry, "Okay")
        case .sexDriveHigh: (.dailyEntry, "High")
        case .sexualActivityYes: (.dailyEntry, "Yes")
        // Added at step 25c: records that it didn't happen. Draft: listed in
        // docs/end-of-cycle-checks.md, "Draft copy needs a review".
        case .sexualActivityNo: (.dailyEntry, "No")
        case .sexualActivityTags: (.dailyEntry, "Tags (optional)")
        case .sexualActivityAddTag: (.dailyEntry, "Add a tag")
        case .sexualActivityTagPlaceholder: (.dailyEntry, "Any word you like")
        case .medicationEmpty: (.dailyEntry, "Nothing added yet. Add anything you take, by any name.")
        case .medicationNameLabel: (.dailyEntry, "Item name")
        case .medicationNamePlaceholder: (.dailyEntry, "Any medication or hormone")
        case .noteFieldLabel: (.dailyEntry, "Note")
        case .notePlaceholder: (.dailyEntry, "Anything you want to remember")
        case .noteAddAnother: (.dailyEntry, "Add another note")
        case .noteDelete: (.dailyEntry, "Delete note")
        case .noteDeleteConfirmTitle: (.dailyEntry, "Delete this note?")
        case .noteDeleteConfirmBody: (.dailyEntry, "This can’t be undone.")

        // Calendar and history (Req 5.1, 5.3, 5.4)
        case .calendarHint: (.calendar, "Tap a past day to change it")
        case .calendarKeyBleed: (.calendar, "{Bleed}")
        case .calendarKeyPredicted: (.calendar, "Predicted")
        case .calendarKeyOther: (.calendar, "Other entries")
        case .calendarPastCycles: (.calendar, "Past cycles")
        case .calendarHistoryRow: (.calendar, "{cycleLength} · {bleed} {bleedLength}")
        case .calendarCurrentCycleStart: (.calendar, "{date} · this cycle")
        case .calendarCurrentCycleRow: (.calendar, "day {day} · {bleed} {bleedLength}")
        case .calendarA11yBleedLogged: (.calendar, "{bleed} logged")
        case .calendarA11yPredicted: (.calendar, "{bleed} predicted")
        case .calendarA11yOtherEntries: (.calendar, "other entries")
        // The first part of today's VoiceOver label: "Today, 11 November, …".
        case .calendarA11yToday: (.calendar, "Today")
        // The month switcher's buttons, named with the month they show (`{date}`: "October 2026").
        case .calendarPreviousMonth: (.calendar, "Previous month, {date}")
        case .calendarNextMonth: (.calendar, "Next month, {date}")
        // Under a full cycle outside 10 to 90 days or overlapping a pause. It stays in history.
        case .calendarHistoryNotCounted: (.calendar, "Not counted in predictions or insights")
        case .calendarHistoryEmpty: (.calendar, "Your cycles will show here once you log your {bleed}.")
        // VoiceOver labels for history rows (`{date}`: "4 October 2025").
        case .calendarA11yHistoryRow: (.calendar, "Started {date}, {cycleLength}, {bleed} {bleedLength}")
        case .calendarA11yCurrentCycleRow: (.calendar, "This cycle, started {date}, day {day}, {bleed} {bleedLength}")
        case .calendarA11yNextPredicted: (.calendar, "next {bleed} predicted from {date}")

        // Insights (Req 6.1, 6.3, 6.4, 6.5)
        case .insightsNotYetTitle: (.insights, "Insights appear after three full cycles")
        case .insightsNotYetBody: (.insights, "A full cycle runs from the first day of one {bleed} to the day before the next.")
        case .insightsOneMoreCycle: (.insights, "1 more cycle needed")
        case .insightsMoreCycles: (.insights, "{count} more cycles needed")
        case .insightsAverageCycleTitle: (.insights, "Average cycle length")
        case .insightsAverageCycleBody: (.insights, "Your cycles have averaged {average}.")
        case .insightsRangeTitle: (.insights, "Shortest and longest cycle")
        case .insightsRangeBody: (.insights, "Your cycles ran {min} to {max} days.")
        // Added at step 25b: every counted cycle had the same length. Draft:
        // listed in docs/end-of-cycle-checks.md, "Draft copy needs a review".
        case .insightsRangeBodySame: (.insights, "Your cycles ran {length} days.")
        case .insightsAverageBleedTitle: (.insights, "Average {bleed} length")
        case .insightsAverageBleedBody: (.insights, "Your {bleed} has lasted {average} on average.")
        case .insightsBasis: (.insights, "Based on {count} full cycles.")
        case .insightsWhatCounts: (.insights, "Insights count full cycles from 10 to 90 days long that don’t overlap a pause. Every cycle stays in your history.")
        // Under the strip on the shortest-and-longest card. The strip is hidden
        // from VoiceOver, which reads the card's sentence instead.
        case .insightsRangeStripCaption: (.insights, "Dots show the lengths your cycles ran.")

        // Settings (Req 3.2, 4.7, 7.2, 9.4, 9.6, 9.8, 9.9, 9.10, 10.1, 10.2, 10.4, 10.5)
        case .settingsWordRow: (.settings, "Your word")
        case .settingsWordHelp: (.settings, "Used across the app and in anything you share. Reminders use discreet text instead.")
        case .settingsThemeRow: (.settings, "Theme")
        // The Costume swatch and its row (docs/costume-launch/README.md, section 4).
        // The variants' names are their themes' names, as for the other themes.
        case .settingsThemeCostume: (.settings, "Costume")
        case .settingsThemeCostumeHint: (.settings, "Choose Shuffle or one costume.")
        case .settingsThemeShuffle: (.settings, "Shuffle")
        case .settingsThemeShuffleHint: (.settings, "Picks a different costume each time the app starts.")
        case .settingsPlayStartUp: (.settings, "Play start-up")
        case .settingsPlayStartUpHint: (.settings, "Closes Settings and plays the costume’s start-up animation on Today.")
        case .settingsTrackersRow: (.settings, "Trackers")
        case .settingsTrackersHelp: (.settings, "Switch off anything you don’t want to track. Switching a tracker off hides it and keeps what you’ve already logged.")
        case .settingsRemindersRow: (.settings, "Reminders")
        case .settingsRemindersToggle: (.settings, "Turn on reminders")
        case .settingsReminderExpectedSoon: (.settings, "{Bleed} expected soon")
        case .settingsReminderDailyLog: (.settings, "Daily log")
        case .settingsReminderMedication: (.settings, "Medication")
        case .settingsReminderTime: (.settings, "Time")
        case .settingsReminderDaysAhead: (.settings, "Days ahead")
        case .settingsReminderCustomText: (.settings, "Your own text")
        case .settingsReminderDiscreetHelp: (.settings, "Reminders use discreet text unless you write your own, so a glance at your lock screen gives nothing away.")
        case .settingsAppLockRow: (.settings, "App lock")
        case .settingsAppLockPasscode: (.settings, "Lock with a passcode")
        case .settingsAppLockBiometrics: (.settings, "Unlock with Face ID or Touch ID")
        case .settingsAppLockHelp: (.settings, "If you forget your passcode, it can’t be reset.")
        case .settingsPauseRow: (.settings, "Pause predictions")
        case .settingsResumeRow: (.settings, "Resume predictions")
        case .settingsPauseHelp: (.settings, "While paused you can still log anything. Predicted dates and the “expected soon” reminder are hidden.")
        case .settingsExportRow: (.settings, "Export your data")
        case .settingsExportCSV: (.settings, "Export as CSV")
        case .settingsExportJSON: (.settings, "Export as JSON")
        case .settingsExportFailed: (.settings, "Couldn’t export your data. Nothing has changed.")
        case .privacySummary: (.settings, Self.privacySummaryText)
        case .settingsDeleteRow: (.settings, "Delete everything")
        case .settingsDeleteConfirmTitle: (.settings, "Delete everything?")
        case .settingsDeleteConfirmBody: (.settings, "This erases all your data from this phone and ends all sharing. This cannot be undone.")
        case .settingsDeleteFinishing: (.settings, "Finishing deletion…")
        case .settingsDeleteAwaitingServer: (.settings, "Your data is erased from this phone. Sharing has not ended yet and will end when you are back online.")
        // Added in task 8.10 for the parts the design leaves open: section
        // headings, row summaries, permission and biometric explanations, the
        // export note, and the delete confirmation and progress screens.
        case .settingsSectionYou: (.settings, "You")
        case .settingsSectionPredictions: (.settings, "Predictions")
        case .settingsSectionPrivacy: (.settings, "Privacy and security")
        case .settingsSectionData: (.settings, "Your data")
        case .settingsAboutHelp: (.settings, "Both are optional. Only you and the people you share with see them.")
        case .settingsTrackersCount: (.settings, "{count} of {total} on")
        case .settingsRemindersOn: (.settings, "On")
        case .settingsRemindersOff: (.settings, "Off")
        case .settingsReminderDeclined: (.settings, "Notifications weren’t allowed, so reminders are off. You can allow them for this app in iOS Settings.")
        case .settingsReminderSystemOff: (.settings, "Notifications are off for this app in iOS Settings, so no reminders can arrive. Turn them on there to get reminders.")
        case .settingsOpenSystemSettings: (.settings, "Open iOS Settings")
        case .settingsReminderDaysAheadHelp: (.settings, "How many days before your next {bleed} might start")
        case .settingsAppLockChange: (.settings, "Change passcode")
        case .settingsBiometricsNotTurnedOn: (.settings, "Face ID or Touch ID wasn’t turned on. You can try again, and your passcode still works.")
        case .settingsExportHelp: (.settings, "A file with everything you’ve logged and your settings, to keep or send wherever you like. It never includes your passcode or sharing keys.")
        case .settingsDeleteRowHelp: (.settings, "Erases your data from this phone and ends all sharing.")
        case .settingsDeletePasscodeNote: (.settings, "You’ll enter your app passcode to confirm.")
        case .settingsDeletePasscodeTitle: (.settings, "Enter your passcode to delete everything")
        case .settingsDeleteNotDeleted: (.settings, "Nothing was deleted. Try again.")
        case .settingsDeleteFinishingBody: (.settings, "Your data can no longer be read. The last files are being removed from this phone.")
        case .settingsDeleteTryAgain: (.settings, "Try again")
        case .settingsDeleteRetryNote: (.settings, "The app keeps trying by itself.")
        case .settingsDeleteErasedTitle: (.settings, "Everything is deleted")
        case .settingsDeleteErasedBody: (.settings, "Your data is gone from this phone and all sharing has ended.")
        case .settingsDeleteStartAgain: (.settings, "Start again")

        // Circle (Req 8.1, 8.2, 8.14, 8.15, 8.16, 8.18)
        case .circleIntro: (.circle, "Nothing is shared until you switch it on, one person and one category at a time.")
        case .circleApprovalTitle: (.circle, "{label} accepted your invite")
        case .circleApprovalBody: (.circle, "They chose the name {name}. Check their screen shows the same code before you approve.")
        case .circleApprove: (.circle, "Approve")
        case .circleDecline: (.circle, "Decline")
        case .circleCouldNotConfirmTitle: (.circle, "Couldn’t confirm this person")
        case .circleCouldNotConfirmBody: (.circle, "The code they entered doesn’t match. Reject this request and they can try again.")
        case .circleReject: (.circle, "Reject")
        case .circleInviteDead: (.circle, "This invite can’t be used any more. Add {label} again to make a new one.")
        case .circleStatusActive: (.circle, "Active")
        case .circleStatusInvited: (.circle, "Invited · waiting for them to accept")
        case .circleAddPerson: (.circle, "Add a person")
        case .circleStopAll: (.circle, "Stop all sharing")
        case .circleStopAllHelp: (.circle, "Removes everyone at once. Nobody is told.")
        case .circleStopAllConfirmTitle: (.circle, "Stop sharing with everyone?")
        case .circleStopAllConfirmBody: (.circle, "Everyone in your Circle loses access the next time their app checks in. Nobody is told.")

        // Add a person (Req 8.2, 8.3, 8.5, 8.6)
        case .addPersonTitle: (.circle, "Add a person")
        case .addPersonLabelField: (.circle, "What do you call them?")
        case .addPersonLabelPlaceholder: (.circle, "A name, or however you think of them")
        case .addPersonLabelHelp: (.circle, "Only you see this label.")
        case .addPersonCategoriesTitle: (.circle, "What they can see")
        case .addPersonCategoriesCount: (.circle, "{count} of 7 on")
        case .addPersonCategoriesHelp: (.circle, "Everything starts off. Change it any time.")
        case .categoryCyclePhase: (.circle, "Cycle phase and prediction")
        case .categoryCyclePhaseHelp: (.circle, "Cycle day and your next predicted dates")
        case .categoryBleedDays: (.circle, "{Bleed} days")
        case .categoryBleedDaysHelp: (.circle, "The days you log your {bleed}")
        case .categoryMoodEnergy: (.circle, "Mood and energy")
        // Changed at step 25e in Diya's wording, with the trackers these
        // categories now carry.
        case .categoryMoodEnergyHelp: (.circle, "Mood, energy, sleep and activity")
        case .categoryPainSymptoms: (.circle, "Pain and symptoms")
        case .categoryPainSymptomsHelp: (.circle, "Pain, symptoms, discharge and digestion")
        case .categorySexual: (.circle, "Sexual activity and sex drive")
        case .categorySexualHelp: (.circle, "Only if you track them")
        case .categoryMedication: (.circle, "Medication and hormones")
        case .categoryMedicationHelp: (.circle, "What you mark as taken")
        case .categoryNotes: (.circle, "Notes")
        case .categoryNotesHelp: (.circle, "Only notes you mark as shareable")
        case .addPersonPreviewButton: (.circle, "Preview what {label} sees")
        case .addPersonCreateInvite: (.circle, "Create invite")

        // Preview and invite (Req 8.4, 8.8, 8.17)
        case .previewTitle: (.circle, "What {label} sees")
        case .previewBody: (.circle, "This is exactly what appears in {label}’s app. Nothing else is sent.")
        case .previewSwitchOffNote: (.circle, "Switch a category off and it disappears from {label}’s view the next time their app checks in.")
        case .previewChange: (.circle, "Change what {label} sees")
        case .previewLooksRight: (.circle, "Looks right, create invite")
        case .inviteTitle: (.circle, "Invite {label}")
        case .inviteBody: (.circle, "Send the link and the code by two different routes. If someone else sees the link, they still can’t join without the code.")
        case .inviteStepLinkTitle: (.circle, "Send the link")
        case .inviteStepLinkBody: (.circle, "By message, email or any app you like. It works once and expires in 7 days.")
        case .inviteShareLink: (.circle, "Share link")
        case .inviteStepCodeTitle: (.circle, "Tell them this code another way")
        case .inviteStepCodeBody: (.circle, "Say it out loud, or send it in a different app from the link.")
        case .inviteApprovePanel: (.circle, "Then you approve them. When {label} joins, you’ll see the name they chose and a short check code. Nothing is shared until you approve.")

        // Person detail (Req 8.9, 8.16)
        case .personRemove: (.circle, "Remove {label}")
        case .personRemoveConfirmTitle: (.circle, "Remove {label} from your Circle?")
        case .personRemoveConfirmBody: (.circle, "They lose access the next time their app checks in. They aren’t told.")
        // Added in task 8.8 where the design has no wording (person detail,
        // the invite states and the "Stop all sharing" confirmation are not
        // designed yet). Draft: listed in docs/end-of-cycle-checks.md, "Draft
        // copy needs a review".
        case .circleStatusAwaitingApproval: (.circle, "Accepted · waiting for you to approve")
        case .circleInviteNotSent: (.circle, "The invite wasn’t sent. Check your connection, then try again.")
        case .circleTryAgain: (.circle, "Try again")
        case .circleNewInvite: (.circle, "Make a new invite")
        case .circleShowInvite: (.circle, "Show the link and code")
        case .circleActionFailed: (.circle, "Couldn’t do that right now. Check your connection and try again.")
        case .circleStopAllPending:
            (.circle, "Sharing hasn’t stopped yet because the app couldn’t reach our server. It stops for everyone the next time the app is open and online.")
        // Added in task 8.15: the "Shared with me" row at the bottom of Circle,
        // under the heading "Shared with me", naming who shares with this
        // phone. `{names}` is a list such as "Alex and Jo", which can end in
        // "someone else" or "{count} others" for connections with no name yet.
        // Draft: listed in docs/end-of-cycle-checks.md, "Draft copy needs a review".
        case .circleSharedWithMeOne: (.circle, "{name} shares with you")
        case .circleSharedWithMeMany: (.circle, "{names} share with you")
        case .circleSharedWithMeSomeone: (.circle, "Someone shares with you")
        case .circleSharedWithMePeople: (.circle, "{count} people share with you")
        case .circleSharedWithMeSomeoneElse: (.circle, "someone else")
        case .circleSharedWithMeOthers: (.circle, "{count} others")

        // Viewer (Req 8.10, 8.11, 8.12, 8.16, 12.3, 12.4). `{bleed}` is the owner's word.
        case .viewerTitle: (.viewer, "Shared with me")
        case .viewerIntro: (.viewer, "What people choose to share with you. Nothing here can be changed from your phone.")
        case .viewerNameWithPronouns: (.viewer, "{name} · {pronouns}")
        case .viewerUpdatedJustNow: (.viewer, "Updated just now")
        case .viewerLastUpdated: (.viewer, "Last updated {time}")
        case .viewerOffline: (.viewer, "You’re offline. This is what {name} last shared.")
        case .viewerChecking: (.viewer, "Checking for changes…")
        case .viewerNothingToShow: (.viewer, "Nothing to show right now.")
        case .viewerNextBleed: (.viewer, "Next {bleed} in {range} days")
        // Added at step 25b (docs/end-of-cycle-checks.md, "The Viewer card
        // counts days wrongly near the next period"): a count of one, and a
        // predicted range that has started and not ended. Draft: listed in
        // "Draft copy needs a review".
        case .viewerNextBleedOneDay: (.viewer, "Next {bleed} in 1 day")
        case .viewerNextBleedAnyDayNow: (.viewer, "Next {bleed} expected any day now")
        // Added in task 8.8 for the Viewer card in Circle's preview, under a
        // category's latest days. Draft, like the Circle lines above.
        case .viewerMoreEntries: (.viewer, "{count} more in the last 90 days")
        case .viewerTrackPrompt: (.viewer, "Want to track your own cycle?")
        case .viewerStartTracking: (.viewer, "Start tracking")

        // Viewer first run (Req 8.4, 8.17, 8.18)
        case .viewerInviteUnusable: (.viewer, "This invite can’t be used")
        case .viewerInviteUnusableBody: (.viewer, "Ask the person who sent it for a new one.")
        case .viewerEnterCodeTitle: (.viewer, "Enter the code")
        case .viewerEnterCodeBody: (.viewer, "The person who invited you has an 8-character code for you. Ask them for it, then type it here.")
        case .viewerNameTitle: (.viewer, "What name should they see?")
        case .viewerNameHelp: (.viewer, "They’ll see this before they approve you.")
        case .viewerCheckCodeTitle: (.viewer, "Your check code")
        case .viewerCheckCodeBody: (.viewer, "They’ll see the same code on their screen. If the codes match, they can approve you.")
        case .viewerWaiting: (.viewer, "Waiting for them to approve you")
        // "Remove this invite" and "Couldn't connect yet" are the design's
        // wording (Invite flow, Error Handling).
        case .viewerRemoveInvite: (.viewer, "Remove this invite")
        case .viewerCouldNotConnectTitle: (.viewer, "Couldn’t connect yet")
        case .viewerCouldNotConnectBody: (.viewer, "Check the code with the person who invited you, then enter it again.")
        // Added in task 8.9 where the design has none (the Viewer's first run
        // and "Shared with me" without a name are not designed yet). Draft:
        // listed in docs/end-of-cycle-checks.md, "Draft copy needs a review".
        case .viewerCodeField: (.viewer, "Invite code")
        case .viewerNamePlaceholder: (.viewer, "A name, or however they know you")
        case .viewerNotReached:
            (.viewer, "Couldn’t reach the server. The app keeps trying while this screen is open, and each time the app opens.")
        case .viewerUnnamedOwner: (.viewer, "Someone who shares with you")
        case .viewerOfflineNoName: (.viewer, "You’re offline. This is what was last shared.")
        case .viewerReminderRow: (.viewer, "Reminder")
        case .viewerReminderOff: (.viewer, "Off")
        case .viewerReminderSummaryOne: (.viewer, "1 day before, {time}")
        case .viewerReminderSummaryMany: (.viewer, "{count} days before, {time}")
        case .viewerReminderNoDate: (.viewer, "No upcoming date")
        case .viewerReminderTitle: (.viewer, "Reminder for {name}")
        case .viewerReminderTitleNoName: (.viewer, "Reminder")
        case .viewerReminderSwitch: (.viewer, "Remind me before {name}’s next {bleed}")
        case .viewerReminderSwitchNoName: (.viewer, "Remind me before the next {bleed}")
        case .viewerReminderDaysBefore: (.viewer, "Days before")
        case .viewerReminderNoDateNote: (.viewer, "There’s no upcoming date right now, so nothing is planned. The reminder keeps your choices.")
        case .circlePredictionReminderNote: (.circle, "People who see your prediction can set a reminder for it.")

        // Lock screen and passcode flows (Req 9.4, 9.5). Shown before anything is
        // unlocked, so no entry names the app's purpose, the user or their data.
        // `{time}` is a formatted wait: "0:45" on screen, "45 seconds" for VoiceOver.
        case .lockTitle: (.lock, "Enter your passcode")
        case .lockWrongPasscode: (.lock, "Wrong passcode. Try again.")
        case .lockWrongPasscodeWait: (.lock, "Wrong passcode. Try again in {time}.")
        case .lockTryAgainIn: (.lock, "Try again in {time}")
        case .lockTryAgainNow: (.lock, "You can try again now.")
        case .lockCheckFailed: (.lock, "Couldn’t check your passcode. Try again.")
        case .lockBiometricsChanged: (.lock, "Face ID or Touch ID changed on this phone, so enter your passcode. You can turn it back on in Settings.")
        case .lockBiometricReason: (.lock, "Unlock the app")
        case .lockBiometricFallback: (.lock, "Enter passcode")
        case .lockUnlockFaceID: (.lock, "Unlock with Face ID")
        case .lockUnlockTouchID: (.lock, "Unlock with Touch ID")
        case .lockUnlockOpticID: (.lock, "Unlock with Optic ID")
        case .lockDigitsEntered: (.lock, "{count} of {total} digits entered")
        case .lockDelete: (.lock, "Delete")
        case .passcodeSetTitle: (.lock, "Choose a passcode")
        case .passcodeSetBody: (.lock, "Pick 4 digits you’ll remember. If you forget them, the passcode can’t be reset.")
        case .passcodeConfirmTitle: (.lock, "Enter it again")
        case .passcodeMismatch: (.lock, "Those didn’t match. Choose a passcode again.")
        case .passcodeCurrentTitle: (.lock, "Enter your current passcode")
        case .passcodeNewTitle: (.lock, "Choose a new passcode")
        case .passcodeTurnOffTitle: (.lock, "Enter your passcode to turn the lock off")
        case .passcodeSaveFailed: (.lock, "Couldn’t save your passcode. Try again.")
        }
    }

    /// Plain-language privacy summary, reachable from onboarding and Settings
    /// (Req 9.9: at most 200 words, and says data can't be recovered from a lost or
    /// replaced phone).
    private static let privacySummaryText = """
        What you log stays on this phone. You don’t need an account, and we never ask for your email.

        There are no ads, and nothing you log goes to analytics or to any other company.

        If you share with someone, the app sets up an account with no name or email, and encrypts what you share before it leaves your phone. Only the people you choose can read it. Our server can’t. It can see which accounts share with each other and when updates happen, but not what’s in them.

        You can stop sharing with anyone at any time. They lose access the next time their app checks in. We can’t take back what someone has already seen.

        Nothing is backed up. If you lose or replace your phone, your data can’t be recovered. If you forget your app passcode, it can’t be reset.

        You can export all your data, or delete everything, whenever you like.
        """
}

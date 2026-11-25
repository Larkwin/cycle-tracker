import CycleCore
import CycleFeatures
import Foundation

/// The daily entry's strings: catalogue copy filled with the user's word
/// (Req 7.2), option names, and the date title in the user's locale. Every
/// sentence comes from `Copy`.
struct DailyEntryText {
    let lexicon: Lexicon
    let locale: Locale
    let timeZone: TimeZone

    func callAsFunction(_ copy: Copy, _ values: [CopyArgument: String] = [:]) -> String {
        render(copy, lexicon: lexicon, values: values)
    }

    /// The title: "Wednesday 11 November", in the device's locale.
    func dateTitle(_ day: LocalDay) -> String {
        let parts = LocalDayCalendar.components(of: day)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        // Noon, so formatting never slips a day.
        let date = calendar.date(from: DateComponents(year: parts.year, month: parts.month, day: parts.day, hour: 12))
            ?? Date(timeIntervalSince1970: 0)
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.setLocalizedDateFormatFromTemplate("EEEEdMMMM")
        return formatter.string(from: date)
    }

    // MARK: Card titles

    /// The bleed card reads "{Bleed} flow" with the flow levels, and
    /// "{Bleed}" when the flow tracker is off.
    func title(_ card: DailyEntryCard, showsFlowLevels: Bool = true) -> String {
        switch card {
        case .bleed: showsFlowLevels ? self(.trackerFlow) : self(.calendarKeyBleed)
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

    // MARK: Options

    func option(_ level: FlowLevel) -> String {
        switch level {
        case .spotting: self(.flowSpotting)
        case .light: self(.flowLight)
        case .medium: self(.flowMedium)
        case .heavy: self(.flowHeavy)
        }
    }

    func option(_ level: PainLevel) -> String {
        switch level {
        case .noPain: self(.painNone)
        case .mild: self(.painMild)
        case .moderate: self(.painModerate)
        case .strong: self(.painStrong)
        }
    }

    func option(_ symptom: Symptom) -> String {
        switch symptom {
        case .cramps: self(.symptomCramps)
        case .headache: self(.symptomHeadache)
        case .backache: self(.symptomBackache)
        case .tenderChest: self(.symptomTenderChest)
        case .acne: self(.symptomAcne)
        case .fatigue: self(.symptomFatigue)
        case .cravings: self(.symptomCravings)
        case .hotFlushes: self(.symptomHotFlushes)
        case .brainFog: self(.symptomBrainFog)
        case .noSymptoms: self(.symptomNone)
        }
    }

    func option(_ mood: Mood) -> String {
        switch mood {
        case .calm: self(.moodCalm)
        case .happy: self(.moodHappy)
        case .confident: self(.moodConfident)
        case .sensitive: self(.moodSensitive)
        case .low: self(.moodLow)
        case .irritable: self(.moodIrritable)
        case .anxious: self(.moodAnxious)
        case .stressed: self(.moodStressed)
        case .moodSwings: self(.moodMoodSwings)
        case .unmotivated: self(.moodUnmotivated)
        }
    }

    func option(_ activity: PhysicalActivity) -> String {
        switch activity {
        case .walking: self(.activityWalking)
        case .running: self(.activityRunning)
        case .cycling: self(.activityCycling)
        case .swimming: self(.activitySwimming)
        case .yogaOrStretching: self(.activityYogaOrStretching)
        case .strengthTraining: self(.activityStrengthTraining)
        case .dancing: self(.activityDancing)
        case .teamSports: self(.activityTeamSports)
        case .restDay: self(.activityRestDay)
        }
    }

    func option(_ digestion: Digestion) -> String {
        switch digestion {
        case .nausea: self(.digestionNausea)
        case .bloating: self(.digestionBloating)
        case .gas: self(.digestionGas)
        case .constipation: self(.digestionConstipation)
        case .diarrhoea: self(.digestionDiarrhoea)
        case .heartburn: self(.digestionHeartburn)
        case .stomachAche: self(.digestionStomachAche)
        case .lossOfAppetite: self(.digestionLossOfAppetite)
        case .allNormal: self(.digestionAllNormal)
        }
    }

    func option(_ result: PregnancyTestResult) -> String {
        switch result {
        case .positive: self(.pregnancyTestPositive)
        case .negative: self(.pregnancyTestNegative)
        case .unclear: self(.pregnancyTestUnclear)
        }
    }

    func option(_ choice: SexualActivityChoice) -> String {
        self(choice.copy)
    }

    func option(_ level: EnergyLevel) -> String {
        switch level {
        case .low: self(.energyLow)
        case .okay: self(.energyOkay)
        case .high: self(.energyHigh)
        }
    }

    func option(_ quality: SleepQuality) -> String {
        switch quality {
        case .poor: self(.sleepPoor)
        case .okay: self(.sleepOkay)
        case .good: self(.sleepGood)
        }
    }

    func option(_ discharge: Discharge) -> String {
        switch discharge {
        case .noDischarge: self(.dischargeNone)
        case .sticky: self(.dischargeSticky)
        case .creamy: self(.dischargeCreamy)
        case .watery: self(.dischargeWatery)
        case .stretchy: self(.dischargeStretchy)
        case .clumpy: self(.dischargeClumpy)
        case .unusualColour: self(.dischargeUnusualColour)
        case .unusualSmell: self(.dischargeUnusualSmell)
        case .other: self(.dischargeOther)
        }
    }

    func option(_ level: SexDriveLevel) -> String {
        switch level {
        case .low: self(.sexDriveLow)
        case .okay: self(.sexDriveOkay)
        case .high: self(.sexDriveHigh)
        }
    }
}

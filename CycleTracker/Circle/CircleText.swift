import CycleCore
import CycleFeatures
import Foundation

/// The Circle screens' strings: catalogue copy filled with the user's word
/// (Req 7.2) and the person's label, and numbers in the user's locale. Every
/// sentence comes from `Copy`.
struct CircleText {
    let lexicon: Lexicon
    var locale: Locale = .current

    func callAsFunction(_ copy: Copy, _ values: [CopyArgument: String] = [:]) -> String {
        render(copy, lexicon: lexicon, values: values)
    }

    /// `copy` with `{label}` filled in. A label with nothing visible yet
    /// shows as "…", which only the disabled buttons on "Add a person" show.
    func callAsFunction(_ copy: Copy, label: String) -> String {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        return self(copy, [.label: trimmed.isEmpty ? "…" : trimmed])
    }

    func number(_ value: Int) -> String {
        value.formatted(.number.locale(locale))
    }

    /// "{count} of 7 on".
    func categoriesOn(_ categories: Set<ShareCategory>) -> String {
        self(.addPersonCategoriesCount, [.count: number(categories.count)])
    }

    // MARK: Categories (Req 8.5)

    func name(_ category: ShareCategory) -> String {
        switch category {
        case .cycleAndPrediction: self(.categoryCyclePhase)
        case .bleedDays: self(.categoryBleedDays)
        case .moodAndEnergy: self(.categoryMoodEnergy)
        case .painAndSymptoms: self(.categoryPainSymptoms)
        case .sexualActivityAndSexDrive: self(.categorySexual)
        case .medicationAndHormones: self(.categoryMedication)
        case .notes: self(.categoryNotes)
        }
    }

    func help(_ category: ShareCategory) -> String {
        switch category {
        case .cycleAndPrediction: self(.categoryCyclePhaseHelp)
        case .bleedDays: self(.categoryBleedDaysHelp)
        case .moodAndEnergy: self(.categoryMoodEnergyHelp)
        case .painAndSymptoms: self(.categoryPainSymptomsHelp)
        case .sexualActivityAndSexDrive: self(.categorySexualHelp)
        case .medicationAndHormones: self(.categoryMedicationHelp)
        case .notes: self(.categoryNotesHelp)
        }
    }

    // MARK: People

    /// The line under a person's label.
    func status(_ person: CirclePerson) -> String {
        switch person.status {
        case .active: self(.circleStatusActive)
        case .invited: self(.circleStatusInvited)
        case .awaitingApproval: self(.circleStatusAwaitingApproval)
        case .couldNotConfirm: self(.circleCouldNotConfirmTitle)
        case .inviteNotSent: self(.circleInviteNotSent)
        case .inviteEnded: self(.circleInviteDead, label: person.label)
        }
    }

    func failure(_ failure: CircleFailure) -> String {
        switch failure {
        case .couldNotSave: self(.commonSaveFailed)
        case .couldNotReach: self(.circleActionFailed)
        }
    }

    /// The initial on a person's avatar: the label's first character.
    static func initial(_ label: String) -> String {
        label.trimmingCharacters(in: .whitespacesAndNewlines).first.map { String($0).uppercased() } ?? ""
    }
}

import CycleCore
import CycleFeatures
import CycleTheme
import SwiftUI

/// Your word (design.md, artboard "2 · Your word"; Req 1.8, 1.9, 1.11, 7.2):
/// "Step 1 of 3", the heading, `WordPicker` with "Bleed" preselected and the
/// live example, "Continue", and "Skip and use “bleed”".
///
/// Continue with a reserved word stays on the screen: the explanation is
/// already under the field, and VoiceOver announces it with an error haptic.
struct OnboardingWordView: View {
    @Bindable var model: OnboardingViewModel
    let text: OnboardingText

    var body: some View {
        OnboardingScreen {
            VStack(alignment: .leading, spacing: 20) {
                OnboardingStepHeader(number: 1, total: OnboardingStep.questionCount, text: text,
                                     onBack: model.goBack)
                OnboardingHeading(title: text(.wordHeading), message: text(.wordBody))
                WordPicker(selection: model.word, label: text(.wordHeading),
                           onChoose: { model.chooseWord($0) }, onType: { model.editOwnWord($0) })
            }
        } actions: {
            PrimaryButton(text(.commonContinue)) {
                if !model.continueFromWord(), case .reserved(let typed) = model.word.outcome {
                    AccessibilityNotification.Announcement(text(.wordReserved, [.typed: typed])).post()
                }
            }
            OnboardingLinkButton(text(.wordSkip), action: model.skip)
        }
        .sensoryFeedback(.error, trigger: model.wordRefusals)
        .accessibilityAction(.escape, model.goBack)
    }
}

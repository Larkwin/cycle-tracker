import CycleCore
import CycleFeatures
import CycleTheme
import SwiftUI

/// Your cycle (design.md, artboard "3 · Your cycle"; Req 1.4, 1.5, 1.10):
/// "Step 2 of 3", a card for the last start (a date button and "I'm not
/// sure"), a card for the usual length (a − / + stepper from 10 to 90 days,
/// starting at 28, and "I'm not sure"), the panel saying predictions start
/// with the first logged {bleed}, "Continue" and "Skip".
///
/// "I'm not sure" dims and disables its answer; turning it off brings the
/// answer back. The questions use the word chosen on the previous step.
struct OnboardingCycleView: View {
    @Bindable var model: OnboardingViewModel
    let text: OnboardingText

    @Environment(\.theme) private var theme
    @Environment(\.motionPolicy) private var motion
    @State private var showsDatePicker = false

    var body: some View {
        OnboardingScreen {
            VStack(alignment: .leading, spacing: 20) {
                OnboardingStepHeader(number: 2, total: OnboardingStep.questionCount, text: text,
                                     onBack: model.goBack)
                OnboardingHeading(title: text(.cycleHeading), message: text(.cycleBody))
                lastStartCard
                lengthCard
                InfoPanel(text(.cyclePredictionsPanel), symbol: .info)
            }
        } actions: {
            PrimaryButton(text(.commonContinue), action: model.continueFromCycle)
            OnboardingLinkButton(text(.commonSkip), action: model.skip)
        }
        .accessibilityAction(.escape, model.goBack)
        .sheet(isPresented: $showsDatePicker) {
            OnboardingDateSheet(
                title: text(.cycleLastStartQuestion),
                doneTitle: text(.commonDone),
                initial: text.date(model.lastStart ?? model.today),
                latest: text.endOfDay(model.today)
            ) { picked in
                model.setLastStart(text.localDay(picked))
                motion.perform(.sheet) { showsDatePicker = false }
            }
        }
    }

    private var lastStartCard: some View {
        let question = text(.cycleLastStartQuestion)
        return Card {
            VStack(alignment: .leading, spacing: 14) {
                questionTitle(question)
                OnboardingDateButton(title: model.lastStart.map(text.longDate) ?? text(.cycleChooseDate)) {
                    motion.perform(.sheet) { showsDatePicker = true }
                }
                .dimmed(model.lastStartNotSure)
                OnboardingNotSureToggle(title: text(.commonNotSure), isOn: $model.lastStartNotSure)
            }
            .themedAnimation(.fade, value: model.lastStartNotSure)
        }
        .accessibilityElement(children: .contain)
    }

    private var lengthCard: some View {
        let question = text(.cycleLengthQuestion)
        return Card {
            VStack(alignment: .leading, spacing: 14) {
                questionTitle(question)
                OnboardingLengthStepper(
                    value: model.typicalLength, text: text,
                    canShorten: model.canShorten, canLengthen: model.canLengthen,
                    onShorten: model.shortenCycle, onLengthen: model.lengthenCycle
                )
                .dimmed(model.lengthNotSure)
                Text(text(.cycleLengthHelp))
                    .themeFont(.bodySmall)
                    .foregroundStyle(theme.colors.muted)
                    .fixedSize(horizontal: false, vertical: true)
                OnboardingNotSureToggle(title: text(.commonNotSure), isOn: $model.lengthNotSure)
            }
            .themedAnimation(.fade, value: model.lengthNotSure)
        }
        .accessibilityElement(children: .contain)
    }

    private func questionTitle(_ question: String) -> some View {
        Text(question)
            .themeFont(.bodyStrong)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}

private extension View {
    /// "I'm not sure" is on: the answer is shown faded and cannot be changed.
    /// VoiceOver reads it as dimmed.
    func dimmed(_ isDimmed: Bool) -> some View {
        disabled(isDimmed).opacity(isDimmed ? 0.4 : 1)
    }
}

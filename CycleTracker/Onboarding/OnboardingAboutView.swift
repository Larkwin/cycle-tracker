import CycleCore
import CycleFeatures
import CycleTheme
import SwiftUI

/// About you (design.md, artboard "4 · About you"; Req 1.2, 1.7): "Step 3 of
/// 3", free-text fields for a name and pronouns, the panel with a lock icon
/// saying nothing leaves the phone, "Finish" and "Skip".
///
/// It never asks for gender, sex, orientation or relationship status
/// (Req 1.2). Both buttons store the answers and end onboarding; they do
/// nothing while that write runs. If it fails, "Couldn't save, try again"
/// shows and is announced, and both buttons work again.
struct OnboardingAboutView: View {
    @Bindable var model: OnboardingViewModel
    let text: OnboardingText
    let onFinish: () -> Void
    let onSkip: () -> Void

    private enum Field: Hashable {
        case name, pronouns
    }

    @Environment(\.theme) private var theme
    @FocusState private var focus: Field?

    var body: some View {
        OnboardingScreen {
            VStack(alignment: .leading, spacing: 20) {
                OnboardingStepHeader(number: 3, total: OnboardingStep.questionCount, text: text,
                                     onBack: model.goBack)
                OnboardingHeading(title: text(.aboutHeading), message: text(.aboutBody))
                // At most 40 characters each: the model takes no more.
                OnboardingTextField(label: text(.aboutNameLabel), placeholder: text(.aboutNamePlaceholder),
                                    text: Binding(get: { model.name }, set: { model.editName($0) }),
                                    focus: $focus, field: .name)
                    .textContentType(.nickname)
                    .textInputAutocapitalization(.words)
                    .submitLabel(.next)
                    .onSubmit { focus = .pronouns }
                OnboardingTextField(label: text(.aboutPronounsLabel), placeholder: text(.aboutPronounsPlaceholder),
                                    text: Binding(get: { model.pronouns }, set: { model.editPronouns($0) }),
                                    focus: $focus, field: .pronouns)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { focus = nil }
                InfoPanel(text(.aboutPrivacyPanel), symbol: .lock)
            }
        } actions: {
            if model.saveFailed {
                Label(text(.commonSaveFailed), symbol: .info)
                    .themeFont(.bodySmall)
                    .foregroundStyle(theme.colors.muted)
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 6)
            }
            PrimaryButton(text(.aboutFinish)) {
                focus = nil
                onFinish()
            }
            OnboardingLinkButton(text(.commonSkip)) {
                focus = nil
                onSkip()
            }
        }
        .disabled(model.isFinishing)
        .accessibilityAction(.escape, model.goBack)
        .onChange(of: model.saveFailed) { _, failed in
            if failed { AccessibilityNotification.Announcement(text(.commonSaveFailed)).post() }
        }
    }
}

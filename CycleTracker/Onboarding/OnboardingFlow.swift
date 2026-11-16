import CycleCore
import CycleFeatures
import CycleTheme
import SwiftUI

/// The first run in tracker mode (design.md, "Navigation map"): Welcome →
/// Your word → Your cycle → About you, then `onFinished`, which the app root
/// (task 10.1) uses to show Today in its no-prediction state.
///
/// - Four screens at most before Today (Req 1.1). Every step after Welcome
///   has Skip (Req 1.4, 1.8), and nothing asks for an account or an email
///   (Req 1.6).
/// - The view model writes only when About you is finished or skipped, and
///   `onFinished` runs once that write has succeeded.
/// - Steps cross-fade with the `.fade` motion token, and change instantly
///   with Reduce Motion on (Req 11.5). VoiceOver's escape gesture goes back
///   a step, and each question screen moves VoiceOver to "Step N of 3".
/// - Welcome's link opens `PrivacySummaryView` in a sheet (Req 9.9).
///
/// The app root decides whether to show this with
/// `OnboardingViewModel.needsOnboarding(settings:)`, and builds the view
/// model inside the unlocked scope on the user's `LogStore`.
struct OnboardingFlow: View {
    @Bindable var model: OnboardingViewModel
    let onFinished: () -> Void

    @Environment(\.theme) private var theme
    @Environment(\.motionPolicy) private var motion
    @Environment(\.locale) private var locale
    @Environment(\.timeZone) private var timeZone
    @State private var showsPrivacy = false

    /// The word chosen so far fills `{bleed}` on the later screens.
    private var text: OnboardingText {
        OnboardingText(lexicon: Lexicon(periodWord: model.answers.periodWord), locale: locale, timeZone: timeZone)
    }

    var body: some View {
        let text = self.text
        ZStack {
            stepView(text)
                .id(model.step)
                .transition(.opacity)
        }
        .themedAnimation(.fade, value: model.step)
        .background(theme.colors.ground.ignoresSafeArea())
        .sheet(isPresented: $showsPrivacy) {
            PrivacySummaryView {
                motion.perform(.sheet) { showsPrivacy = false }
            }
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(theme.shapes.cardCornerRadius)
            .presentationBackground(theme.colors.ground)
        }
        .sensoryFeedback(.success, trigger: model.isFinished) { _, finished in finished }
        .onChange(of: model.isFinished) { _, finished in
            if finished { onFinished() }
        }
    }

    @ViewBuilder
    private func stepView(_ text: OnboardingText) -> some View {
        switch model.step {
        case .welcome:
            OnboardingWelcomeView(text: text, onGetStarted: model.start) {
                motion.perform(.sheet) { showsPrivacy = true }
            }
        case .word:
            OnboardingWordView(model: model, text: text)
        case .cycle:
            OnboardingCycleView(model: model, text: text)
        case .about:
            OnboardingAboutView(model: model, text: text, onFinish: finish, onSkip: skipAndFinish)
        }
    }

    private func finish() {
        let model = self.model
        Task { try? await model.finish() }
    }

    private func skipAndFinish() {
        let model = self.model
        Task { try? await model.skipAndFinish() }
    }
}

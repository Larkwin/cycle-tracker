import CycleCore
import CycleFeatures
import CycleTheme
import SwiftUI

/// What the app shows from the moment delete everything is confirmed until
/// the user starts again (Req 9.7, 9.10; design.md, "Delete everything" and
/// the error handling table). The app root (task 10.1) shows it in place of
/// everything else while `DeleteExecutor.status.phase != .intact`, at launch
/// too, and never opens the log store meanwhile.
///
/// It shows no user data: no word, no name, no dates, only fixed copy in the
/// default theme.
///
/// - Finishing: "Finishing deletion…", while the last files go.
/// - Awaiting the server: "Your data is erased from this phone. Sharing has
///   not ended yet and will end when you are back online.", "The app keeps
///   trying by itself." and "Try again". The executor retries with backoff;
///   "Try again" and coming back to the foreground cut the wait short.
/// - Erased: "Everything is deleted" and "Start again".
///
/// Each new stage is announced to VoiceOver.
struct SettingsDeleteProgressView: View {
    let stage: DeleteProgressStage?
    var onTryAgain: () -> Void = {}
    var onStartAgain: () -> Void = {}
    /// Each "Try again", for the haptic.
    var retryRequests = 0

    @Environment(\.theme) private var theme
    @ScaledMetric(relativeTo: .largeTitle) private var iconSize: CGFloat = 34

    private func text(_ copy: Copy) -> String { render(copy, lexicon: Lexicon()) }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Spacer(minLength: 48)
                if let stage {
                    mark(stage)
                    words(stage)
                    buttons(stage)
                }
                Spacer(minLength: 24)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, theme.shapes.screenPadding + 8)
            .padding(.vertical, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(theme.colors.ground.ignoresSafeArea())
        .foregroundStyle(theme.colors.ink)
        .themedAnimation(.fade, value: stage)
        .onChange(of: stage) { _, new in
            if let new { AccessibilityNotification.Announcement(text(new.message)).post() }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: retryRequests)
        .sensoryFeedback(.success, trigger: stage) { _, new in new == .erased }
    }

    @ViewBuilder
    private func mark(_ stage: DeleteProgressStage) -> some View {
        Group {
            switch stage {
            case .finishing:
                ProgressView()
                    .controlSize(.large)
                    .tint(theme.colors.ink)
            case .awaitingServer:
                Image(symbol: .offline)
                    .font(.system(size: iconSize * 0.75, weight: .regular))
            case .erased:
                Image(symbol: .checkmark)
                    .font(.system(size: iconSize * 0.75, weight: .semibold))
            }
        }
        .foregroundStyle(theme.colors.ink)
        .frame(width: iconSize * 2, height: iconSize * 2)
        .background(Circle().fill(theme.colors.soft))
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func words(_ stage: DeleteProgressStage) -> some View {
        VStack(spacing: 12) {
            switch stage {
            case .finishing:
                titleText(text(.settingsDeleteFinishing))
                bodyText(text(.settingsDeleteFinishingBody))
            case .awaitingServer:
                Text(text(.settingsDeleteAwaitingServer))
                    .themeFont(.sectionTitle)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                bodyText(text(.settingsDeleteRetryNote))
            case .erased:
                titleText(text(.settingsDeleteErasedTitle))
                bodyText(text(.settingsDeleteErasedBody))
            }
        }
        .frame(maxWidth: 520)
    }

    @ViewBuilder
    private func buttons(_ stage: DeleteProgressStage) -> some View {
        switch stage {
        case .finishing:
            EmptyView()
        case .awaitingServer:
            OutlineButton(text(.settingsDeleteTryAgain), symbol: .refresh, action: onTryAgain)
                .frame(maxWidth: 520)
                .padding(.top, 8)
        case .erased:
            PrimaryButton(text(.settingsDeleteStartAgain), action: onStartAgain)
                .frame(maxWidth: 520)
                .padding(.top, 8)
        }
    }

    private func titleText(_ string: String) -> some View {
        Text(string)
            .themeFont(.screenTitle)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private func bodyText(_ string: String) -> some View {
        Text(string)
            .themeFont(.body)
            .foregroundStyle(theme.colors.muted)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The progress screen connected to its view model. It retries at once when
/// the app comes back to the foreground. The app root should also call
/// `DeleteExecutor.retryNow()` when the network path comes back
/// (`NetworkPathMonitoring`).
struct SettingsDeleteProgressScreen: View {
    let model: DeleteProgressViewModel

    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        SettingsDeleteProgressView(stage: model.stage, onTryAgain: model.tryAgain, onStartAgain: model.startAgain,
                                   retryRequests: model.retryRequests)
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { model.appBecameActive() }
            }
    }
}

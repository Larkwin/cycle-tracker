import CycleCore
import CycleFeatures
import CycleTheme
import SwiftUI

/// What the recipient's buttons do that belongs to the app composition.
struct RecipientInviteActions {
    /// "Remove this invite": deletes it from this phone, without contacting the
    /// service (`AppComposition.removeRecipientInvite()`). Also "Done" after
    /// "This invite can't be used", whose secrets are already gone.
    var remove: () -> Void = {}
    /// Close, keeping the invite: only where the app has something else to
    /// show (the tabs, or a saved viewer-only mode). Nil hides it.
    var close: (() -> Void)?
}

/// The recipient's screens for one invite (task 8.9; design.md "Invite flow"
/// and "Viewer-only mode"; Req 8.4, 8.17, 8.18). The Viewer's first run is not
/// designed yet, so these follow the existing screens: a title and a line of
/// help, one field or code at a time, the main button, then "Remove this
/// invite".
///
/// - "Enter the code", and "Couldn't connect yet" after a rejected bind. The
///   field takes only the invite alphabet and shows the two groups of four.
///   Nothing says the code was wrong.
/// - "What name should they see?": the field stops at 40 characters, or at
///   the bytes a sealed name holds.
/// - "Waiting for them to approve you": the check code, read one character at
///   a time, while the invite is polled every 5 seconds (only while this
///   screen is open and the app is active).
/// - "This invite can't be used", with Done.
struct RecipientInviteScreen: View {
    let model: RecipientInviteViewModel
    var actions = RecipientInviteActions()

    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        RecipientInviteView(model: model, actions: actions)
            .task(id: model.isWaiting && scenePhase == .active) {
                guard model.isWaiting, scenePhase == .active else { return }
                await model.watch()
            }
    }
}

/// The recipient's screens, drawn from the view model.
struct RecipientInviteView: View {
    let model: RecipientInviteViewModel
    var actions = RecipientInviteActions()

    @Environment(\.theme) private var theme
    @Environment(\.locale) private var locale
    @FocusState private var focus: RecipientField?

    private var text: CircleText { CircleText(lexicon: Lexicon(), locale: locale) }

    var body: some View {
        switch model.step {
        case .enterCode(let couldNotConnect):
            codeEntry(couldNotConnect: couldNotConnect)
        case .chooseName:
            nameEntry
        case .waiting(let checkCode):
            waiting(checkCode: checkCode)
        case .unusable:
            CirclePageLayout(title: text(.viewerInviteUnusable), intro: text(.viewerInviteUnusableBody)) {
                PrimaryButton(text(.commonDone), action: actions.remove)
                    .padding(.top, 8)
            }
        case .connected:
            CirclePageLayout(title: text(.viewerWaiting)) {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        }
    }

    // MARK: Steps

    private func codeEntry(couldNotConnect: Bool) -> some View {
        CirclePageLayout(title: text(couldNotConnect ? .viewerCouldNotConnectTitle : .viewerEnterCodeTitle),
                         intro: text(couldNotConnect ? .viewerCouldNotConnectBody : .viewerEnterCodeBody)) {
            RecipientCodeField(label: text(.viewerCodeField),
                               code: Binding(get: { model.code }, set: { model.editCode($0) }),
                               focus: $focus)
                .onSubmit(continueWithCode)
            PrimaryButton(text(.commonContinue), action: continueWithCode)
                .disabled(!model.canContinueWithCode)
                .padding(.top, 4)
            leaveButtons
        }
    }

    private var nameEntry: some View {
        CirclePageLayout(backTitle: text(.commonBack), onBack: model.backToCode, title: text(.viewerNameTitle),
                         intro: text(.viewerNameHelp)) {
            OnboardingTextField(label: text(.viewerNameTitle), placeholder: text(.viewerNamePlaceholder),
                                text: Binding(get: { model.name }, set: { model.editName($0) }),
                                focus: $focus, field: .name, showsLabel: false)
                .textContentType(.nickname)
                .submitLabel(.send)
                .onSubmit(send)
                .disabled(model.isSending)
            if model.failed {
                SettingsNote(text(.circleActionFailed), symbol: .info)
            }
            PrimaryButton(text(.commonContinue), action: send)
                .disabled(!model.canSend)
                .padding(.top, 4)
            if model.isSending {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
            leaveButtons
                .disabled(model.isSending)
        }
    }

    private func waiting(checkCode: String?) -> some View {
        CirclePageLayout(title: text(.viewerWaiting)) {
            if let checkCode {
                Card {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(text(.viewerCheckCodeTitle))
                            .themeFont(.bodyStrong)
                            .foregroundStyle(theme.colors.ink)
                            .accessibilityAddTraits(.isHeader)
                        CircleCodeText(groups: [checkCode])
                        Text(text(.viewerCheckCodeBody))
                            .themeFont(.body)
                            .foregroundStyle(theme.colors.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if model.notReached {
                InfoPanel(text(.viewerNotReached), symbol: .offline)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .accessibilityHidden(true)
            }
            leaveButtons
        }
    }

    /// "Remove this invite", and Close where there is somewhere to go back to.
    private var leaveButtons: some View {
        VStack(spacing: 12) {
            OutlineButton(text(.viewerRemoveInvite), action: actions.remove)
            if let close = actions.close {
                CircleTextButton(title: text(.commonClose), action: close)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.top, 12)
    }

    // MARK: Actions

    private func continueWithCode() {
        guard model.canContinueWithCode else { return }
        model.continueWithCode()
        focus = .name
    }

    private func send() {
        guard model.canSend else { return }
        focus = nil
        let model = self.model
        Task { await model.send() }
    }
}

enum RecipientField: Hashable {
    case code, name
}

/// The invite code field: large type, capitals, no autocorrection, and a
/// hyphen after the fourth symbol, which the view model adds.
struct RecipientCodeField: View {
    let label: String
    @Binding var code: String
    let focus: FocusState<RecipientField?>.Binding

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label)
                .themeFont(.bodyStrong)
                .foregroundStyle(theme.colors.ink)
                .accessibilityHidden(true)
            // No placeholder: the label above names the field.
            TextField(label, text: $code, prompt: Text(verbatim: ""))
                .themeFont(.code)
                .foregroundStyle(theme.colors.ink)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .keyboardType(.asciiCapable)
                .submitLabel(.continue)
                .focused(focus, equals: .code)
                .accessibilityLabel(label)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .frame(minHeight: 64)
                .background(
                    RoundedRectangle(cornerRadius: theme.shapes.fieldCornerRadius, style: .continuous)
                        .fill(theme.colors.card)
                        .onTapGesture { focus.wrappedValue = .code }
                        .accessibilityHidden(true)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: theme.shapes.fieldCornerRadius, style: .continuous)
                        .strokeBorder(theme.colors.fieldBorder, lineWidth: 1.5)
                        .allowsHitTesting(false)
                )
        }
    }
}

/// Holds one invite's view model for as long as its screens show. The app
/// root gives each route its own (`.id`), so an invite opened again starts
/// from what is stored.
struct RecipientInviteHost: View {
    @State private var model: RecipientInviteViewModel
    let actions: RecipientInviteActions

    init(model: RecipientInviteViewModel, actions: RecipientInviteActions) {
        _model = State(initialValue: model)
        self.actions = actions
    }

    var body: some View {
        RecipientInviteScreen(model: model, actions: actions)
    }
}

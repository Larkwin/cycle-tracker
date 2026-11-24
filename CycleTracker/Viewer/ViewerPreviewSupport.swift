import CycleCore
import CycleFeatures
import CycleStore
import CycleTheme
import SwiftUI

/// "Shared with me" cards for previews and render tests, made through
/// `ViewerCache` the way the store makes them.
enum ViewerPreviewFixture {
    /// The cards' times are relative to now, as the screen shows them.
    static var now: Date { Date() }

    static func card(_ events: [SyncEvent]) -> SharedWithMeCard {
        var cache = ViewerCache()
        for event in events { cache.apply(event) }
        return SharedWithMeCard(id: UUID(), card: cache.card)
    }

    static var snapshot: ViewerSnapshot {
        var snapshot = CirclePreviewFixture.snapshot
        snapshot.seq = 3
        return snapshot
    }

    static var current: SharedWithMeCard { card([.syncOK(snapshot, at: now)]) }
    static var checking: SharedWithMeCard { card([.syncOK(snapshot, at: now - 7200), .needsCheck]) }
    static var offline: SharedWithMeCard { card([.syncOK(snapshot, at: now - 7200), .offline]) }
    /// A removed Viewer, a category switched off and nothing logged all look
    /// like this (Req 8.10, 8.16).
    static var nothing: SharedWithMeCard {
        let owner = OwnerDisplay(name: "Morgan", pronouns: nil, lexicon: Lexicon())
        return card([.syncOK(ViewerSnapshot(seq: 1, owner: owner), at: now - 7200), .syncEmpty(at: now - 30)])
    }

    static let all: [(name: String, cards: [SharedWithMeCard])] = [
        ("current", [current]), ("checking", [checking]), ("offline", [offline]), ("nothing", [nothing]),
        ("several", [current, nothing]),
    ]
}

/// Recipient view models in each step, on a fake that answers at once.
@MainActor
enum RecipientPreviewFixture {
    static func model(_ secret: InviteSecret?, statuses: [UUID: InvitePollResult] = [:]) -> RecipientInviteViewModel {
        let id = UUID()
        return RecipientInviteViewModel(inviteID: id, sharing: PreviewRecipientSharing(id, secret: secret,
                                                                                       statuses: statuses))
    }

    static var enterCode: RecipientInviteViewModel { model(InviteSecret(token: Data(count: 16), code: nil)) }
    static var couldNotConnect: RecipientInviteViewModel {
        model(InviteSecret(token: Data(count: 16), code: nil, displayName: "Alex"))
    }
    static var chooseName: RecipientInviteViewModel {
        let model = enterCode
        model.editCode("K7QM2XRD")
        model.continueWithCode()
        model.editName("Alex")
        return model
    }
    static var waiting: RecipientInviteViewModel {
        model(InviteSecret(token: Data(count: 16), code: "K7QM-2XRD", displayName: "Alex"))
    }
    static var unusable: RecipientInviteViewModel { model(nil) }

    static var all: [(name: String, model: RecipientInviteViewModel)] {
        [("enter-code", enterCode), ("could-not-connect", couldNotConnect), ("choose-name", chooseName),
         ("waiting", waiting), ("unusable", unusable)]
    }
}

/// Answers from what it was given and never sends anything.
@MainActor
private final class PreviewRecipientSharing: RecipientSharing {
    let inviteStatuses: [UUID: InvitePollResult]
    private let invite: OpenInvite?
    private let secret: InviteSecret?

    init(_ id: UUID, secret: InviteSecret?, statuses: [UUID: InvitePollResult]) {
        invite = secret == nil ? nil : OpenInvite(id: id, role: .recipient, memberID: nil)
        self.secret = secret
        inviteStatuses = statuses
    }

    func openInvite(_ inviteID: UUID) throws -> OpenInvite? { invite }
    func inviteSecret(_ inviteID: UUID) throws -> InviteSecret? { secret }
    func storeCode(_ code: String, displayName: String, for inviteID: UUID) throws {}
    func redeem(_ inviteID: UUID, displayName: String) async throws -> RedeemOutcome { .accepted(checkCode: "4815") }
    func checkCode(for inviteID: UUID) throws -> String? { "4815" }
    func watch(_ inviteID: UUID) -> AsyncStream<Result<InvitePollResult, any Error>> {
        AsyncStream { $0.finish() }
    }
}

struct ViewerPreviewChrome: ViewModifier {
    var theme: Theme = .default

    func body(content: Content) -> some View {
        content
            .environment(\.locale, Locale(identifier: "en_GB"))
            .cycleTheme(theme)
    }
}

#Preview("Shared with me") {
    SharedWithMeView(cards: [ViewerPreviewFixture.current, ViewerPreviewFixture.offline, ViewerPreviewFixture.nothing])
        .modifier(ViewerPreviewChrome())
}

#Preview("Checking") {
    SharedWithMeView(cards: [ViewerPreviewFixture.checking]).modifier(ViewerPreviewChrome())
}

#Preview("From Circle") {
    SharedWithMeView(cards: [ViewerPreviewFixture.current, ViewerPreviewFixture.nothing],
                     placement: .circle(onBack: {}))
        .modifier(ViewerPreviewChrome())
}

#Preview("Enter the code") {
    RecipientInviteView(model: RecipientPreviewFixture.enterCode, actions: RecipientInviteActions(close: {}))
        .modifier(ViewerPreviewChrome())
}

#Preview("Waiting") {
    RecipientInviteView(model: RecipientPreviewFixture.waiting).modifier(ViewerPreviewChrome())
}

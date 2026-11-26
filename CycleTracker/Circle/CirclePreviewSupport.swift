import CycleCore
import CycleFeatures
import CycleStore
import CycleTheme
import SwiftUI

/// Circle content for previews and render tests: each state a person can be in.
enum CirclePreviewFixture {
    static let today = LocalDayCalendar.day(year: 2026, month: 11, day: 16)
    static let bind = BindForApproval(inviteID: UUID(), displayName: "Alex", checkCode: "4815",
                                      agreementPub: Data(count: 32), bindMac: Data(count: 32))

    static let empty = CircleContent(people: [], lexicon: Lexicon(), today: today)

    static let everyState = CircleContent(people: [
        CirclePerson(id: UUID(), label: "Jordan", categories: [.cycleAndPrediction], status: .awaitingApproval(bind)),
        CirclePerson(id: UUID(), label: "Sam, my sibling", categories: [.cycleAndPrediction, .bleedDays, .moodAndEnergy],
                     status: .active),
        CirclePerson(id: UUID(), label: "Robin", categories: [], status: .invited),
        CirclePerson(id: UUID(), label: "Kit", categories: [], status: .couldNotConfirm(inviteID: UUID(),
                                                                                        bindMac: Data(count: 32))),
        CirclePerson(id: UUID(), label: "Ash", categories: [.notes], status: .inviteEnded),
        CirclePerson(id: UUID(), label: "Lee", categories: [], status: .inviteNotSent),
    ], lexicon: Lexicon(periodWord: "visitor"), today: today)

    static var stopAllPending: CircleContent {
        var content = empty
        content.people = [CirclePerson(id: UUID(), label: "Robin", categories: [], status: .invited)]
        content.stopAllPending = true
        return content
    }

    /// Two people share with this phone (task 8.15): the row at the bottom.
    static var sharedWithMe: CircleContent {
        var content = everyState
        content.sharedWithMe = CircleSharedWithMe(owners: [
            OwnerDisplay(name: "Alex", pronouns: "they/them"), OwnerDisplay(name: "Jo"),
        ])
        return content
    }

    /// A Viewer who chose "Start tracking": nobody in the Circle yet, and
    /// their connection waiting at the bottom.
    static var onlySharedWithMe: CircleContent {
        var content = empty
        content.sharedWithMe = CircleSharedWithMe(owners: [OwnerDisplay(name: "Morgan")])
        return content
    }

    static let all: [(name: String, content: CircleContent)] = [
        ("empty", empty), ("every-state", everyState), ("stop-all-pending", stopAllPending),
        ("shared-with-me", sharedWithMe), ("only-shared-with-me", onlySharedWithMe),
    ]

    static let invite: CircleInvite = {
        let id = UUID()
        let link = InviteLink(inviteID: id, token: Data(repeating: 7, count: 16))?.url(host: "example.com")
        return CircleInvite(inviteID: id, memberID: UUID(), label: "Sam", link: link!, code: "K7QM-2XRD")
    }()

    /// The person behind `invite` once they redeemed it: the approval card on
    /// the invite screen.
    static var inviteRequest: CirclePerson {
        CirclePerson(id: invite.memberID, label: invite.label, categories: [.cycleAndPrediction],
                     status: .awaitingApproval(bind))
    }

    /// A Viewer's copy with every category filled in.
    static var snapshot: ViewerSnapshot {
        ViewerSnapshot(owner: OwnerDisplay(name: "Alex", pronouns: "they/them", lexicon: Lexicon(periodWord: "visitor")),
                       slots: [
                           .cycleAndPrediction: .cycleAndPrediction(cycle: SharedCycle(
                               currentCycleDay: 11, phase: .after, predictedRange: (today + 5)...(today + 8))),
                           .bleedDays: .bleedDays(days: (0..<5).map { SharedBleedDay(day: today - 14 + $0, flow: .medium) }),
                           .moodAndEnergy: .moodAndEnergy(days: [
                               SharedMoodAndEnergyDay(day: today, mood: [.calm, .happy], energy: .okay, sleep: .good,
                                                      physicalActivity: [.walking, .yogaOrStretching]),
                           ]),
                           .painAndSymptoms: .painAndSymptoms(days: [
                               SharedPainAndSymptomsDay(day: today - 1, pain: .mild, symptoms: [.cramps, .fatigue],
                                                        discharge: [.creamy, .stretchy], digestion: [.bloating]),
                           ]),
                           .sexualActivityAndSexDrive: .sexualActivityAndSexDrive(days: [
                               SharedSexualActivityDay(day: today - 2, sexDrive: .high,
                                                       sexualActivity: SharedSexualActivity(choices: [.solo, .orgasm],
                                                                                            tags: ["relaxed"])),
                           ]),
                           .notes: .notes(notes: [SharedNote(day: today - 1, text: "Feeling good after the walk.")]),
                       ])
    }
}

struct CirclePreviewChrome: ViewModifier {
    var theme: Theme = .default

    func body(content: Content) -> some View {
        content
            .floatingTabBar(selection: .constant(.circle))
            .environment(\.locale, Locale(identifier: "en_GB"))
            .cycleTheme(theme)
    }
}

/// A Circle view model on a real encrypted store in a temporary folder, with
/// no Sharing Service: the screens that take a view model, in previews and
/// render tests.
enum CircleLivePreview {
    @MainActor
    static func makeModel(people: [(label: String, categories: Set<ShareCategory>)] = []) async -> CircleViewModel? {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("circle-preview-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let bootstrap = StoreBootstrap(databaseURL: folder.appendingPathComponent("db/log.sqlite"),
                                       secrets: InMemorySecretStore(), marker: InMemoryInstallMarker())
        guard let database = try? bootstrap.open().database else { return nil }
        let store = GRDBLogStore(database: database)
        let today = DayClock.system.today()
        for day in (today - 12)..<(today - 7) {
            try? await store.setBleed(day, flow: .medium)
        }
        for person in people {
            _ = try? await store.addCircleMember(label: person.label, categories: person.categories)
        }
        return CircleViewModel(store: store, sharing: nil)
    }
}

#Preview("Empty") {
    CircleView(content: CirclePreviewFixture.empty).modifier(CirclePreviewChrome())
}

#Preview("Every state") {
    CircleView(content: CirclePreviewFixture.everyState).modifier(CirclePreviewChrome())
}

#Preview("Shared with me row") {
    CircleView(content: CirclePreviewFixture.sharedWithMe).modifier(CirclePreviewChrome())
}

#Preview("Viewer card") {
    ScrollView {
        ViewerSnapshotCard(snapshot: CirclePreviewFixture.snapshot, today: CirclePreviewFixture.today,
                           updated: "Updated just now")
            .padding()
    }
    .modifier(CirclePreviewChrome())
}

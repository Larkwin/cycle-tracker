import CryptoKit
import CycleCore
import Foundation

// What each person in the Circle sees, built from the stored log (task 6.8;
// design.md, "CycleCore (pure)": "`project` is the only function that builds
// what a Viewer sees").
//
// The outbox uploads `snapshot(for:in:today:)`, and the change detection that
// feeds it compares `digest(of:)` values of the same function, so both agree
// on what a grant can see. The preview screen (Req 8.8, task 8.8) should call
// `snapshot(categories:in:today:)` too, so the preview is built exactly like
// the upload (Property 22).

public enum ShareProjection {
    /// How the owner appears to Viewers: name and pronouns as stored (Req 1.7)
    /// and the owner's resolved word (Req 7.2).
    public static func ownerDisplay(_ settings: StoredSettings) -> OwnerDisplay {
        OwnerDisplay(name: settings.name, pronouns: settings.pronouns,
                     lexicon: Lexicon(periodWord: settings.periodWord))
    }

    /// What a person who may see `categories` sees on `today`, with `seq`.
    public static func snapshot(categories: Set<ShareCategory>, in log: RawLog, today: LocalDay,
                                seq: UInt64 = 0) -> ViewerSnapshot {
        let state = derive(days: log.days, pauses: log.pauses, settings: log.cycleSettings, today: today)
        return project(state: state, days: log.days, owner: ownerDisplay(log.settings),
                       grant: ShareGrantSettings(categories: categories), trackers: log.trackers,
                       today: today, seq: seq)
    }

    /// The Circle members that receive uploads now: `.active` and holding a
    /// grant id, in Circle order. An invited or bound person receives nothing
    /// before the owner approves them (Req 8.18), and a removed person is not
    /// in the Circle.
    public static func sharedMembers(in log: RawLog) -> [CircleMember] {
        log.circle.filter { $0.status == .active && $0.grantID != nil }
    }

    /// The snapshot for `grant` at `seq` 0, or nil when no active member holds
    /// that grant.
    public static func snapshot(for grant: GrantID, in log: RawLog, today: LocalDay) -> ViewerSnapshot? {
        guard let member = sharedMembers(in: log).first(where: { $0.grantID == grant }) else { return nil }
        return snapshot(categories: member.categories, in: log, today: today)
    }

    /// SHA-256 of the snapshot's content, ignoring `seq`. Equal content gives
    /// an equal digest: `ViewerSnapshot` has a fixed shape and is encoded with
    /// sorted keys, the same encoding `ShareCrypto` seals.
    public static func digest(of snapshot: ViewerSnapshot) -> Data {
        var content = snapshot
        content.seq = 0
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        // Encoding a `ViewerSnapshot` cannot fail: every field is a plain value.
        let bytes = (try? encoder.encode(content)) ?? Data()
        return Data(SHA256.hash(data: bytes))
    }
}

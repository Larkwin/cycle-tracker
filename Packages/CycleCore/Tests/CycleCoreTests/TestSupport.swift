// Shared SwiftCheck generators for the CycleCore property tests (design.md,
// "Testing Strategy", "Property-based tests"; .kiro/steering/property-testing.md).
// Generators that more than one property needs live here, so every property
// meets the same edge cases.
//
// MARK: - Grant ledger op sequences
//
// "Ledger operation sequences" from design.md's generator list. Written for
// Property 26, and meant for Properties 27 and 29 as well.
//
// After the ledger: text and ids, then day entries and histories (`DayLog`)
// for the projection and sealing properties.

import CycleCore
import CryptoKit
import Foundation
import SwiftCheck

/// A starting ledger and a sequence of ops to apply to it, in order.
///
/// The starting ledger holds a few active accounts and no grants. Every ledger
/// the service can hold is reached by some op sequence from that start, so
/// sequences up to the test size cover ledgers of any size the ledger can reach.
struct LedgerScenario: CustomStringConvertible {
    /// The accounts the starting ledger holds, each active at generation 0.
    var accounts: [AccountID]
    var ops: [GrantOp]

    /// Accounts a scenario can hold. Ops also name `unknownAccount` now and then.
    static let accountPool: [AccountID] = ["A", "B", "C", "D", "E"]
    /// An account no starting ledger holds, so ops naming it must be ignored.
    static let unknownAccount: AccountID = "Z"
    /// A grant id no op names, so reads of it must come back empty.
    static let unusedGrant: GrantID = "g-unused"

    var startingLedger: GrantLedger {
        GrantLedger(accounts: Dictionary(uniqueKeysWithValues: accounts.map { ($0, GrantLedger.Account()) }))
    }

    /// Every account a read check should ask about: the pool and the unknown one.
    static var everyAccount: [AccountID] { accountPool + [unknownAccount] }

    /// Every grant id the ops name, plus `unusedGrant`, sorted.
    var everyGrant: [GrantID] {
        var ids: Set<GrantID> = [Self.unusedGrant]
        for op in ops {
            switch op {
            case .add(let grant, _, _), .setCategories(let grant, _), .remove(let grant):
                ids.insert(grant)
            case .stopAll, .deleteAccount:
                break
            }
        }
        return ids.sorted()
    }

    var description: String {
        let steps = ops.enumerated().map { "  \($0.offset + 1). \(Self.describe($0.element))" }
        return (["accounts: \(accounts.map(\.rawValue).joined(separator: ", "))"] + steps)
            .joined(separator: "\n")
    }

    static func describe(_ op: GrantOp) -> String {
        switch op {
        case .add(let grant, let owner, let viewer):
            return "add \(grant) \(owner)→\(viewer)"
        case .setCategories(let grant, let categories):
            return "setCategories \(grant) [\(describe(categories))]"
        case .remove(let grant):
            return "remove \(grant)"
        case .stopAll(let owner):
            return "stopAll \(owner)"
        case .deleteAccount(let account):
            return "deleteAccount \(account)"
        }
    }

    /// Categories in `ShareCategory.allCases` order, so messages are stable.
    static func describe(_ categories: Set<ShareCategory>) -> String {
        ShareCategory.allCases.filter(categories.contains).map(\.rawValue).joined(separator: ", ")
    }
}

// MARK: - Generators

extension LedgerScenario {
    /// Two to five accounts and between half of `size` and `size` ops, so most
    /// runs are long enough to build a sizeable ledger and then end grants in it.
    ///
    /// The grant id pool grows with the size (at least four ids), so short
    /// sequences reuse ids, which the ledger must ignore on `add`, and long ones
    /// still make new grants after a stop-all.
    static var arbitrary: Gen<LedgerScenario> {
        Gen<LedgerScenario>.sized { size in
            let grants = (0..<max(4, size / 2)).map { GrantID("g\($0)") }
            return Gen<Int>.choose((2, accountPool.count)).flatMap { count in
                let accounts = Array(accountPool.prefix(count))
                let op = opGenerator(accounts: accounts, grants: grants)
                return Gen<Int>.choose((size / 2, size)).flatMap { length in
                    op.proliferate(withSize: length).map { LedgerScenario(accounts: accounts, ops: $0) }
                }
            }
        }
    }

    /// Weighted towards `add` and `setCategories` so ledgers fill up, with
    /// enough `remove`, `stopAll` and `deleteAccount` to end grants in every
    /// way. About one account name in ten is the unknown account.
    static func opGenerator(accounts: [AccountID], grants: [GrantID]) -> Gen<GrantOp> {
        let account = Gen<AccountID>.frequency([
            (9, Gen<AccountID>.fromElements(of: accounts)),
            (1, Gen<AccountID>.pure(unknownAccount)),
        ])
        let grant = Gen<GrantID>.fromElements(of: grants)
        return Gen<GrantOp>.frequency([
            (10, Gen<(GrantID, AccountID, AccountID)>.zip(grant, account, account)
                .map { GrantOp.add(grant: $0.0, owner: $0.1, viewer: $0.2) }),
            (8, Gen<(GrantID, Set<ShareCategory>)>.zip(grant, categories)
                .map { GrantOp.setCategories(grant: $0.0, categories: $0.1) }),
            (4, grant.map { GrantOp.remove(grant: $0) }),
            (2, account.map { GrantOp.stopAll(owner: $0) }),
            (1, account.map { GrantOp.deleteAccount(account: $0) }),
        ])
    }

    /// Any subset of the seven share categories, each in or out with even odds.
    static var categories: Gen<Set<ShareCategory>> {
        Bool.arbitrary.proliferate(withSize: ShareCategory.allCases.count).map { flags in
            Set(zip(ShareCategory.allCases, flags).filter(\.1).map(\.0))
        }
    }

    /// Smaller scenarios with the same accounts: each half of the ops, then the
    /// ops with one op left out.
    static func shrink(_ scenario: LedgerScenario) -> [LedgerScenario] {
        let ops = scenario.ops
        var smaller: [LedgerScenario] = []
        if ops.count > 1 {
            let middle = ops.count / 2
            smaller.append(LedgerScenario(accounts: scenario.accounts, ops: Array(ops[..<middle])))
            smaller.append(LedgerScenario(accounts: scenario.accounts, ops: Array(ops[middle...])))
        }
        for index in ops.indices {
            var fewer = ops
            fewer.remove(at: index)
            smaller.append(LedgerScenario(accounts: scenario.accounts, ops: fewer))
        }
        return smaller
    }
}

// MARK: - Text and ids

/// Strings for words, names, labels, notes and tags (design.md's generator
/// list: "arbitrary Unicode strings ... including words like 'the' and
/// 'cycle'").
enum TextGen {
    /// Pieces that have broken encoders and parsers before: separators and
    /// quotes, escapes, a NUL, a byte order mark, a zero-width space, a
    /// decomposed accent, emoji with joiners and skin tones, right-to-left
    /// and CJK text, and things that look like placeholders or format codes.
    static let fragments: [String] = [
        "Sam", "they/them", "moon time", "the", "cycle", "Ça va", "e\u{301}", "é", "👩🏽‍🦱", "🩸",
        "שלום", "日本語", "\"quoted\"", "a,b", "line\nbreak", "\r\n", "tab\t", "back\\slash",
        " ", "\u{0}", "\u{FEFF}", "\u{200B}", "{bleed}", "%@", "<b>",
    ]

    /// Zero to four fragments, joined with nothing or a space.
    static var text: Gen<String> {
        Gen<(Int, Bool)>.zip(Gen<Int>.choose((0, 4)), Bool.arbitrary).flatMap { count, spaced -> Gen<String> in
            Gen<String>.fromElements(of: fragments).proliferate(withSize: count)
                .map { $0.joined(separator: spaced ? " " : "") }
        }
    }

    /// `text`, or nil a third of the time.
    static var optionalText: Gen<String?> {
        Gen<String?>.frequency([(1, Gen<String?>.pure(nil)), (2, text.map { Optional.some($0) })])
    }
}

enum IDGen {
    /// `count` random bytes.
    static func bytes(_ count: Int) -> Gen<Data> {
        UInt8.arbitrary.proliferate(withSize: count).map { Data($0) }
    }

    /// A UUID from 16 random bytes, so a failing case replays with its ids.
    static var uuid: Gen<UUID> {
        UInt8.arbitrary.proliferate(withSize: 16).map { b in
            UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7],
                        b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
        }
    }

    /// A 256-bit key from random bytes.
    static var symmetricKey: Gen<SymmetricKey> {
        bytes(32).map { SymmetricKey(data: $0) }
    }
}

// MARK: - Day entries and histories

/// One owner's raw log, as the app stores it, plus everything `project`
/// needs. Derived values are computed, never stored (tech.md).
struct DayLog: CustomStringConvertible {
    var days: [LocalDay: DayEntry]
    var pauses: [PauseSpan]
    var settings: CycleSettings
    var trackers: TrackerSettings
    var owner: OwnerDisplay
    var today: LocalDay

    /// What a person who may see `grant` sees of this log, with `days` in
    /// place of the log's own when given.
    func projection(_ grant: Set<ShareCategory>, days: [LocalDay: DayEntry]? = nil, seq: UInt64 = 0) -> ViewerSnapshot {
        let days = days ?? self.days
        let state = derive(days: days, pauses: pauses, settings: settings, today: today)
        return project(state: state, days: days, owner: owner, grant: ShareGrantSettings(categories: grant),
                       trackers: trackers, today: today, seq: seq)
    }

    var description: String {
        let bleeds = days.filter(\.value.isBleedDay).keys.sorted().map { $0 - today }
        let off = BuiltinTracker.allCases.filter { !trackers.isEnabled($0) }.map(\.rawValue)
        return "today \(today), \(days.count) days logged, bleed days at \(bleeds) relative to today, "
            + "\(pauses.count) pauses, trackers off: \(off)"
    }
}

extension DayLog {
    /// A day in late 2026. The design's sample day, 11 November 2026, is 9,811.
    static var today: Gen<LocalDay> { Gen<LocalDay>.choose((9_700, 9_900)) }

    /// One of `values`, or nil two times in three.
    static func maybe<T>(_ values: [T]) -> Gen<T?> {
        Gen<T?>.frequency([(2, Gen<T?>.pure(nil)), (1, Gen<T>.fromElements(of: values).map { Optional.some($0) })])
    }

    /// No choices half the time, otherwise each choice in or out with even odds.
    static func choices<T: CaseIterable & Hashable>(_ type: T.Type) -> Gen<Set<T>> {
        let all = Array(T.allCases)
        let some = Bool.arbitrary.proliferate(withSize: all.count).map { flags in
            Set(zip(all, flags).filter(\.1).map(\.0))
        }
        return Gen<Set<T>>.frequency([(1, Gen<Set<T>>.pure([])), (1, some)])
    }

    static var sexualActivity: Gen<SexualActivity?> {
        let tags = Gen<Int>.choose((0, 2)).flatMap { TextGen.text.proliferate(withSize: $0) }
        let happened = Gen<(Set<SexualActivityChoice>, [String])>.zip(choices(SexualActivityChoice.self), tags)
            .map { SexualActivity(choices: $0.0, tags: Set($0.1)) }
        return Gen<SexualActivity?>.frequency([
            (6, Gen<SexualActivity?>.pure(nil)),
            (1, Gen<SexualActivity?>.pure(SexualActivity.no)),
            (3, happened.map { Optional.some($0) }),
        ])
    }

    /// Nothing three times in four, otherwise one to three of `item`.
    private static func few<T>(_ item: Gen<T>) -> Gen<[T]> {
        Gen<Int>.frequency([(3, Gen<Int>.pure(0)), (1, Gen<Int>.choose((1, 3)))])
            .flatMap { item.proliferate(withSize: $0) }
    }

    static var medications: Gen<Set<MedicationItem>> {
        few(Gen<(UUID, String)>.zip(IDGen.uuid, TextGen.text).map { MedicationItem(id: $0.0, name: $0.1) })
            .map { Set($0) }
    }

    static var notes: Gen<[Note]> {
        few(Gen<(UUID, String, Bool)>.zip(IDGen.uuid, TextGen.text, Bool.arbitrary)
            .map { Note(id: $0.0, text: $0.1, shareable: $0.2) })
    }

    /// A day's entry with no bleed. Each tracker is filled now and then, the
    /// pregnancy test included.
    static var entry: Gen<DayEntry> {
        Gen<DayEntry>.compose { c in
            DayEntry(
                pain: c.generate(using: maybe(PainLevel.allCases)),
                symptoms: c.generate(using: choices(Symptom.self)),
                mood: c.generate(using: choices(Mood.self)),
                energy: c.generate(using: maybe(EnergyLevel.allCases)),
                sleep: c.generate(using: maybe(SleepQuality.allCases)),
                physicalActivity: c.generate(using: choices(PhysicalActivity.self)),
                discharge: c.generate(using: choices(Discharge.self)),
                digestion: c.generate(using: choices(Digestion.self)),
                sexDrive: c.generate(using: maybe(SexDriveLevel.allCases)),
                sexualActivity: c.generate(using: sexualActivity),
                pregnancyTest: c.generate(using: maybe(PregnancyTestResult.allCases)),
                medicationsTaken: c.generate(using: medications),
                notes: c.generate(using: notes)
            )
        }
    }

    /// Up to six bleed runs of one to six days, 18 to 40 days apart, starting
    /// up to 150 days before today. Some fall outside the 90-day window, and
    /// the last can run past today. The first run can come from onboarding.
    static func bleeds(today: LocalDay) -> Gen<[LocalDay: Bleed]> {
        let run = Gen<(Int, Int)>.zip(Gen<Int>.choose((18, 40)), Gen<Int>.choose((1, 6)))
        let layout = Gen<(Int, Int, [(Int, Int)], Bool)>
            .zip(Gen<Int>.choose((0, 6)), Gen<Int>.choose((0, 30)), run.proliferate(withSize: 6), Bool.arbitrary)
        return layout.flatMap { count, offset, runs, seeded -> Gen<[LocalDay: Bleed]> in
            var dated: [(day: LocalDay, origin: BleedOrigin)] = []
            var start = today - 150 + offset
            for (index, (gap, length)) in runs.prefix(count).enumerated() where start <= today + 3 {
                let origin: BleedOrigin = seeded && index == 0 ? .onboarding : .user
                dated += (0..<length).map { (start + $0, origin) }
                start += gap
            }
            return Gen<[Bleed]>.compose { c in
                dated.map { c.generate(using: maybe(FlowLevel.allCases).map { [origin = $0.origin] in Bleed(flow: $0, origin: origin) }) }
            }.map { Dictionary(zip(dated.map(\.day), $0), uniquingKeysWith: { first, _ in first }) }
        }
    }

    /// No pause three times in four, otherwise one or two, open or closed,
    /// anywhere in the last 150 days.
    static func pauses(today: LocalDay) -> Gen<[PauseSpan]> {
        few(Gen<(Int, Int, Bool)>.zip(Gen<Int>.choose((-150, 0)), Gen<Int>.choose((0, 60)), Bool.arbitrary)
            .map { from, length, open in PauseSpan(from: today + from, to: open ? nil : today + from + length) })
    }

    /// Each tracker on three times in four.
    static var trackers: Gen<TrackerSettings> {
        Gen<Bool>.frequency([(3, Gen<Bool>.pure(true)), (1, Gen<Bool>.pure(false))])
            .proliferate(withSize: BuiltinTracker.allCases.count)
            .map { flags in TrackerSettings(enabled: Set(zip(BuiltinTracker.allCases, flags).filter(\.1).map(\.0))) }
    }

    static var owner: Gen<OwnerDisplay> {
        Gen<(String?, String?, String?)>.zip(TextGen.optionalText, TextGen.optionalText, TextGen.optionalText)
            .map { OwnerDisplay(name: $0.0, pronouns: $0.1, lexicon: Lexicon(periodWord: $0.2)) }
    }

    /// Entries on up to 40 days, from 130 days before today to 5 days after.
    static func entries(today: LocalDay) -> Gen<[LocalDay: DayEntry]> {
        let dated = Gen<(Int, DayEntry)>.zip(Gen<Int>.choose((-130, 5)), entry)
        return Gen<Int>.choose((0, 40)).flatMap { dated.proliferate(withSize: $0) }
            .map { Dictionary($0.map { (today + $0.0, $0.1) }, uniquingKeysWith: { first, _ in first }) }
    }

    static var arbitrary: Gen<DayLog> {
        today.flatMap { today -> Gen<DayLog> in
            Gen<([LocalDay: Bleed], [LocalDay: DayEntry], [PauseSpan], Int?, TrackerSettings, OwnerDisplay)>.zip(
                bleeds(today: today), entries(today: today), pauses(today: today),
                maybe(Array(20...40)), trackers, owner
            ).map { bleeds, entries, pauses, typical, trackers, owner in
                var days = entries
                for (day, bleed) in bleeds { days[day, default: DayEntry()].bleed = bleed }
                return DayLog(days: days, pauses: pauses, settings: CycleSettings(typicalCycleLength: typical),
                              trackers: trackers, owner: owner, today: today)
            }
        }
    }

    /// Any subset of the share categories, each in or out with even odds.
    static var grant: Gen<Set<ShareCategory>> { LedgerScenario.categories }

    /// Smaller histories with the same today: without the pauses, with each
    /// half of the logged days, then with one day fewer.
    static func shrink(_ log: DayLog) -> [DayLog] {
        var smaller: [DayLog] = []
        if !log.pauses.isEmpty {
            var unpaused = log
            unpaused.pauses = []
            smaller.append(unpaused)
        }
        let days = log.days.keys.sorted()
        if days.count > 1 {
            for half in [days[..<(days.count / 2)], days[(days.count / 2)...]] {
                var kept = log
                kept.days = log.days.filter { half.contains($0.key) }
                smaller.append(kept)
            }
        }
        for day in days {
            var fewer = log
            fewer.days[day] = nil
            smaller.append(fewer)
        }
        return smaller
    }
}

extension DayEntry {
    /// This entry with `tracker`'s value taken from `source`, or cleared when
    /// `source` is nil. Flow changes only the level of a bleed already here;
    /// whether the day is a bleed day is up to `withBleed(from:)`.
    func with(_ tracker: BuiltinTracker, from source: DayEntry?) -> DayEntry {
        var entry = self
        switch tracker {
        case .flow: if entry.bleed != nil { entry.bleed?.flow = source?.bleed?.flow }
        case .pain: entry.pain = source?.pain
        case .symptoms: entry.symptoms = source?.symptoms ?? []
        case .mood: entry.mood = source?.mood ?? []
        case .energy: entry.energy = source?.energy
        case .sleep: entry.sleep = source?.sleep
        case .physicalActivity: entry.physicalActivity = source?.physicalActivity ?? []
        case .discharge: entry.discharge = source?.discharge ?? []
        case .digestion: entry.digestion = source?.digestion ?? []
        case .sexDrive: entry.sexDrive = source?.sexDrive
        case .sexualActivity: entry.sexualActivity = source?.sexualActivity
        case .medication: entry.medicationsTaken = source?.medicationsTaken ?? []
        case .notes: entry.notes = source?.notes ?? []
        case .pregnancyTest: entry.pregnancyTest = source?.pregnancyTest
        }
        return entry
    }

    /// This entry with its bleed, flow included, taken from `source`, or
    /// without one when `source` has none.
    func withBleed(from source: DayEntry?) -> DayEntry {
        var entry = self
        entry.bleed = source?.bleed
        return entry
    }
}

/// `days` with `trackers`' values, and with the bleeds as well when `bleeds`
/// is true, taken from `source` on every day either one has. Passing an empty
/// `source` clears them. Nothing else changes.
func replacing(
    _ trackers: [BuiltinTracker],
    bleeds: Bool,
    in days: [LocalDay: DayEntry],
    from source: [LocalDay: DayEntry]
) -> [LocalDay: DayEntry] {
    var result: [LocalDay: DayEntry] = [:]
    for day in Set(days.keys).union(source.keys) {
        var entry = days[day] ?? DayEntry()
        if bleeds { entry = entry.withBleed(from: source[day]) }
        for tracker in trackers { entry = entry.with(tracker, from: source[day]) }
        result[day] = entry
    }
    return result
}

extension ShareCategory {
    /// The trackers whose values this category carries (Req 8.5).
    /// `.cycleAndPrediction` carries none: it comes from the bleed days.
    var trackers: [BuiltinTracker] {
        BuiltinTracker.allCases.filter { $0.shareCategory == self }
    }

    /// Whether the category's content depends on which days are bleed days.
    /// Both bleed days and the cycle and prediction do.
    var readsBleeds: Bool { self == .bleedDays || self == .cycleAndPrediction }
}

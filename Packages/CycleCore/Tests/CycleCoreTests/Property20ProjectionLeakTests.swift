// Feature: we-want-to-build-an, Property 20: Projection leaks nothing outside enabled categories
// Validates: Requirements 8.1, 8.5, 8.6, 8.7
//
// design.md, "Correctness Properties" and "CycleCore (pure)", category
// mapping; task 4.2. ProjectionTests has the scripted cases. This test builds
// random histories and grants, changes data the grant may not see, and checks
// that what the Viewer gets stays the same.

import CycleCore
import SwiftCheck
import XCTest

/// On a failure, the XCTest message shows the first failing history. The
/// shrunk one is printed in the test log after "*** Failed!".
final class Property20ProjectionLeakTests: XCTestCase {
    /// design.md, "Property-based tests" asks for at least 100 iterations.
    /// This runs 500 so the coverage floors below mean something.
    private let arguments = CheckerArguments(maxAllowableSuccessfulTests: 500)

    func testProjectionLeaksNothingOutsideEnabledCategories() {
        property("data outside the grant's categories, switched-off trackers, the pregnancy test and old days never reach the Viewer", arguments: arguments)
            <- forAllShrink(LeakScenario.arbitrary, shrinker: LeakScenario.shrink) { scenario in
                let run = LeakRun(scenario)
                // The cover lines fail the test if the generator stops reaching
                // the cases the property is about. Each floor is about half the
                // lowest rate six runs of 500 reached (shown after each line),
                // so a normal run doesn't fail on chance.
                return run.result
                    .cover(run.changedHiddenData, percentage: 47, label: "data in a category the grant leaves out changed") // 95–97%
                    .cover(run.changedOffTracker, percentage: 47, label: "data in a switched-off tracker changed") // 95–96%
                    .cover(run.changedBleedsUnseen, percentage: 11, label: "bleed days changed with neither bleed category shared") // 22–25%
                    .cover(run.sharedNotesChecked, percentage: 12, label: "the notes slot held a shareable note") // 25–30%
                    .cover(run.changedOldDays, percentage: 47, label: "data more than 90 days old or after today changed") // 95–97%
            }
    }
}

// MARK: - Generator

/// A history, a grant, and other entries for the same days to swap in.
private struct LeakScenario: CustomStringConvertible {
    var log: DayLog
    var grant: Set<ShareCategory>
    /// Entries, bleeds included, for days around the same today.
    var other: [LocalDay: DayEntry]

    var description: String {
        "\(log)\ngrant: [\(LedgerScenario.describe(grant))], \(other.count) other days"
    }

    /// The same grant and other entries with a smaller history.
    static func shrink(_ scenario: LeakScenario) -> [LeakScenario] {
        DayLog.shrink(scenario.log).map { LeakScenario(log: $0, grant: scenario.grant, other: scenario.other) }
    }

    static var arbitrary: Gen<LeakScenario> {
        DayLog.arbitrary.flatMap { log -> Gen<LeakScenario> in
            Gen<(Set<ShareCategory>, [LocalDay: Bleed], [LocalDay: DayEntry])>
                .zip(DayLog.grant, DayLog.bleeds(today: log.today), DayLog.entries(today: log.today))
                .map { grant, bleeds, entries in
                    var other = entries
                    for (day, bleed) in bleeds { other[day, default: DayEntry()].bleed = bleed }
                    return LeakScenario(log: log, grant: grant, other: other)
                }
        }
    }
}

// MARK: - One run of a scenario

private struct LeakRun {
    private(set) var failure: String?
    private(set) var changedHiddenData = false
    private(set) var changedOffTracker = false
    private(set) var changedBleedsUnseen = false
    private(set) var sharedNotesChecked = false
    private(set) var changedOldDays = false

    var result: TestResult {
        failure.map { TestResult.failed($0) } ?? TestResult.succeeded
    }

    init(_ scenario: LeakScenario) {
        let log = scenario.log
        let grant = scenario.grant
        let seen = log.projection(grant)
        var problems: [String] = []

        // A default grant shares nothing: every slot empty (Req 8.1, 8.6).
        let nothing = ViewerSnapshot(owner: log.owner)
        if log.projection([]) != nothing {
            problems.append("a grant with every category off still shares \(Self.filled(log.projection([])))")
        }

        // Changing what a category the grant leaves out carries changes nothing.
        // Bleed days also drive the cycle and prediction, so a bleed day itself
        // changes only when neither of those two is shared; otherwise only the
        // flow level does (Req 8.5).
        let bleedsUnseen = !grant.contains(where: \.readsBleeds)
        for category in ShareCategory.allCases where !grant.contains(category) {
            let changeBleeds = category.readsBleeds && bleedsUnseen
            let days = replacing(category.trackers, bleeds: changeBleeds, in: log.days, from: scenario.other)
            changedHiddenData = changedHiddenData || days != log.days
            changedBleedsUnseen = changedBleedsUnseen || (changeBleeds && Self.bleedDays(days) != Self.bleedDays(log.days))
            if log.projection(grant, days: days) != seen {
                problems.append("changing \(category.rawValue), which the grant leaves out, changed what the Viewer sees")
            }
        }

        // A tracker that is off shares nothing, even when its category is on
        // (Req 3.6, 3.7). The pregnancy test is in no category, so it never
        // reaches anyone (Req 7.5, 8.5).
        let offTrackers = BuiltinTracker.allCases.filter { !log.trackers.isEnabled($0) }
        for tracker in offTrackers + [.pregnancyTest] {
            let days = replacing([tracker], bleeds: false, in: log.days, from: scenario.other)
            changedOffTracker = changedOffTracker || (tracker != .pregnancyTest && days != log.days)
            for shown in [grant, Set(ShareCategory.allCases)] where log.projection(shown, days: days) != log.projection(shown) {
                problems.append("changing \(tracker.rawValue), which is \(tracker == .pregnancyTest ? "never shared" : "off"), "
                    + "changed what a Viewer of [\(LedgerScenario.describe(shown))] sees")
            }
        }

        // Only the last 90 days, today included, are shared. Trackers on older
        // days and days after today change nothing. Bleeds stay, because they
        // set the cycle day and the prediction.
        let window = (log.today - (ViewerSnapshot.windowDays - 1))...log.today
        var outside = log.days
        for day in Set(log.days.keys).union(scenario.other.keys) where !window.contains(day) {
            outside[day] = BuiltinTracker.allCases.reduce(log.days[day] ?? DayEntry()) { $0.with($1, from: scenario.other[day]) }
        }
        changedOldDays = outside != log.days
        let everything = Set(ShareCategory.allCases)
        if log.projection(everything, days: outside) != log.projection(everything) {
            problems.append("changing entries outside the last 90 days changed what the Viewer sees")
        }

        // With notes shared, the Viewer gets exactly the notes marked
        // shareable in the window, in day order (Req 8.7).
        if grant.contains(.notes) {
            let expected = log.trackers.isEnabled(.notes)
                ? log.days.filter { window.contains($0.key) }.sorted { $0.key < $1.key }
                    .flatMap { day, entry in entry.notes.filter(\.shareable).map { SharedNote(day: day, text: $0.text) } }
                : []
            sharedNotesChecked = !expected.isEmpty
            let slot = seen[.notes]
            if slot != (expected.isEmpty ? .empty : .notes(notes: expected)) {
                problems.append("the notes slot is \(slot), but the shareable notes in the window are \(expected)")
            }
        }

        if let problem = problems.first {
            failure = "\(problem)\n\(scenario)"
        }
    }

    private static func bleedDays(_ days: [LocalDay: DayEntry]) -> Set<LocalDay> {
        Set(days.filter(\.value.isBleedDay).keys)
    }

    private static func filled(_ snapshot: ViewerSnapshot) -> [String] {
        ShareCategory.allCases.filter { !snapshot[$0].isEmpty }.map(\.rawValue)
    }
}

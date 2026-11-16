// restoreBleed: the compensating write behind undo (task 6.3; Req 2.7).
@testable import CycleStore
import CycleCore
import Foundation
import XCTest

final class RestoreBleedTests: XCTestCase {
    /// Each restore puts back exactly the bleed it is given, origin and flow
    /// included, in one transaction, and leaves the day's other values alone.
    func testRestoresTheGivenBleedExactlyInOneTransaction() async throws {
        let test = try TestStore(self)
        let store = test.store
        try await store.setOnboardingBleedStart(day0)
        try await store.setTracker(.pain, day: day0, value: .pain(.mild))
        try await store.setBleed(day0, flow: .heavy)
        let counter = CommitCounter(test.writer)

        let cases: [Bleed?] = [
            Bleed(flow: nil, origin: .onboarding),
            Bleed(flow: .spotting, origin: .user),
            Bleed(flow: nil, origin: .user),
            nil,
            Bleed(flow: .medium, origin: .user),
        ]
        for (index, bleed) in cases.enumerated() {
            try await store.restoreBleed(day0, to: bleed)
            let log = try await store.snapshot()
            XCTAssertEqual(log.days[day0]?.bleed, bleed, "case \(index)")
            XCTAssertEqual(log.days[day0]?.pain, .mild, "case \(index)")
            XCTAssertEqual(counter.commits, index + 1, "case \(index)")
        }
    }

    /// Putting back a seed on one day leaves a seed on another day where it is.
    func testRestoringASeedLeavesOtherDaysAlone() async throws {
        let store = try TestStore(self).store
        try await store.setOnboardingBleedStart(day0 - 30)
        try await store.restoreBleed(day0, to: Bleed(origin: .onboarding))

        let days = try await store.snapshot().days
        XCTAssertEqual(days[day0 - 30]?.bleed, Bleed(origin: .onboarding))
        XCTAssertEqual(days[day0]?.bleed, Bleed(origin: .onboarding))
    }
}

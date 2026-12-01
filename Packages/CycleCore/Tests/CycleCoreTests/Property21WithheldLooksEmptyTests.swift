// Feature: we-want-to-build-an, Property 21: Withheld looks the same as empty
// Validates: Requirements 8.10
//
// design.md, "Correctness Properties", "CycleCore (pure)" and "Padding" in
// docs/sharing-protocol.md; task 4.3. ProjectionTests has the scripted cases.
// For random histories, grants and categories, this test compares a category
// withheld with the same category shared but empty, as a value and as the
// sealed blob the service stores.

import CryptoKit
import CycleCore
import Foundation
import SwiftCheck
import XCTest

/// On a failure, the XCTest message shows the first failing history. The
/// shrunk one is printed in the test log after "*** Failed!".
final class Property21WithheldLooksEmptyTests: XCTestCase {
    /// design.md, "Property-based tests" asks for at least 100 iterations.
    /// This runs 500 so the coverage floors below mean something.
    private let arguments = CheckerArguments(maxAllowableSuccessfulTests: 500)

    func testWithheldLooksTheSameAsEmpty() {
        property("a category withheld gives the same snapshot, and the same sealed size, as that category shared with nothing in it", arguments: arguments)
            <- forAllShrink(Gen<(DayLog, Set<ShareCategory>, SymmetricKey, UUID)>
                .zip(DayLog.arbitrary, DayLog.grant, IDGen.symmetricKey, IDGen.uuid), shrinker: { input in DayLog.shrink(input.0).map { ($0, input.1, input.2, input.3) } }, f: { (input: (DayLog, Set<ShareCategory>, SymmetricKey, UUID)) -> Testable in
                let (log, grant, key, grantId) = input
                var problems: [String] = []
                var withheldHadData = false
                var crossedABucket = false

                for category in ShareCategory.allCases {
                    // Bleed days carry the cycle and prediction too, so emptying
                    // one of the two empties the other. Compare those two only
                    // while the other is not shared.
                    let partnerShared = grant.contains { $0 != category && $0.readsBleeds }
                    if category.readsBleeds && partnerShared { continue }

                    let others = grant.subtracting([category])
                    let withheld = log.projection(others)
                    let emptied = replacing(category.trackers, bleeds: category.readsBleeds, in: log.days, from: [:])
                    let empty = log.projection(others.union([category]), days: emptied)
                    if withheld != empty {
                        problems.append("withholding \(category.rawValue) differs from sharing it empty")
                    }

                    let shared = log.projection(others.union([category]))
                    withheldHadData = withheldHadData || !shared[category].isEmpty
                    do {
                        let withheldBlob = try ShareCrypto.seal(withheld, grantKey: key, grantId: grantId)
                        let emptyBlob = try ShareCrypto.seal(empty, grantKey: key, grantId: grantId)
                        let sharedBlob = try ShareCrypto.seal(shared, grantKey: key, grantId: grantId)
                        for (name, snapshot, blob) in [("withheld", withheld, withheldBlob), ("empty", empty, emptyBlob),
                                                       ("shared", shared, sharedBlob)] {
                            let expected = try Self.sealedSize(of: snapshot)
                            if blob.count != expected {
                                problems.append("the \(name) \(category.rawValue) blob is \(blob.count) bytes, not the bucket size \(expected)")
                            }
                        }
                        if withheldBlob.count != emptyBlob.count {
                            problems.append("withheld and empty \(category.rawValue) seal to \(withheldBlob.count) and \(emptyBlob.count) bytes")
                        }
                        crossedABucket = crossedABucket || sharedBlob.count != withheldBlob.count
                    } catch {
                        problems.append("sealing failed: \(error)")
                    }
                }

                let result = problems.first.map { TestResult.failed("\($0)\n\(log)\ngrant: [\(LedgerScenario.describe(grant))]") }
                    ?? TestResult.succeeded
                // The cover lines fail the test if the generator stops reaching
                // the cases the property is about. Each floor is about half the
                // lowest rate six runs of 500 reached (shown after each line),
                // so a normal run doesn't fail on chance.
                return result
                    .cover(withheldHadData, percentage: 48, label: "a withheld category had data") // 97–99%
                    .cover(crossedABucket, percentage: 9, label: "sharing a category moved the blob into a bigger bucket") // 19–22%
            })
    }

    /// The blob size `ShareCrypto` promises: a 12-byte nonce, the JSON with
    /// sorted keys after a 4-byte length, padded up to a multiple of 4 KiB,
    /// and a 16-byte tag. It depends on nothing but the JSON's length.
    private static func sealedSize(of snapshot: ViewerSnapshot) throws -> Int {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let length = try encoder.encode(snapshot).count + 4
        let bucket = ShareCrypto.snapshotBucketSize
        return 12 + (length + bucket - 1) / bucket * bucket + 16
    }
}

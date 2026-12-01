// Feature: we-want-to-build-an, Property 22: Preview equals what the Viewer receives
// Validates: Requirements 8.8
//
// design.md, "Correctness Properties" and "CycleCore (pure)": the preview and
// the upload both call `project`; task 4.6. In CycleStore, both go through
// `ShareProjection.snapshot(categories:in:today:)`. This test takes random
// histories and grants with Unicode names, words, notes and tags, seals the
// upload, opens it as the Viewer would, and compares it with the preview.

import CryptoKit
import CycleCore
import Foundation
import SwiftCheck
import XCTest

final class Property22PreviewEqualsUploadTests: XCTestCase {
    /// design.md, "Property-based tests" asks for at least 100 iterations.
    /// This runs 500, like the other sharing properties.
    private let arguments = CheckerArguments(maxAllowableSuccessfulTests: 500)

    /// Sequence numbers, with the largest a `UInt64` holds and values past
    /// 2^53, where a JSON number read as a `Double` would lose its last digits.
    private static var seq: Gen<UInt64> { Gen<UInt64>.frequency([
        (6, Gen<Int>.choose((0, 1_000_000)).map { UInt64($0) }),
        (1, Gen<UInt64>.fromElements(of: [1 << 53, (1 << 53) + 1, UInt64.max - 1, UInt64.max])),
    ]) }

    func testPreviewEqualsWhatTheViewerReceives() {
        property("opening the sealed upload gives exactly the preview, apart from the sequence number", arguments: arguments)
            <- forAllShrink(Gen<(DayLog, Set<ShareCategory>, UInt64, SymmetricKey, UUID)>
                .zip(DayLog.arbitrary, DayLog.grant, Self.seq, IDGen.symmetricKey, IDGen.uuid), shrinker: { input in DayLog.shrink(input.0).map { ($0, input.1, input.2, input.3, input.4) } }, f: { (input: (DayLog, Set<ShareCategory>, UInt64, SymmetricKey, UUID)) -> Testable in
                let (log, grant, seq, key, grantId) = input
                let preview = log.projection(grant)
                let upload = log.projection(grant, seq: seq)
                let opened: ViewerSnapshot
                do {
                    opened = try ShareCrypto.open(try ShareCrypto.seal(upload, grantKey: key, grantId: grantId),
                                                  grantKey: key, grantId: grantId)
                } catch {
                    return TestResult.failed("sealing or opening failed: \(error)\n\(log)")
                }
                var asPreview = opened
                asPreview.seq = preview.seq

                let notesWithText = ShareCategory.allCases.contains { category in
                    if case .notes(let notes) = opened[category] { return notes.contains { !$0.text.isEmpty } }
                    return false
                }
                let differences = ShareCategory.allCases.filter { opened[$0] != upload[$0] }.map(\.rawValue)
                    + (opened.owner != upload.owner ? ["the owner display"] : [])
                    + (opened.seq != upload.seq ? ["seq \(opened.seq) for \(upload.seq)"] : [])
                let problem: String? = if opened != upload {
                    "the Viewer opened something other than what was uploaded: \(differences.joined(separator: ", "))"
                } else if asPreview != preview {
                    "the upload differs from the preview in more than its sequence number"
                } else {
                    nil
                }
                let result = problem.map { TestResult.failed("\($0)\n\(log)\ngrant: [\(LedgerScenario.describe(grant))]") }
                    ?? TestResult.succeeded
                // Floors about half the lowest rate six runs of 500 reached
                // (shown after each line).
                return result
                    .cover(ShareCategory.allCases.filter { !preview[$0].isEmpty }.count >= 3, percentage: 25, label: "the preview filled three or more slots") // 50–54%
                    .cover(notesWithText, percentage: 11, label: "a shared note had text") // 23–28%
                    .cover(log.owner.name != nil, percentage: 29, label: "the owner has a name") // 59–69%
                    .cover(seq > 1 << 53, percentage: 3, label: "the sequence number was past 2^53") // 7%
            })
    }
}

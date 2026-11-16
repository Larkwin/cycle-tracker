// Toolchain check for SwiftCheck (task 1.1). These are not numbered design
// properties, so they carry no "Feature: we-want-to-build-an" tag.

import SwiftCheck
import XCTest

final class SwiftCheckSmokeTests: XCTestCase {
    private let arguments = CheckerArguments(maxAllowableSuccessfulTests: 100)

    func testTrivialPropertyHolds() {
        property("reversing an array twice gives the original array", arguments: arguments)
            <- forAll { (xs: [Int]) in
                xs.reversed().reversed() == xs
            }
    }

    // Guards against a harness that passes everything: SwiftCheck must find a
    // counterexample to a false property within 100 tries.
    func testFalsePropertyIsCaught() {
        property("a single reverse is the identity (false)", arguments: arguments)
            <- forAll { (xs: [Int]) in
                xs.reversed() == xs
            }.expectFailure
    }
}

// Feature: we-want-to-build-an, Property 25: Invite binding requires the code
// Validates: Requirements 8.17
//
// design.md, "Correctness Properties" and "Invite flow"; docs/sharing-protocol.md,
// "Invite secrets"; task 4.9. ShareCryptoTests has the reference vectors.
// This test makes a MAC from random inputs and verifies it with the same
// inputs, the same code written differently, and each input changed.
//
// PBKDF2 runs at one iteration here so 500 cases stay fast. The iteration
// count changes the key, not which inputs the MAC binds, and
// `testDefaultIterationsIs600000AndIsUsedByDefault` checks the real count.

import CycleCore
import Foundation
import SwiftCheck
import XCTest

final class Property25InviteBindingTests: XCTestCase {
    /// design.md, "Property-based tests" asks for at least 100 iterations.
    /// This runs 500, like the other sharing properties.
    private let arguments = CheckerArguments(maxAllowableSuccessfulTests: 500)

    func testInviteBindingRequiresTheCode() {
        property("the invite MAC verifies exactly when the token, code, Viewer key and invite id all match", arguments: arguments)
            <- forAllNoShrink(BindingScenario.arbitrary) { scenario in
                let run = BindingRun(scenario)
                let changed = scenario.changes
                // Floors about half the lowest rate six runs of 500 reached
                // (shown after each line).
                return run.result
                    .cover(changed.isEmpty, percentage: 19, label: "everything matched") // 39–44%
                    .cover(changed.isEmpty && scenario.codeRewritten, percentage: 9, label: "the same code written another way") // 19–22%
                    .cover(changed == [.code], percentage: 3, label: "only the code differed") // 6–13%
                    .cover(changed == [.token], percentage: 4, label: "only the token differed") // 8–12%
                    .cover(changed == [.viewerKey], percentage: 4, label: "only the Viewer key differed") // 8–12%
                    .cover(changed == [.inviteId], percentage: 3, label: "only the invite id differed") // 7–12%
            }
    }
}

// MARK: - Generator

/// What a MAC binds.
private enum BindingInput: String, CaseIterable, Hashable {
    case token, code, viewerKey, inviteId
}

private struct BindingInputs {
    var token: Data
    var code: String
    var viewerPub: Data
    var inviteId: UUID
}

/// The owner's inputs, and the ones the check uses.
private struct BindingScenario: CustomStringConvertible {
    var made: BindingInputs
    var checked: BindingInputs
    /// Which inputs differ, after the code is normalised.
    var changes: Set<BindingInput>
    /// The checked code is the made one in another case, with separators, or
    /// with a decomposed accent.
    var codeRewritten: Bool

    var description: String {
        "made with code \(made.code.debugDescription), checked with \(checked.code.debugDescription); "
            + "changed: \(changes.map(\.rawValue).sorted())"
    }

    /// The characters of a real invite code, plus an accented letter so
    /// normalisation has something to do.
    private static let alphabet = Array("ABCDEFGHJKMNPQRSTUVWXYZ23456789É")

    private static var code: Gen<String> {
        Gen<Int>.choose((6, 10)).flatMap { Gen<Character>.fromElements(of: alphabet).proliferate(withSize: $0) }
            .map { String($0) }
    }

    /// The same code as typed another way: lower case, in groups of four
    /// with hyphens or spaces, or with "É" as "E" plus a combining accent.
    private static func rewritten(_ code: String) -> Gen<String> {
        Gen<String>.fromElements(of: [
            code.lowercased(),
            stride(from: 0, to: code.count, by: 4).map { String(Array(code)[$0..<min($0 + 4, code.count)]) }.joined(separator: "-"),
            " " + code.map(String.init).joined(separator: " ") + " ",
            code.replacingOccurrences(of: "É", with: "E\u{301}").lowercased(),
        ])
    }

    /// A different code: one character swapped for another, or a new code.
    private static func different(from code: String) -> Gen<String> {
        let swapped = Gen<(Int, Character)>.zip(Gen<Int>.choose((0, code.count - 1)), Gen<Character>.fromElements(of: alphabet))
            .map { index, character -> String in
                var characters = Array(code)
                characters[index] = character
                return String(characters)
            }
        return Gen<String>.one(of: [swapped, Self.code])
            .suchThat { ShareCrypto.normalizedInviteCode($0) != ShareCrypto.normalizedInviteCode(code) }
    }

    /// The same bytes with one byte changed.
    private static func different(from data: Data) -> Gen<Data> {
        Gen<(Int, UInt8)>.zip(Gen<Int>.choose((0, data.count - 1)), Gen<UInt8>.choose((1, 255))).map { index, mask in
            var changed = data
            changed[changed.startIndex + index] ^= mask
            return changed
        }
    }

    private static func uuid(_ bytes: Data) -> UUID {
        let b = [UInt8](bytes)
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }

    static var arbitrary: Gen<BindingScenario> {
        let made = Gen<(Data, String, Data, Data)>.zip(
            Gen<Int>.choose((16, 32)).flatMap { IDGen.bytes($0) }, code, IDGen.bytes(32), IDGen.bytes(16)
        )
        // Each input is changed one time in five, so about two cases in five
        // change nothing, and every input is often the only one changed.
        let flags = Gen<Bool>.frequency([(1, Gen<Bool>.pure(true)), (4, Gen<Bool>.pure(false))])
            .proliferate(withSize: BindingInput.allCases.count)
        return Gen<((Data, String, Data, Data), [Bool], Bool)>.zip(made, flags, Bool.arbitrary)
            .flatMap { made, flags, rewrite -> Gen<BindingScenario> in
                let (token, code, viewerPub, idBytes) = made
                let changes = Set(zip(BindingInput.allCases, flags).filter(\.1).map(\.0))
                let checkedCode = changes.contains(.code) ? different(from: code) : (rewrite ? rewritten(code) : .pure(code))
                return Gen<(Data, String, Data, Data)>.zip(
                    changes.contains(.token) ? different(from: token) : .pure(token),
                    checkedCode,
                    changes.contains(.viewerKey) ? different(from: viewerPub) : .pure(viewerPub),
                    changes.contains(.inviteId) ? different(from: idBytes) : .pure(idBytes)
                ).map { checked in
                    BindingScenario(
                        made: BindingInputs(token: token, code: code, viewerPub: viewerPub, inviteId: uuid(idBytes)),
                        checked: BindingInputs(token: checked.0, code: checked.1, viewerPub: checked.2, inviteId: uuid(checked.3)),
                        changes: changes,
                        codeRewritten: !changes.contains(.code) && checked.1 != code
                    )
                }
            }
    }
}

// MARK: - Checks

private struct BindingRun {
    private(set) var failure: String?

    var result: TestResult {
        failure.map { TestResult.failed($0) } ?? TestResult.succeeded
    }

    init(_ s: BindingScenario) {
        let shouldVerify = s.changes.isEmpty
        do {
            let madeKeys = try ShareCrypto.deriveInviteKeys(token: s.made.token, code: s.made.code, iterations: 1)
            let mac = ShareCrypto.inviteMAC(keys: madeKeys, viewerPub: s.made.viewerPub, inviteId: s.made.inviteId)
            let checkedKeys = try ShareCrypto.deriveInviteKeys(token: s.checked.token, code: s.checked.code, iterations: 1)
            let verifies = ShareCrypto.verifyInviteMAC(mac, keys: checkedKeys, viewerPub: s.checked.viewerPub,
                                                       inviteId: s.checked.inviteId)
            let recomputed = try ShareCrypto.inviteMAC(token: s.checked.token, code: s.checked.code,
                                                       viewerPub: s.checked.viewerPub, inviteId: s.checked.inviteId,
                                                       iterations: 1)

            if verifies != shouldVerify {
                failure = "the MAC \(verifies ? "verified" : "did not verify") with \(shouldVerify ? "the same" : "changed") inputs\n\(s)"
            } else if (recomputed == mac) != shouldVerify {
                failure = "the one-call inviteMAC \(recomputed == mac ? "matched" : "did not match") with "
                    + "\(shouldVerify ? "the same" : "changed") inputs\n\(s)"
            } else if mac.count != 32 {
                failure = "the MAC is \(mac.count) bytes, not 32\n\(s)"
            }
        } catch {
            failure = "deriving the invite keys threw \(error)\n\(s)"
        }
    }
}

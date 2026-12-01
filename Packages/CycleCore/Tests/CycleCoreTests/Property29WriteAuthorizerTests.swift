// Feature: we-want-to-build-an, Property 29: Only the grant owner can write
// Validates: Requirements 8.11
//
// design.md, "Correctness Properties" and "Viewer-only mode"; task 4.13.
// grant-ledger.json's write checks are the scripted cases. This test asks
// `Authorizer.canWriteSnapshot` about random grants, their Viewers, ids one
// character away from the owner's, and other accounts.

import CycleCore
import SwiftCheck
import XCTest

final class Property29WriteAuthorizerTests: XCTestCase {
    /// design.md, "Property-based tests" asks for at least 100 iterations.
    /// This runs 500, as Property 26 does, so the coverage floors below can
    /// sit well under the measured rates and still mean something.
    private let arguments = CheckerArguments(maxAllowableSuccessfulTests: 500)

    func testOnlyTheGrantOwnerCanWrite() {
        property("an account may upload a grant's snapshot if and only if it is the grant's owner", arguments: arguments)
            <- forAllShrink(WriteCheck.arbitrary, shrinker: WriteCheck.shrink) { check in
                let wrong = check.accounts.filter { account in
                    Authorizer.canWriteSnapshot(account: account, grant: check.grant) != check.isOwner(account)
                }
                let result = wrong.isEmpty
                    ? TestResult.succeeded
                    : TestResult.failed(wrong.map { account in
                        let verdict = check.isOwner(account) ? "refused the owner" : "let in"
                        return "\(verdict) \"\(account)\""
                    }.joined(separator: ", ") + "\n\(check)")
                // The cover lines fail the test if the generator stops reaching
                // the cases the property is about. Each floor is about half the
                // lowest rate six runs of 500 reached (shown after each line),
                // so a normal run doesn't fail on chance.
                return result
                    .cover(check.grant.owner != check.grant.viewer, percentage: 37, label: "the Viewer is not the owner") // 75–79%
                    .cover(check.grant.owner == check.grant.viewer, percentage: 7, label: "the owner shares with themselves") // 14–18%
                    .cover(check.grant.revoked, percentage: 20, label: "the grant is revoked") // 40–48%
                    .cover(check.grant.generation > 0, percentage: 38, label: "the grant is from a later generation") // 77–83%
                    .cover(check.grant.owner.rawValue.count == 43, percentage: 27, label: "the owner has a real-length account id") // 54–57%
            }
    }
}

// MARK: - Generator

/// A grant and the accounts to ask about it: always its owner, its Viewer and
/// ids one character away from the owner's, plus a few others.
private struct WriteCheck: CustomStringConvertible {
    var grant: Grant
    var accounts: [AccountID]

    /// The reference: the account's id is the owner's, byte for byte, as the
    /// service compares them.
    func isOwner(_ account: AccountID) -> Bool {
        Array(account.rawValue.utf8) == Array(grant.owner.rawValue.utf8)
    }

    var description: String {
        let state = "revoked: \(grant.revoked), generation: \(grant.generation), "
            + "categories: [\(LedgerScenario.describe(grant.categories))]"
        return "grant \"\(grant.owner)\"→\"\(grant.viewer)\" (\(state))\nasked: "
            + accounts.map { "\"\($0)\"" }.joined(separator: ", ")
    }

    /// The characters of a base64url account id.
    private static let idCharacters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")

    /// Most ids are real length: `base64url(SHA-256(signingPub))` is 43
    /// characters (docs/security-model.md, "Who enforces what"). The rest are
    /// the short aliases the fixtures use.
    private static var accountID: Gen<AccountID> {
        Gen<AccountID>.frequency([
            (3, Gen<Character>.fromElements(of: idCharacters).proliferate(withSize: 43).map { AccountID(String($0)) }),
            (2, Gen<AccountID>.fromElements(of: LedgerScenario.everyAccount)),
        ])
    }

    /// Ids that differ from `owner` by case, one character, a missing or
    /// extra character, or padding. None of them is the owner.
    private static func nearMisses(of owner: AccountID) -> [AccountID] {
        let id = owner.rawValue
        var misses = [id.lowercased(), id.uppercased(), String(id.dropLast()), id + "=", " " + id, ""]
        if let first = id.first {
            let swapped = idCharacters.first { $0 != first } ?? "A"
            misses.append(String(swapped) + id.dropFirst())
        }
        return misses.filter { $0 != id }.map { AccountID($0) }
    }

    static var arbitrary: Gen<WriteCheck> {
        accountID.flatMap { owner -> Gen<WriteCheck> in
            let viewer = Gen<AccountID>.frequency([(1, Gen<AccountID>.pure(owner)), (5, accountID)])
            let grant = Gen<(AccountID, Bool, Int, Set<ShareCategory>)>
                .zip(viewer, Bool.arbitrary, Gen<Int>.choose((0, 5)), LedgerScenario.categories)
                .map { Grant(owner: owner, viewer: $0.0, revoked: $0.1, generation: $0.2, categories: $0.3) }
            let others = Gen<Int>.choose((0, 3)).flatMap { accountID.proliferate(withSize: $0) }
            return Gen<(Grant, [AccountID])>.zip(grant, others).map { grant, others -> WriteCheck in
                WriteCheck(grant: grant, accounts: [grant.owner, grant.viewer] + nearMisses(of: grant.owner) + others)
            }
        }
    }

    /// The same grant with one account fewer.
    static func shrink(_ check: WriteCheck) -> [WriteCheck] {
        check.accounts.indices.map { index in
            var fewer = check
            fewer.accounts.remove(at: index)
            return fewer
        }
    }
}

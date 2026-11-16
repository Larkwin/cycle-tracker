import CycleCore
import XCTest

/// Example tests for the parts of `GrantLedger` that grant-ledger.json does not
/// cover: the outbound effects (Req 8.16) and accounts the ledger does not hold.
/// The fixture replay is in GrantLedgerFixtureTests.
final class GrantLedgerTests: XCTestCase {
    /// A shares with B (twice) and C; B shares with A.
    private let ledger = GrantLedger(
        accounts: ["A": .init(), "B": .init(), "C": .init()],
        grants: [
            "g1": Grant(owner: "A", viewer: "B", categories: [.bleedDays, .notes]),
            "g2": Grant(owner: "A", viewer: "B", categories: [.moodAndEnergy]),
            "g3": Grant(owner: "A", viewer: "C", categories: [.bleedDays]),
            "g4": Grant(owner: "B", viewer: "A", categories: [.painAndSymptoms]),
        ]
    )

    // MARK: - Effects (Req 8.16)

    func testRemovingAPersonSendsThemOnlyASilentPush() {
        XCTAssertEqual(ledger.effects(of: .remove(grant: "g3")), [.silentDataChanged(viewer: "C")])
    }

    func testSwitchingACategoryOffSendsTheSameAsRemoval() {
        let switchOff = ledger.effects(of: .setCategories(grant: "g3", categories: []))
        let remove = ledger.effects(of: .remove(grant: "g3"))

        XCTAssertEqual(switchOff, remove)
        XCTAssertEqual(switchOff, ledger.effects(of: .setCategories(grant: "g3", categories: [.notes])),
                       "switching a category on looks the same to the Viewer as switching one off")
    }

    func testStopAllAndDeleteAccountPushEachOfTheOwnersViewersOnce() {
        let expected: [GrantEffect] = [.silentDataChanged(viewer: "B"), .silentDataChanged(viewer: "C")]

        XCTAssertEqual(ledger.effects(of: .stopAll(owner: "A")), expected)
        XCTAssertEqual(ledger.effects(of: .deleteAccount(account: "A")), expected)
    }

    func testAddingAPersonPushesThemSoTheySeeTheApproval() {
        XCTAssertEqual(ledger.effects(of: .add(grant: "g5", owner: "C", viewer: "A")), [.silentDataChanged(viewer: "A")])
    }

    func testOpsThatChangeNothingAViewerCanReadSendNothing() {
        let removed = ledger.apply(.remove(grant: "g3"))
        XCTAssertEqual(removed.effects(of: .remove(grant: "g3")), [], "repeat remove")
        XCTAssertEqual(removed.effects(of: .setCategories(grant: "g3", categories: [.notes])), [], "category change on a removed grant")
        XCTAssertEqual(ledger.effects(of: .setCategories(grant: "g3", categories: [.bleedDays])), [], "same categories again")
        XCTAssertEqual(ledger.effects(of: .add(grant: "g1", owner: "C", viewer: "A")), [], "grant id already taken")

        // Revoking a grant that stop-all already ended changes the state but not what B can read.
        let stopped = ledger.apply(.stopAll(owner: "A"))
        XCTAssertNotEqual(stopped.apply(.remove(grant: "g1")), stopped)
        XCTAssertEqual(stopped.effects(of: .remove(grant: "g1")), [])
    }

    // MARK: - Accounts the ledger does not hold

    func testOpsNamingAnUnknownAccountAreIgnored() {
        for op: GrantOp in [
            .add(grant: "g9", owner: "Z", viewer: "A"),
            .stopAll(owner: "Z"),
            .deleteAccount(account: "Z"),
        ] {
            XCTAssertEqual(ledger.apply(op), ledger, "\(op)")
            XCTAssertEqual(ledger.effects(of: op), [], "\(op)")
        }
    }

    func testAGrantWhoseOwnerIsUnknownIsNeverLive() {
        let orphan = GrantLedger(
            accounts: ["B": .init()],
            grants: ["g1": Grant(owner: "Z", viewer: "B", categories: [.notes])]
        )

        XCTAssertFalse(orphan.isLive("g1"))
        XCTAssertFalse(orphan.canRead(viewer: "B", grant: "g1"))
        XCTAssertEqual(orphan.visibleCategories(viewer: "B", grant: "g1"), [])
        XCTAssertEqual(orphan.apply(.remove(grant: "g1")), orphan)
        XCTAssertEqual(orphan.apply(.setCategories(grant: "g1", categories: [])), orphan)
    }

    // MARK: - Reads

    func testReadableGrantsListsEveryLiveGrantForTheViewer() {
        XCTAssertEqual(ledger.readableGrants(viewer: "B"), ["g1": [.bleedDays, .notes], "g2": [.moodAndEnergy]])
        XCTAssertEqual(ledger.readableGrants(viewer: "A"), ["g4": [.painAndSymptoms]])
        XCTAssertEqual(ledger.apply(.stopAll(owner: "A")).readableGrants(viewer: "B"), [:])
    }
}

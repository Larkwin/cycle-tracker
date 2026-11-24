// Two SyncClients, each with its own keys, against the deployed dev stack
// SharingDev (task 10.2; design.md "Testing Strategy", "Integration tests";
// Req 8.4, 8.9): invite, redeem and approve, upload and fetch a snapshot,
// remove the person, stop all sharing, and delete both accounts.
//
// Skipped unless SHARING_DEV_URL is set, so routine `swift test` runs stay
// offline. Run it with:
//
//     SHARING_DEV_URL=https://r6kujnythd.execute-api.us-east-1.amazonaws.com \
//     DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
//     swift test --package-path Packages/CycleStore --filter SharingDevIntegrationTests
//
// - It refuses SharingProd's host, so it never writes to production.
// - Both accounts are deleted at the end, also when a step fails, so nothing
//   is left on SharingDev. Deleting an account purges the invites, grants and
//   copies it made or redeemed. A delete that fails is reported as a failure.
// - Both phones use the production PBKDF2 iterations and the real clock.
@testable import CycleStore
import CycleCore
import Foundation
import XCTest

final class SharingDevIntegrationTests: XCTestCase {
    /// SharingProd's API host (Config/Release.xcconfig). Never a target here.
    private static let productionHost = "eyivd469d0.execute-api.us-east-1.amazonaws.com"

    /// One phone: its own database, Keychain, Viewer connections and client.
    private struct Phone {
        let test: TestStore
        let viewerStore: ViewerStore
        let client: SyncClient

        init(_ testCase: XCTestCase, baseURL: URL) throws {
            test = try TestStore(testCase)
            viewerStore = try ViewerStore(database: test.store.database, secrets: test.secrets)
            client = SyncClient(baseURL: baseURL, session: SharingServiceConfiguration.makeSession(),
                                database: test.store.database, secrets: test.secrets, viewerStore: viewerStore)
        }

        var invites: InviteSecrets { InviteSecrets(database: test.store.database, secrets: test.secrets) }
    }

    private struct Unexpected: Error, CustomStringConvertible {
        let description: String
    }

    private let ownerDisplay = OwnerDisplay(name: "Sam", pronouns: "they/them")

    // MARK: The test

    func testTwoAccountsInviteShareRemoveStopAllAndDelete() async throws {
        let baseURL = try sharingDevURL()
        let owner = try Phone(self, baseURL: baseURL)
        let viewer = try Phone(self, baseURL: baseURL)
        deleteBothAccountsAtTheEnd(owner, viewer)

        // Invite, redeem and approve, twice, so stop all sharing has a live
        // grant left to end after the first person is removed.
        let first = try await connect(owner, viewer, name: "Alex ✨")
        let second = try await connect(owner, viewer, name: "Jo")

        // The approve's first copy shares nothing.
        try await expectSnapshot(viewer, first, slots: ViewerSnapshot(owner: ownerDisplay).slots)

        // Upload a snapshot and fetch it.
        let snapshot = try sharedSnapshot(owner, grant: first.grant)
        let sealed = try SnapshotSealer(secrets: owner.test.secrets).seal(snapshot, for: first.grant)
        let uploaded = try await owner.client.upload(sealed)
        XCTAssertEqual(uploaded, .uploaded)
        let etag = try await expectSnapshot(viewer, first, slots: snapshot.slots)
        XCTAssertNotNil(etag, "the service sends an ETag with the copy")
        let unchanged = try await viewer.client.fetchSnapshot(grant: first.grant, ifNoneMatch: etag)
        XCTAssertEqual(unchanged, .notModified)

        // Remove the first person: the empty result, which clears the cache.
        try await owner.client.removeGrant(first.grant)
        try await expectEmpty(viewer, first)
        try await expectSnapshot(viewer, second, slots: ViewerSnapshot(owner: ownerDisplay).slots)

        // Stop all sharing: the second grant ends too.
        try await owner.client.stopAllSharing()
        let pending = try await owner.client.stopAllPendingSince()
        XCTAssertNil(pending, "the service confirmed it")
        try await expectEmpty(viewer, second)

        // Delete both accounts.
        let ownerDeleted = try await owner.client.deleteAccount()
        XCTAssertEqual(ownerDeleted, .deleted)
        let viewerDeleted = try await viewer.client.deleteAccount()
        XCTAssertEqual(viewerDeleted, .deleted)
    }

    // MARK: Steps

    /// One person invited, redeemed and approved, ending with a connection on
    /// the Viewer's phone.
    private func connect(_ owner: Phone, _ viewer: Phone, name: String) async throws
        -> (grant: GrantID, connection: UUID)
    {
        let invite = try await owner.client.createInvite(for: UUID())
        let waiting = try await owner.client.pollOwnerInvite(invite.id)
        XCTAssertEqual(waiting, .waitingForRedeem)

        // The link and the code reach the other phone.
        try viewer.invites.addRecipientInvite(invite.id, token: invite.token)
        try viewer.invites.setCode(invite.code, for: invite.id)
        guard case .accepted(let viewerCheckCode) = try await viewer.client.redeem(invite.id, displayName: name) else {
            throw Unexpected(description: "the redeem was not accepted")
        }

        // The owner opens the sealed name, and both phones show the same check code.
        guard case .awaitingApproval(let bind) = try await owner.client.pollOwnerInvite(invite.id) else {
            throw Unexpected(description: "the owner's poll found no bind to approve")
        }
        XCTAssertEqual(bind.displayName, name, "the owner opened the sealed name")
        XCTAssertEqual(bind.checkCode, viewerCheckCode, "the same check code on both phones")
        let beforeApproval = try await viewer.client.pollRecipientInvite(invite.id)
        XCTAssertEqual(beforeApproval, .waitingForApproval)

        let grant = GrantID(rawValue: UUID().uuidString)
        let approved = try await owner.client.approve(bind, grantID: grant, owner: ownerDisplay)
        XCTAssertEqual(approved, .done)

        guard case .connected(let connection, let connectedGrant) = try await viewer.client.pollRecipientInvite(invite.id)
        else { throw Unexpected(description: "the Viewer did not connect") }
        XCTAssertEqual(connectedGrant.rawValue.lowercased(), grant.rawValue.lowercased())
        XCTAssertNotNil(try GrantKeys.load(for: connectedGrant, from: viewer.test.secrets), "the Viewer holds the key")
        return (connectedGrant, connection)
    }

    /// A snapshot that shares bleed days and a note, at the grant's next `seq`.
    private func sharedSnapshot(_ owner: Phone, grant: GrantID) throws -> ViewerSnapshot {
        let day = LocalDayCalendar.day(year: 2026, month: 11, day: 20)
        return ViewerSnapshot(
            seq: try Outbox.nextSeq(for: grant, in: owner.test.store.database),
            owner: ownerDisplay,
            slots: [
                .bleedDays: .bleedDays(days: [SharedBleedDay(day: day, flow: .medium),
                                              SharedBleedDay(day: day + 1)]),
                .notes: .notes(notes: [SharedNote(day: day, text: "Shared on SharingDev ✨")]),
            ]
        )
    }

    /// Fetches the connection's copy, applies it on the Viewer's phone, and
    /// checks the card shows `slots`. Returns the copy's ETag.
    @discardableResult
    private func expectSnapshot(_ viewer: Phone, _ connection: (grant: GrantID, connection: UUID),
                                slots: [ShareCategory: CategoryPayload],
                                file: StaticString = #filePath, line: UInt = #line) async throws -> SnapshotETag? {
        let fetched = try await viewer.client.fetchSnapshot(grant: connection.grant, ifNoneMatch: nil)
        guard case .snapshot(_, let etag) = fetched else {
            throw Unexpected(description: "expected a copy, got \(fetched)")
        }
        let applied = try await viewer.viewerStore.apply(fetched, to: connection.connection, at: Date())
        XCTAssertEqual(applied, .synced, file: file, line: line)
        let card = try await card(viewer, connection.connection)
        XCTAssertEqual(card.owner, ownerDisplay, file: file, line: line)
        XCTAssertEqual(card.slots, slots, file: file, line: line)
        return etag
    }

    /// Fetches the connection's copy and expects the empty result, which
    /// deletes the cached copy and the grant key on the Viewer's phone.
    private func expectEmpty(_ viewer: Phone, _ connection: (grant: GrantID, connection: UUID),
                             file: StaticString = #filePath, line: UInt = #line) async throws {
        let fetched = try await viewer.client.fetchSnapshot(grant: connection.grant, ifNoneMatch: nil)
        XCTAssertEqual(fetched, .empty, file: file, line: line)
        let applied = try await viewer.viewerStore.apply(fetched, to: connection.connection, at: Date())
        XCTAssertEqual(applied, .emptied, file: file, line: line)
        let card = try await card(viewer, connection.connection)
        XCTAssertEqual(card.slots, ViewerSnapshot(owner: ownerDisplay).slots, "nothing shown", file: file, line: line)
        XCTAssertNil(try GrantKeys.load(for: connection.grant, from: viewer.test.secrets), "the key is deleted",
                     file: file, line: line)
    }

    private func card(_ viewer: Phone, _ connection: UUID) async throws -> ViewerCard {
        guard let found = await viewer.viewerStore.connections.first(where: { $0.id == connection }) else {
            throw Unexpected(description: "no connection \(connection)")
        }
        return found.card
    }

    // MARK: Setup and cleanup

    /// SHARING_DEV_URL, or a skip when it is not set. Fails for anything but
    /// an https URL with a host, and for SharingProd.
    private func sharingDevURL() throws -> URL {
        let value = ProcessInfo.processInfo.environment["SHARING_DEV_URL"] ?? ""
        try XCTSkipIf(value.isEmpty, "SHARING_DEV_URL is not set, so the SharingDev test does not run")
        guard let url = URL(string: value), url.scheme == "https", let host = url.host, !host.isEmpty else {
            throw Unexpected(description: "SHARING_DEV_URL must be an https URL with a host")
        }
        guard host.lowercased() != Self.productionHost else {
            throw Unexpected(description: "SHARING_DEV_URL is SharingProd's host; this test runs against SharingDev only")
        }
        return url
    }

    /// Deletes both accounts when the test ends, whether it passed, failed or
    /// threw. A second delete of a deleted account answers `204` too, and a
    /// phone that never made its keys has nothing to delete.
    private func deleteBothAccountsAtTheEnd(_ owner: Phone, _ viewer: Phone) {
        let clients = [("owner", owner.client), ("Viewer", viewer.client)]
        addTeardownBlock {
            for (role, client) in clients {
                do {
                    _ = try await client.deleteAccount()
                } catch {
                    XCTFail("The \(role)'s account may be left on SharingDev: \(error)")
                }
            }
        }
    }
}

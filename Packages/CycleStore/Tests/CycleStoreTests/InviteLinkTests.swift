// Making and reading invite links (task 7.9; design.md "Invite link"; Req 8.4,
// 8.17).
@testable import CycleStore
import CycleCore
import Foundation
import XCTest

final class InviteLinkTests: XCTestCase {
    private let host = "r6kujnythd.execute-api.us-east-1.amazonaws.com"
    private let inviteID = UUID(uuidString: "00112233-4455-6677-8899-AABBCCDDEEFF")!
    /// Bytes 0xF8 to 0x07: their base64url uses `-` and `_`, which plain
    /// base64 spells `+` and `/`.
    private let token = Data((0..<16).map { UInt8(truncatingIfNeeded: 0xF8 + $0) })
    private let encodedToken = "-Pn6-_z9_v8AAQIDBAUGBw"

    private var link: InviteLink { InviteLink(inviteID: inviteID, token: token)! }

    private func read(_ text: String, host: String? = nil, file: StaticString = #filePath,
                      line: UInt = #line) -> InviteLink? {
        guard let url = URL(string: text) else { return nil }
        return InviteLink(url: url, host: host ?? self.host)
    }

    // MARK: Making

    func testTheLinkIsTheHostThenSlashIThenTheLowerCaseIdAndTheBase64urlToken() throws {
        XCTAssertEqual(Base64URL.encode(token), encodedToken)
        let url = try XCTUnwrap(link.url(host: host))
        XCTAssertEqual(url.absoluteString,
                       "https://\(host)/i#00112233-4455-6677-8899-aabbccddeeff.\(encodedToken)")
        XCTAssertNil(url.query)
        XCTAssertFalse(url.absoluteString.contains("="), "no padding")
    }

    func testTheOwnersPhoneMakesTheLinkFromTheCreatedInvite() throws {
        let invite = CreatedInvite(id: UUID(), token: InviteSecrets.makeToken(), code: InviteSecrets.makeCode())
        let made = try XCTUnwrap(InviteLink(invite))
        XCTAssertEqual(made.inviteID, invite.id)
        XCTAssertEqual(made.token, invite.token)
        let url = try XCTUnwrap(made.url(host: host))
        XCTAssertFalse(url.absoluteString.contains(invite.code), "the code goes by another channel")
        XCTAssertEqual(InviteLink(url: url, host: host), made, "the recipient reads back what the owner made")
    }

    func testEveryMadeLinkReadsBack() throws {
        for _ in 0..<200 {
            let made = try XCTUnwrap(InviteLink(inviteID: UUID(), token: InviteSecrets.makeToken()))
            XCTAssertEqual(InviteLink(url: try XCTUnwrap(made.url(host: host)), host: host), made)
        }
        // Longer tokens too.
        let long = try XCTUnwrap(InviteLink(inviteID: inviteID, token: Data(0..<33)))
        XCTAssertEqual(InviteLink(url: try XCTUnwrap(long.url(host: host)), host: host), long)
    }

    func testATokenShorterThan16BytesMakesNoLink() {
        XCTAssertNil(InviteLink(inviteID: inviteID, token: Data(0..<15)))
        XCTAssertNil(InviteLink(inviteID: inviteID, token: Data()))
        XCTAssertNil(InviteLink(CreatedInvite(id: inviteID, token: Data(0..<15), code: "ABCD-EFGH")))
    }

    // MARK: Reading

    func testAValidLinkReadsWithEitherCaseInTheHostAndTheId() {
        let id = "00112233-4455-6677-8899-aabbccddeeff"
        XCTAssertEqual(read("https://\(host)/i#\(id).\(encodedToken)"), link)
        XCTAssertEqual(read("https://\(host.uppercased())/i#\(id).\(encodedToken)"), link, "hosts ignore case")
        XCTAssertEqual(read("HTTPS://\(host)/i#\(id.uppercased()).\(encodedToken)"), link)
        XCTAssertEqual(read("https://\(host)/i#\(id).\(encodedToken)", host: host.uppercased()), link)
    }

    func testAnythingElseIsIgnored() {
        let id = "00112233-4455-6677-8899-aabbccddeeff"
        let good = "\(id).\(encodedToken)"
        let other = "eyivd469d0.execute-api.us-east-1.amazonaws.com"
        let cases: [(String, String)] = [
            // Scheme, host, port, user
            ("http", "http://\(host)/i#\(good)"),
            ("custom scheme", "cycletracker://\(host)/i#\(good)"),
            ("another build's host", "https://\(other)/i#\(good)"),
            ("a look-alike host", "https://\(host).example.com/i#\(good)"),
            ("a subdomain", "https://x.\(host)/i#\(good)"),
            ("a port", "https://\(host):443/i#\(good)"),
            ("a user", "https://someone@\(host)/i#\(good)"),
            // Path and query
            ("no path", "https://\(host)#\(good)"),
            ("a trailing slash", "https://\(host)/i/#\(good)"),
            ("upper case path", "https://\(host)/I#\(good)"),
            ("a longer path", "https://\(host)/i/x#\(good)"),
            ("an API path", "https://\(host)/invites/\(id)#\(good)"),
            ("an escaped path", "https://\(host)/%69#\(good)"),
            ("a query", "https://\(host)/i?x=1#\(good)"),
            ("an empty query", "https://\(host)/i?#\(good)"),
            ("the parts in the query", "https://\(host)/i?\(good)"),
            // Fragment
            ("no fragment", "https://\(host)/i"),
            ("an empty fragment", "https://\(host)/i#"),
            ("no dot", "https://\(host)/i#\(id)\(encodedToken)"),
            ("two dots", "https://\(host)/i#\(id).\(encodedToken).x"),
            ("a dot at the end", "https://\(host)/i#\(good)."),
            ("no token", "https://\(host)/i#\(id)."),
            ("no id", "https://\(host)/i#.\(encodedToken)"),
            ("the parts swapped", "https://\(host)/i#\(encodedToken).\(id)"),
            ("an id without hyphens", "https://\(host)/i#00112233445566778899aabbccddeeff.\(encodedToken)"),
            ("an id in braces", "https://\(host)/i#{\(id)}.\(encodedToken)"),
            ("a short id", "https://\(host)/i#00112233-4455-6677-8899-aabbccddeef.\(encodedToken)"),
            ("an id that is not hex", "https://\(host)/i#0011223g-4455-6677-8899-aabbccddeeff.\(encodedToken)"),
            ("a padded token", "https://\(host)/i#\(good)=="),
            ("plain base64", "https://\(host)/i#\(id).+Pn6+/z9/v8AAQIDBAUGBw"),
            ("a percent-escaped token", "https://\(host)/i#\(id).%2DPn6-_z9_v8AAQIDBAUGBw"),
            ("an escaped dot", "https://\(host)/i#\(id)%2E\(encodedToken)"),
            ("a token of 15 bytes", "https://\(host)/i#\(id).\(Base64URL.encode(Data(0..<15)))"),
            ("an empty token", "https://\(host)/i#\(id)."),
            ("a token in two spellings", "https://\(host)/i#\(id).AAECAwQFBgcICQoLDA0ODx"),
            ("a token with a space", "https://\(host)/i#\(id).-Pn6-_z9%20_v8AAQIDBAUGBw"),
        ]
        for (name, text) in cases {
            XCTAssertNil(read(text), name)
        }
        // With no host for this build, nothing is a link.
        XCTAssertNil(read("https://\(host)/i#\(good)", host: ""))
    }

    func testTheHostComesFromThisBuildsBaseURL() {
        // Package tests have no app Info.plist, so there is no host; the app
        // test SharingServiceInfoPlistTests checks the built value.
        XCTAssertNil(SharingServiceConfiguration.host(in: Bundle(for: InviteLinkTests.self)))
    }
}

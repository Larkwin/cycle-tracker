import CycleCore
import Foundation
import XCTest

/// Unit tests for the parts of `DeleteSaga` the shared fixture does not cover:
/// the restoring initializer and the persisted form (task 4.16, Req 9.7, 9.10).
/// The transitions and outputs are checked by `DeleteSagaFixtureTests`.
final class DeleteSagaTests: XCTestCase {
    func testNewSagaIsIntactAndShowsTheData() {
        for hasAccount in [true, false] {
            let saga = DeleteSaga(hasAccount: hasAccount)
            XCTAssertEqual(saga.phase, .intact)
            XCTAssertEqual(saga.hasAccount, hasAccount)
            XCTAssertTrue(saga.dataVisible)
        }
    }

    func testAwaitingServerWithoutAnAccountCannotBeRestored() {
        XCTAssertNil(DeleteSaga(phase: .awaitingServer, hasAccount: false))

        for phase in DeletePhase.allCases {
            XCTAssertEqual(DeleteSaga(phase: phase, hasAccount: true)?.phase, phase)
            if phase != .awaitingServer {
                XCTAssertEqual(DeleteSaga(phase: phase, hasAccount: false)?.phase, phase)
            }
        }
    }

    func testPersistedFormRoundTripsAndHasTheExpectedShape() throws {
        let saga = try XCTUnwrap(DeleteSaga(phase: .awaitingServer, hasAccount: true))

        let data = try JSONEncoder().encode(saga)

        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["phase"] as? String, "awaitingServer")
        XCTAssertEqual(object["hasAccount"] as? Bool, true)
        XCTAssertEqual(object.count, 2)
        XCTAssertEqual(try JSONDecoder().decode(DeleteSaga.self, from: data), saga)
    }

    func testDecodingRefusesStatesTheReducerNeverProduces() {
        let invalid = [
            #"{"phase": "awaitingServer", "hasAccount": false}"#,
            #"{"phase": "unknown", "hasAccount": true}"#,
            #"{"phase": "intact"}"#,
        ]
        for json in invalid {
            XCTAssertThrowsError(try JSONDecoder().decode(DeleteSaga.self, from: Data(json.utf8)), json)
        }
    }
}

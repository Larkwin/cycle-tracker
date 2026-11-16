// observe(): one immutable RawLog at once, then one after each write
// (task 6.1; design.md, "Atomic recalculation"; Req 2.8, 3.7).
@testable import CycleStore
import CycleCore
import Foundation
import XCTest

final class ObserveTests: XCTestCase {
    func testEmitsTheCurrentLogThenANewValueAfterEachWrite() async throws {
        let test = try TestStore(self)
        let store = test.store
        try await store.setBleed(day0 - 28, flow: .medium)

        let recorder = Recorder(store.observe())
        let initial = try await recorder.value(number: 1)
        XCTAssertEqual(initial.days[day0 - 28]?.bleed?.flow, .medium)

        try await store.setBleed(day0, flow: .light)
        let afterBleed = try await recorder.value(number: 2)
        XCTAssertEqual(afterBleed.days[day0]?.bleed, Bleed(flow: .light, origin: .user))

        try await store.setTracker(.energy, day: day0, value: .energy(.low))
        let afterTracker = try await recorder.value(number: 3)
        XCTAssertEqual(afterTracker.days[day0]?.energy, .low)

        try await store.setTrackerEnabled(.energy, enabled: false)
        let afterToggle = try await recorder.value(number: 4)
        XCTAssertFalse(afterToggle.trackers.isEnabled(.energy))
        XCTAssertEqual(afterToggle.days[day0]?.energy, .low)

        let note = try await store.addNote(day: day0, text: "hello")
        let afterNote = try await recorder.value(number: 5)
        XCTAssertEqual(afterNote.days[day0]?.notes, [note])

        try await store.startPause(on: day0)
        let afterPause = try await recorder.value(number: 6)
        XCTAssertEqual(afterPause.pauses, [PauseSpan(from: day0)])

        try await store.updateSettings { $0.periodWord = "moon" }
        let afterSettings = try await recorder.value(number: 7)
        XCTAssertEqual(afterSettings.settings.periodWord, "moon")

        try await store.clearBleed(day0 - 28)
        let afterClear = try await recorder.value(number: 8)
        XCTAssertNil(afterClear.days[day0 - 28])

        // Each value is a whole, consistent log: the same as reading it now.
        let current = try await store.snapshot()
        XCTAssertEqual(afterClear, current)
        await recorder.stop()
    }

    func testEachObserverStartsWithTheCurrentValue() async throws {
        let test = try TestStore(self)
        try await test.store.setBleed(day0, flow: nil)
        let first = Recorder(test.store.observe())
        let second = Recorder(test.store.observe())
        let firstValue = try await first.value(number: 1)
        let secondValue = try await second.value(number: 1)
        XCTAssertEqual(firstValue, secondValue)
        XCTAssertEqual(firstValue.days[day0]?.bleed, Bleed())
        await first.stop()
        await second.stop()
    }
}

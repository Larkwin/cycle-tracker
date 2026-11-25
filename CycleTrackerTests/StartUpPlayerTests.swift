import CycleCore
import CycleTheme
import SwiftUI
import UIKit
import XCTest
@testable import CycleTracker

/// The start-up player (docs/costume-launch/README.md, section 3;
/// implementation plan, phase 4), with the small test sequence: shown at
/// frame 6, usable at 12, the hero handed over at 18, done at 24.
@MainActor
final class StartUpPlaybackTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 0)

    private func playback() -> StartUpPlayback {
        StartUpPlayback(StartUp(StartUpTestSequence(variant: .elevator)), start: start)
    }

    private func at(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }

    func testTodayShowsThenBecomesUsableThenTheHeroSettles() {
        let playback = playback()
        XCTAssertFalse(playback.todayVisible)
        XCTAssertFalse(playback.todayInteractive)
        XCTAssertEqual(playback.heroOverride?.frontOpacity, 0, "the scene draws the hero until the handover")

        playback.advance(to: at(6.0 / 12))
        XCTAssertEqual(playback.frame, 6)
        XCTAssertTrue(playback.todayVisible)
        XCTAssertFalse(playback.todayInteractive)

        playback.advance(to: at(12.0 / 12))
        XCTAssertTrue(playback.todayInteractive)

        playback.advance(to: at(18.0 / 12))
        XCTAssertEqual(playback.heroOverride?.frontOpacity, 1, "the real hero takes over")
        XCTAssertEqual(playback.heroOverride?.frontScale.width ?? 0, 1.04, accuracy: 0.0001)

        playback.advance(to: at(24.0 / 12))
        XCTAssertEqual(playback.frame, 24)
        XCTAssertNil(playback.heroOverride, "the end is the real hero")
        XCTAssertFalse(playback.isFinished, "the last drawing shows for one frame's time")

        playback.advance(to: at(25.0 / 12))
        XCTAssertTrue(playback.isFinished)
    }

    /// Every frame crossed fires its cues once, in order, even across a hitch.
    func testCuesFireOnceEachAcrossAHitch() {
        let playback = playback()
        var fired: [StartUpCue] = []
        playback.onCues = { cues, _ in fired += cues }
        playback.advance(to: at(0))
        XCTAssertEqual(fired, [])
        // The main thread stalls until frame 10: both cues still fire.
        playback.advance(to: at(10.0 / 12))
        XCTAssertEqual(fired.map(\.frame), [3, 6])
        playback.advance(to: at(10.5 / 12))
        playback.advance(to: at(20.0 / 12))
        XCTAssertEqual(fired.map(\.frame), [3, 6], "no cue twice")
    }

    /// A skip jumps straight to the final state and cancels the rest.
    func testASkipJumpsToTheEndAndCancelsTheRest() {
        let playback = playback()
        var fired: [StartUpCue] = []
        playback.onCues = { cues, _ in fired += cues }
        playback.advance(to: at(1.0 / 12))
        playback.finish()
        XCTAssertTrue(playback.isFinished)
        XCTAssertEqual(playback.frame, 24)
        XCTAssertTrue(playback.todayVisible)
        XCTAssertTrue(playback.todayInteractive)
        XCTAssertNil(playback.heroOverride)
        playback.advance(to: at(10.0 / 12))
        XCTAssertEqual(fired, [], "nothing fires after a skip")
        XCTAssertEqual(playback.frame, 24)
    }

    /// The clock starts at the first drawing actually shown, not when the
    /// playback is made: after a Face ID unlock the scene may still be under
    /// the shield for a moment, and the opening must not play unseen.
    func testTheClockStartsAtTheFirstAdvance() {
        let playback = StartUpPlayback(StartUp(StartUpTestSequence(variant: .elevator)))
        let shown = at(42)
        playback.advance(to: shown)
        XCTAssertEqual(playback.frame, 0)
        playback.advance(to: shown.addingTimeInterval(1.0))
        XCTAssertEqual(playback.frame, 12)
    }

    /// Leaving the app mid-play ends the animation, so coming back never fires
    /// the remaining cues in one burst.
    func testGoingToTheBackgroundFinishesIt() {
        let playback = playback()
        var fired: [StartUpCue] = []
        playback.onCues = { cues, _ in fired += cues }
        playback.advance(to: at(1.0 / 12))
        playback.sceneEnteredBackground()
        XCTAssertTrue(playback.isFinished)
        playback.advance(to: at(30))
        XCTAssertEqual(fired, [], "no burst of cues on return")
    }

    func testAFrozenDrawingHolds() {
        let playback = StartUpPlayback(StartUp(StartUpTestSequence(variant: .elevator)), start: start, frozenFrame: 9)
        XCTAssertEqual(playback.frame, 9)
        XCTAssertTrue(playback.todayVisible)
        playback.advance(to: at(5))
        XCTAssertEqual(playback.frame, 9)
        XCTAssertFalse(playback.isFinished)
    }

    /// The end state is the real view, so the overlay can go without a jump:
    /// no hero override, and the variant's final dressing.
    func testTheTestSequenceEndsOnTheRealView() {
        let sequence = StartUpTestSequence(variant: .elevator)
        XCTAssertNil(sequence.hero(frame: sequence.lastFrame))
        let input = TodayDressingInput(screen: CGSize(width: 402, height: 874),
                                       header: CGRect(x: 20, y: 76, width: 160, height: 50),
                                       settingsButton: CGRect(x: 272, y: 76, width: 110, height: 44))
        XCTAssertEqual(sequence.dressing(frame: sequence.lastFrame, in: input).map(\.part),
                       TodayDressing.items(for: .elevator, in: input).map(\.part))
    }
}

/// Today under a playing sequence: hidden from VoiceOver and taps until the
/// interactive frame, then back. Real taps are checked by hand on the
/// simulator (there is no UI test target); here the accessibility tree shows
/// what VoiceOver and the hit-testing switch see.
@MainActor
final class StartUpStageTests: XCTestCase {
    private var window: UIWindow?

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        try await super.tearDown()
    }

    func testTodayLeavesTheAccessibilityTreeUntilTheInteractiveFrame() async throws {
        _ = Self.accessibilityAutomation
        for (frame, usable) in [(3, false), (6, false), (11, false), (12, true), (20, true)] {
            let playback = StartUpPlayback(StartUp(StartUpTestSequence(variant: .elevator)), frozenFrame: frame)
            try await show(TodayView(content: TodayPreviewFixture.estimate)
                .modifier(TodayPreviewChrome(theme: .costumeElevator))
                .environment(playback))
            let labels = accessibilityElements(in: try XCTUnwrap(window)).compactMap(\.accessibilityLabel)
            XCTAssertEqual(labels.contains("Log bleed today"), usable, "frame \(frame): \(labels)")
            XCTAssertEqual(labels.contains("Settings"), usable, "frame \(frame)")
        }
    }

    func testWithNothingPlayingTodayIsUsable() async throws {
        _ = Self.accessibilityAutomation
        let finished = StartUpPlayback(StartUp(StartUpTestSequence(variant: .elevator)), frozenFrame: 3)
        finished.finish()
        for playback in [nil, finished] {
            try await show(TodayView(content: TodayPreviewFixture.estimate)
                .modifier(TodayPreviewChrome(theme: .costumeElevator))
                .environment(playback))
            let labels = accessibilityElements(in: try XCTUnwrap(window)).compactMap(\.accessibilityLabel)
            guard !labels.isEmpty else { throw XCTSkip("SwiftUI exposed no accessibility elements in this run") }
            XCTAssertTrue(labels.contains("Log bleed today"), "\(labels)")
        }
    }

    // MARK: - Helpers

    private static let accessibilityAutomation: Void = {
        guard let handle = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW),
              let symbol = dlsym(handle, "_AXSSetAutomationEnabled") else { return }
        typealias SetEnabled = @convention(c) (Int32) -> Void
        unsafeBitCast(symbol, to: SetEnabled.self)(1)
    }()

    private func show<V: View>(_ view: V) async throws {
        window?.isHidden = true
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        self.window = window
        for _ in 0..<6 {
            try await Task.sleep(for: .milliseconds(60))
            window.layoutIfNeeded()
        }
    }

    private func accessibilityElements(in root: NSObject) -> [NSObject] {
        var found: [NSObject] = []
        var seen = Set<ObjectIdentifier>()
        func walk(_ object: NSObject, depth: Int) {
            guard depth < 40, seen.insert(ObjectIdentifier(object)).inserted else { return }
            if object.isAccessibilityElement { found.append(object) }
            if let elements = object.accessibilityElements as? [NSObject] {
                for element in elements { walk(element, depth: depth + 1) }
            } else {
                let count = object.accessibilityElementCount()
                if count != NSNotFound, count > 0 {
                    for index in 0..<count {
                        if let element = object.accessibilityElement(at: index) as? NSObject {
                            walk(element, depth: depth + 1)
                        }
                    }
                }
            }
            if let view = object as? UIView {
                for subview in view.subviews { walk(subview, depth: depth + 1) }
            }
        }
        walk(root, depth: 0)
        return found
    }
}

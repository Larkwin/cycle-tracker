import XCTest
@testable import CycleTheme

/// Animations last at most 600 ms, and Reduce Motion makes them instant
/// (Req 11.4, 11.5).
final class MotionTests: XCTestCase {
    func testEveryThemeStaysWithinTheCap() {
        XCTAssertEqual(ThemeMotion.maximumDuration, 0.6)
        for theme in Theme.all {
            for token in MotionToken.allCases {
                XCTAssertLessThanOrEqual(theme.motion.duration(token), 0.6, "\(theme.name), \(token)")
            }
        }
        XCTAssertEqual(ThemeMotion(durations: [.toast: 2]).duration(.toast), 0.6)
    }

    func testReduceMotionMakesEveryChangeInstant() {
        let reduced = MotionPolicy(motion: .standard, reduceMotion: true)
        for token in MotionToken.allCases {
            XCTAssertEqual(reduced.duration(token), 0, "\(token)")
            XCTAssertNil(reduced.animation(token), "\(token)")
        }
        let normal = MotionPolicy(motion: .standard, reduceMotion: false)
        XCTAssertEqual(normal.duration(.logConfirmation), 0.4)
        XCTAssertNotNil(normal.animation(.logConfirmation))
        XCTAssertNil(normal.animation(.tap), "taps change state at once")
    }
}

import SwiftUI
import XCTest
@testable import CycleTheme

/// Where each variant's Today dressing lands, from measured anchors
/// (docs/costume-launch/<variant>/README.md, section 4). The rule every item
/// follows: it never covers the header text, the Settings button, the hero's
/// text, the tab bar's icons and labels, the undo toast, or Today's content
/// at rest. Items shorten, shrink or drop out to keep it.
final class TodayDressingTests: XCTestCase {
    // MARK: Fixtures: Today at the default text size

    /// iPhone 17 (402 × 874), measured from the app.
    private let iPhone17 = TodayDressingInput(
        screen: CGSize(width: 402, height: 874),
        header: CGRect(x: 20, y: 76, width: 160, height: 50),
        settingsButton: CGRect(x: 272, y: 76, width: 110, height: 44),
        hero: CGRect(x: 20, y: 148, width: 362, height: 300),
        heroContent: CGRect(x: 56, y: 188, width: 290, height: 220),
        tabBar: CGRect(x: 16, y: 773, width: 370, height: 62),
        tabContents: [
            CGRect(x: 40, y: 785, width: 46, height: 38), CGRect(x: 131, y: 785, width: 52, height: 38),
            CGRect(x: 222, y: 785, width: 48, height: 38), CGRect(x: 314, y: 785, width: 40, height: 38),
        ],
        contentRestingBottom: 684,
        toast: nil)

    /// iPhone SE (375 × 667): a 20 pt status bar, so the header starts near
    /// the top, and Today's content runs on under the tab bar.
    private let iPhoneSE = TodayDressingInput(
        screen: CGSize(width: 375, height: 667),
        header: CGRect(x: 20, y: 28, width: 150, height: 50),
        settingsButton: CGRect(x: 245, y: 28, width: 110, height: 44),
        hero: CGRect(x: 20, y: 100, width: 335, height: 280),
        heroContent: CGRect(x: 56, y: 140, width: 263, height: 200),
        tabBar: CGRect(x: 16, y: 583, width: 343, height: 62),
        tabContents: [
            CGRect(x: 38, y: 595, width: 46, height: 38), CGRect(x: 122, y: 595, width: 52, height: 38),
            CGRect(x: 207, y: 595, width: 48, height: 38), CGRect(x: 292, y: 595, width: 40, height: 38),
        ],
        contentRestingBottom: 760,
        toast: nil)

    /// iPhone 17 Pro Max (440 × 956).
    private let proMax = TodayDressingInput(
        screen: CGSize(width: 440, height: 956),
        header: CGRect(x: 20, y: 76, width: 170, height: 50),
        settingsButton: CGRect(x: 310, y: 76, width: 110, height: 44),
        hero: CGRect(x: 20, y: 148, width: 400, height: 320),
        heroContent: CGRect(x: 56, y: 188, width: 328, height: 240),
        tabBar: CGRect(x: 16, y: 855, width: 408, height: 62),
        tabContents: [
            CGRect(x: 44, y: 867, width: 46, height: 38), CGRect(x: 145, y: 867, width: 52, height: 38),
            CGRect(x: 246, y: 867, width: 48, height: 38), CGRect(x: 348, y: 867, width: 40, height: 38),
        ],
        contentRestingBottom: 700,
        toast: nil)

    private var fixtures: [(String, TodayDressingInput)] {
        [("iPhone 17", iPhone17), ("iPhone SE", iPhoneSE), ("Pro Max", proMax)]
    }

    // MARK: The rule

    func testNothingCoversWhatItMustNot() {
        var withToast = iPhone17
        withToast.toast = CGRect(x: 20, y: 700, width: 362, height: 56)
        for (name, input) in fixtures + [("iPhone 17 with the undo toast", withToast)] {
            for variant in CostumeVariant.allCases {
                for item in TodayDressing.items(for: variant, in: input) {
                    for (what, obstacle) in obstacles(for: item.part, in: input) {
                        XCTAssertFalse(item.bounds.intersects(obstacle),
                                       "\(name), \(variant): \(item.part) at \(item.bounds) covers \(what) at \(obstacle)")
                    }
                }
            }
        }
    }

    /// What an item must stay clear of: the header and Settings for the top
    /// edge, the hero's text for the hero, and everything above the tab bar
    /// plus its icons and labels for the tab bar.
    private func obstacles(for part: TodayDressingItem.Part, in input: TodayDressingInput) -> [(String, CGRect)] {
        var list: [(String, CGRect)] = []
        if let header = input.header { list.append(("the header", header)) }
        if let settings = input.settingsButton { list.append(("Settings", settings)) }
        if let heroContent = input.heroContent { list.append(("the hero's text", heroContent)) }
        list += input.tabContents.map { ("a tab's icon and label", $0) }
        if let toast = input.toast { list.append(("the undo toast", toast)) }
        switch part {
        case .tabBarSpatter, .perchedBat, .tabBarBand:
            // Content behind the tab bar is hidden by it.
            if let bottom = input.contentRestingBottom {
                let visible = min(bottom, input.tabBar?.minY ?? bottom)
                list.append(("Today's content", CGRect(x: 0, y: 0, width: input.screen.width, height: visible)))
            }
        default: break
        }
        return list
    }

    // MARK: Everything shows where there is room

    func testOnTheIPhone17EveryItemShows() {
        XCTAssertEqual(Set(TodayDressing.items(for: .elevator, in: iPhone17).map(\.part)), Set(
            [.topBand, .tabBarBand]
                + (0..<8).map(TodayDressingItem.Part.topDrip) + (0..<3).map(TodayDressingItem.Part.tabBarDrip)
                + (0..<3).map(TodayDressingItem.Part.heroDrip) + (0..<6).map(TodayDressingItem.Part.heroSpatter)
                + (0..<2).map(TodayDressingItem.Part.tabBarSpatter)))
        XCTAssertEqual(Set(TodayDressing.items(for: .vampire, in: iPhone17).map(\.part)),
                       [.hangingBat(0), .hangingBat(1), .perchedBat, .cobweb])
        XCTAssertEqual(Set(TodayDressing.items(for: .slasher, in: iPhone17).map(\.part)), Set(
            [.rod] + (0..<3).map(TodayDressingItem.Part.ring) + (0..<5).map(TodayDressingItem.Part.heroSpatter)))
    }

    /// Top drips clear of the header keep their designed length; those over
    /// Settings stop above it.
    func testTopDripsKeepTheirLengthUnlessSomethingIsUnderThem() throws {
        let items = TodayDressing.items(for: .elevator, in: iPhone17)
        let drips = CostumeTimelines.elevator.topDrips
        for (index, drip) in drips.enumerated() {
            let item = try XCTUnwrap(items.first { $0.part == .topDrip(index) })
            let x = drip.x * 402 / 390
            let underSettings = (x + 0.8 * drip.width) > 272 && (x - 0.8 * drip.width) < 382
            if underSettings {
                XCTAssertLessThanOrEqual(item.bounds.maxY, 76 - TodayDressing.clearance + 0.01, "drip \(index)")
            } else {
                XCTAssertEqual(try XCTUnwrap(item.length), drip.finalLength, accuracy: 0.01, "drip \(index)")
            }
        }
    }

    // MARK: Anchoring

    func testTheTabBarDripsSitBetweenTheTabs() throws {
        let items = TodayDressing.items(for: .elevator, in: iPhone17)
        let expected: [CGFloat] = [0.2458, 0.4972, 0.7486].map { 16 + $0 * 370 }
        for (index, x) in expected.enumerated() {
            let item = try XCTUnwrap(items.first { $0.part == .tabBarDrip(index) })
            XCTAssertEqual(item.bounds.midX, x, accuracy: 0.1)
            XCTAssertEqual(item.bounds.minY, 773 + 4, accuracy: 0.01, "they hang from 4 pt below the bar's top")
        }
    }

    func testTheHeroDripsComeOutFromUnderTheHero() throws {
        let items = TodayDressing.items(for: .elevator, in: iPhone17)
        let hero = try XCTUnwrap(iPhone17.hero)
        for (index, fraction) in [126.0 / 342, 182.0 / 342, 220.0 / 342].enumerated() {
            let item = try XCTUnwrap(items.first { $0.part == .heroDrip(index) })
            XCTAssertEqual(item.bounds.midX, hero.minX + fraction * hero.width, accuracy: 0.1)
            XCTAssertEqual(item.bounds.minY, hero.maxY - 13, accuracy: 0.01)
        }
    }

    func testTheHeroSpatterFollowsTheHero() throws {
        let hero = try XCTUnwrap(iPhone17.hero)
        let item = try XCTUnwrap(TodayDressing.items(for: .elevator, in: iPhone17).first { $0.part == .heroSpatter(0) })
        // (362, 166) r 5 in the reference hero 24, 137, 342 × 306.
        XCTAssertEqual(item.bounds.midX, hero.minX + (362 - 24) * hero.width / 342, accuracy: 0.01)
        XCTAssertEqual(item.bounds.midY, hero.minY + (166 - 137) * hero.height / 306, accuracy: 0.01)
        XCTAssertEqual(item.bounds.width, 10, accuracy: 0.01)
        var moved = iPhone17
        moved.hero = hero.offsetBy(dx: 0, dy: -120)
        moved.heroContent = iPhone17.heroContent?.offsetBy(dx: 0, dy: -120)
        let scrolled = try XCTUnwrap(TodayDressing.items(for: .elevator, in: moved).first { $0.part == .heroSpatter(0) })
        XCTAssertEqual(scrolled.bounds.midY, item.bounds.midY - 120, accuracy: 0.01, "it scrolls with the hero")
    }

    func testThePerchedBatSitsOnTheTabBarAboveTheCircleTab() throws {
        let item = try XCTUnwrap(TodayDressing.items(for: .vampire, in: iPhone17).first { $0.part == .perchedBat })
        XCTAssertEqual(item.bounds.midX, 16 + 0.8715 * 370, accuracy: 1)
        XCTAssertEqual(item.bounds.maxY, 773, accuracy: 0.6, "feet on the top edge")
    }

    func testTheCobwebHangsInTheTopRightCorner() throws {
        let item = try XCTUnwrap(TodayDressing.items(for: .vampire, in: proMax).first { $0.part == .cobweb })
        XCTAssertEqual(item.bounds.maxX, 440, accuracy: 0.6)
        XCTAssertEqual(item.bounds.minY, 0, accuracy: 0.6)
        XCTAssertEqual(item.bounds.maxY, 60, accuracy: 0.6)
    }

    func testTheRodRunsEdgeToEdgeWithItsRings() throws {
        let items = TodayDressing.items(for: .slasher, in: proMax)
        let rod = try XCTUnwrap(items.first { $0.part == .rod })
        XCTAssertLessThanOrEqual(rod.bounds.minX, 0)
        XCTAssertGreaterThanOrEqual(rod.bounds.maxX, 440)
        XCTAssertEqual(rod.bounds.midY, 22, accuracy: 0.01)
        for (index, x) in [60.0, 196, 312].enumerated() {
            let ring = try XCTUnwrap(items.first { $0.part == .ring(index) })
            XCTAssertEqual(ring.bounds.midX, x * 440 / 390, accuracy: 1.5)
        }
    }

    // MARK: Room runs out

    /// With Today's content running on under the tab bar, nothing sits above
    /// the bar; and the undo toast pushes it out too.
    func testItemsAboveTheTabBarGiveWayToContentAndTheToast() {
        XCTAssertFalse(TodayDressing.items(for: .vampire, in: iPhoneSE).contains { $0.part == .perchedBat })
        XCTAssertFalse(TodayDressing.items(for: .elevator, in: iPhoneSE).contains { $0.part == .tabBarSpatter(0) })
        var withToast = iPhone17
        withToast.toast = CGRect(x: 20, y: 700, width: 362, height: 56)
        XCTAssertFalse(TodayDressing.items(for: .vampire, in: withToast).contains { $0.part == .perchedBat })
    }

    /// The elevator's band rises above the tab bar's top edge; where Today's
    /// content or the toast rests there, only the part on the bar is drawn.
    func testTheTabBarBandStaysOnTheBarWhenContentRestsAboveIt() throws {
        let tabBar = try XCTUnwrap(iPhoneSE.tabBar)
        let crowded = try XCTUnwrap(TodayDressing.items(for: .elevator, in: iPhoneSE).first { $0.part == .tabBarBand })
        XCTAssertGreaterThanOrEqual(crowded.bounds.minY, tabBar.minY - 0.01)
        let roomy = try XCTUnwrap(TodayDressing.items(for: .elevator, in: iPhone17).first { $0.part == .tabBarBand })
        XCTAssertLessThan(roomy.bounds.minY, try XCTUnwrap(iPhone17.tabBar).minY - 5, "with room, it rises above the bar")
    }

    /// With Settings a little higher, as on a notched iPhone, the cobweb
    /// shrinks towards its corner rather than dropping out.
    func testTheCobwebShrinksAboveSettings() throws {
        var notched = iPhone17
        notched.settingsButton = CGRect(x: 272, y: 55, width: 110, height: 44)
        let web = try XCTUnwrap(TodayDressing.items(for: .vampire, in: notched).first { $0.part == .cobweb })
        XCTAssertLessThanOrEqual(web.bounds.maxY, 55 - TodayDressing.clearance + 0.01)
        XCTAssertGreaterThan(web.bounds.maxY, 30, "shrunk, not gone")
        XCTAssertEqual(web.bounds.maxX, 402, accuracy: 0.6, "still in the corner")
    }

    /// The rings hang from the rod, as in the first shot: centred 8 pt below
    /// it (timeline.json, `shot1`: rod at 64, ring centres at 72).
    func testTheRingsHangFromTheRod() throws {
        for (index, ring) in TodayDressing.items(for: .slasher, in: proMax).filter({
            if case .ring = $0.part { return true } else { return false }
        }).enumerated() {
            XCTAssertEqual(ring.bounds.midY, 22 + 8, accuracy: 0.6, "ring \(index)")
        }
    }

    /// While the undo toast shows, nothing attached to the hero draws over it,
    /// even when Today is scrolled so that the hero sits behind it.
    func testHeroItemsStayOffTheToast() {
        var scrolled = iPhone17
        scrolled.toast = CGRect(x: 20, y: 700, width: 362, height: 56)
        scrolled.hero = CGRect(x: 20, y: 430, width: 362, height: 300)
        scrolled.heroContent = CGRect(x: 56, y: 470, width: 290, height: 220)
        for variant in CostumeVariant.allCases {
            for item in TodayDressing.items(for: variant, in: scrolled) {
                XCTAssertFalse(item.bounds.intersects(scrolled.toast!), "\(variant): \(item.part) at \(item.bounds)")
            }
        }
    }

    /// On the SE the header starts 28 pt down: the bat over Settings drops
    /// out and the other stays.
    func testOnTheSEABatOverSettingsDropsOut() {
        let parts = Set(TodayDressing.items(for: .vampire, in: iPhoneSE).map(\.part))
        XCTAssertTrue(parts.contains(.hangingBat(0)))
        XCTAssertFalse(parts.contains(.hangingBat(1)))
    }

    /// Until the header is measured nothing can be checked against it, so
    /// nothing is drawn; each group also waits for its own anchor.
    func testItemsWaitForTheirAnchors() {
        let bare = TodayDressingInput(screen: CGSize(width: 402, height: 874))
        for variant in CostumeVariant.allCases {
            XCTAssertEqual(TodayDressing.items(for: variant, in: bare).count, 0, "\(variant)")
        }
        var headerOnly = bare
        headerOnly.header = iPhone17.header
        headerOnly.settingsButton = iPhone17.settingsButton
        let parts = Set(TodayDressing.items(for: .elevator, in: headerOnly).map(\.part))
        XCTAssertTrue(parts.contains(.topBand))
        XCTAssertFalse(parts.contains(.heroDrip(0)), "no hero yet")
        XCTAssertFalse(parts.contains(.tabBarDrip(0)), "no tab bar yet")
    }
}

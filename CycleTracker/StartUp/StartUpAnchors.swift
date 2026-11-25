import CycleTheme
import SwiftUI

// What Today measures for the costume dressing (docs/costume-launch/README.md,
// section 3, "Layout": anything that lands on the real UI is measured at run
// time with anchor preferences, not hard-coded).
//
// Inside Today (`publishesTodayAnchors`, which TodayView sets), the header's
// text, the Settings button, the hero and its text, the scroll view and its
// content, and the undo toast publish their bounds. The floating tab bar
// publishes its own and each tab's icon and label. `todayDressing(isShown:)`
// reads them all where the tabs and the tab bar meet.

/// Today's measured anchors. Each is nil until its view has laid out.
struct TodayAnchors {
    var header: Anchor<CGRect>?
    var settingsButton: Anchor<CGRect>?
    var hero: Anchor<CGRect>?
    var heroContent: Anchor<CGRect>?
    /// Today's scroll view, which does not move as it scrolls.
    var viewport: Anchor<CGRect>?
    /// Today's scroll content, which does.
    var content: Anchor<CGRect>?
    var toast: Anchor<CGRect>?
    var tabBar: Anchor<CGRect>?
    var tabContents: [Anchor<CGRect>] = []

    /// Fills the anchors this one lacks from `other`.
    func merged(with other: TodayAnchors) -> TodayAnchors {
        var merged = self
        merged.header = header ?? other.header
        merged.settingsButton = settingsButton ?? other.settingsButton
        merged.hero = hero ?? other.hero
        merged.heroContent = heroContent ?? other.heroContent
        merged.viewport = viewport ?? other.viewport
        merged.content = content ?? other.content
        merged.toast = toast ?? other.toast
        merged.tabBar = tabBar ?? other.tabBar
        merged.tabContents = tabContents + other.tabContents
        return merged
    }

    /// The anchors in `proxy`'s space. The header and Settings move up as
    /// Today scrolls; the dressing places itself against where they rest,
    /// so it does not change while scrolling.
    func dressingInput(in proxy: GeometryProxy, statusBarBottom: CGFloat) -> TodayDressingInput {
        func rect(_ anchor: Anchor<CGRect>?) -> CGRect? { anchor.map { proxy[$0] } }
        let content = rect(content)
        let scrolled = rect(viewport).flatMap { viewport in content.map { viewport.minY - $0.minY } } ?? 0
        return TodayDressingInput(
            screen: proxy.size,
            header: rect(header)?.offsetBy(dx: 0, dy: scrolled),
            settingsButton: rect(settingsButton)?.offsetBy(dx: 0, dy: scrolled),
            hero: rect(hero),
            heroContent: rect(heroContent),
            tabBar: rect(tabBar),
            tabContents: tabContents.map { proxy[$0] },
            contentRestingBottom: content.map { $0.maxY + scrolled },
            toast: rect(toast),
            statusBarBottom: statusBarBottom)
    }
}

/// Reads Today's anchors over the whole screen, status bar included, for the
/// dressing. A reader that ignores the safe area sees no insets, so the
/// status bar's height comes from one that keeps it.
struct TodayDressingReader<Content: View>: View {
    let anchors: TodayAnchors
    @ViewBuilder let content: (TodayDressingInput) -> Content

    var body: some View {
        GeometryReader { safe in
            GeometryReader { proxy in
                content(anchors.dressingInput(in: proxy, statusBarBottom: safe.safeAreaInsets.top))
            }
            .ignoresSafeArea()
        }
    }
}

struct TodayAnchorsKey: PreferenceKey {
    static let defaultValue = TodayAnchors()

    static func reduce(value: inout TodayAnchors, nextValue: () -> TodayAnchors) {
        value = value.merged(with: nextValue())
    }
}

/// One of Today's anchors.
enum TodayAnchor {
    case header, settingsButton, hero, heroContent, viewport, content, toast, tabBar, tabContent

    func anchors(_ anchor: Anchor<CGRect>) -> TodayAnchors {
        var anchors = TodayAnchors()
        switch self {
        case .header: anchors.header = anchor
        case .settingsButton: anchors.settingsButton = anchor
        case .hero: anchors.hero = anchor
        case .heroContent: anchors.heroContent = anchor
        case .viewport: anchors.viewport = anchor
        case .content: anchors.content = anchor
        case .toast: anchors.toast = anchor
        case .tabBar: anchors.tabBar = anchor
        case .tabContent: anchors.tabContents = [anchor]
        }
        return anchors
    }
}

private struct PublishesTodayAnchorsKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True inside Today, so shared components (the header, the hero) publish
    /// their anchors there and nowhere else: the other tabs stay built and
    /// would otherwise publish theirs too.
    var publishesTodayAnchors: Bool {
        get { self[PublishesTodayAnchorsKey.self] }
        set { self[PublishesTodayAnchorsKey.self] = newValue }
    }
}

extension View {
    /// Publishes this view's bounds as one of Today's anchors, inside Today.
    func todayAnchor(_ anchor: TodayAnchor) -> some View {
        modifier(TodayAnchorModifier(anchor: anchor, always: false))
    }

    /// Publishes this view's bounds as one of Today's anchors, wherever it is.
    /// For the tab bar, of which there is one.
    func todayAnchorAlways(_ anchor: TodayAnchor) -> some View {
        modifier(TodayAnchorModifier(anchor: anchor, always: true))
    }
}

private struct TodayAnchorModifier: ViewModifier {
    let anchor: TodayAnchor
    let always: Bool
    @Environment(\.publishesTodayAnchors) private var publishes

    /// Adds to what the views inside published: `anchorPreference` would
    /// replace it, and the scroll view, the hero and the tab bar each hold
    /// other anchors.
    func body(content: Content) -> some View {
        let publishing = always || publishes
        return content.transformAnchorPreference(key: TodayAnchorsKey.self, value: .bounds) { value, bounds in
            if publishing { value = anchor.anchors(bounds).merged(with: value) }
        }
    }
}

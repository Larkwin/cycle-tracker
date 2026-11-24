import CycleStore
import CycleTheme
import Observation
import SwiftUI
import UIKit

/// The shield over the whole scene, sheets and full-screen covers included
/// (Req 9.5; docs/end-of-cycle-checks.md, "The lock shield doesn't cover
/// Settings' sheets").
///
/// A sheet or a full-screen cover is presented above the view that presents
/// it, so `AppLockGate`'s own shield, which sits in the root view, can't cover
/// one. Settings' passcode sheet, its delete confirmation and the export share
/// sheet stayed visible in the task switcher. This shield is a window of its
/// own, above the app's window and everything presented in it:
///
/// - While the scene is not active (`AppLock.isShielded`), the shield window
///   shows `LockShieldView` in the gate's theme and colour scheme. It never
///   becomes the key window, so nothing underneath loses its state, and it
///   takes the touches while it shows.
/// - When the lock shuts, whatever the app's window presents is dismissed
///   without animation, from inside `lock()`, before the gate drops the
///   content. UIKit finishes a dismissal on a later turn of the run loop, so
///   the shield window covers the sheets from that moment until they are gone,
///   and no sheet or cover shows while locked. Left to SwiftUI, the sheets
///   would go with an animation after the content had gone, and stay on screen
///   meanwhile. Then the lock screen takes the screen.
///
/// `AppLockGate` carries it, so it works in every phase behind the lock:
/// onboarding, tracker mode and viewer-only mode. The sheets' own overlays
/// (`SheetShield`, and the ones on the Settings and invite sheets) stay: they
/// also hide a sheet's content from VoiceOver.
struct SceneShield: UIViewRepresentable {
    let lock: AppLock
    /// The scene is not active: `lock.isShielded`.
    let isShielding: Bool
    let theme: Theme
    let colorScheme: ColorScheme

    func makeUIView(context: Context) -> SceneShieldAnchor {
        SceneShieldAnchor()
    }

    func updateUIView(_ anchor: SceneShieldAnchor, context: Context) {
        anchor.follow(lock)
        anchor.update(isShielding: isShielding, theme: theme, style: colorScheme == .dark ? .dark : .light)
    }

    static func dismantleUIView(_ anchor: SceneShieldAnchor, coordinator: ()) {
        anchor.removeShield()
    }
}

/// An empty view in the app's window. It finds the window's scene, and owns
/// the shield window there.
final class SceneShieldAnchor: UIView {
    /// The shield window, once it has been needed.
    private(set) var shieldWindow: LockShieldWindow?
    private weak var lock: AppLock?
    private var isShielding = false
    /// The lock has shut and sheets are still being dismissed.
    private var isClearing = false
    private var clearing: Task<Void, Never>?
    private var theme = Theme.default
    private var style = UIUserInterfaceStyle.light

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    func update(isShielding: Bool, theme: Theme, style: UIUserInterfaceStyle) {
        self.isShielding = isShielding
        self.theme = theme
        self.style = style
        apply()
    }

    /// Watches `lock` for the moment it shuts.
    func follow(_ lock: AppLock) {
        guard self.lock !== lock else { return }
        self.lock = lock
        watchForLocking()
    }

    /// Observation calls `onChange` synchronously, before `state` changes,
    /// and `AppLock` sets `state` only when it changes, so a change from
    /// `.unlocked` is the lock shutting. The presented sheets go then, inside
    /// `lock()`, before `UnlockedScope` drops the content.
    private func watchForLocking() {
        guard let lock else { return }
        withObservationTracking {
            _ = lock.state
        } onChange: { [weak self] in
            // `AppLock` is main-actor bound, so its changes happen there.
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.lock?.state == .unlocked { self.dismissPresented() }
                Task { @MainActor [weak self] in self?.watchForLocking() }
            }
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        apply()
    }

    func removeShield() {
        clearing?.cancel()
        clearing = nil
        isClearing = false
        shieldWindow?.isHidden = true
        shieldWindow = nil
    }

    private func apply() {
        guard isShielding || isClearing, let scene = window?.windowScene else {
            shieldWindow?.isHidden = true
            return
        }
        let shield = shieldWindow ?? LockShieldWindow(windowScene: scene)
        shieldWindow = shield
        shield.show(theme: theme, style: style)
    }

    /// Everything the app's window presents goes at once, nested sheets and
    /// the share sheet included.
    private func dismissPresented() {
        guard let root = window?.rootViewController, root.presentedViewController != nil else { return }
        // UIKit finishes even a dismissal without animation on a later turn of
        // the run loop, so the shield covers the sheets until they are gone.
        isClearing = true
        apply()
        root.dismiss(animated: false)
        clearing?.cancel()
        clearing = Task { @MainActor [weak self] in
            // At most 2 seconds; then the lock screen shows whatever happened.
            var waited = 0
            while root.presentedViewController != nil, waited < 100, !Task.isCancelled {
                waited += 1
                try? await Task.sleep(for: .milliseconds(20))
            }
            guard !Task.isCancelled, let self else { return }
            self.isClearing = false
            self.apply()
        }
    }
}

/// The window the shield is drawn in, above every other window of the scene.
final class LockShieldWindow: UIWindow {
    /// Above the app's window and anything presented in it.
    static let level = UIWindow.Level.alert + 2

    private let host = UIHostingController(rootView: AnyView(LockShieldView()))

    override init(windowScene: UIWindowScene) {
        super.init(windowScene: windowScene)
        windowLevel = Self.level
        rootViewController = host
        accessibilityElementsHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    /// Shows the shield without making this the key window.
    func show(theme: Theme, style: UIUserInterfaceStyle) {
        host.rootView = AnyView(LockShieldView().cycleTheme(theme))
        overrideUserInterfaceStyle = style
        isHidden = false
    }
}

import SwiftUI

// How screens reach the theme. The app root applies `cycleTheme(_:)` once; every
// view below reads `@Environment(\.theme)` and `@Environment(\.motionPolicy)`,
// or uses `themeFont(_:)` and `themedAnimation(_:value:)`. `cycleTheme(_:)`
// sets no colour scheme, so light and dark follow the device (Req 11.6). A
// costume variant is pinned to one appearance instead: the roots that apply
// the stored theme also apply `pinnedAppearance(_:)`, so the status bar and
// system controls match it.

private struct ThemeKey: EnvironmentKey {
    static let defaultValue: Theme = .default
}

extension EnvironmentValues {
    /// The current theme. `Theme.default` unless `cycleTheme(_:)` sets another.
    public var theme: Theme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }

    /// The theme's motion with the system Reduce Motion setting applied.
    public var motionPolicy: MotionPolicy {
        MotionPolicy(motion: theme.motion, reduceMotion: accessibilityReduceMotion)
    }
}

extension View {
    /// Applies a theme to this view and everything inside it: the theme in the
    /// environment, `ink` as the default text colour, and `link` as the tint of
    /// system controls. Registers the bundled fonts on first use.
    public func cycleTheme(_ theme: Theme) -> some View {
        ThemeFonts.registerBundledFonts()
        return environment(\.theme, theme)
            .tint(Color(theme.palette.link))
            .foregroundStyle(Color(theme.palette.ink))
    }

    /// Asks for the theme's pinned appearance (`Theme.appearance`), or for
    /// none, so the device setting applies, when it has none. It is a
    /// preference: it changes the window or sheet this view is presented in.
    public func pinnedAppearance(_ theme: Theme) -> some View {
        preferredColorScheme(theme.preferredColorScheme)
    }

    /// Sets the font for a type role from the current theme, scaled with
    /// Dynamic Type.
    public func themeFont(_ role: TypeRole) -> some View {
        modifier(ThemeFontModifier(role: role))
    }

    /// Animates changes to `value` with the token's duration, or not at all
    /// when Reduce Motion is on.
    public func themedAnimation(_ token: MotionToken, value: some Equatable) -> some View {
        modifier(ThemedAnimationModifier(token: token, value: value))
    }
}

private struct ThemeFontModifier: ViewModifier {
    @Environment(\.theme) private var theme
    let role: TypeRole

    func body(content: Content) -> some View {
        content.font(theme.typography.font(role))
    }
}

private struct ThemedAnimationModifier<Value: Equatable>: ViewModifier {
    @Environment(\.motionPolicy) private var motion
    let token: MotionToken
    let value: Value

    func body(content: Content) -> some View {
        content.animation(motion.animation(token), value: value)
    }
}

extension Theme {
    /// The colour scheme the theme is pinned to, or nil to follow the device.
    public var preferredColorScheme: ColorScheme? {
        appearance.map { $0 == .dark ? .dark : .light }
    }
}

// Finding the theme Settings stored (task 8.10). `StoredSettings.themeId` holds
// a `ThemeID.rawValue`, or nil when the user never chose one. The app root
// (task 10.1) applies the result once:
//
//     ContentView().cycleTheme(Theme.stored(log.settings.themeId))
//
// Any theme in `Theme.all` is found, so the Kiroween costume (task 8.13) works
// here as soon as it is added there.

extension Theme {
    /// The theme in `Theme.all` whose `id.rawValue` is `themeId`, or
    /// `Theme.default` when `themeId` is nil or names no theme (for example one
    /// a later version removed).
    public static func stored(_ themeId: String?) -> Theme {
        guard let themeId else { return .default }
        return all.first { $0.id.rawValue == themeId } ?? .default
    }
}

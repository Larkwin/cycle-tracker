// Finding a theme by its stored id (task 8.10). `StoredSettings.themeId` holds
// a `ThemeID.rawValue`, or nil when the user never chose one.
//
// The app no longer uses this: it shows `Theme.resolved(themeId:costumePick:)`
// (ThemeSelection.swift), which also handles Costume with Shuffle. Here
// "costumeShuffle" names no theme, so it gives `Theme.default`. Only
// ThemeLookupTests calls `stored(_:)`.

extension Theme {
    /// The theme in `Theme.all` whose `id.rawValue` is `themeId`, or
    /// `Theme.default` when `themeId` is nil or names no theme (for example one
    /// a later version removed).
    public static func stored(_ themeId: String?) -> Theme {
        guard let themeId else { return .default }
        return all.first { $0.id.rawValue == themeId } ?? .default
    }
}

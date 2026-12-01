import SwiftUI

// The SF Symbols allow-list (Req 7.4; design.md, "Shape and spacing"). Icons are
// simple line icons and come only from this list. It holds no heart, flower or
// figure symbols: nothing named with "heart", "flower", "figure" or "person",
// and not "camera.macro", which draws a tulip. Circle avatars show the person's
// initial, not a figure.
//
// To add an icon, add a case here; the theme tests check every name exists
// (ResourceTests, and ThemeIntegrationTests on iOS). No test checks the
// exclusions above, so check a new name against them by hand. Use
// `Image(symbol:)` or `Label(_:symbol:)` rather than `Image(systemName:)`.

/// Every SF Symbol the app may show. The raw value is the symbol name.
public enum AppSymbol: String, CaseIterable, Hashable, Sendable {
    // Tabs
    case today = "sun.max"
    case calendar = "calendar"
    case insights = "chart.bar.xaxis"
    case circle = "circle.circle"

    // Navigation
    case settings = "gearshape"
    case back = "chevron.left"
    case forward = "chevron.right"
    case expand = "chevron.down"
    case close = "xmark"

    // Actions
    case add = "plus"
    case subtract = "minus"
    case share = "square.and.arrow.up"
    case export = "arrow.up.doc"
    case undo = "arrow.uturn.backward"
    case delete = "trash"
    case copy = "doc.on.doc"
    case link = "link"
    case refresh = "arrow.clockwise"

    // States and information
    case checkmark = "checkmark"
    case saved = "checkmark.circle.fill"
    case lock = "lock.fill"
    case privacy = "lock.shield"
    case pause = "pause.circle"
    case resume = "play.circle"
    /// Costume's Shuffle in the theme picker.
    case shuffle = "shuffle"
    case info = "info.circle"
    case offline = "wifi.slash"

    // Settings rows
    case reminders = "bell"
    case biometrics = "faceid"
    case touchID = "touchid"
    case opticID = "opticid"
    case passcode = "key"
    /// The passcode keypad's delete key.
    case deleteBackward = "delete.left"
    case themes = "paintpalette"
    case trackers = "slider.horizontal.3"
    case word = "textformat"
    case note = "note.text"
    case medication = "pills"

    /// The SF Symbol name.
    public var systemName: String { rawValue }
}

extension Image {
    /// An allow-listed SF Symbol.
    public init(symbol: AppSymbol) {
        self.init(systemName: symbol.systemName)
    }
}

extension Label where Title == Text, Icon == Image {
    /// A label with an allow-listed SF Symbol.
    public init(_ title: some StringProtocol, symbol: AppSymbol) {
        self.init(title, systemImage: symbol.systemName)
    }
}

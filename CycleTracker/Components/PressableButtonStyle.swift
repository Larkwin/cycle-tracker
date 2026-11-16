import SwiftUI

/// A button style that draws the label as it is and dims it while pressed,
/// for buttons whose label is already a whole card or row. The feedback is
/// immediate, with no animation (Req 11.8).
struct PressableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Rectangle())
    }
}

import CycleTheme
import SwiftUI

/// The active costume variant's Today dressing, drawn at full size over
/// Today and the tab bar (docs/costume-launch/<variant>/README.md, section 4).
/// `TodayDressing` in CycleTheme places it; this draws it. It takes no taps
/// and is hidden from VoiceOver: it is decoration.
struct TodayDressingView: View {
    let variant: CostumeVariant
    let input: TodayDressingInput

    var body: some View {
        let items = TodayDressing.items(for: variant, in: input)
        Canvas { context, _ in
            for item in items {
                context.drawLayer { layer in
                    if let clip = item.clip { layer.clip(to: Path(clip)) }
                    for part in item.layers {
                        switch part.paint {
                        case .fill(let rgb):
                            layer.fill(part.path, with: .color(Color(rgb)))
                        case .stroke(let rgb, let width):
                            layer.stroke(part.path, with: .color(Color(rgb)),
                                         style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
                        }
                    }
                }
            }
        }
    }
}

extension View {
    /// Draws the costume dressing over this view, which holds Today and the
    /// floating tab bar, when the theme is a costume and `isShown`. Hidden
    /// tabs stay built, so the caller shows it only while Today is selected.
    func todayDressing(isShown: Bool) -> some View {
        modifier(TodayDressingOverlay(isShown: isShown))
    }
}

private struct TodayDressingOverlay: ViewModifier {
    let isShown: Bool
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content.overlayPreferenceValue(TodayAnchorsKey.self) { anchors in
            if isShown, let variant = CostumeVariant(themeID: theme.id) {
                GeometryReader { proxy in
                    TodayDressingView(variant: variant, input: anchors.dressingInput(in: proxy))
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }
}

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
        TodayDressingFrameView(items: TodayDressing.items(for: variant, in: input))
    }
}

/// Dressing items, drawn in order.
struct TodayDressingFrameView: View {
    let items: [TodayDressingItem]

    var body: some View {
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
    /// Today's stage, over this view, which holds Today and the floating tab
    /// bar: the costume dressing when the theme is a costume and `isShown`,
    /// and, while a start-up animation plays (`StartUpPlayback` in the
    /// environment), its scene over everything (StartUpPlayer.swift). Hidden
    /// tabs stay built, so the caller shows it only while Today is selected.
    func todayDressing(isShown: Bool) -> some View {
        modifier(TodayStage(isShown: isShown))
    }
}

private struct TodayStage: ViewModifier {
    let isShown: Bool
    @Environment(\.theme) private var theme
    @Environment(StartUpPlayback.self) private var playback: StartUpPlayback?

    func body(content: Content) -> some View {
        let playing = playback.flatMap { $0.isFinished ? nil : $0 }
        content
            .modifier(StartUpTodayGate(playback: playing))
            .overlayPreferenceValue(TodayAnchorsKey.self) { anchors in
                if isShown {
                    GeometryReader { proxy in
                        let input = anchors.dressingInput(in: proxy)
                        ZStack {
                            dressing(input, playing: playing)
                                .allowsHitTesting(false)
                            if let playing {
                                StartUpSceneView(playback: playing, anchors: input)
                            }
                        }
                    }
                    .ignoresSafeArea()
                    .accessibilityHidden(true)
                }
            }
    }

    @ViewBuilder
    private func dressing(_ input: TodayDressingInput, playing: StartUpPlayback?) -> some View {
        if let playing {
            TodayDressingFrameView(items: playing.sequence.dressing(frame: playing.frame, in: input))
        } else if let variant = CostumeVariant(themeID: theme.id) {
            TodayDressingView(variant: variant, input: input)
        }
    }
}

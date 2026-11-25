import CycleTheme
import SwiftUI

// The one player for every costume's start-up animation (docs/costume-launch/
// README.md, sections 3 and 4; implementation plan, phase 4).
//
// It is part of Today's stage (`todayDressing(isShown:)`), which sits over
// Today and the floating tab bar and reads their anchors once, so the scene
// and the dressing share one coordinate space and the right order: Today,
// then the dressing, then the scene.
// - Today stays laid out from the first frame, so its hero and tab bar are
//   measured at once. Until `todayAppearFrame` it is invisible, and until
//   `interactiveFrame` it takes no taps and is hidden from VoiceOver.
// - Before the interactive frame, a tap anywhere skips to the end. From it,
//   taps reach Today and also finish the animation.
// - A `TimelineView` ticks the clock; only the views that read the frame
//   redraw, at most 12 times a second.
// - The player lives inside the lock gate's unlocked content (TrackerRootView),
//   and the once-per-launch flag lives above it, on `AppComposition`.

/// Hides and disables Today until the playing sequence lets it show and take
/// taps; afterwards a tap on Today also finishes the animation.
struct StartUpTodayGate: ViewModifier {
    let playback: StartUpPlayback?

    func body(content: Content) -> some View {
        let playing = playback.map { !$0.isFinished } ?? false
        let visible = !playing || playback?.todayVisible == true
        let interactive = !playing || playback?.todayInteractive == true
        content
            .opacity(visible ? 1 : 0)
            .allowsHitTesting(interactive)
            .accessibilityHidden(!interactive)
            .simultaneousGesture(TapGesture().onEnded { playback?.finish() },
                                 including: playing && interactive ? .all : .subviews)
    }
}

/// The scene over Today while a sequence plays: its drawing, a tap catcher
/// before the interactive frame, and the clock.
struct StartUpSceneView: View {
    let playback: StartUpPlayback
    let anchors: TodayDressingInput

    var body: some View {
        ZStack {
            Canvas { context, size in
                playback.sequence.drawScene(frame: playback.frame, context: &context, size: size, anchors: anchors)
            }
            .allowsHitTesting(false)
            if playback.state.sceneCatchesTaps {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { playback.finish() }
            }
            if playback.frozenFrame == nil {
                StartUpTicker(playback: playback)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Advances the playback from wall-clock time. While the scene is shielded
/// (inactive, as during a Face ID unlock) it waits, so the clock starts with
/// the first drawing anyone can see; once started, the wall clock runs.
private struct StartUpTicker: View {
    let playback: StartUpPlayback
    @Environment(\.sheetShielded) private var shielded

    var body: some View {
        let waiting = shielded && playback.clock == nil
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: playback.isFinished || waiting)) { context in
            Color.clear
                .allowsHitTesting(false)
                .onChange(of: context.date, initial: true) { _, date in
                    if !(shielded && playback.clock == nil) { playback.advance(to: date) }
                }
        }
    }
}

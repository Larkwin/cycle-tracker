import CycleTheme
import Foundation
import Observation

/// One run of a costume's start-up animation (docs/costume-launch/README.md,
/// section 3): which drawing shows, where Today stands, how the hero looks,
/// and which cues are due. `StartUpPlayer` advances it from wall-clock time;
/// Today, its hero and its dressing read it.
///
/// Each value changes only when it really changes, so a view that reads one
/// redraws at most 12 times a second, and Today itself only when it is shown
/// or becomes usable.
@MainActor
@Observable
final class StartUpPlayback {
    let sequence: any StartUpSequence
    /// Starts at the first drawing actually shown (`advance`), so an unlock
    /// that leaves the scene under the shield for a moment (Face ID) doesn't
    /// play the opening unseen.
    @ObservationIgnored private(set) var clock: StartUpClock?
    /// The drawing held for screenshots (DEBUG `-StartUpFrame`): the clock
    /// does not run and it never finishes by itself.
    let frozenFrame: Int?

    private(set) var frame: Int
    private(set) var isFinished = false
    /// Today shows under the scene.
    private(set) var todayVisible: Bool
    /// Today takes taps and VoiceOver.
    private(set) var todayInteractive: Bool
    /// The hero's look for the handover; nil once settled.
    private(set) var heroOverride: HeroOverride?

    /// Called with the cues of each frame crossed, in order, and the frame
    /// reached. Set before the first frame shows (`StartUpCuePlayer`).
    @ObservationIgnored var onCues: ([StartUpCue], Int) -> Void = { _, _ in }
    /// Called once when it is skipped (a tap, Reduce Motion or VoiceOver
    /// turning on, the app leaving the foreground), not at its natural end:
    /// sounds stop on a skip and ring out at the end.
    @ObservationIgnored var onSkip: () -> Void = {}
    /// The sequence's cues, read once.
    @ObservationIgnored private let cues: [StartUpCue]
    /// The furthest frame whose cues have fired. It never goes back, so a
    /// wall clock stepping backwards replays no cue.
    @ObservationIgnored private var lastCueFrame: Int?

    /// - Parameter start: when frame 0 showed; nil starts the clock at the
    ///   first `advance`.
    init(_ startUp: StartUp, start: Date? = nil, frozenFrame: Int? = nil) {
        sequence = startUp.sequence
        cues = startUp.sequence.cues
        clock = start.map { StartUpClock(start: $0, lastFrame: startUp.sequence.lastFrame) }
        self.frozenFrame = frozenFrame.map { min(max($0, 0), startUp.sequence.lastFrame) }
        let first = self.frozenFrame ?? 0
        frame = first
        let state = startUp.sequence.state(at: first)
        todayVisible = state.todayVisible
        todayInteractive = state.todayInteractive
        heroOverride = Self.settledOrNil(startUp.sequence.hero(frame: first))
    }

    /// Where Today stands now.
    var state: StartUpFrameState { sequence.state(at: frame) }

    /// Moves to the drawing for `date`, firing the cues of every frame crossed
    /// since the last one, and finishes once the last drawing has shown.
    func advance(to date: Date) {
        guard !isFinished, frozenFrame == nil else { return }
        let clock = self.clock ?? StartUpClock(start: date, lastFrame: sequence.lastFrame)
        self.clock = clock
        if clock.isFinished(at: date) {
            show(sequence.lastFrame)
            end()
            return
        }
        show(clock.frame(at: date))
    }

    /// Skips to the end at once: Today in its final state, usable, no
    /// further cues, and every sound stopped (`onSkip`). A tap, Reduce
    /// Motion or VoiceOver turning on, and leaving the foreground end here.
    func finish() {
        guard !isFinished else { return }
        end()
        onSkip()
    }

    /// The end, skipped or reached: Today in its final state and usable.
    private func end() {
        guard !isFinished else { return }
        isFinished = true
        if frame != sequence.lastFrame { frame = sequence.lastFrame }
        if !todayVisible { todayVisible = true }
        if !todayInteractive { todayInteractive = true }
        if heroOverride != nil { heroOverride = nil }
    }

    /// The app left the foreground mid-play: it ends here, so coming back
    /// shows Today at once and never fires the remaining cues in a burst.
    func sceneEnteredBackground() {
        finish()
    }

    private func show(_ next: Int) {
        let due = lastCueFrame.map { next > $0 } ?? true
        let cues = due ? StartUpCue.due(self.cues, after: lastCueFrame, through: next) : []
        if due { lastCueFrame = next }
        if next != frame { frame = next }
        let state = sequence.state(at: next)
        if state.todayVisible != todayVisible { todayVisible = state.todayVisible }
        if state.todayInteractive != todayInteractive { todayInteractive = state.todayInteractive }
        let hero = Self.settledOrNil(sequence.hero(frame: next))
        if hero != heroOverride { heroOverride = hero }
        if !cues.isEmpty { onCues(cues, next) }
    }

    private static func settledOrNil(_ hero: HeroOverride?) -> HeroOverride? {
        hero.flatMap { $0.isSettled ? nil : $0 }
    }
}

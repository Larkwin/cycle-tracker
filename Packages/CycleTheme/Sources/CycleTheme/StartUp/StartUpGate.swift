/// Whether a costume's start-up animation plays (docs/costume-launch/
/// README.md, section 3, "When it plays"; Req 11.10).
public enum StartUpGate {
    public struct Conditions: Sendable {
        /// The theme Today will show.
        public var theme: Theme
        /// Its start-up animation: `theme.startUp`, or a debug stand-in.
        public var startUp: StartUp?
        /// Not onboarding, not viewer-only mode.
        public var isTrackerMode: Bool
        /// The app opens on Today, with nothing (an invite, a debug screen)
        /// over it.
        public var destinationIsToday: Bool
        public var isUnlocked: Bool
        /// The once-per-cold-launch flag was still unconsumed.
        public var isFirstTimeThisLaunch: Bool
        /// "Play start-up" in Settings asked for it, after the launch took
        /// its flag.
        public var isReplay: Bool
        public var reduceMotion: Bool
        public var voiceOver: Bool

        public init(theme: Theme, startUp: StartUp?, isTrackerMode: Bool, destinationIsToday: Bool,
                    isUnlocked: Bool, isFirstTimeThisLaunch: Bool, isReplay: Bool = false,
                    reduceMotion: Bool, voiceOver: Bool) {
            self.theme = theme
            self.startUp = startUp
            self.isTrackerMode = isTrackerMode
            self.destinationIsToday = destinationIsToday
            self.isUnlocked = isUnlocked
            self.isFirstTimeThisLaunch = isFirstTimeThisLaunch
            self.isReplay = isReplay
            self.reduceMotion = reduceMotion
            self.voiceOver = voiceOver
        }
    }

    /// True when every condition holds: a costume theme with an animation, in
    /// tracker mode, opening on Today, unlocked, the first time this launch or
    /// a replay from Settings, with Reduce Motion and VoiceOver off. With
    /// Reduce Motion none plays and Today shows the finished dressing; with
    /// VoiceOver focus lands on Today at once.
    public static func shouldPlay(_ conditions: Conditions) -> Bool {
        conditions.theme.isCostume && conditions.startUp != nil && conditions.isTrackerMode
            && conditions.destinationIsToday && conditions.isUnlocked
            && (conditions.isFirstTimeThisLaunch || conditions.isReplay)
            && !conditions.reduceMotion && !conditions.voiceOver
    }
}

/// What the tracker root needs from the app root to decide whether this
/// launch's start-up animation plays: the once-per-launch flag, which lives on
/// `AppComposition` above the lock, and whether anything (an invite) shows
/// over Today.
struct StartUpLaunch {
    /// `AppComposition.consumeStartUp()`: true the first time only.
    var consume: () -> Bool
    /// Nothing shows over Today: no recipient's invite.
    var nothingOverToday: Bool

    /// For previews and tests: never the first time.
    static var none: StartUpLaunch { StartUpLaunch(consume: { false }, nothingOverToday: true) }
}

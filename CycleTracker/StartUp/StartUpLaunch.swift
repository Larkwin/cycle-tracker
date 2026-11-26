/// What the tracker root needs from the app root to decide whether this
/// launch's start-up animation plays: the once-per-launch flag, which lives on
/// `AppComposition` above the lock, whether anything (an invite) shows over
/// Today, and the "Play start-up" request from Settings.
struct StartUpLaunch {
    /// `AppComposition.consumeStartUp()`: true the first time only.
    var consume: () -> Bool
    /// Nothing shows over Today: no recipient's invite.
    var nothingOverToday: Bool
    /// `AppComposition.requestStartUpReplay()`.
    var requestReplay: () -> Void = {}
    /// `AppComposition.takeStartUpReplay()`: true once per request.
    var takeReplay: () -> Bool = { false }

    /// For previews and tests: never the first time.
    static var none: StartUpLaunch { StartUpLaunch(consume: { false }, nothingOverToday: true) }
}

// The one-time offer to pause predictions (design.md, "CycleCore (pure)";
// Req 7.7, 7.8; Property 18).
//
// How the app uses it:
//
// 1. Work out the days without a bleed with `PauseOfferPolicy.daysSinceBleed`,
//    which counts from the later of the last bleed day and the day onboarding
//    finished. Counting from onboarding means a new user with no bleed, or
//    with only an old onboarding answer, gets 90 days before being asked.
// 2. Call `next` with the stored `OfferState` and whether a pause span is open
//    (`pauses.contains(where: \.isOpen)`; not the prediction, which says
//    `.noUserBleedYet` rather than `.paused` before the first user bleed).
// 3. Store the returned state before or as the offer is presented. Presenting
//    consumes it, so accepting, dismissing, ignoring or the app being closed
//    all leave it consumed, and the offer never repeats (Req 7.8).
//
// While paused, `next` leaves the state as it is: the offer was not shown, so
// it is still available if the user resumes and the gap is still 90 days or
// more.

/// Whether the pause offer can still be shown. Stored in settings as
/// `offer_state`.
public enum OfferState: String, CaseIterable, Codable, Hashable, Sendable {
    /// The offer has not been presented yet.
    case neverShown
    /// The offer has been presented. It is never shown again (Req 7.7, 7.8).
    case consumed
}

/// Decides when to show the offer to pause predictions (Req 7.7, 7.8).
public enum PauseOfferPolicy {
    /// The offer is shown once this many days have passed with no bleed (Req 7.7).
    public static let offerAfterDays = 90

    /// Whether to show the offer now, and the state to store.
    ///
    /// Shows it only when it has never been shown, predictions are not paused
    /// and `daysSinceBleed` is at least `offerAfterDays`. Showing it returns
    /// `.consumed`; every other case returns `state` unchanged.
    public static func next(state: OfferState, daysSinceBleed: Int, paused: Bool) -> (show: Bool, state: OfferState) {
        guard state == .neverShown, !paused, daysSinceBleed >= offerAfterDays else {
            return (false, state)
        }
        return (true, .consumed)
    }

    /// Days from the later of the last bleed day and `onboardingCompleted` to
    /// `today`, and 0 when that day is after today.
    ///
    /// - Parameters:
    ///   - cycles: derived history, newest first (`CycleState.cycles`). The
    ///     last bleed day is the end of the newest cycle's bleed. Onboarding
    ///     answers count, but they are never after `onboardingCompleted`.
    ///   - onboardingCompleted: the local day onboarding finished.
    ///   - today: the user's current local day.
    ///
    /// A bleed logged after `today`, which only happens when the clock has
    /// moved backwards, gives 0, so a wrong clock never uses up the offer.
    public static func daysSinceBleed(cycles: [Cycle], onboardingCompleted: LocalDay, today: LocalDay) -> Int {
        let lastBleedDay = cycles.first.map { $0.start + $0.bleedLength - 1 }
        let countFrom = max(lastBleedDay ?? onboardingCompleted, onboardingCompleted)
        return max(0, today - countFrom)
    }
}

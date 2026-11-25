// Share categories (Req 8.5, 8.6; design.md, "CycleCore (pure)", category mapping).

/// One of the seven kinds of data an owner can share. Each is switched on or
/// off per person, and every one starts off for a new person (Req 8.6).
///
/// The raw values are the names used in `fixtures/transitions/`, which the
/// Sharing Service tests also read, so they must not change. The cases are
/// declared in the fixtures' canonical order, so `allCases` follows it.
public enum ShareCategory: String, Codable, CaseIterable, Hashable, Sendable {
    /// Current cycle day, phase and the predicted range.
    case cycleAndPrediction
    /// Bleed days and flow levels.
    case bleedDays
    /// Mood, energy, sleep and physical activity.
    case moodAndEnergy
    /// Pain, symptoms, discharge, and digestion and stool.
    case painAndSymptoms
    /// The sexual activity and sex drive trackers.
    case sexualActivityAndSexDrive
    /// Medication and hormone items taken.
    case medicationAndHormones
    /// Only notes the owner marked as shareable (Req 8.7).
    case notes
    // The pregnancy test tracker belongs to no category (Req 7.5, 8.5).
}

// Lexicon: the user's word for a period, and how built-in copy is filled in
// (design.md, "CycleCore (pure)"; Req 1.8, 1.9, 1.11, 7.2).
//
// Placeholder rules for every template in `Copy`:
//
// - `{bleed}` is the chosen word exactly as `Lexicon.word` gives it.
// - `{Bleed}` is the same word with its first character uppercased and the rest
//   unchanged ("aunt Flo" -> "Aunt Flo", "IUD" stays "IUD"). Use it at the start of a
//   sentence or a label.
// - The copy never inflects the word: no plural ("{bleed}s"), no possessive
//   ("{bleed}'s"), and no "a" or "an" in front of it, because the right form depends
//   on a word we don't know. Rephrase instead: "your {bleed}", "one {bleed}",
//   "{Bleed} days". CopyLintTests enforce this.
// - Every other placeholder, such as `{label}` or `{min}`, is a `CopyArgument` filled
//   from the `values` passed to `render`. A placeholder with no value is left as
//   written, so a missing value is visible rather than silently blank.
// - Templates are scanned once. Text inserted for a placeholder (the user's word, a
//   label, a name) is never scanned again, so a label typed as "{bleed}" stays as typed.
//
// Viewers see the owner's word: build the Lexicon from the owner's `periodWord`.
// Default reminder text does not use the word at all (Req 10.3); that lives in
// `discreetReminderText`, not here.

/// The user's chosen word for a period.
public struct Lexicon: Equatable, Hashable, Sendable {
    /// The word used until the user chooses one (Req 1.9).
    public static let defaultWord = "bleed"

    /// The placeholder for the word as chosen.
    public static let placeholder = "{bleed}"

    /// The placeholder for the word with its first character uppercased.
    public static let capitalizedPlaceholder = "{Bleed}"

    /// Words the app's fixed labels already use, in normalised form (lowercase, single
    /// spaces). A typed word that matches one of these is refused (Req 1.11).
    ///
    /// Each entry names a fixed label in the copy catalogue: the core term "cycle" and
    /// "cycle day", "day" and "days" (cycle day, "{Bleed} days"), the tab and screen
    /// names, and the built-in tracker names. Choosing one of them would make labels
    /// such as "Cycle day 11", "{Bleed} flow" or "{Bleed} days" ambiguous.
    /// "period" and "bleed" are offered choices, so they are not reserved.
    /// CopyLintTests check that every entry still appears in the catalogue.
    public static let reservedWords: Set<String> = [
        // Core terms
        "cycle", "cycles", "cycle day", "day", "days", "prediction", "predictions",
        // Tabs and screens
        "today", "calendar", "insights", "circle", "settings",
        // Built-in trackers
        "flow", "pain", "mood", "energy", "sleep", "discharge",
        "sex drive", "sexual activity", "medication", "hormones", "notes", "note",
        // Added at step 25e
        "symptoms", "physical activity", "digestion", "digestion and stool", "pregnancy test",
        // "Pregnancy" alone would put the word all over the app (Req 7.5).
        "pregnancy",
    ]

    /// The word as stored in settings. `nil` means the user skipped the choice.
    public var periodWord: String?

    public init(periodWord: String? = nil) {
        self.periodWord = periodWord
    }

    /// The word the copy uses: `periodWord` with surrounding whitespace removed.
    /// Falls back to "bleed" when no word is set, when it is only whitespace, or when it
    /// is a reserved word (for example a word received from another device).
    public var word: String {
        guard let periodWord else { return Self.defaultWord }
        let trimmed = String(trimmingWhitespace(periodWord))
        if trimmed.isEmpty || isReserved(trimmed) { return Self.defaultWord }
        return trimmed
    }

    /// `word` with its first character uppercased, for `{Bleed}`.
    public var capitalizedWord: String {
        let word = self.word
        guard let first = word.first else { return word }
        return String(first).uppercased() + word.dropFirst()
    }
}

/// True when `word` is a word the app's fixed labels already use, such as "cycle",
/// in any letter case (Req 1.11).
///
/// The comparison ignores letter case, leading and trailing whitespace, and repeated
/// inner spaces ("  Sex   DRIVE " matches "sex drive"). It matches the whole entry, so
/// a phrase that only contains a reserved word, such as "my cycle", is accepted.
///
/// The singular or plural of a reserved word counts too: "symptom" for
/// "symptoms", "moods" for "mood" (Diya's retest, 25 November).
public func isReserved(_ word: String) -> Bool {
    let normalised = word.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    if Lexicon.reservedWords.contains(normalised) { return true }
    if Lexicon.reservedWords.contains(normalised + "s") { return true }
    if normalised.hasSuffix("s"), Lexicon.reservedWords.contains(String(normalised.dropLast())) { return true }
    return false
}

/// Values for the placeholders in `Copy` templates other than `{bleed}` and `{Bleed}`.
/// The caller formats each value (numbers, dates, day counts) before passing it in.
public enum CopyArgument: String, CaseIterable, Sendable {
    /// The word the user typed, echoed in the reserved-word explanation.
    case typed
    /// Onboarding step number and step count.
    case step, total
    /// A formatted date, or a formatted date range such as "27–29 Nov".
    case date, dates
    /// A formatted range of whole days, such as "16–18".
    case range
    /// A cycle day number.
    case day
    /// A count, such as cycles still needed or categories switched on.
    case count
    /// A cycle length in days: from onboarding, or the one length every
    /// recent cycle had.
    case length
    /// The shortest and longest recent cycle lengths in days.
    case min, max
    /// The two cycle lengths behind an early, irregular estimate.
    case first, second
    /// A formatted average, including its unit ("28 days").
    case average
    /// The user's label for a person in their Circle.
    case label
    /// A display name: the name a Viewer chose, or an owner's name on a Viewer card.
    case name
    /// A formatted list of names, such as "Alex and Jo".
    case names
    /// An owner's pronouns as they typed them.
    case pronouns
    /// A formatted relative time, such as "2 hours ago".
    case time
    /// Formatted day counts for a history row ("26 days", "5 days").
    case cycleLength, bleedLength
}

/// Fills `copy` with the user's word and any `values` (Req 1.8, 1.9, 7.2).
///
/// `{bleed}` and `{Bleed}` always come from `lexicon`. Other placeholders come from
/// `values`; one without a value is left as written.
public func render(_ copy: Copy, lexicon: Lexicon, values: [CopyArgument: String] = [:]) -> String {
    let word = lexicon.word
    let capitalized = lexicon.capitalizedWord
    return expandPlaceholders(in: copy.template) { name in
        switch name {
        case "bleed": return word
        case "Bleed": return capitalized
        default: return CopyArgument(rawValue: String(name)).flatMap { values[$0] }
        }
    }
}

// MARK: - Template scanning

/// Walks `template` once. For each `{name}` token whose name is one or more ASCII
/// letters or digits, asks `replacement` for the text to insert; `nil` keeps the token.
/// Inserted text is never scanned again.
func expandPlaceholders(in template: String, _ replacement: (Substring) -> String?) -> String {
    var output = ""
    var cursor = template.startIndex
    while let open = template[cursor...].firstIndex(of: "{") {
        output += template[cursor..<open]
        let nameStart = template.index(after: open)
        if let close = template[nameStart...].firstIndex(of: "}") {
            let name = template[nameStart..<close]
            if !name.isEmpty, name.allSatisfy(isPlaceholderCharacter), let value = replacement(name) {
                output += value
                cursor = template.index(after: close)
                continue
            }
        }
        output += "{"
        cursor = nameStart
    }
    output += template[cursor...]
    return output
}

/// The names of every placeholder token in `template`, without braces.
func placeholderNames(in template: String) -> Set<String> {
    var names: Set<String> = []
    _ = expandPlaceholders(in: template) { name in
        names.insert(String(name))
        return nil
    }
    return names
}

private func isPlaceholderCharacter(_ character: Character) -> Bool {
    character.isASCII && (character.isLetter || character.isNumber)
}

private func trimmingWhitespace(_ text: String) -> Substring {
    guard let first = text.firstIndex(where: { !$0.isWhitespace }),
          let last = text.lastIndex(where: { !$0.isWhitespace }) else { return "" }
    return text[first...last]
}

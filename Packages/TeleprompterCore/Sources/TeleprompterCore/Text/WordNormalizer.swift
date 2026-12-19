import Foundation

/// Normalises words so that a word in the script and the same word as
/// returned by speech recognition compare equal.
///
/// The normaliser lowercases, removes diacritics and punctuation, folds
/// apostrophes ("don't" → "dont") and maps a small set of number words to
/// digits because recognisers are inconsistent about writing "five" or "5".
public enum WordNormalizer {

    /// Returns the normalised form of `word`, or an empty string when the
    /// word contains no letters or digits.
    public static func normalize(_ word: String) -> String {
        let folded = word.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        var result = String.UnicodeScalarView()
        for scalar in folded.lowercased().unicodeScalars where isWordScalar(scalar) {
            result.append(scalar)
        }
        let normalized = String(result)
        return numberWords[normalized] ?? normalized
    }

    /// Letters and digits survive normalisation; everything else is dropped.
    static func isWordScalar(_ scalar: Unicode.Scalar) -> Bool {
        let properties = scalar.properties
        if properties.isAlphabetic { return true }
        switch properties.numericType {
        case .some: return true
        case .none: return false
        }
    }

    /// Spelled-out numbers that recognisers frequently render as digits
    /// (and vice versa). Both sides are normalised, so mapping one way is
    /// enough.
    static let numberWords: [String: String] = [
        "zero": "0", "one": "1", "two": "2", "three": "3", "four": "4",
        "five": "5", "six": "6", "seven": "7", "eight": "8", "nine": "9",
        "ten": "10", "eleven": "11", "twelve": "12", "thirteen": "13",
        "fourteen": "14", "fifteen": "15", "sixteen": "16", "seventeen": "17",
        "eighteen": "18", "nineteen": "19", "twenty": "20", "thirty": "30",
        "forty": "40", "fifty": "50", "sixty": "60", "seventy": "70",
        "eighty": "80", "ninety": "90", "hundred": "100",
        "first": "1st", "second": "2nd", "third": "3rd",
    ]
}

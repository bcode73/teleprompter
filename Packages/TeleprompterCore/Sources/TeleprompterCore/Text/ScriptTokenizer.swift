import Foundation

/// A word in a script together with its location in the original text.
public struct ScriptToken: Equatable, Sendable {
    /// The normalised form used for matching (see `WordNormalizer`).
    public let normalized: String
    /// Location of the word in the original text, in UTF-16 code units,
    /// so it can be converted directly to an `NSRange` for TextKit.
    public let utf16Range: Range<Int>

    public init(normalized: String, utf16Range: Range<Int>) {
        self.normalized = normalized
        self.utf16Range = utf16Range
    }
}

/// Splits script text into words.
///
/// The tokenizer is deliberately self-contained (no ICU word breaking) so it
/// behaves identically on every platform and is fast for very long scripts.
///
/// Rules:
/// * A word is a run of letters and digits. Apostrophes inside a word
///   ("don't") and separators between digits ("1,000", "3.5") are kept.
/// * Hyphens, slashes and other punctuation separate words, because speech
///   recognisers return "well known" for "well-known".
/// * Han, Hiragana and Katakana characters are written without spaces, so
///   each of those characters is treated as its own word.
public enum ScriptTokenizer {

    public static func tokenize(_ text: String) -> [ScriptToken] {
        var tokens: [ScriptToken] = []
        tokens.reserveCapacity(text.utf16.count / 5)

        var currentStart: Int?
        var currentRaw = ""
        var offset = 0
        // A pending separator ("'" or "," or ".") that is only part of the
        // word if another word character follows it.
        var pendingSeparator: (character: Character, width: Int)?

        func flush(endingAt end: Int) {
            if let start = currentStart {
                let normalized = WordNormalizer.normalize(currentRaw)
                if !normalized.isEmpty {
                    tokens.append(ScriptToken(normalized: normalized, utf16Range: start..<end))
                }
            }
            currentStart = nil
            currentRaw = ""
            pendingSeparator = nil
        }

        for character in text {
            let width = character.utf16.count
            defer { offset += width }

            if isIdeographic(character) {
                // Close the pending word, if any, at its last word character.
                if let pending = pendingSeparator {
                    flush(endingAt: offset - pending.width)
                } else {
                    flush(endingAt: offset)
                }
                let normalized = WordNormalizer.normalize(String(character))
                if !normalized.isEmpty {
                    tokens.append(ScriptToken(normalized: normalized, utf16Range: offset..<(offset + width)))
                }
                continue
            }

            if isWordCharacter(character) {
                if let pending = pendingSeparator {
                    // The separator sits between two word characters: keep it.
                    let lastWasDigit = currentRaw.last?.isNumber ?? false
                    let joinsDigits = pending.character == "," || pending.character == "."
                    if !joinsDigits || (lastWasDigit && character.isNumber) {
                        currentRaw.append(pending.character)
                        pendingSeparator = nil
                    } else {
                        flush(endingAt: offset - pending.width)
                    }
                }
                if currentStart == nil { currentStart = offset }
                currentRaw.append(character)
                continue
            }

            if currentStart != nil, pendingSeparator == nil, isInnerSeparator(character) {
                pendingSeparator = (character, width)
                continue
            }

            if let pending = pendingSeparator {
                flush(endingAt: offset - pending.width)
            } else {
                flush(endingAt: offset)
            }
        }

        if let pending = pendingSeparator {
            flush(endingAt: offset - pending.width)
        } else {
            flush(endingAt: offset)
        }
        return tokens
    }

    static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character.unicodeScalars.contains { scalar in
            // Combining marks attached to a letter (e.g. decomposed accents).
            scalar.properties.generalCategory == .nonspacingMark
        }
    }

    static func isInnerSeparator(_ character: Character) -> Bool {
        switch character {
        case "'", "\u{2019}", "\u{02BC}", ",", ".":
            return true
        default:
            return false
        }
    }

    static func isIdeographic(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        switch scalar.value {
        case 0x3040...0x309F, // Hiragana
             0x30A0...0x30FF, // Katakana
             0x3400...0x4DBF, // CJK Unified Ideographs Extension A
             0x4E00...0x9FFF, // CJK Unified Ideographs
             0xF900...0xFAFF, // CJK Compatibility Ideographs
             0x20000...0x2FA1F: // Supplementary ideographs
            return true
        default:
            return false
        }
    }
}

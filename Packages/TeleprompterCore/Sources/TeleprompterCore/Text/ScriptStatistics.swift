import Foundation

/// Word count and speaking-time estimate for a script.
public struct ScriptStatistics: Equatable, Sendable {
    /// The speaking rate used for estimates when none is given. Conversational
    /// presenting is typically 130–160 words per minute.
    public static let defaultWordsPerMinute: Double = 140

    public let wordCount: Int
    public let characterCount: Int

    public init(wordCount: Int, characterCount: Int) {
        self.wordCount = wordCount
        self.characterCount = characterCount
    }

    public init(text: String) {
        self.init(wordCount: ScriptStatistics.countWords(in: text), characterCount: text.count)
    }

    /// Estimated speaking time in seconds at the given rate.
    public func estimatedDuration(wordsPerMinute: Double = ScriptStatistics.defaultWordsPerMinute) -> TimeInterval {
        ScriptStatistics.estimatedDuration(wordCount: wordCount, wordsPerMinute: wordsPerMinute)
    }

    public static func estimatedDuration(wordCount: Int, wordsPerMinute: Double) -> TimeInterval {
        guard wordCount > 0, wordsPerMinute > 0 else { return 0 }
        return Double(wordCount) / wordsPerMinute * 60
    }

    /// Counts words using the same rules as `ScriptTokenizer`, without
    /// allocating tokens. Fast enough to run on every keystroke of a long script.
    public static func countWords(in text: String) -> Int {
        var count = 0
        var inWord = false
        var pendingSeparator = false
        var lastWasDigit = false
        var pendingJoinsDigitsOnly = false

        for character in text {
            if ScriptTokenizer.isIdeographic(character) {
                count += 1
                inWord = false
                pendingSeparator = false
                continue
            }
            if ScriptTokenizer.isWordCharacter(character) {
                if inWord, pendingSeparator {
                    let keeps = !pendingJoinsDigitsOnly || (lastWasDigit && character.isNumber)
                    if !keeps { count += 1 }
                } else if !inWord {
                    count += 1
                }
                inWord = true
                pendingSeparator = false
                lastWasDigit = character.isNumber
                continue
            }
            if inWord, !pendingSeparator, ScriptTokenizer.isInnerSeparator(character) {
                pendingSeparator = true
                pendingJoinsDigitsOnly = character == "," || character == "."
                continue
            }
            inWord = false
            pendingSeparator = false
        }
        return count
    }
}

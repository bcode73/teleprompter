import Foundation

/// Fast lookups between character offsets and word indices of a tokenised
/// script. Used to map a manual scroll position back to a word for voice
/// follow, and a voice-follow word back to text for highlighting.
public struct TokenIndex: Sendable {
    public let tokens: [ScriptToken]

    public init(tokens: [ScriptToken]) {
        self.tokens = tokens
    }

    public init(text: String) {
        self.init(tokens: ScriptTokenizer.tokenize(text))
    }

    public var count: Int { tokens.count }
    public var isEmpty: Bool { tokens.isEmpty }

    /// Index of the first word that ends after `utf16Offset` (the word at or
    /// after the offset). Returns `count` when the offset is past the last word.
    public func wordIndex(atOrAfter utf16Offset: Int) -> Int {
        var low = 0
        var high = tokens.count
        while low < high {
            let mid = (low + high) / 2
            if tokens[mid].utf16Range.upperBound <= utf16Offset {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return low
    }

    /// UTF-16 offset where word `index` starts; the end of the text for `count`.
    public func utf16Start(ofWord index: Int, textLength: Int) -> Int {
        guard index < tokens.count else { return textLength }
        return tokens[max(0, index)].utf16Range.lowerBound
    }

    /// The UTF-16 range covering words `range` (e.g. the words already spoken).
    public func utf16Range(coveringWords range: Range<Int>) -> Range<Int>? {
        let lower = max(0, range.lowerBound)
        let upper = min(tokens.count, range.upperBound)
        guard lower < upper else { return nil }
        return tokens[lower].utf16Range.lowerBound..<tokens[upper - 1].utf16Range.upperBound
    }
}

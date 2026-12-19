import Foundation

/// Similarity between two normalised words, in 0...1.
///
/// Speech recognition makes predictable mistakes: homophones ("their" /
/// "there"), small spelling differences ("colour" / "color") and, in partial
/// results, words that are cut off ("presen" for "presentation"). The score
/// tolerates those without treating unrelated words as matches.
public enum WordSimilarity {

    /// Words at or above this score count as a (fuzzy) match.
    public static let matchThreshold = 0.75

    public static func score(spoken: String, script: String, spokenIsPartial: Bool = false) -> Double {
        if spoken == script { return 1 }
        if spoken.isEmpty || script.isEmpty { return 0 }
        if let group = homophoneGroup[spoken], group == homophoneGroup[script] { return 0.95 }

        // A partial result often ends with a truncated word.
        if spokenIsPartial, spoken.count >= 3, script.hasPrefix(spoken) { return 0.8 }

        let spokenCount = spoken.count
        let scriptCount = script.count
        let longest = max(spokenCount, scriptCount)
        // Very short words must match exactly: "a" vs "i" is not a near miss.
        if longest <= 3 { return 0 }
        // Lengths too different to ever pass the threshold.
        if Double(abs(spokenCount - scriptCount)) / Double(longest) > 1 - matchThreshold { return 0 }

        let distance = levenshtein(Array(spoken), Array(script))
        return max(0, 1 - Double(distance) / Double(longest))
    }

    static func levenshtein(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var previous = Array(0...b.count)
        var current = Array(repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
            }
            swap(&previous, &current)
        }
        return previous[b.count]
    }

    /// Common English homophones that recognisers substitute for each other.
    /// Values are group identifiers.
    static let homophoneGroup: [String: Int] = {
        let groups: [[String]] = [
            ["their", "there", "theyre"],
            ["to", "too", "2"],
            ["for", "4", "fore"],
            ["your", "youre"],
            ["its", "it"],
            ["whos", "whose"],
            ["know", "no"],
            ["right", "write"],
            ["here", "hear"],
            ["weather", "whether"],
            ["by", "buy", "bye"],
            ["ok", "okay"],
            ["one", "1", "won"],
            ["8", "ate"],
            ["new", "knew"],
            ["then", "than"],
            ["affect", "effect"],
            ["mr", "mister"],
            ["dr", "doctor"],
            ["percent", "%"],
        ]
        var map: [String: Int] = [:]
        for (index, group) in groups.enumerated() {
            for word in group { map[word] = index }
        }
        return map
    }()
}

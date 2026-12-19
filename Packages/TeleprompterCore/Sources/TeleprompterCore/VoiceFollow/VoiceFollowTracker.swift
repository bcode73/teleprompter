import Foundation

/// Follows a speaker through a script using speech-recognition transcripts.
///
/// The tracker keeps `position`: the number of script words that have been
/// spoken (equivalently, the index of the next word to read). Each time the
/// recogniser reports a new transcript, the last few spoken words are aligned
/// against a window of the script around the current position with a local
/// (Smith–Waterman style) alignment that tolerates misrecognised, skipped and
/// inserted words.
///
/// The tracker is conservative by design:
/// * Silence produces no new words, so the position simply holds.
/// * Small forward moves need little evidence; larger jumps need several
///   matching words, so a single misrecognised word cannot fling the script
///   ahead. Very common words ("the", "to", "you") count as half a match,
///   and a jump always needs at least two distinctive words, so off-script
///   talk cannot drag the script along on function words and one lucky match.
/// * Moving backwards (re-reading a sentence) needs strong evidence, and tiny
///   backwards revisions from the recogniser are ignored.
/// * The search window is bounded, and nearer candidates win ties, so
///   repeated phrases elsewhere in the script are not picked up.
public struct VoiceFollowTracker: Sendable {

    public struct Configuration: Sendable, Equatable {
        /// How many of the most recent spoken words are aligned.
        public var spokenWindow = 8
        /// How far behind the current position the search window starts.
        public var lookBehind = 12
        /// How far ahead of the current position the search window extends.
        public var lookAhead = 40

        public var exactMatchScore = 2.0
        public var fuzzyMatchScore = 1.2
        public var mismatchPenalty = -1.0
        public var gapPenalty = -0.8
        /// Score subtracted per word of forward distance from the current position.
        public var forwardDistancePenalty = 0.04
        /// Score subtracted per word of backward distance from the current position.
        public var backwardDistancePenalty = 0.2
        /// Penalty when the best alignment ignores the very last spoken word.
        public var unmatchedLastWordPenalty = 0.6

        public init() {}

        /// Minimum number of matched words needed to move forward by `distance` words.
        func requiredMatches(forForwardDistance distance: Int) -> Int {
            switch distance {
            case ...3: return 1
            case ...10: return 2
            case ...24: return 3
            default: return 4
            }
        }

        /// How much a matched common word ("the", "to", "you") counts
        /// towards the evidence for a jump, relative to a distinctive word.
        public var commonWordWeight = 0.5
        /// Forward moves longer than this need weighted evidence including
        /// `requiredDistinctiveMatches` distinctive (non-common) words.
        let maximumStepDistance = 3
        let requiredDistinctiveMatches = 2

        /// Minimum number of matched words needed to move backward.
        let requiredBackwardMatches = 3
        /// Backward moves smaller than this are treated as recogniser noise.
        let minimumBackwardDistance = 3
    }

    public let words: [String]
    public let configuration: Configuration
    /// How much each script word counts as evidence when matched.
    let weights: [Double]
    public private(set) var position: Int = 0

    /// - Parameter words: The script's normalised words, in reading order.
    public init(words: [String], configuration: Configuration = Configuration()) {
        self.words = words
        self.configuration = configuration
        self.weights = words.map { CommonWords.contains($0) ? configuration.commonWordWeight : 1 }
    }

    public init(tokens: [ScriptToken], configuration: Configuration = Configuration()) {
        self.init(words: tokens.map(\.normalized), configuration: configuration)
    }

    public var isAtEnd: Bool { position >= words.count }

    /// Moves the tracker, e.g. after the user scrolled manually or restarted.
    public mutating func reset(to position: Int = 0) {
        self.position = min(max(0, position), words.count)
    }

    /// Feeds the latest transcript of the current recognition request.
    ///
    /// - Parameters:
    ///   - transcript: Raw (un-normalised) spoken words, oldest first.
    ///   - isFinal: Whether the recogniser has finalised the transcript. When
    ///     false, the last word may be truncated.
    /// - Returns: The new position if it changed.
    @discardableResult
    public mutating func ingest(transcript: [String], isFinal: Bool = false) -> Int? {
        let spoken = transcript.lazy.map(WordNormalizer.normalize).filter { !$0.isEmpty }
        let tail = Array(spoken.suffix(configuration.spokenWindow))
        guard !tail.isEmpty, !words.isEmpty else { return nil }

        guard let candidate = bestAlignment(for: tail, lastWordIsPartial: !isFinal) else { return nil }
        let distance = candidate.position - position
        if distance == 0 { return nil }

        if distance > 0 {
            // Only words matched at or beyond the current position are
            // evidence for moving forward; words already read do not count.
            guard candidate.newMatches >= 1 else { return nil }
            if distance > configuration.maximumStepDistance {
                let required = Double(configuration.requiredMatches(forForwardDistance: distance))
                guard candidate.newEvidence >= required - 0.0001,
                      candidate.newDistinctiveMatches >= configuration.requiredDistinctiveMatches else { return nil }
            }
        } else {
            guard -distance >= configuration.minimumBackwardDistance,
                  candidate.endsOnLastSpokenWord,
                  candidate.matches >= configuration.requiredBackwardMatches,
                  candidate.evidence >= Double(configuration.requiredBackwardMatches) - 0.0001 else { return nil }
        }
        position = candidate.position
        return position
    }

    // MARK: - Alignment

    struct Candidate: Equatable {
        /// Script position after the last aligned word.
        let position: Int
        /// Number of spoken words matched (exactly or fuzzily) in the alignment.
        let matches: Int
        /// Matches against script words at or after the current position.
        let newMatches: Int
        /// `matches`, with common words weighted down.
        let evidence: Double
        /// `newMatches`, with common words weighted down.
        let newEvidence: Double
        /// New matches against words that are not common words.
        let newDistinctiveMatches: Int
        let score: Double
        /// False when the alignment ignored the most recent spoken word.
        let endsOnLastSpokenWord: Bool
    }

    func bestAlignment(for tail: [String], lastWordIsPartial: Bool) -> Candidate? {
        let lower = max(0, position - configuration.lookBehind)
        let upper = min(words.count, position + configuration.lookAhead)
        guard lower < upper else { return nil }
        let window = words[lower..<upper]
        let rows = tail.count + 1
        let columns = window.count + 1

        // score[i][j]: best local alignment ending at tail[i-1] / window[j-1].
        var score = Array(repeating: Array(repeating: 0.0, count: columns), count: rows)
        var matches = Array(repeating: Array(repeating: 0, count: columns), count: rows)
        var newMatches = Array(repeating: Array(repeating: 0, count: columns), count: rows)
        var evidence = Array(repeating: Array(repeating: 0.0, count: columns), count: rows)
        var newEvidence = Array(repeating: Array(repeating: 0.0, count: columns), count: rows)
        var newDistinctive = Array(repeating: Array(repeating: 0, count: columns), count: rows)

        for i in 1..<rows {
            let spokenWord = tail[i - 1]
            let isLastWord = i == rows - 1
            for j in 1..<columns {
                let scriptWord = window[lower + j - 1]
                let weight = weights[lower + j - 1]
                let isNewWord = lower + j - 1 >= position
                let similarity = WordSimilarity.score(
                    spoken: spokenWord,
                    script: scriptWord,
                    spokenIsPartial: isLastWord && lastWordIsPartial
                )
                let isMatch = similarity >= WordSimilarity.matchThreshold
                let substitution: Double
                if similarity == 1 {
                    substitution = configuration.exactMatchScore
                } else if isMatch {
                    substitution = configuration.fuzzyMatchScore
                } else {
                    substitution = configuration.mismatchPenalty
                }

                var best = 0.0
                var bestMatches = 0
                var bestNewMatches = 0
                var bestEvidence = 0.0
                var bestNewEvidence = 0.0
                var bestNewDistinctive = 0
                let diagonal = score[i - 1][j - 1] + substitution
                if diagonal > best {
                    let counts = isMatch
                    let countsAsNew = isMatch && isNewWord
                    best = diagonal
                    bestMatches = matches[i - 1][j - 1] + (counts ? 1 : 0)
                    bestNewMatches = newMatches[i - 1][j - 1] + (countsAsNew ? 1 : 0)
                    bestEvidence = evidence[i - 1][j - 1] + (counts ? weight : 0)
                    bestNewEvidence = newEvidence[i - 1][j - 1] + (countsAsNew ? weight : 0)
                    bestNewDistinctive = newDistinctive[i - 1][j - 1] + (countsAsNew && weight >= 1 ? 1 : 0)
                }
                let skipSpoken = score[i - 1][j] + configuration.gapPenalty
                if skipSpoken > best {
                    best = skipSpoken
                    bestMatches = matches[i - 1][j]
                    bestNewMatches = newMatches[i - 1][j]
                    bestEvidence = evidence[i - 1][j]
                    bestNewEvidence = newEvidence[i - 1][j]
                    bestNewDistinctive = newDistinctive[i - 1][j]
                }
                let skipScript = score[i][j - 1] + configuration.gapPenalty
                if skipScript > best {
                    best = skipScript
                    bestMatches = matches[i][j - 1]
                    bestNewMatches = newMatches[i][j - 1]
                    bestEvidence = evidence[i][j - 1]
                    bestNewEvidence = newEvidence[i][j - 1]
                    bestNewDistinctive = newDistinctive[i][j - 1]
                }
                score[i][j] = best
                matches[i][j] = bestMatches
                newMatches[i][j] = bestNewMatches
                evidence[i][j] = bestEvidence
                newEvidence[i][j] = bestNewEvidence
                newDistinctive[i][j] = bestNewDistinctive
            }
        }

        var bestCandidate: Candidate?
        var bestAdjusted = -Double.infinity

        func consider(row: Int, penalty: Double) {
            guard row > 0 else { return }
            for j in 1..<columns {
                let raw = score[row][j]
                guard raw > 0, matches[row][j] > 0 else { continue }
                // An alignment must end on a matched word, otherwise its end
                // column is arbitrary. Require the diagonal step into (row, j)
                // to be a match.
                guard WordSimilarity.score(
                    spoken: tail[row - 1],
                    script: window[lower + j - 1],
                    spokenIsPartial: row == rows - 1 && lastWordIsPartial
                ) >= WordSimilarity.matchThreshold else { continue }

                let candidatePosition = lower + j
                let distance = candidatePosition - position
                let distancePenalty = distance >= 0
                    ? Double(distance) * configuration.forwardDistancePenalty
                    : Double(-distance) * configuration.backwardDistancePenalty
                let adjusted = raw - penalty - distancePenalty
                if adjusted > bestAdjusted {
                    bestAdjusted = adjusted
                    bestCandidate = Candidate(
                        position: candidatePosition,
                        matches: matches[row][j],
                        newMatches: newMatches[row][j],
                        evidence: evidence[row][j],
                        newEvidence: newEvidence[row][j],
                        newDistinctiveMatches: newDistinctive[row][j],
                        score: raw,
                        endsOnLastSpokenWord: row == rows - 1
                    )
                }
            }
        }

        consider(row: rows - 1, penalty: 0)
        if rows > 2 {
            consider(row: rows - 2, penalty: configuration.unmatchedLastWordPenalty)
        }
        return bestCandidate
    }
}

/// Very frequent English words. They match all over a script, so on their own
/// they are weak evidence of where the speaker is. Forms are normalised
/// (lowercase, apostrophes folded).
enum CommonWords {
    static func contains(_ word: String) -> Bool {
        words.contains(word)
    }

    static let words: Set<String> = [
        "a", "an", "the", "and", "or", "but", "so", "if", "then", "than", "as", "of", "to", "in",
        "on", "at", "by", "for", "with", "from", "up", "out", "into", "about", "over", "off",
        "i", "me", "my", "we", "us", "our", "you", "your", "he", "him", "his", "she", "her",
        "it", "its", "they", "them", "their", "this", "that", "these", "those", "there", "here",
        "is", "am", "are", "was", "were", "be", "been", "being", "do", "does", "did", "have",
        "has", "had", "will", "would", "can", "could", "should", "just", "not", "no", "yes",
        "all", "some", "what", "when", "where", "who", "how", "why", "which", "very", "really",
        "also", "too", "now", "well", "oh", "ok", "okay", "like", "get", "got", "go", "im",
        "dont", "thats", "youre", "theyre", "lets", "1",
    ]
}

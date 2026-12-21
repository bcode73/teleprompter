import XCTest
@testable import TeleprompterCore

final class WordSimilarityTests: XCTestCase {
    func testExactAndFuzzy() {
        XCTAssertEqual(WordSimilarity.score(spoken: "hello", script: "hello"), 1)
        XCTAssertGreaterThanOrEqual(WordSimilarity.score(spoken: "color", script: "colour"), WordSimilarity.matchThreshold)
        XCTAssertGreaterThanOrEqual(WordSimilarity.score(spoken: "there", script: "their"), WordSimilarity.matchThreshold)
        XCTAssertLessThan(WordSimilarity.score(spoken: "cat", script: "hat"), WordSimilarity.matchThreshold)
        XCTAssertLessThan(WordSimilarity.score(spoken: "market", script: "marketing"), WordSimilarity.matchThreshold)
    }

    func testPartialWordPrefix() {
        XCTAssertGreaterThanOrEqual(
            WordSimilarity.score(spoken: "presen", script: "presentation", spokenIsPartial: true),
            WordSimilarity.matchThreshold
        )
        XCTAssertLessThan(
            WordSimilarity.score(spoken: "presen", script: "presentation", spokenIsPartial: false),
            WordSimilarity.matchThreshold
        )
    }
}

final class VoiceFollowTrackerTests: XCTestCase {

    let script = """
    Welcome back to the channel. Today I want to show you three simple habits \
    that completely changed the way I work. The first habit is planning tomorrow \
    before you finish today. It takes five minutes and it saves hours. The second \
    habit is turning off notifications while you focus. The third habit is taking \
    a real break away from every screen.
    """

    func makeTracker() -> VoiceFollowTracker {
        VoiceFollowTracker(tokens: ScriptTokenizer.tokenize(script))
    }

    /// Splits text into raw words the way a recogniser would report them.
    func words(_ text: String) -> [String] {
        text.split(whereSeparator: { $0 == " " }).map(String.init)
    }

    /// Feeds a transcript one word at a time, as partial results arrive.
    @discardableResult
    func speak(_ text: String, into tracker: inout VoiceFollowTracker, startingWith prefix: [String] = []) -> [String] {
        var transcript = prefix
        for word in words(text) {
            transcript.append(word)
            tracker.ingest(transcript: transcript)
        }
        return transcript
    }

    func testFollowsWordByWord() {
        var tracker = makeTracker()
        XCTAssertEqual(tracker.position, 0)
        tracker.ingest(transcript: ["Welcome"])
        XCTAssertEqual(tracker.position, 1)
        speak("Welcome back to the channel today I want", into: &tracker)
        XCTAssertEqual(tracker.position, 8)
    }

    func testHoldsPositionDuringSilence() {
        var tracker = makeTracker()
        let transcript = speak("Welcome back to the channel", into: &tracker)
        let position = tracker.position
        for _ in 0..<20 {
            XCTAssertNil(tracker.ingest(transcript: transcript))
        }
        XCTAssertEqual(tracker.position, position)
    }

    func testToleratesMisrecognisedWords() {
        var tracker = makeTracker()
        // "chanel" and "too day" are recognition errors.
        speak("welcome back to the chanel too day I want to show you", into: &tracker)
        XCTAssertEqual(tracker.position, 11) // after "you"
    }

    func testIgnoresAdLibsAndFillers() {
        var tracker = makeTracker()
        var transcript = speak("welcome back to the channel", into: &tracker)
        XCTAssertEqual(tracker.position, 5)
        transcript = speak("um so yeah uh", into: &tracker, startingWith: transcript)
        XCTAssertEqual(tracker.position, 5, "fillers must not move the script")
        speak("today I want", into: &tracker, startingWith: transcript)
        XCTAssertEqual(tracker.position, 8)
    }

    func testDoesNotJumpAheadOnASingleMisrecognition() {
        var tracker = makeTracker()
        var transcript = speak("welcome back to the channel", into: &tracker)
        XCTAssertEqual(tracker.position, 5)
        // "habit" appears ~20 words ahead. One stray word must not jump there.
        transcript.append("habit")
        XCTAssertNil(tracker.ingest(transcript: transcript))
        XCTAssertEqual(tracker.position, 5)
    }

    /// Off-script talk (unrelated words, as a recogniser hearing background
    /// speech might report) must never move the text more than a step.
    func testUnrelatedSpeechNeverCausesLargeJumps() {
        let noise = ["okay", "coffee", "the", "is", "remember", "parking", "you", "and", "maybe",
                     "yesterday", "it", "phone", "a", "seriously", "weekend", "to", "habit", "five"]
        var generator = SplitMix(seed: 42)
        for _ in 0..<50 {
            var tracker = makeTracker()
            let transcript = speak("welcome back to the channel", into: &tracker)
            let start = tracker.position
            var heard = transcript
            for _ in 0..<12 {
                heard.append(noise[Int(generator.next() % UInt64(noise.count))])
                tracker.ingest(transcript: heard, isFinal: Bool.random(using: &generator))
                XCTAssertLessThanOrEqual(abs(tracker.position - start), 3, "heard: \(heard.suffix(12))")
            }
        }
    }

    /// Reading with regular misrecognitions moves steadily forward, never
    /// backwards and never in leaps.
    func testMisheardWordsWhileReadingKeepSteadyProgress() {
        var tracker = makeTracker()
        var transcript: [String] = []
        let spoken = words("welcome back to the channel today I want to show you three simple habits that completely changed the way I work")
        var previous = 0
        for (index, word) in spoken.enumerated() {
            // Every fourth word is misheard.
            transcript.append(index % 4 == 3 ? "uh" + word : word)
            tracker.ingest(transcript: transcript)
            XCTAssertGreaterThanOrEqual(tracker.position, previous, "never moves backwards while reading forwards")
            XCTAssertLessThanOrEqual(tracker.position - previous, 4, "no sudden jumps")
            previous = tracker.position
        }
        XCTAssertGreaterThanOrEqual(tracker.position, spoken.count - 2)
    }

    func testJumpsAheadWithStrongEvidence() {
        var tracker = makeTracker()
        let transcript = speak("welcome back to the channel", into: &tracker)
        // The speaker skips ahead to "The second habit is turning off notifications".
        speak("the second habit is turning off notifications", into: &tracker, startingWith: transcript)
        let tokens = ScriptTokenizer.tokenize(script).map(\.normalized)
        let expected = (0..<tokens.count).first { i in
            Array(tokens[i..<min(i + 3, tokens.count)]) == ["turning", "off", "notifications"]
        }.map { $0 + 3 }
        XCTAssertEqual(tracker.position, expected)
    }

    func testIgnoresSmallBackwardRevisions() {
        var tracker = makeTracker()
        speak("welcome back to the channel today I want", into: &tracker)
        XCTAssertEqual(tracker.position, 8)
        // The recogniser revises its partial result and drops the last word.
        XCTAssertNil(tracker.ingest(transcript: words("welcome back to the channel today I")))
        XCTAssertEqual(tracker.position, 8)
    }

    func testMovesBackWhenSpeakerRereads() {
        var tracker = makeTracker()
        var transcript = speak("welcome back to the channel today I want to show you three simple habits", into: &tracker)
        XCTAssertEqual(tracker.position, 14)
        // The speaker starts the sentence again.
        transcript = speak("today I want to", into: &tracker, startingWith: transcript)
        XCTAssertEqual(tracker.position, 9)
    }

    func testPrefersNearestOccurrenceOfRepeatedPhrase() {
        var tracker = makeTracker()
        let tokens = ScriptTokenizer.tokenize(script).map(\.normalized)
        // Position right before "The first habit is".
        let firstHabit = (0..<(tokens.count - 1)).first { Array(tokens[$0..<($0 + 2)]) == ["1st", "habit"] }!
        tracker.reset(to: firstHabit - 1) // before "the"
        speak("the first habit is", into: &tracker)
        XCTAssertEqual(tracker.position, firstHabit + 3)
    }

    func testResetClampsPosition() {
        var tracker = makeTracker()
        tracker.reset(to: 10_000)
        XCTAssertTrue(tracker.isAtEnd)
        tracker.reset(to: -3)
        XCTAssertEqual(tracker.position, 0)
    }

    func testRestartedRecognitionTaskContinuesFromPosition() {
        var tracker = makeTracker()
        speak("welcome back to the channel today I want", into: &tracker)
        XCTAssertEqual(tracker.position, 8)
        // A new recognition request starts with an empty transcript.
        speak("to show you three", into: &tracker)
        XCTAssertEqual(tracker.position, 12)
    }

    func testReadsWholeScriptWithNoise() {
        let tokens = ScriptTokenizer.tokenize(script)
        var tracker = VoiceFollowTracker(tokens: tokens)
        let ns = script as NSString
        var transcript: [String] = []
        var maxPosition = 0
        for (index, token) in tokens.enumerated() {
            var spoken = ns.substring(with: NSRange(token.utf16Range))
            // Corrupt every 7th word and insert a filler every 11th word.
            if index % 7 == 3 { spoken = "blah" }
            if index % 11 == 5 { transcript.append("um") }
            transcript.append(spoken)
            tracker.ingest(transcript: transcript)
            XCTAssertGreaterThanOrEqual(tracker.position, maxPosition - 0, "no backward jumps while reading forward")
            XCTAssertLessThanOrEqual(tracker.position, index + 1, "never ahead of the speaker")
            maxPosition = max(maxPosition, tracker.position)
        }
        tracker.ingest(transcript: transcript, isFinal: true)
        XCTAssertGreaterThanOrEqual(tracker.position, tokens.count - 1)
    }
}

/// Small deterministic random number generator for repeatable tests.
struct SplitMix: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

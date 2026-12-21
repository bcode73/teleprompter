import XCTest
@testable import TeleprompterCore

final class WordNormalizerTests: XCTestCase {
    func testLowercasesAndStripsPunctuation() {
        XCTAssertEqual(WordNormalizer.normalize("Hello,"), "hello")
        XCTAssertEqual(WordNormalizer.normalize("“Quoted”"), "quoted")
        XCTAssertEqual(WordNormalizer.normalize("!!!"), "")
    }

    func testFoldsApostrophesAndDiacritics() {
        XCTAssertEqual(WordNormalizer.normalize("Don't"), "dont")
        XCTAssertEqual(WordNormalizer.normalize("don’t"), "dont")
        XCTAssertEqual(WordNormalizer.normalize("Café"), "cafe")
        XCTAssertEqual(WordNormalizer.normalize("NAÏVE"), "naive")
    }

    func testMapsNumberWordsToDigits() {
        XCTAssertEqual(WordNormalizer.normalize("Five"), "5")
        XCTAssertEqual(WordNormalizer.normalize("5"), "5")
        XCTAssertEqual(WordNormalizer.normalize("1,000"), "1000")
    }
}

final class ScriptTokenizerTests: XCTestCase {
    func testSplitsWordsAndKeepsRanges() {
        let text = "Hello, world! It's well-known."
        let tokens = ScriptTokenizer.tokenize(text)
        XCTAssertEqual(tokens.map(\.normalized), ["hello", "world", "its", "well", "known"])

        let ns = text as NSString
        XCTAssertEqual(ns.substring(with: NSRange(tokens[0].utf16Range)), "Hello")
        XCTAssertEqual(ns.substring(with: NSRange(tokens[2].utf16Range)), "It's")
        XCTAssertEqual(ns.substring(with: NSRange(tokens[4].utf16Range)), "known")
    }

    func testNumbersWithSeparatorsStayTogether() {
        let tokens = ScriptTokenizer.tokenize("We sold 1,000 units at 3.5 dollars. Done.")
        XCTAssertEqual(tokens.map(\.normalized), ["we", "sold", "1000", "units", "at", "35", "dollars", "done"])
    }

    func testSentenceEndingPeriodDoesNotJoinWords() {
        let tokens = ScriptTokenizer.tokenize("End.Next word")
        XCTAssertEqual(tokens.map(\.normalized), ["end", "next", "word"])
    }

    func testRangesAreUTF16Offsets() {
        let text = "👋 Héllo 世界 there"
        let tokens = ScriptTokenizer.tokenize(text)
        XCTAssertEqual(tokens.map(\.normalized), ["hello", "世", "界", "there"])
        let ns = text as NSString
        for token in tokens {
            let substring = ns.substring(with: NSRange(token.utf16Range))
            XCTAssertEqual(WordNormalizer.normalize(substring), token.normalized)
        }
    }

    func testTrailingApostropheIsNotPartOfRange() {
        let text = "the dogs' bowls"
        let tokens = ScriptTokenizer.tokenize(text)
        XCTAssertEqual(tokens.map(\.normalized), ["the", "dogs", "bowls"])
        XCTAssertEqual((text as NSString).substring(with: NSRange(tokens[1].utf16Range)), "dogs")
    }

    func testEmptyAndWhitespace() {
        XCTAssertTrue(ScriptTokenizer.tokenize("").isEmpty)
        XCTAssertTrue(ScriptTokenizer.tokenize("  \n\t — … ").isEmpty)
    }
}

final class ScriptStatisticsTests: XCTestCase {
    func testWordCountMatchesTokenizer() {
        let samples = [
            "",
            "One",
            "Hello, world! It's well-known.",
            "We sold 1,000 units at 3.5 dollars. Done.",
            "End.Next word",
            "👋 Héllo 世界 there",
            "Line one\n\nLine two — with a dash… and 'quotes'.",
            "the dogs' bowls, 10,000 people; U.S.A.",
        ]
        for sample in samples {
            XCTAssertEqual(ScriptStatistics.countWords(in: sample), ScriptTokenizer.tokenize(sample).count, sample)
        }
    }

    func testEstimatedDuration() {
        let stats = ScriptStatistics(wordCount: 280, characterCount: 0)
        XCTAssertEqual(stats.estimatedDuration(wordsPerMinute: 140), 120, accuracy: 0.001)
        XCTAssertEqual(ScriptStatistics.estimatedDuration(wordCount: 0, wordsPerMinute: 140), 0)
        XCTAssertEqual(ScriptStatistics.estimatedDuration(wordCount: 10, wordsPerMinute: 0), 0)
    }

    func testLongScriptIsFast() {
        let paragraph = "This is a reasonably long paragraph used to measure performance of the tokenizer. "
        let text = String(repeating: paragraph, count: 3_000) // 39,000 words
        let start = Date()
        let count = ScriptStatistics.countWords(in: text)
        let tokens = ScriptTokenizer.tokenize(text)
        XCTAssertEqual(count, 39_000)
        XCTAssertEqual(tokens.count, 39_000)
        XCTAssertLessThan(Date().timeIntervalSince(start), 5, "tokenising a long script should be quick")
    }
}

final class TokenIndexTests: XCTestCase {
    func testWordIndexLookup() {
        let text = "alpha beta  gamma"
        let index = TokenIndex(text: text)
        XCTAssertEqual(index.count, 3)
        XCTAssertEqual(index.wordIndex(atOrAfter: 0), 0)
        XCTAssertEqual(index.wordIndex(atOrAfter: 4), 0)  // inside "alpha"
        XCTAssertEqual(index.wordIndex(atOrAfter: 5), 1)  // the space after alpha
        XCTAssertEqual(index.wordIndex(atOrAfter: 11), 2) // second space before gamma
        XCTAssertEqual(index.wordIndex(atOrAfter: 100), 3)
    }

    func testRangesCoveringWords() {
        let text = "alpha beta gamma"
        let index = TokenIndex(text: text)
        XCTAssertEqual(index.utf16Range(coveringWords: 0..<2), 0..<10)
        XCTAssertEqual(index.utf16Range(coveringWords: 1..<3), 6..<16)
        XCTAssertNil(index.utf16Range(coveringWords: 2..<2))
        XCTAssertEqual(index.utf16Start(ofWord: 2, textLength: 16), 11)
        XCTAssertEqual(index.utf16Start(ofWord: 3, textLength: 16), 16)
    }
}

final class DurationFormattingTests: XCTestCase {
    func testClock() {
        XCTAssertEqual(DurationFormatting.clock(0), "0:00")
        XCTAssertEqual(DurationFormatting.clock(7.9), "0:07")
        XCTAssertEqual(DurationFormatting.clock(750), "12:30")
        XCTAssertEqual(DurationFormatting.clock(3723), "1:02:03")
        XCTAssertEqual(DurationFormatting.clock(-5), "0:00")
        XCTAssertEqual(DurationFormatting.clock(.nan), "0:00")
    }

    func testApproximate() {
        XCTAssertEqual(DurationFormatting.approximate(0), "0 sec")
        XCTAssertEqual(DurationFormatting.approximate(0.4), "1 sec")
        XCTAssertEqual(DurationFormatting.approximate(45), "45 sec")
        XCTAssertEqual(DurationFormatting.approximate(120), "2 min")
        XCTAssertEqual(DurationFormatting.approximate(151), "2 min 30 sec")
        XCTAssertEqual(DurationFormatting.approximate(178), "3 min")
        XCTAssertEqual(DurationFormatting.approximate(3900), "1 hr 5 min")
    }

    func testFileSize() {
        XCTAssertEqual(DurationFormatting.fileSize(500), "500 bytes")
        XCTAssertEqual(DurationFormatting.fileSize(850_000), "850 KB")
        XCTAssertEqual(DurationFormatting.fileSize(12_400_000), "12.4 MB")
        XCTAssertEqual(DurationFormatting.fileSize(1_200_000_000), "1.2 GB")
    }
}
